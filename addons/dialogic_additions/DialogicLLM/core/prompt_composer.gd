@tool
class_name DialogicLLMPromptComposer
extends RefCounted

const MAX_BODY_CHARS_IN_GRAMMAR := 2000


## Compose the full system prompt from 3 unified constraint blocks:
## Layer 1 (Global) -> Layer 2 (Character Groups) -> Layer 3 (Character) -> Dynamic Facts -> Scene Context.
## Duplicate entry keys across layers are automatically overridden by the highest-priority layer.
static func compose_system_prompt(
	global_block: Dictionary,
	npc_profile: Dictionary,
	npc_display_name: String,
	allowed_portraits: PackedStringArray,
	extra_context: String = "",
	world_facts: Dictionary = {},
	character_facts: Dictionary = {},
	group_blocks: Array = [],
	group_facts: Dictionary = {},
	var_resolver: Callable = Callable()
) -> String:
	var norm_npc := DialogicLLMConfig.normalize_npc_profile(npc_profile)

	var global_text := _resolve_text(str(global_block.get("prompt_text", "")), var_resolver)
	if global_text.is_empty():
		global_text = DialogicLLMConfig.DEFAULT_GLOBAL_CONSTRAINT
	var global_entries := _resolve_entries(DialogicLLMConfig.normalize_entries(global_block.get("entries", [])), var_resolver)

	var resolved_groups: Array[Dictionary] = []
	for g in group_blocks:
		if g is Dictionary:
			var gid := str(g.get("id", ""))
			var ng := DialogicLLMConfig.normalize_group_block(gid, g)
			ng["id"] = gid
			ng["prompt_text"] = _resolve_text(ng["prompt_text"], var_resolver)
			ng["entries"] = _resolve_entries(ng["entries"], var_resolver)
			resolved_groups.append(ng)

	var npc_text := _resolve_text(str(norm_npc.get("prompt_text", "")), var_resolver)
	var npc_entries := _resolve_entries(norm_npc.get("entries", []), var_resolver)

	var resolved_world_facts := _resolve_fact_dict(world_facts, var_resolver)
	var resolved_group_facts := _resolve_fact_dict(group_facts, var_resolver)
	var resolved_char_facts := _resolve_fact_dict(character_facts, var_resolver)

	# Determine which layer owns the final value for each entry key (higher layers override lower layers).
	# Layer ids: "global", "group:<idx>", "npc", "dyn_world", "dyn_group", "dyn_char"
	var key_owner: Dictionary = {}
	_register_entry_owners(key_owner, global_entries, "global")
	for i in range(resolved_groups.size()):
		_register_entry_owners(key_owner, resolved_groups[i]["entries"], "group:%d" % i)
	_register_entry_owners(key_owner, npc_entries, "npc")
	_register_dict_owners(key_owner, resolved_world_facts, "dyn_world")
	_register_dict_owners(key_owner, resolved_group_facts, "dyn_group")
	_register_dict_owners(key_owner, resolved_char_facts, "dyn_char")

	var sections: PackedStringArray = PackedStringArray()

	# Layer 1: Global
	var global_section := _format_layer_block(
		"",
		global_text,
		_filter_owned_entries(global_entries, key_owner, "global")
	)
	if not global_section.is_empty():
		sections.append(global_section)

	# Layer 2: Character Groups
	for i in range(resolved_groups.size()):
		var g := resolved_groups[i]
		var g_section := _format_layer_block(
			"【所属分组：%s】" % str(g["name"]),
			str(g["prompt_text"]),
			_filter_owned_entries(g["entries"], key_owner, "group:%d" % i)
		)
		if not g_section.is_empty():
			sections.append(g_section)

	# Layer 3: Character
	var char_header := "【当前扮演角色：%s】" % (npc_display_name.strip_edges() if not npc_display_name.strip_edges().is_empty() else "NPC")
	var owned_npc_entries := _filter_owned_entries(npc_entries, key_owner, "npc")
	var portrait_list := _sanitize_portraits(allowed_portraits)
	var char_section := _format_layer_block(char_header, npc_text, owned_npc_entries)
	var portrait_line := "- 第一行可用表情名：" + ", ".join(portrait_list)
	if char_section.is_empty():
		sections.append(char_header + "\n" + portrait_line)
	else:
		sections.append(char_section + "\n" + portrait_line)

	# Dynamic Facts (World -> Group -> Character)
	var dyn_world := _format_owned_facts("【世界近期事件】", resolved_world_facts, key_owner, "dyn_world")
	if not dyn_world.is_empty():
		sections.append(dyn_world)

	var dyn_group := _format_owned_facts("【分组近期动态】", resolved_group_facts, key_owner, "dyn_group")
	if not dyn_group.is_empty():
		sections.append(dyn_group)

	var dyn_char := _format_owned_facts("【角色近期经历】", resolved_char_facts, key_owner, "dyn_char")
	if not dyn_char.is_empty():
		sections.append(dyn_char)

	var dynamic_ctx := _resolve_text(extra_context, var_resolver)
	if not dynamic_ctx.is_empty():
		sections.append("【当前情景补充】\n" + dynamic_ctx)

	return "\n\n".join(sections)


static func build_messages(
	global_block: Dictionary,
	npc_profile: Dictionary,
	npc_display_name: String,
	allowed_portraits: PackedStringArray,
	history: Array,
	user_input: String,
	max_history_turns: int = 8,
	extra_context: String = "",
	world_facts: Dictionary = {},
	character_facts: Dictionary = {},
	group_blocks: Array = [],
	group_facts: Dictionary = {},
	var_resolver: Callable = Callable()
) -> Array[Dictionary]:
	var system_prompt := compose_system_prompt(
		global_block,
		npc_profile,
		npc_display_name,
		allowed_portraits,
		extra_context,
		world_facts,
		character_facts,
		group_blocks,
		group_facts,
		var_resolver
	)

	var messages: Array[Dictionary] = [
		{
			"role": "system",
			"content": system_prompt,
		}
	]

	var trimmed_history := trim_history(history, max_history_turns)
	for entry in trimmed_history:
		if entry is Dictionary and entry.has("role") and entry.has("content"):
			messages.append({
				"role": str(entry["role"]),
				"content": str(entry["content"]),
			})

	messages.append({
		"role": "user",
		"content": user_input.strip_edges(),
	})
	return messages


static func trim_history(history: Array, max_turns: int) -> Array:
	if max_turns <= 0 or history.is_empty():
		return []
	var max_messages := max_turns * 2
	var start_idx := maxi(history.size() - max_messages, 0)
	# Always strip leading orphan assistant turns so strict chat templates (Mistral/Gemma/DeepSeek)
	# always receive system -> user -> assistant alternation even before the window overflows.
	while start_idx < history.size():
		var item: Variant = history[start_idx]
		if item is Dictionary and str(item.get("role", "")) == "assistant":
			start_idx += 1
		else:
			break
	if start_idx >= history.size():
		return []
	return history.slice(start_idx).duplicate(true)


static func build_gbnf_grammar(allowed_portraits: PackedStringArray) -> String:
	var portraits := _sanitize_portraits(allowed_portraits)
	var escaped_portraits: PackedStringArray = PackedStringArray()
	for p in portraits:
		escaped_portraits.append("\"" + _escape_gbnf_literal(p) + "\"")

	return (
		"root     ::= \"[\" action \"|\" portrait \"]\\n\" body\n"
		+ "action   ::= \"CONTINUE\" | \"END\"\n"
		+ "portrait ::= " + " | ".join(escaped_portraits) + "\n"
		+ "body     ::= [^\\r\\n\\x00]{1," + str(MAX_BODY_CHARS_IN_GRAMMAR) + "} (\"\\n\" [^\\r\\n\\x00]{1," + str(MAX_BODY_CHARS_IN_GRAMMAR) + "})*\n"
	)


static func estimate_tokens(text: String) -> int:
	if text.is_empty():
		return 0
	var cjk_count := 0
	var ascii_count := 0
	for i in range(text.length()):
		var code := text.unicode_at(i)
		if code >= 0x4E00 and code <= 0x9FFF:
			cjk_count += 1
		elif code > 32:
			ascii_count += 1
	return int(ceil(float(cjk_count) * 0.7 + float(ascii_count) * 0.28))


static func _resolve_text(raw: String, resolver: Callable) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		return ""
	if resolver.is_valid():
		return str(resolver.call(trimmed)).strip_edges()
	return trimmed


static func _resolve_entries(entries: Array, resolver: Callable) -> Array:
	var out: Array = []
	for item in entries:
		if not (item is Dictionary):
			continue
		var k := str(item.get("key", "")).strip_edges()
		var v := _resolve_text(str(item.get("value", "")), resolver)
		if not k.is_empty() or not v.is_empty():
			out.append({"key": k, "value": v})
	return out


static func _resolve_fact_dict(facts: Dictionary, resolver: Callable) -> Dictionary:
	var out: Dictionary = {}
	for raw_k in facts.keys():
		var k := str(raw_k).strip_edges()
		var v := _resolve_text(str(facts[raw_k]), resolver)
		if not k.is_empty() and not v.is_empty():
			out[k] = v
	return out


static func _register_entry_owners(owners: Dictionary, entries: Array, layer_id: String) -> void:
	for item in entries:
		if item is Dictionary:
			var k := str(item.get("key", "")).strip_edges()
			var v := str(item.get("value", "")).strip_edges()
			if not k.is_empty() and not v.is_empty():
				owners[k] = layer_id


static func _register_dict_owners(owners: Dictionary, dict: Dictionary, layer_id: String) -> void:
	for raw_k in dict.keys():
		var k := str(raw_k).strip_edges()
		var v := str(dict[raw_k]).strip_edges()
		if not k.is_empty() and not v.is_empty():
			owners[k] = layer_id


static func _filter_owned_entries(entries: Array, owners: Dictionary, layer_id: String) -> Array:
	var out: Array = []
	var seen_keys: Dictionary = {}
	# Walk backwards so if the same layer defines a duplicate key, the latest entry wins
	for i in range(entries.size() - 1, -1, -1):
		var item: Dictionary = entries[i]
		var k := str(item.get("key", "")).strip_edges()
		var v := str(item.get("value", "")).strip_edges()
		if v.is_empty():
			continue
		if k.is_empty():
			out.push_front(item)
			continue
		if owners.get(k, "") == layer_id and not seen_keys.has(k):
			seen_keys[k] = true
			out.push_front(item)
	return out


static func _format_layer_block(header: String, prompt_text: String, entries: Array) -> String:
	var lines: PackedStringArray = PackedStringArray()
	if not header.is_empty():
		lines.append(header)
	if not prompt_text.is_empty():
		lines.append(prompt_text)
	for item in entries:
		var k := str(item.get("key", "")).strip_edges()
		var v := str(item.get("value", "")).strip_edges()
		if v.is_empty():
			continue
		if k.is_empty():
			lines.append("- " + v)
		else:
			lines.append("- %s：%s" % [k, v])
	if lines.size() == (1 if not header.is_empty() else 0):
		return ""
	return "\n".join(lines)


static func _format_owned_facts(title: String, facts: Dictionary, owners: Dictionary, layer_id: String) -> String:
	if facts.is_empty():
		return ""
	var keys := facts.keys()
	keys.sort()
	var lines: PackedStringArray = PackedStringArray()
	for raw_k in keys:
		var k := str(raw_k).strip_edges()
		if owners.get(k, "") != layer_id:
			continue
		var v := str(facts[raw_k]).strip_edges()
		if not v.is_empty():
			lines.append("- %s：%s" % [k, v])
	if lines.is_empty():
		return ""
	return title + "\n" + "\n".join(lines)


static func _sanitize_portraits(allowed_portraits: PackedStringArray) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for raw in allowed_portraits:
		var cleaned := raw.strip_edges()
		if cleaned.is_empty():
			continue
		if "[" in cleaned or "]" in cleaned or "|" in cleaned or "\n" in cleaned or "\r" in cleaned or "\"" in cleaned:
			continue
		if not cleaned in result:
			result.append(cleaned)
	if result.is_empty():
		result.append("default")
	return result


static func _escape_gbnf_literal(value: String) -> String:
	return value.replace("\\", "\\\\").replace("\"", "\\\"")

@tool
class_name DialogicLLMFactEvent
extends DialogicEvent

## Adds, overwrites, or removes a dynamic fact entry at World, Group, or Character scope.
## Uses the same key-based override semantics as static entries.

enum Scope {
	WORLD = 0,
	GROUP = 1,
	CHARACTER = 2,
}

@export var scope: Scope = Scope.CHARACTER
@export var group_id: String = ""
@export var character: DialogicCharacter = null
@export var fact_key: String = "阶段状态"
@export var fact_text: String = ""
@export var remove_fact: bool = false
@export var clear_character_history: bool = false

var character_identifier: String = "":
	get:
		if character and not "{" in character_identifier:
			var identifier := character.get_identifier()
			if not identifier.is_empty():
				return identifier
		return character_identifier
	set(value):
		character_identifier = value
		character = DialogicResourceUtil.get_character_resource(value)


func _execute() -> void:
	var llm_sub := dialogic.get_subsystem("LLMChat")
	if llm_sub == null:
		finish()
		return

	var key := fact_key.strip_edges()
	match scope:
		Scope.WORLD:
			if remove_fact or fact_text.strip_edges().is_empty():
				llm_sub.remove_world_fact(key)
			else:
				llm_sub.set_world_fact(key, fact_text)
		Scope.GROUP:
			var gid := group_id.strip_edges()
			if remove_fact or fact_text.strip_edges().is_empty():
				llm_sub.remove_group_fact(gid, key)
			else:
				llm_sub.set_group_fact(gid, key, fact_text)
		Scope.CHARACTER:
			var target_character := _resolve_runtime_character()
			if target_character == null:
				push_warning("[DialogicLLM] [llm_fact] skipped: Character scope requires a valid character.")
				finish()
				return
			var char_key: String = llm_sub.resolve_character_key(target_character)
			if remove_fact or fact_text.strip_edges().is_empty():
				llm_sub.remove_character_fact(char_key, key)
			else:
				llm_sub.set_character_fact(char_key, key, fact_text)
			if clear_character_history:
				llm_sub.clear_character_history(char_key)

	finish()


func _resolve_runtime_character() -> DialogicCharacter:
	if "{" in character_identifier:
		var resolved_id := character_identifier
		if dialogic != null and dialogic.has_subsystem("VAR"):
			resolved_id = dialogic.VAR.parse_variables(resolved_id).strip_edges()
		return DialogicResourceUtil.get_character_resource(resolved_id)
	if character == null and not character_identifier.is_empty():
		character = DialogicResourceUtil.get_character_resource(character_identifier)
	return character


func _init() -> void:
	event_name = "LLM Update Fact"
	event_description = "Adds, overwrites, or removes a dynamic entry at World, Group, or Character scope."
	set_default_color("Color6")
	event_category = "Logic"
	event_sorting_index = 13


func get_shortcode() -> String:
	return "llm_fact"


func get_shortcode_parameters() -> Dictionary:
	return {
		"scope": {
			"property": "scope",
			"default": Scope.CHARACTER,
			"suggestions": func(): return {
				"World": {"value": Scope.WORLD, "text_alt": ["world"]},
				"Group": {"value": Scope.GROUP, "text_alt": ["group"]},
				"Character": {"value": Scope.CHARACTER, "text_alt": ["character"]},
			},
		},
		"group": {"property": "group_id", "default": ""},
		"character": {"property": "character_identifier", "default": "", "ext_file": true},
		"key": {"property": "fact_key", "default": "阶段状态"},
		"fact": {"property": "fact_text", "default": ""},
		"remove": {"property": "remove_fact", "default": false},
		"clear_history": {"property": "clear_character_history", "default": false},
	}


func to_text() -> String:
	var orig_group := group_id
	var orig_key := fact_key
	var orig_text := fact_text
	group_id = DialogicLLMConfig.escape_shortcode_text(orig_group)
	fact_key = DialogicLLMConfig.escape_shortcode_text(orig_key)
	fact_text = DialogicLLMConfig.escape_shortcode_text(orig_text)
	var serialized := super.to_text()
	group_id = orig_group
	fact_key = orig_key
	fact_text = orig_text
	return serialized


func from_text(string: String) -> void:
	super.from_text(string)
	group_id = DialogicLLMConfig.unescape_shortcode_text(group_id)
	fact_key = DialogicLLMConfig.unescape_shortcode_text(fact_key)
	fact_text = DialogicLLMConfig.unescape_shortcode_text(fact_text)


func build_event_editor() -> void:
	add_header_label("Update LLM entry")
	add_header_edit("scope", ValueType.FIXED_OPTIONS, {
		"options": [
			{"label": "World (Global)", "value": Scope.WORLD},
			{"label": "Group", "value": Scope.GROUP},
			{"label": "Character", "value": Scope.CHARACTER},
		],
	})
	add_header_edit("group_id", ValueType.DYNAMIC_OPTIONS, {
		"suggestions_func": get_group_suggestions,
		"placeholder": "Select Group",
	}, "scope == Scope.GROUP")
	add_header_edit("character_identifier", ValueType.DYNAMIC_OPTIONS, {
		"file_extension": ".dch",
		"mode": 2,
		"suggestions_func": get_character_suggestions,
		"placeholder": "Select Character",
		"icon": load("res://addons/dialogic/Editor/Images/Resources/character.svg"),
	}, "scope == Scope.CHARACTER")
	add_body_edit("fact_key", ValueType.SINGLELINE_TEXT, {"left_text": "Entry Key:"})
	add_body_edit("fact_text", ValueType.MULTILINE_TEXT, {"left_text": "Entry Content:"}, "not remove_fact")
	add_body_edit("remove_fact", ValueType.BOOL, {"left_text": "Remove this key"})
	add_body_edit("clear_character_history", ValueType.BOOL, {"left_text": "Clear NPC chat history"}, "scope == Scope.CHARACTER")


func get_character_suggestions(search_text: String) -> Dictionary:
	return DialogicUtil.get_character_suggestions(search_text, character, true, false, editor_node)


func get_group_suggestions(filter: String = "") -> Dictionary:
	var suggestions := {}
	var cfg := DialogicLLMConfig.load_project_defaults()
	for raw_gid in cfg.character_groups.keys():
		var gid := str(raw_gid)
		var gdata: Dictionary = cfg.character_groups[gid] if cfg.character_groups[gid] is Dictionary else {}
		var label := "%s (%s)" % [str(gdata.get("name", gid)), gid]
		if filter.is_empty() or filter.to_lower() in label.to_lower():
			suggestions[label] = {"value": gid}
	if not filter.is_empty() and not suggestions.has(filter):
		suggestions[filter] = {"value": filter}
	return suggestions

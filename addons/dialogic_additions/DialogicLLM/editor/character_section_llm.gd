@tool
extends DialogicCharacterEditorMainSection

@onready var _group_option: OptionButton = %GroupOption
@onready var _summary_panel: PanelContainer = %SummaryPanel
@onready var _prompt_summary_label: Label = %PromptSummaryLabel
@onready var _entries_summary_label: Label = %EntriesSummaryLabel
@onready var _meta_summary_label: Label = %MetaSummaryLabel
@onready var _open_edit_btn: Button = %OpenLlmEditButton
@onready var _open_sandbox_btn: Button = %OpenLlmSandboxButton

var _loading: bool = false
var _group_ids: PackedStringArray = PackedStringArray()
var _current_character: DialogicCharacter = null


func _init() -> void:
	hint_text = "快速设置所属分组与查看 LLM 设定摘要；详细设定与试聊请点击下方按钮前往顶部 LLM 选项卡。"


func _get_title() -> String:
	return "LLM 设定"


func _start_opened() -> bool:
	return true


func _ready() -> void:
	_open_edit_btn.icon = get_theme_icon("Edit", "EditorIcons")
	_open_sandbox_btn.icon = get_theme_icon("Play", "EditorIcons")

	var panel_sb := get_theme_stylebox("panel", "Tree")
	if panel_sb != null:
		_summary_panel.add_theme_stylebox_override("panel", panel_sb)

	_group_option.item_selected.connect(func(_idx: int):
		if not _loading:
			_render_summary(_current_character, _get_selected_group_id())
			changed.emit()
	)
	_open_edit_btn.pressed.connect(func(): _jump_to_llm_editor("prompt"))
	_open_sandbox_btn.pressed.connect(func(): _jump_to_llm_editor("sandbox"))

	_ensure_editor_sync_connected()


func _ensure_editor_sync_connected() -> void:
	if character_editor != null and character_editor.has_signal("opened"):
		if not character_editor.opened.is_connected(_on_character_editor_opened):
			character_editor.opened.connect(_on_character_editor_opened)


func _on_character_editor_opened() -> void:
	# Re-read the character whenever returning from the LLM tab so summary and groups stay fresh.
	var c: DialogicCharacter = null
	if character_editor != null and character_editor.current_resource is DialogicCharacter:
		c = character_editor.current_resource as DialogicCharacter
	elif _current_character != null:
		c = _current_character
	if c != null:
		refresh_from_character(c)


func _load_character(character: DialogicCharacter) -> void:
	_ensure_editor_sync_connected()
	refresh_from_character(character)


func refresh_from_character(character: DialogicCharacter) -> void:
	_current_character = character
	if character == null:
		return

	_loading = true
	var cfg := DialogicLLMConfig.load_project_defaults()
	_rebuild_group_dropdown(cfg)

	var raw: Variant = character.custom_info.get("llm", {})
	var norm := DialogicLLMConfig.normalize_npc_profile(raw if raw is Dictionary else {})
	var gid := str(norm["group"])
	var idx := _group_ids.find(gid)
	_group_option.select(idx if idx != -1 else 0)
	_render_summary(character, _get_selected_group_id(), cfg)
	_loading = false


func _save_changes(character: DialogicCharacter) -> DialogicCharacter:
	# Non-destructive group-only merge so saving portraits/name in CharacterEditor
	# can never overwrite full LLM prompt/entries/overrides edited in the LLM tab.
	var gid := _get_selected_group_id()
	var existing_raw: Variant = character.custom_info.get("llm", null)
	if existing_raw is Dictionary:
		var updated: Dictionary = (existing_raw as Dictionary).duplicate(true)
		updated["group"] = gid
		updated.erase("groups")
		character.custom_info["llm"] = updated
	elif not gid.is_empty():
		character.custom_info["llm"] = {"group": gid}
	_current_character = character
	return character


func _get_selected_group_id() -> String:
	if _group_option.selected >= 0 and _group_option.selected < _group_ids.size():
		return _group_ids[_group_option.selected]
	return ""


func _rebuild_group_dropdown(cfg: DialogicLLMConfig) -> void:
	_group_option.clear()
	_group_ids = PackedStringArray([""])
	_group_option.add_item("（未分组）", 0)

	var keys := cfg.character_groups.keys()
	keys.sort()
	for i in range(keys.size()):
		var gid := str(keys[i])
		var gdata := DialogicLLMConfig.normalize_group_block(gid, cfg.character_groups[gid])
		_group_ids.append(gid)
		_group_option.add_item(str(gdata["name"]), i + 1)


func _render_summary(character: DialogicCharacter, override_group_id: String, cfg: DialogicLLMConfig = null) -> void:
	if character == null:
		_prompt_summary_label.text = "总体设定：未加载角色"
		_entries_summary_label.text = "自定义词条：0 条"
		_meta_summary_label.text = ""
		return

	var active_cfg := cfg if cfg != null else DialogicLLMConfig.load_project_defaults()
	var raw: Variant = character.custom_info.get("llm", {})
	var norm := DialogicLLMConfig.normalize_npc_profile(raw if raw is Dictionary else {})
	norm["group"] = override_group_id

	# 1. Prompt preview
	var prompt_str := str(norm["prompt_text"]).strip_edges().replace("\r\n", " ").replace("\n", " ")
	if prompt_str.is_empty():
		_prompt_summary_label.text = "总体设定：未填写"
	else:
		if prompt_str.length() > 64:
			prompt_str = prompt_str.substr(0, 64) + "…"
		_prompt_summary_label.text = "总体设定：" + prompt_str

	# 2. Entries summary
	var entries: Array = norm["entries"] if norm["entries"] is Array else []
	if entries.is_empty():
		_entries_summary_label.text = "自定义词条：0 条"
	else:
		var preview_keys: PackedStringArray = PackedStringArray()
		for i in range(mini(entries.size(), 4)):
			var k := str(entries[i].get("key", "")).strip_edges()
			if not k.is_empty():
				preview_keys.append(k)
		var suffix := ""
		if not preview_keys.is_empty():
			suffix = "（%s%s）" % ["、".join(preview_keys), "…" if entries.size() > 4 else ""]
		_entries_summary_label.text = "自定义词条：%d 条%s" % [entries.size(), suffix]

	# 3. Farewell source + overrides + token estimate
	var groups := active_cfg.collect_groups_for_npc(norm)
	var farewell_tag := _describe_farewell_source(norm, groups, active_cfg)
	var overrides: Dictionary = norm["param_overrides"]
	var param_tag := _describe_overrides(overrides)

	var portraits := PackedStringArray()
	if character.portraits is Dictionary:
		for pk in character.portraits.keys():
			portraits.append(str(pk))
	var global_block := {
		"prompt_text": active_cfg.global_constraint,
		"entries": active_cfg.global_entries,
		"farewell_text": active_cfg.default_farewell_text,
	}
	var composed := DialogicLLMPromptComposer.compose_system_prompt(
		global_block,
		norm,
		character.display_name,
		portraits,
		"",
		{},
		{},
		groups
	)
	var est_tokens := DialogicLLMPromptComposer.estimate_tokens(composed)
	_meta_summary_label.text = "结束语：%s\n参数：%s | 预估 Prompt：约 %d tok" % [farewell_tag, param_tag, est_tokens]


func _describe_farewell_source(norm: Dictionary, groups: Array[Dictionary], cfg: DialogicLLMConfig) -> String:
	if not str(norm.get("farewell_text", "")).strip_edges().is_empty():
		return "角色专属"
	for g in groups:
		if not str(g.get("farewell_text", "")).strip_edges().is_empty():
			return "继承分组"
	if not cfg.default_farewell_text.strip_edges().is_empty():
		return "继承全局"
	return "未设置"


func _describe_overrides(overrides: Dictionary) -> String:
	if overrides.is_empty():
		return "默认继承"
	var parts: PackedStringArray = PackedStringArray()
	if overrides.has("max_tokens"):
		parts.append("tokens=%d" % int(overrides["max_tokens"]))
	if overrides.has("temperature"):
		parts.append("temp=%.2f" % float(overrides["temperature"]))
	if overrides.has("default_max_turns"):
		parts.append("轮数=%d" % int(overrides["default_max_turns"]))
	if overrides.has("max_history_turns"):
		parts.append("记忆=%d" % int(overrides["max_history_turns"]))
	if parts.is_empty():
		return "已覆盖 %d 项" % overrides.size()
	return "覆盖(" + ", ".join(parts) + ")"


func _jump_to_llm_editor(target_tab: String) -> void:
	if character_editor == null or character_editor.editors_manager == null:
		return
	var em: Control = character_editor.editors_manager
	var llm_ed: DialogicEditor = _find_llm_editor(em)
	if llm_ed == null:
		return

	var char_path := ""
	if character_editor.current_resource != null:
		char_path = character_editor.current_resource.resource_path
	elif _current_character != null:
		char_path = _current_character.resource_path

	em.open_editor(llm_ed, true, {
		"character_path": char_path,
		"tab": target_tab,
	})


func _find_llm_editor(em: Control) -> DialogicEditor:
	if not ("editors" in em) or not (em.editors is Dictionary):
		return null
	for info in em.editors.values():
		if info is Dictionary and info.has("node"):
			var node: Variant = info["node"]
			if node is DialogicEditor and node.has_method("open_character_from_external"):
				return node as DialogicEditor
	return null

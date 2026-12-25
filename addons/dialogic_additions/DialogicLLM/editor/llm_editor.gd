@tool
extends DialogicEditor

## Unified 3-layer LLM workspace inside Dialogic:
## Layer 1 (Global), Layer 2 (Character Groups), and Layer 3 (Native .dch Characters)
## all share the exact same ConstraintBlockEditor (free prompt text + custom Style-A entries + farewell text).
## Characters additionally support collapsible per-NPC parameter overrides and an in-editor test chat sandbox.

enum ViewMode {
	GLOBAL,
	GROUP,
	CHARACTER,
}

# Top bar & popup settings dialog
@onready var _enabled_check: CheckButton = %EnabledCheck
@onready var _top_status_label: Label = %TopStatusLabel
@onready var _settings_btn: Button = %SettingsButton
@onready var _save_all_btn: Button = %SaveAllButton
@onready var _settings_dialog: AcceptDialog = %SettingsDialog
@onready var _advanced_toggle_btn: Button = %AdvancedToggleButton
@onready var _advanced_box: GridContainer = %AdvancedBox

# Settings controls
@onready var _backend_option: OptionButton = %BackendOption
@onready var _model_edit: LineEdit = %ModelPathEdit
@onready var _browse_model_btn: Button = %BrowseModelButton
@onready var _binary_edit: LineEdit = %BinaryPathEdit
@onready var _detected_label: Label = %DetectedBinaryLabel
@onready var _external_url_edit: LineEdit = %ExternalUrlEdit
@onready var _external_model_edit: LineEdit = %ExternalModelEdit
@onready var _external_key_edit: LineEdit = %ExternalApiKeyEdit
@onready var _max_input_spin: SpinBox = %MaxInputCharsSpin
@onready var _max_tokens_spin: SpinBox = %MaxTokensSpin
@onready var _default_turns_spin: SpinBox = %DefaultMaxTurnsSpin
@onready var _history_turns_spin: SpinBox = %HistoryTurnsSpin
@onready var _gpu_spin: SpinBox = %GpuLayersSpin
@onready var _ctx_spin: SpinBox = %CtxSizeSpin
@onready var _temp_spin: SpinBox = %TempSpin
@onready var _repeat_spin: SpinBox = %RepeatPenaltySpin
@onready var _presence_spin: SpinBox = %PresencePenaltySpin
@onready var _frequency_spin: SpinBox = %FrequencyPenaltySpin
@onready var _grammar_check: CheckBox = %GrammarCheck
@onready var _lazy_start_check: CheckBox = %LazyStartCheck
@onready var _input_bar_scene_edit: LineEdit = %InputBarSceneEdit

# Left folder-style tree navigation
@onready var _new_group_btn: Button = %NewGroupButton
@onready var _char_search_edit: LineEdit = %CharSearchEdit
@onready var _refresh_chars_btn: Button = %RefreshCharsButton
@onready var _nav_tree: Tree = %NavTree

# Right views
@onready var _view_global: Control = %ViewGlobal
@onready var _view_group: Control = %ViewGroup
@onready var _view_character: Control = %ViewCharacter

# Unified block editors (same component for all 3 layers)
@onready var _global_block_editor: DialogicLLMConstraintBlockEditor = %GlobalBlockEditor
@onready var _reset_global_btn: Button = %ResetGlobalButton

@onready var _group_id_label: Label = %GroupIdLabel
@onready var _group_name_edit: LineEdit = %GroupNameEdit
@onready var _group_block_editor: DialogicLLMConstraintBlockEditor = %GroupBlockEditor
@onready var _group_members_label: Label = %GroupMembersLabel
@onready var _save_group_btn: Button = %SaveGroupButton
@onready var _delete_group_btn: Button = %DeleteGroupButton

@onready var _npc_header_label: Label = %NpcHeaderLabel
@onready var _open_char_editor_btn: Button = %OpenCharacterEditorButton
@onready var _template_menu_btn: MenuButton = %TemplateMenuButton
@onready var _save_npc_btn: Button = %SaveNpcButton
@onready var _npc_group_option: OptionButton = %NpcGroupOption
@onready var _char_block_editor: DialogicLLMConstraintBlockEditor = %CharBlockEditor

# Extra character tabs mounted into CharBlockEditor's TabContainer
@onready var _override_tab_page: MarginContainer = %OverrideTabPage
@onready var _ov_max_tokens_check: CheckBox = %OvMaxTokensCheck
@onready var _ov_max_tokens_spin: SpinBox = %OvMaxTokensSpin
@onready var _ov_temp_check: CheckBox = %OvTempCheck
@onready var _ov_temp_spin: SpinBox = %OvTempSpin
@onready var _ov_max_turns_check: CheckBox = %OvMaxTurnsCheck
@onready var _ov_max_turns_spin: SpinBox = %OvMaxTurnsSpin
@onready var _ov_history_check: CheckBox = %OvHistoryCheck
@onready var _ov_history_spin: SpinBox = %OvHistorySpin

@onready var _token_estimate_label: Label = %TokenEstimateLabel
@onready var _inherit_view_btn: Button = %InheritViewButton
@onready var _preview_prompt_btn: Button = %PreviewPromptButton

# In-editor sandbox tab page
@onready var _sandbox_tab_page: MarginContainer = %SandboxTabPage
@onready var _sandbox_status_label: Label = %SandboxStatusLabel
@onready var _sandbox_input_edit: LineEdit = %SandboxInputEdit
@onready var _sandbox_send_btn: Button = %SandboxSendButton
@onready var _sandbox_clear_btn: Button = %SandboxClearButton
@onready var _sandbox_stop_btn: Button = %SandboxStopButton
@onready var _sandbox_output: TextEdit = %SandboxOutput

var _config: DialogicLLMConfig = null
var _view_mode: ViewMode = ViewMode.GLOBAL
var _selected_group_id: String = ""
var _all_characters: Array[Dictionary] = []
var _selected_character_path: String = ""
var _npc_group_option_ids: PackedStringArray = PackedStringArray()
var _loading: bool = false
var _global_dirty: bool = false
var _group_dirty: bool = false
var _char_dirty: bool = false
var _rebuilding_tree: bool = false
var _collapsed_folders: Dictionary = {}

var _model_dialog: EditorFileDialog = null
var _prompt_dialog: AcceptDialog = null
var _prompt_dialog_text: TextEdit = null
var _inherit_dialog: AcceptDialog = null
var _inherit_dialog_text: TextEdit = null
var _new_group_dialog: ConfirmationDialog = null
var _new_group_id_edit: LineEdit = null
var _new_group_name_edit: LineEdit = null

# Template menus & dialogs
var _tpl_merge_submenu: PopupMenu = null
var _tpl_overwrite_submenu: PopupMenu = null
var _tpl_menu_ids: PackedStringArray = PackedStringArray()
var _tpl_overwrite_confirm: ConfirmationDialog = null
var _tpl_pending_overwrite_id: String = ""
var _save_tpl_dialog: ConfirmationDialog = null
var _save_tpl_name_edit: LineEdit = null
var _save_tpl_skeleton_check: CheckBox = null
var _save_tpl_include_params_check: CheckBox = null
var _tpl_manager_dialog: AcceptDialog = null
var _tpl_manager_list: ItemList = null
var _tpl_manager_name_edit: LineEdit = null
var _tpl_manager_block: DialogicLLMConstraintBlockEditor = null
var _tpl_manager_ids: PackedStringArray = PackedStringArray()
var _tpl_manager_selected_id: String = ""
var _tpl_manager_draft: Dictionary = {}
var _tpl_io_dialog: EditorFileDialog = null
var _tpl_io_mode: String = "" # "export" | "import"

var _sandbox_pm: DialogicLLamaProcessManager = null
var _sandbox_http: DialogicLLamaHttpClient = null
var _sandbox_parser: DialogicLLMStreamProtocolParser = null
var _sandbox_pending_input: String = ""
var _sandbox_active_user_msg: String = ""
var _sandbox_history: Array = []
var _sandbox_server_signature: String = ""


func _get_title() -> String:
	return "LLM"


func _get_icon() -> Texture:
	return get_theme_icon("Script", "EditorIcons")


func _register() -> void:
	editors_manager.register_simple_editor(self)
	alternative_text = "Unified 3-layer LLM constraints (Global / Groups / Characters), guardrails, and sandbox testing"


func _ready() -> void:
	if get_parent() is SubViewport:
		return

	_backend_option.clear()
	_backend_option.add_item("自动托管 llama-server（推荐）", 0)
	_backend_option.add_item("外部 HTTP 服务（Ollama / 手动 llama-server）", 1)

	_apply_editor_icons()

	_global_block_editor.configure(
		"全体角色共享的世界观、语气规范与输出格式要求...",
		"聊满轮数时的全局默认收尾台词（留空不追加）",
		160.0
	)
	_group_block_editor.configure(
		"同一分组下所有角色共享的设定或行为准则...",
		"留空则继承全局默认结束语",
		150.0
	)
	_char_block_editor.configure(
		"该角色独有的语气、性格或行为说明（可留空，全用自定义词条也可）...",
		"留空则继承所属分组或全局结束语",
		150.0
	)

	# Mount Overrides and Sandbox as peer full-height tabs inside CharBlockEditor
	var char_tabs := _char_block_editor.get_tab_container()
	_override_tab_page.reparent(char_tabs)
	_sandbox_tab_page.reparent(char_tabs)
	char_tabs.set_tab_title(_override_tab_page.get_index(), "参数覆盖")
	char_tabs.set_tab_title(_sandbox_tab_page.get_index(), "试聊")

	_advanced_box.visible = false

	_settings_btn.pressed.connect(func():
		_sync_settings_ui_from_config()
		_update_status_summary()
		_settings_dialog.popup_centered()
	)
	_settings_dialog.confirmed.connect(_save_config_from_ui)
	_settings_dialog.canceled.connect(func():
		_sync_settings_ui_from_config()
		_update_status_summary()
	)

	_advanced_toggle_btn.toggled.connect(func(on: bool):
		_advanced_box.visible = on
		_advanced_toggle_btn.icon = get_theme_icon("CodeFoldDownArrow" if on else "CodeFoldedRightArrow", "EditorIcons")
	)

	_save_all_btn.pressed.connect(_save_all)
	_enabled_check.toggled.connect(func(_v: bool): _save_config_from_ui())
	_browse_model_btn.pressed.connect(_on_browse_model_pressed)
	_binary_edit.text_changed.connect(func(_t: String): _update_status_summary())
	_model_edit.text_changed.connect(func(_t: String): _update_status_summary())

	# Navigation
	_new_group_btn.pressed.connect(_on_new_group_pressed)
	_refresh_chars_btn.pressed.connect(func():
		_refresh_characters()
		_rebuild_nav_tree()
	)
	_char_search_edit.text_changed.connect(func(_t: String): _rebuild_nav_tree())
	_nav_tree.item_selected.connect(_on_nav_tree_item_selected)
	_nav_tree.item_collapsed.connect(_on_nav_tree_item_collapsed)
	_nav_tree.drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	_nav_tree.set_drag_forwarding(_get_tree_drag_data, _can_drop_tree_data, _drop_tree_data)

	# Layer 1 / 2 / 3 actions
	_reset_global_btn.pressed.connect(_on_reset_global_pressed)
	_global_block_editor.changed.connect(func():
		if not _loading:
			_global_dirty = true
	)
	_group_block_editor.changed.connect(func():
		if not _loading:
			_group_dirty = true
	)
	_group_name_edit.text_changed.connect(func(_t: String):
		if not _loading:
			_group_dirty = true
	)
	_save_group_btn.pressed.connect(_save_selected_group)
	_delete_group_btn.pressed.connect(_delete_selected_group)

	_open_char_editor_btn.pressed.connect(_on_open_in_character_editor_pressed)
	_save_npc_btn.pressed.connect(_save_selected_character)
	_npc_group_option.item_selected.connect(_on_npc_group_option_selected)
	_setup_template_menu()
	_inherit_view_btn.pressed.connect(_on_view_inherited_pressed)
	_preview_prompt_btn.pressed.connect(_on_preview_prompt_pressed)
	_char_block_editor.changed.connect(func():
		if not _loading:
			_char_dirty = true
		_update_token_estimate()
	)

	# Override checkboxes toggle spinboxes
	_ov_max_tokens_check.toggled.connect(func(_on: bool):
		if not _loading:
			_char_dirty = true
		_sync_override_control_states()
	)
	_ov_temp_check.toggled.connect(func(_on: bool):
		if not _loading:
			_char_dirty = true
		_sync_override_control_states()
	)
	_ov_max_turns_check.toggled.connect(func(_on: bool):
		if not _loading:
			_char_dirty = true
		_sync_override_control_states()
	)
	_ov_history_check.toggled.connect(func(_on: bool):
		if not _loading:
			_char_dirty = true
		_sync_override_control_states()
	)
	_ov_max_tokens_spin.value_changed.connect(func(_v: float):
		if not _loading:
			_char_dirty = true
	)
	_ov_temp_spin.value_changed.connect(func(_v: float):
		if not _loading:
			_char_dirty = true
	)
	_ov_max_turns_spin.value_changed.connect(func(_v: float):
		if not _loading:
			_char_dirty = true
	)
	_ov_history_spin.value_changed.connect(func(_v: float):
		if not _loading:
			_char_dirty = true
	)

	# Sandbox
	_sandbox_send_btn.pressed.connect(_on_sandbox_send_pressed)
	_sandbox_input_edit.text_submitted.connect(func(_t: String): _on_sandbox_send_pressed())
	_sandbox_clear_btn.pressed.connect(_on_sandbox_clear_pressed)
	_sandbox_stop_btn.pressed.connect(_stop_sandbox_server)


func _apply_editor_icons() -> void:
	_settings_btn.icon = get_theme_icon("Tools", "EditorIcons")
	_save_all_btn.icon = get_theme_icon("Save", "EditorIcons")
	_new_group_btn.icon = get_theme_icon("Add", "EditorIcons")
	_refresh_chars_btn.icon = get_theme_icon("Reload", "EditorIcons")
	_template_menu_btn.icon = get_theme_icon("FileList", "EditorIcons")
	var icon_char_btn: Texture2D = load("res://addons/dialogic/Editor/Images/Resources/character.svg")
	_open_char_editor_btn.icon = icon_char_btn if icon_char_btn != null else get_theme_icon("Edit", "EditorIcons")
	_inherit_view_btn.icon = get_theme_icon("WorldEnvironment", "EditorIcons")
	_preview_prompt_btn.icon = get_theme_icon("GuiVisibilityVisible", "EditorIcons")
	_advanced_toggle_btn.icon = get_theme_icon("CodeFoldedRightArrow", "EditorIcons")


func _exit_tree() -> void:
	_stop_sandbox_server()


func _open(extra_info: Variant = null) -> void:
	_load_all()
	if extra_info is Dictionary and not str(extra_info.get("character_path", "")).is_empty():
		open_character_from_external(
			str(extra_info["character_path"]),
			str(extra_info.get("tab", "prompt"))
		)
		return
	if _view_mode == ViewMode.CHARACTER and not _selected_character_path.is_empty() and ResourceLoader.exists(_selected_character_path):
		_open_character_by_path(_selected_character_path)
		_rebuild_nav_tree()
	elif _view_mode == ViewMode.GROUP and not _selected_group_id.is_empty() and _config != null and _config.character_groups.has(_selected_group_id):
		_open_group_by_id(_selected_group_id)
		_rebuild_nav_tree()
	else:
		_switch_view(ViewMode.GLOBAL)


func open_character_from_external(char_path: String, target_tab: String = "prompt") -> void:
	if char_path.is_empty() or not ResourceLoader.exists(char_path):
		return
	if _config == null:
		_load_all()

	if not _char_search_edit.text.is_empty():
		_char_search_edit.text = ""

	var found := false
	for item in _all_characters:
		if str(item.get("path", "")) == char_path:
			found = true
			break
	if not found:
		_refresh_characters()

	var c: DialogicCharacter = load(char_path)
	if c != null:
		var raw: Variant = c.custom_info.get("llm", {})
		var norm := DialogicLLMConfig.normalize_npc_profile(raw if raw is Dictionary else {})
		var gid := str(norm["group"])
		if not gid.is_empty() and _config != null and _config.character_groups.has(gid):
			_collapsed_folders["group:" + gid] = false
		else:
			_collapsed_folders["ungrouped"] = false

	_open_character_by_path(char_path)
	_rebuild_nav_tree()

	var char_tabs := _char_block_editor.get_tab_container()
	match target_tab:
		"entries":
			if char_tabs.get_tab_count() > 1:
				char_tabs.current_tab = 1
		"overrides":
			var ov_idx := _override_tab_page.get_index()
			if ov_idx >= 0 and ov_idx < char_tabs.get_tab_count():
				char_tabs.current_tab = ov_idx
		"sandbox":
			var sb_idx := _sandbox_tab_page.get_index()
			if sb_idx >= 0 and sb_idx < char_tabs.get_tab_count():
				char_tabs.current_tab = sb_idx
		_:
			if char_tabs.get_tab_count() > 0:
				char_tabs.current_tab = 0


func _on_open_in_character_editor_pressed() -> void:
	if _selected_character_path.is_empty():
		return
	_save_selected_character()
	if editors_manager == null or not editors_manager.has_method("edit_resource"):
		return
	var c: Resource = load(_selected_character_path)
	if c != null:
		editors_manager.edit_resource(c, true)


func _close() -> void:
	_stop_sandbox_server()
	_save_dirty_changes()


func _save() -> void:
	_save_dirty_changes()


#region LOAD & SAVE
################################################################################

func _sync_settings_ui_from_config() -> void:
	if _config == null:
		return
	var prev_loading := _loading
	_loading = true
	_enabled_check.button_pressed = _config.enabled
	_backend_option.select(1 if _config.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL else 0)
	_model_edit.text = _config.model_path
	_binary_edit.text = _config.server_binary_path
	_external_url_edit.text = _config.external_base_url
	_external_model_edit.text = _config.external_model_name
	_external_key_edit.text = _config.external_api_key
	_max_input_spin.value = _config.max_input_chars
	_max_tokens_spin.value = _config.max_tokens
	_default_turns_spin.value = _config.default_max_turns
	_history_turns_spin.value = _config.max_history_turns
	_gpu_spin.value = _config.gpu_layers
	_ctx_spin.value = _config.ctx_size
	_temp_spin.value = _config.temperature
	_repeat_spin.value = _config.repeat_penalty
	_presence_spin.value = _config.presence_penalty
	_frequency_spin.value = _config.frequency_penalty
	_grammar_check.button_pressed = _config.use_grammar
	_lazy_start_check.button_pressed = _config.lazy_start
	_input_bar_scene_edit.text = _config.input_bar_scene_path
	_loading = prev_loading


func _load_all() -> void:
	_loading = true
	_config = DialogicLLMConfig.load_project_defaults()
	_sync_settings_ui_from_config()

	_global_block_editor.set_block(
		_config.global_constraint,
		_config.global_entries,
		_config.default_farewell_text
	)
	_loading = false
	_global_dirty = false
	_group_dirty = false
	_char_dirty = false

	_refresh_characters()
	_rebuild_nav_tree()
	_update_status_summary()


func _has_unsaved_global_changes() -> bool:
	if _config == null:
		return false
	if _global_dirty:
		return true
	var ui_block := _global_block_editor.get_block()
	var cfg_block := _config.get_global_block()
	return (
		str(ui_block.get("prompt_text", "")) != str(cfg_block.get("prompt_text", ""))
		or str(ui_block.get("farewell_text", "")).strip_edges() != str(cfg_block.get("farewell_text", "")).strip_edges()
		or ui_block.get("entries", []) != cfg_block.get("entries", [])
	)


func _has_unsaved_group_changes() -> bool:
	if _config == null or _selected_group_id.is_empty() or not _config.character_groups.has(_selected_group_id):
		return false
	if _group_dirty:
		return true
	var ui_block := _group_block_editor.get_block()
	var saved := DialogicLLMConfig.normalize_group_block(_selected_group_id, _config.character_groups[_selected_group_id])
	var ui_name := _group_name_edit.text.strip_edges()
	if ui_name.is_empty():
		ui_name = _selected_group_id
	return (
		ui_name != str(saved.get("name", ""))
		or str(ui_block.get("prompt_text", "")).strip_edges() != str(saved.get("prompt_text", ""))
		or str(ui_block.get("farewell_text", "")).strip_edges() != str(saved.get("farewell_text", ""))
		or DialogicLLMConfig.normalize_entries(ui_block.get("entries", [])) != saved.get("entries", [])
	)


func _save_dirty_changes() -> void:
	if _loading or _config == null:
		return
	var config_dirty := false
	if _view_mode == ViewMode.GROUP and _has_unsaved_group_changes():
		_write_group_ui_into_config()
		config_dirty = true
	if _has_unsaved_global_changes():
		config_dirty = true
	if config_dirty:
		_save_config_from_ui()
	if _view_mode == ViewMode.CHARACTER and _char_dirty and not _selected_character_path.is_empty():
		_save_selected_character(false)


func _save_config_from_ui() -> void:
	if _loading or _config == null:
		return
	_config.enabled = _enabled_check.button_pressed
	_config.backend_mode = DialogicLLMConfig.BACKEND_EXTERNAL if _backend_option.selected == 1 else DialogicLLMConfig.BACKEND_MANAGED
	_config.model_path = _model_edit.text.strip_edges()
	_config.server_binary_path = _binary_edit.text.strip_edges()
	_config.external_base_url = _external_url_edit.text.strip_edges()
	_config.external_model_name = _external_model_edit.text.strip_edges()
	_config.external_api_key = _external_key_edit.text.strip_edges()
	_config.max_input_chars = int(_max_input_spin.value)
	_config.max_tokens = int(_max_tokens_spin.value)
	_config.default_max_turns = int(_default_turns_spin.value)
	_config.max_history_turns = int(_history_turns_spin.value)
	_config.gpu_layers = int(_gpu_spin.value)
	_config.ctx_size = int(_ctx_spin.value)
	_config.temperature = float(_temp_spin.value)
	_config.repeat_penalty = float(_repeat_spin.value)
	_config.presence_penalty = float(_presence_spin.value)
	_config.frequency_penalty = float(_frequency_spin.value)
	_config.use_grammar = _grammar_check.button_pressed
	_config.lazy_start = _lazy_start_check.button_pressed
	_config.input_bar_scene_path = _input_bar_scene_edit.text.strip_edges()

	var gblock := _global_block_editor.get_block()
	_config.global_constraint = str(gblock["prompt_text"])
	_config.global_entries = gblock["entries"]
	_config.default_farewell_text = str(gblock["farewell_text"])

	var save_error := _config.save_to_project_settings()
	if save_error != OK:
		push_error("Could not save DialogicLLM settings: %s" % error_string(save_error))
	else:
		_global_dirty = false
		_group_dirty = false
	_update_status_summary()


func _save_all() -> void:
	if _loading or _config == null:
		return
	if _view_mode == ViewMode.GROUP and not _selected_group_id.is_empty():
		_write_group_ui_into_config()
	_save_config_from_ui()
	if _view_mode == ViewMode.CHARACTER and not _selected_character_path.is_empty():
		_save_selected_character()
	_top_status_label.text = "已保存全部配置 | " + _format_brief_status()


func _update_status_summary() -> void:
	var found := DialogicLLMConfig.discover_llama_server_binary(_binary_edit.text)
	_detected_label.text = "自动探测 llama-server：" + ("未找到" if found.is_empty() else found)
	_top_status_label.text = _format_brief_status()


func _format_brief_status() -> String:
	var mode_str := "外部HTTP" if _backend_option.selected == 1 else "托管llama-server"
	var model_abs := DialogicLLMConfig.discover_model_path(_model_edit.text)
	var model_ok := not model_abs.is_empty()
	if _backend_option.selected == 0:
		return "%s | 模型：%s" % [mode_str, ("已就绪" if model_ok else "未配置")]
	return "%s | %s" % [mode_str, _external_url_edit.text.strip_edges()]

#endregion


#region NAVIGATION & TREE
################################################################################

func _switch_view(mode: ViewMode) -> void:
	if _view_mode == ViewMode.GROUP and _has_unsaved_group_changes():
		_write_group_ui_into_config()
		_save_config_from_ui()
	elif _view_mode == ViewMode.GLOBAL and _has_unsaved_global_changes():
		_save_config_from_ui()
	elif _view_mode == ViewMode.CHARACTER and _char_dirty and not _selected_character_path.is_empty():
		_save_selected_character(false)

	_view_mode = mode
	_view_global.visible = (mode == ViewMode.GLOBAL)
	_view_group.visible = (mode == ViewMode.GROUP)
	_view_character.visible = (mode == ViewMode.CHARACTER)

	if mode == ViewMode.CHARACTER:
		_rebuild_npc_group_dropdown()
		_update_token_estimate()


func _rebuild_nav_tree() -> void:
	if _nav_tree == null or _config == null:
		return
	_rebuilding_tree = true
	_nav_tree.clear()

	var root_item := _nav_tree.create_item()
	var icon_global := get_theme_icon("WorldEnvironment", "EditorIcons")
	var icon_folder := get_theme_icon("Folder", "EditorIcons")
	var icon_char: Texture2D = load("res://addons/dialogic/Editor/Images/Resources/character.svg")
	if icon_char == null:
		icon_char = get_theme_icon("Object", "EditorIcons")

	var query := _char_search_edit.text.strip_edges().to_lower()
	var item_to_select: TreeItem = null

	var global_item := _nav_tree.create_item(root_item)
	global_item.set_text(0, "全局约束")
	global_item.set_icon(0, icon_global)
	global_item.set_metadata(0, {"type": "global"})
	if _view_mode == ViewMode.GLOBAL:
		item_to_select = global_item

	var char_entries: Array[Dictionary] = []
	for item in _all_characters:
		var c: DialogicCharacter = load(item["path"])
		if c == null:
			continue
		var display := c.display_name if not c.display_name.is_empty() else str(item["name"])
		var raw: Variant = c.custom_info.get("llm", {})
		var llm_dict: Dictionary = raw if raw is Dictionary else {}
		var norm := DialogicLLMConfig.normalize_npc_profile(llm_dict)
		var assigned_group := str(norm["group"])
		if not assigned_group.is_empty() and not _config.character_groups.has(assigned_group):
			assigned_group = ""
		char_entries.append({
			"name": str(item["name"]),
			"display": display,
			"path": str(item["path"]),
			"group": assigned_group,
			"configured": DialogicLLMConfig.is_npc_configured(llm_dict),
		})

	var group_keys := _config.character_groups.keys()
	group_keys.sort()
	for raw_key in group_keys:
		var gid := str(raw_key)
		var gdata := DialogicLLMConfig.normalize_group_block(gid, _config.character_groups[gid])
		var gname := str(gdata["name"])
		var group_matches := query.is_empty() or (query in gname.to_lower()) or (query in gid.to_lower())

		var members: Array[Dictionary] = []
		for ce in char_entries:
			if str(ce["group"]) == gid:
				var char_matches := query.is_empty() or (query in str(ce["display"]).to_lower()) or (query in str(ce["name"]).to_lower())
				if group_matches or char_matches:
					members.append(ce)

		if not group_matches and members.is_empty():
			continue

		var folder_item := _nav_tree.create_item(root_item)
		folder_item.set_text(0, "%s (%d)" % [gname, members.size()])
		folder_item.set_icon(0, icon_folder)
		folder_item.set_metadata(0, {"type": "group", "id": gid, "folder_key": "group:" + gid})
		folder_item.collapsed = false if not query.is_empty() else bool(_collapsed_folders.get("group:" + gid, false))
		if _view_mode == ViewMode.GROUP and _selected_group_id == gid:
			item_to_select = folder_item

		for ce in members:
			var child := _nav_tree.create_item(folder_item)
			child.set_text(0, str(ce["display"]))
			child.set_icon(0, icon_char)
			child.set_metadata(0, {"type": "character", "path": str(ce["path"]), "group": gid})
			if _view_mode == ViewMode.CHARACTER and _selected_character_path == str(ce["path"]) and item_to_select == null:
				item_to_select = child

	var ungrouped: Array[Dictionary] = []
	for ce in char_entries:
		if str(ce["group"]).is_empty():
			if query.is_empty() or (query in str(ce["display"]).to_lower()) or (query in str(ce["name"]).to_lower()):
				ungrouped.append(ce)

	if not ungrouped.is_empty() or query.is_empty():
		var ungrouped_folder := _nav_tree.create_item(root_item)
		ungrouped_folder.set_text(0, "未分组 (%d)" % ungrouped.size())
		ungrouped_folder.set_icon(0, icon_folder)
		ungrouped_folder.set_custom_color(0, Color(0.7, 0.74, 0.8, 1))
		ungrouped_folder.set_metadata(0, {"type": "ungrouped", "id": "", "folder_key": "ungrouped"})
		ungrouped_folder.collapsed = false if not query.is_empty() else bool(_collapsed_folders.get("ungrouped", false))
		for ce in ungrouped:
			var child := _nav_tree.create_item(ungrouped_folder)
			var label := str(ce["display"]) + ("" if ce["configured"] else " · 未填")
			child.set_text(0, label)
			child.set_icon(0, icon_char)
			child.set_metadata(0, {"type": "character", "path": str(ce["path"]), "group": ""})
			if _view_mode == ViewMode.CHARACTER and _selected_character_path == str(ce["path"]) and item_to_select == null:
				item_to_select = child

	if item_to_select != null:
		item_to_select.select(0)
		_nav_tree.ensure_cursor_is_visible()
	_rebuilding_tree = false


func _on_nav_tree_item_collapsed(item: TreeItem) -> void:
	if _rebuilding_tree:
		return
	var meta: Variant = item.get_metadata(0)
	if meta is Dictionary and meta.has("folder_key"):
		_collapsed_folders[str(meta["folder_key"])] = item.collapsed


func _on_nav_tree_item_selected() -> void:
	if _rebuilding_tree:
		return
	var item := _nav_tree.get_selected()
	if item == null:
		return
	var meta: Variant = item.get_metadata(0)
	if not (meta is Dictionary):
		return
	match str(meta.get("type", "")):
		"global":
			_switch_view(ViewMode.GLOBAL)
		"group":
			_open_group_by_id(str(meta.get("id", "")))
		"character":
			_open_character_by_path(str(meta.get("path", "")))
		"ungrouped":
			item.collapsed = not item.collapsed
			_collapsed_folders["ungrouped"] = item.collapsed


func _get_tree_drag_data(at_position: Vector2) -> Variant:
	var item := _nav_tree.get_item_at_position(at_position)
	if item == null:
		return null
	var meta: Variant = item.get_metadata(0)
	if not (meta is Dictionary) or str(meta.get("type", "")) != "character":
		return null
	var preview := Label.new()
	preview.text = item.get_text(0)
	_nav_tree.set_drag_preview(preview)
	return {
		"type": "dialogic_llm_character",
		"path": str(meta.get("path", "")),
	}


func _resolve_drop_target_group(at_position: Vector2) -> Dictionary:
	var item := _nav_tree.get_item_at_position(at_position)
	if item == null:
		return {}
	var meta: Variant = item.get_metadata(0)
	if not (meta is Dictionary):
		return {}
	var mtype := str(meta.get("type", ""))
	if mtype == "group":
		return {"valid": true, "group_id": str(meta.get("id", ""))}
	if mtype == "ungrouped":
		return {"valid": true, "group_id": ""}
	if mtype == "character":
		return {"valid": true, "group_id": str(meta.get("group", ""))}
	return {}


func _can_drop_tree_data(at_position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary) or str(data.get("type", "")) != "dialogic_llm_character":
		return false
	var target := _resolve_drop_target_group(at_position)
	return bool(target.get("valid", false))


func _drop_tree_data(at_position: Vector2, data: Variant) -> void:
	if not _can_drop_tree_data(at_position, data):
		return
	var char_path := str(data.get("path", ""))
	var target_gid := str(_resolve_drop_target_group(at_position).get("group_id", ""))
	_move_character_to_group(char_path, target_gid)


func _move_character_to_group(char_path: String, target_group_id: String) -> void:
	if char_path.is_empty():
		return
	if _view_mode == ViewMode.CHARACTER and _selected_character_path == char_path and _char_dirty:
		_save_selected_character(false)
	var c: DialogicCharacter = load(char_path)
	if c == null:
		return
	var raw: Variant = c.custom_info.get("llm", {})
	var norm := DialogicLLMConfig.normalize_npc_profile(raw if raw is Dictionary else {})
	if str(norm["group"]) == target_group_id:
		return

	norm["group"] = target_group_id
	c.custom_info["llm"] = norm
	var err := ResourceSaver.save(c, char_path)
	if err != OK:
		_top_status_label.text = "移动分组保存失败（err=%d）" % err
		return

	if not target_group_id.is_empty():
		_collapsed_folders["group:" + target_group_id] = false
	else:
		_collapsed_folders["ungrouped"] = false

	if _view_mode == ViewMode.CHARACTER and _selected_character_path == char_path:
		_select_npc_group_in_dropdown(target_group_id)
		_update_token_estimate()
	elif _view_mode == ViewMode.GROUP and not _selected_group_id.is_empty():
		_update_group_members_preview(_selected_group_id)

	_rebuild_nav_tree()
	var gname := "未分组"
	if not target_group_id.is_empty() and _config.character_groups.has(target_group_id):
		gname = str(DialogicLLMConfig.normalize_group_block(target_group_id, _config.character_groups[target_group_id])["name"])
	_top_status_label.text = "已将「%s」移入「%s」" % [c.display_name, gname]

#endregion


#region LAYER 1 & LAYER 2
################################################################################

func _on_reset_global_pressed() -> void:
	_global_block_editor.set_block(
		DialogicLLMConfig.DEFAULT_GLOBAL_CONSTRAINT,
		_global_block_editor.get_entries(),
		_global_block_editor.get_farewell_text()
	)
	_save_config_from_ui()


func _on_new_group_pressed() -> void:
	if _new_group_dialog == null:
		_new_group_dialog = ConfirmationDialog.new()
		_new_group_dialog.title = "新建角色分组"
		var vbox := VBoxContainer.new()
		vbox.custom_minimum_size = Vector2(340, 0)
		var lbl1 := Label.new()
		lbl1.text = "分组 ID（英文/下划线，例如 merchants 或 guards）："
		_new_group_id_edit = LineEdit.new()
		_new_group_id_edit.placeholder_text = "merchants"
		var lbl2 := Label.new()
		lbl2.text = "分组名称（例如 商贩组）："
		_new_group_name_edit = LineEdit.new()
		_new_group_name_edit.placeholder_text = "商贩组"
		vbox.add_child(lbl1)
		vbox.add_child(_new_group_id_edit)
		vbox.add_child(lbl2)
		vbox.add_child(_new_group_name_edit)
		_new_group_dialog.add_child(vbox)
		_new_group_dialog.confirmed.connect(_on_new_group_confirmed)
		add_child(_new_group_dialog)

	_new_group_id_edit.text = ""
	_new_group_name_edit.text = ""
	_new_group_dialog.popup_centered()


func _on_new_group_confirmed() -> void:
	var gid := DialogicLLMConfig.sanitize_group_id(_new_group_id_edit.text)
	var gname := _new_group_name_edit.text.strip_edges()
	if gid.is_empty():
		_top_status_label.text = "分组 ID 无效，请使用字母、数字或下划线"
		return
	if _config.character_groups.has(gid):
		_open_group_by_id(gid)
		_rebuild_nav_tree()
		_top_status_label.text = "分组 ID「%s」已存在，已打开原分组（未覆盖）" % gid
		return
	if gname.is_empty():
		gname = gid
	_config.set_group(gid, gname, "", [], "")
	_save_config_from_ui()
	_open_group_by_id(gid)
	_rebuild_nav_tree()


func _open_group_by_id(group_id: String) -> void:
	if group_id.is_empty() or not _config.character_groups.has(group_id):
		return
	if _view_mode == ViewMode.GROUP and _selected_group_id == group_id:
		return
	# Flush edits of the previously active group before overwriting _selected_group_id and UI fields.
	if _view_mode == ViewMode.GROUP and not _selected_group_id.is_empty() and _selected_group_id != group_id and _has_unsaved_group_changes():
		_write_group_ui_into_config()
		_save_config_from_ui()
	_selected_group_id = group_id
	var gdata := DialogicLLMConfig.normalize_group_block(group_id, _config.character_groups[group_id])
	_loading = true
	_group_id_label.text = "ID: " + _selected_group_id
	_group_name_edit.text = str(gdata["name"])
	_group_block_editor.set_block(str(gdata["prompt_text"]), gdata["entries"], str(gdata["farewell_text"]))
	_loading = false
	_group_dirty = false
	_update_group_members_preview(_selected_group_id)
	_switch_view(ViewMode.GROUP)


func _update_group_members_preview(group_id: String) -> void:
	var names: PackedStringArray = PackedStringArray()
	for item in _all_characters:
		var c: DialogicCharacter = load(item["path"])
		if c == null:
			continue
		var raw: Variant = c.custom_info.get("llm", {})
		if raw is Dictionary:
			var norm := DialogicLLMConfig.normalize_npc_profile(raw)
			if str(norm["group"]) == group_id:
				names.append(c.display_name if not c.display_name.is_empty() else str(item["name"]))
	if names.is_empty():
		_group_members_label.text = "当前成员：暂无"
	else:
		_group_members_label.text = "当前成员（%d人）：%s" % [names.size(), "、".join(names)]


func _write_group_ui_into_config() -> void:
	if _selected_group_id.is_empty() or _config == null:
		return
	var blk := _group_block_editor.get_block()
	_config.set_group(
		_selected_group_id,
		_group_name_edit.text,
		str(blk["prompt_text"]),
		blk["entries"],
		str(blk["farewell_text"])
	)


func _save_selected_group() -> void:
	_write_group_ui_into_config()
	_save_config_from_ui()
	_rebuild_nav_tree()
	_top_status_label.text = "已保存分组「%s」" % _group_name_edit.text.strip_edges()


func _delete_selected_group() -> void:
	if _selected_group_id.is_empty():
		return
	var deleted_gid := _selected_group_id
	_config.remove_group(deleted_gid)
	_selected_group_id = ""

	# Clear orphaned group references in member .dch files so recreating the same ID later never resurrects stale membership.
	for item in _all_characters:
		var cpath := str(item.get("path", ""))
		if cpath.is_empty():
			continue
		var c: DialogicCharacter = load(cpath)
		if c == null:
			continue
		var raw: Variant = c.custom_info.get("llm", null)
		if raw is Dictionary:
			var norm := DialogicLLMConfig.normalize_npc_profile(raw)
			if str(norm["group"]) == deleted_gid:
				norm["group"] = ""
				c.custom_info["llm"] = norm
				ResourceSaver.save(c, cpath)

	_save_config_from_ui()
	_switch_view(ViewMode.GLOBAL)
	_rebuild_nav_tree()

#endregion


#region LAYER 3: CHARACTERS (.dch)
################################################################################

func _refresh_characters() -> void:
	DialogicResourceUtil.update_directory("dch")
	_all_characters.clear()
	var char_dir := DialogicResourceUtil.get_character_directory()
	var names := char_dir.keys()
	names.sort()
	for cname in names:
		_all_characters.append({
			"name": str(cname),
			"path": str(char_dir[cname]),
		})


func _open_character_by_path(char_path: String) -> void:
	if char_path.is_empty():
		return
	if _view_mode == ViewMode.CHARACTER and _char_dirty and not _selected_character_path.is_empty() and _selected_character_path != char_path:
		_save_selected_character(false)

	var switching_character := (_selected_character_path != char_path)
	_selected_character_path = char_path
	var c: DialogicCharacter = load(_selected_character_path)
	if c == null:
		return

	if switching_character:
		if _sandbox_http != null and _sandbox_http.is_busy():
			_sandbox_http.cancel()
		_sandbox_pending_input = ""
		_sandbox_active_user_msg = ""
		_sandbox_history.clear()
		_sandbox_output.text = ""
		_sandbox_send_btn.disabled = false
		_sandbox_status_label.text = "输入测试句以验证当前角色约束（不写入游戏存档）"

	_loading = true
	_npc_header_label.text = "%s（%s）" % [c.display_name, _selected_character_path.get_file()]
	var raw: Variant = c.custom_info.get("llm", {})
	var norm := DialogicLLMConfig.normalize_npc_profile(raw if raw is Dictionary else {})

	_char_block_editor.set_block(
		str(norm["prompt_text"]),
		norm["entries"],
		str(norm["farewell_text"])
	)
	_load_param_overrides_ui(norm["param_overrides"])
	_loading = false
	_char_dirty = false

	_switch_view(ViewMode.CHARACTER)
	_select_npc_group_in_dropdown(str(norm["group"]))
	_update_token_estimate()


func _load_param_overrides_ui(overrides: Dictionary) -> void:
	var has_max_tok := overrides.has("max_tokens")
	var has_temp := overrides.has("temperature")
	var has_turns := overrides.has("default_max_turns")
	var has_hist := overrides.has("max_history_turns")

	_ov_max_tokens_check.set_pressed_no_signal(has_max_tok)
	_ov_max_tokens_spin.value = int(overrides["max_tokens"]) if has_max_tok else _config.max_tokens

	_ov_temp_check.set_pressed_no_signal(has_temp)
	_ov_temp_spin.value = float(overrides["temperature"]) if has_temp else _config.temperature

	_ov_max_turns_check.set_pressed_no_signal(has_turns)
	_ov_max_turns_spin.value = int(overrides["default_max_turns"]) if has_turns else _config.default_max_turns

	_ov_history_check.set_pressed_no_signal(has_hist)
	_ov_history_spin.value = int(overrides["max_history_turns"]) if has_hist else _config.max_history_turns

	_sync_override_control_states()


func _sync_override_control_states() -> void:
	_ov_max_tokens_spin.editable = _ov_max_tokens_check.button_pressed
	_ov_temp_spin.editable = _ov_temp_check.button_pressed
	_ov_max_turns_spin.editable = _ov_max_turns_check.button_pressed
	_ov_history_spin.editable = _ov_history_check.button_pressed

	var count := 0
	for cb in [_ov_max_tokens_check, _ov_temp_check, _ov_max_turns_check, _ov_history_check]:
		if cb.button_pressed:
			count += 1
	var char_tabs := _char_block_editor.get_tab_container()
	var idx := _override_tab_page.get_index()
	if idx >= 0 and idx < char_tabs.get_tab_count():
		char_tabs.set_tab_title(idx, "参数覆盖 (%d)" % count if count > 0 else "参数覆盖")


func _collect_param_overrides_from_ui() -> Dictionary:
	var ov: Dictionary = {}
	if _ov_max_tokens_check.button_pressed:
		ov["max_tokens"] = int(_ov_max_tokens_spin.value)
	if _ov_temp_check.button_pressed:
		ov["temperature"] = float(_ov_temp_spin.value)
	if _ov_max_turns_check.button_pressed:
		ov["default_max_turns"] = int(_ov_max_turns_spin.value)
	if _ov_history_check.button_pressed:
		ov["max_history_turns"] = int(_ov_history_spin.value)
	return ov


func _rebuild_npc_group_dropdown() -> void:
	_npc_group_option.clear()
	_npc_group_option_ids = PackedStringArray([""])
	_npc_group_option.add_item("（未分组）", 0)

	if _config == null:
		return
	var keys := _config.character_groups.keys()
	keys.sort()
	for i in range(keys.size()):
		var gid := str(keys[i])
		var gdata := DialogicLLMConfig.normalize_group_block(gid, _config.character_groups[gid])
		_npc_group_option_ids.append(gid)
		_npc_group_option.add_item(str(gdata["name"]), i + 1)


func _select_npc_group_in_dropdown(group_id: String) -> void:
	var idx := _npc_group_option_ids.find(group_id)
	_npc_group_option.select(idx if idx != -1 else 0)


func _get_selected_npc_group_id() -> String:
	var idx := _npc_group_option.selected
	if idx >= 0 and idx < _npc_group_option_ids.size():
		return _npc_group_option_ids[idx]
	return ""


func _on_npc_group_option_selected(_idx: int) -> void:
	if _loading or _selected_character_path.is_empty():
		return
	_save_selected_character()
	_update_token_estimate()


func _collect_npc_profile_from_ui() -> Dictionary:
	var blk := _char_block_editor.get_block()
	return {
		"group": _get_selected_npc_group_id(),
		"prompt_text": str(blk["prompt_text"]),
		"entries": blk["entries"],
		"farewell_text": str(blk["farewell_text"]),
		"param_overrides": _collect_param_overrides_from_ui(),
	}


func _save_selected_character(rebuild_tree: bool = true) -> void:
	if _selected_character_path.is_empty():
		return
	var c: DialogicCharacter = load(_selected_character_path)
	if c == null:
		return

	c.custom_info["llm"] = _collect_npc_profile_from_ui()
	var err := ResourceSaver.save(c, _selected_character_path)
	if err == OK:
		_char_dirty = false
		_top_status_label.text = "已保存角色「%s」" % c.display_name
		if rebuild_tree:
			_rebuild_nav_tree()
	else:
		_top_status_label.text = "保存角色失败（err=%d）" % err


func _build_current_npc_system_prompt() -> String:
	if _config == null:
		return ""
	var profile := _collect_npc_profile_from_ui()
	var groups := _config.collect_groups_for_npc(profile)
	var c: DialogicCharacter = load(_selected_character_path) if not _selected_character_path.is_empty() else null
	var display_name := c.display_name if c != null else "NPC"
	var portraits := PackedStringArray()
	if c != null and c.portraits is Dictionary:
		for k in c.portraits.keys():
			portraits.append(str(k))
	return DialogicLLMPromptComposer.compose_system_prompt(
		_global_block_editor.get_block(),
		profile,
		display_name,
		portraits,
		"",
		{},
		{},
		groups
	)


func _on_view_inherited_pressed() -> void:
	if _config == null:
		return
	if _inherit_dialog == null:
		_inherit_dialog = AcceptDialog.new()
		_inherit_dialog.title = "当前角色已继承的全局与分组约束（只读）"
		_inherit_dialog.ok_button_text = "关闭"
		_inherit_dialog.min_size = Vector2i(640, 440)
		_inherit_dialog_text = TextEdit.new()
		_inherit_dialog_text.editable = false
		_inherit_dialog_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		_inherit_dialog_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_inherit_dialog_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_inherit_dialog.add_child(_inherit_dialog_text)
		add_child(_inherit_dialog)

	var gblk := _global_block_editor.get_block()
	var parts: PackedStringArray = PackedStringArray()
	parts.append("=== 全局约束 ===\n" + str(gblk["prompt_text"]).strip_edges())
	if not (gblk["entries"] as Array).is_empty():
		var glines: PackedStringArray = PackedStringArray()
		for e in gblk["entries"]:
			glines.append("- %s：%s" % [str(e.get("key", "")), str(e.get("value", ""))])
		parts.append("全局词条：\n" + "\n".join(glines))

	var profile := _collect_npc_profile_from_ui()
	for g in _config.collect_groups_for_npc(profile):
		var seg := "=== 分组：%s ===" % str(g["name"])
		if not str(g["prompt_text"]).is_empty():
			seg += "\n" + str(g["prompt_text"])
		for e in g["entries"]:
			seg += "\n- %s：%s" % [str(e.get("key", "")), str(e.get("value", ""))]
		parts.append(seg)

	var effective_farewell := _config.resolve_farewell_text(profile)
	parts.append("=== 生效结束语 ===\n" + (effective_farewell if not effective_farewell.is_empty() else "（未设置）"))
	_inherit_dialog_text.text = "\n\n".join(parts)
	_inherit_dialog.popup_centered()


func _update_token_estimate() -> void:
	if _view_mode != ViewMode.CHARACTER:
		return
	var full_prompt := _build_current_npc_system_prompt()
	var tokens := DialogicLLMPromptComposer.estimate_tokens(full_prompt)
	if tokens > 800:
		_token_estimate_label.text = "约 %d tokens（偏长，建议精简）" % tokens
		_token_estimate_label.add_theme_color_override("font_color", Color(0.98, 0.78, 0.32, 1))
	else:
		_token_estimate_label.text = "约 %d tokens / %d 字" % [tokens, full_prompt.length()]
		_token_estimate_label.add_theme_color_override("font_color", Color(0.68, 0.76, 0.84, 1))


func _on_preview_prompt_pressed() -> void:
	if _prompt_dialog == null:
		_prompt_dialog = AcceptDialog.new()
		_prompt_dialog.title = "最终 System Prompt 预览"
		_prompt_dialog.min_size = Vector2i(660, 460)
		_prompt_dialog_text = TextEdit.new()
		_prompt_dialog_text.editable = false
		_prompt_dialog_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		_prompt_dialog_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_prompt_dialog_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_prompt_dialog.add_child(_prompt_dialog_text)
		add_child(_prompt_dialog)

	_prompt_dialog_text.text = _build_current_npc_system_prompt()
	_prompt_dialog.popup_centered()

#endregion


#region TEMPLATE SYSTEM (dialogic_llm/templates)
################################################################################

const TPL_ACTION_SAVE_AS := 100
const TPL_ACTION_MANAGE := 101


func _setup_template_menu() -> void:
	var popup := _template_menu_btn.get_popup()
	popup.about_to_popup.connect(_rebuild_template_menu)
	popup.id_pressed.connect(_on_template_menu_action)

	_tpl_merge_submenu = PopupMenu.new()
	_tpl_merge_submenu.name = "MergeSubmenu"
	_tpl_merge_submenu.id_pressed.connect(_on_template_merge_selected)
	popup.add_child(_tpl_merge_submenu)

	_tpl_overwrite_submenu = PopupMenu.new()
	_tpl_overwrite_submenu.name = "OverwriteSubmenu"
	_tpl_overwrite_submenu.id_pressed.connect(_on_template_overwrite_selected)
	popup.add_child(_tpl_overwrite_submenu)


func _rebuild_template_menu() -> void:
	var popup := _template_menu_btn.get_popup()
	popup.clear()
	_tpl_merge_submenu.clear()
	_tpl_overwrite_submenu.clear()
	_tpl_menu_ids = PackedStringArray()

	if _config != null and not _config.templates.is_empty():
		var keys := _config.templates.keys()
		keys.sort()
		for i in range(keys.size()):
			var tid := str(keys[i])
			var tpl := DialogicLLMConfig.normalize_template(tid, _config.templates[tid])
			var label := "%s (%d 词条)" % [str(tpl["name"]), (tpl["entries"] as Array).size()]
			_tpl_menu_ids.append(tid)
			_tpl_merge_submenu.add_item(label, i)
			_tpl_overwrite_submenu.add_item(label, i)
	else:
		_tpl_merge_submenu.add_item("（暂无模板）", -1)
		_tpl_merge_submenu.set_item_disabled(0, true)
		_tpl_overwrite_submenu.add_item("（暂无模板）", -1)
		_tpl_overwrite_submenu.set_item_disabled(0, true)

	popup.add_submenu_node_item("补全缺失词条（安全合并）", _tpl_merge_submenu)
	popup.add_submenu_node_item("覆盖套用模板", _tpl_overwrite_submenu)
	popup.add_separator()
	popup.add_item("将当前角色另存为模板...", TPL_ACTION_SAVE_AS)
	popup.add_item("管理模板...", TPL_ACTION_MANAGE)


func _on_template_menu_action(action_id: int) -> void:
	match action_id:
		TPL_ACTION_SAVE_AS:
			_open_save_as_template_dialog()
		TPL_ACTION_MANAGE:
			_open_template_manager_dialog()


func _on_template_merge_selected(idx: int) -> void:
	if idx < 0 or idx >= _tpl_menu_ids.size() or _config == null:
		return
	var tid := _tpl_menu_ids[idx]
	if not _config.templates.has(tid):
		return
	var tpl := DialogicLLMConfig.normalize_template(tid, _config.templates[tid])
	var current := _char_block_editor.get_block()
	var merged_entries := DialogicLLMConfig.merge_missing_entries(current["entries"], tpl["entries"])
	var next_prompt := str(current["prompt_text"])
	if next_prompt.strip_edges().is_empty() and not str(tpl["prompt_text"]).is_empty():
		next_prompt = str(tpl["prompt_text"])
	var next_farewell := str(current["farewell_text"])
	if next_farewell.strip_edges().is_empty() and not str(tpl["farewell_text"]).is_empty():
		next_farewell = str(tpl["farewell_text"])

	_char_block_editor.set_block(next_prompt, merged_entries, next_farewell)
	_char_dirty = true
	_update_token_estimate()
	_top_status_label.text = "已按模板「%s」补全缺失词条（切换或点击保存角色自动保存）" % str(tpl["name"])


func _on_template_overwrite_selected(idx: int) -> void:
	if idx < 0 or idx >= _tpl_menu_ids.size() or _config == null:
		return
	var tid := _tpl_menu_ids[idx]
	if not _config.templates.has(tid):
		return

	var current := _char_block_editor.get_block()
	var has_existing := not str(current["prompt_text"]).strip_edges().is_empty() or not (current["entries"] as Array).is_empty()
	if not has_existing:
		_apply_template_overwrite(tid)
		return

	_tpl_pending_overwrite_id = tid
	if _tpl_overwrite_confirm == null:
		_tpl_overwrite_confirm = ConfirmationDialog.new()
		_tpl_overwrite_confirm.title = "确认覆盖套用模板"
		_tpl_overwrite_confirm.ok_button_text = "确认覆盖"
		_tpl_overwrite_confirm.confirmed.connect(func():
			if not _tpl_pending_overwrite_id.is_empty():
				_apply_template_overwrite(_tpl_pending_overwrite_id)
				_tpl_pending_overwrite_id = ""
		)
		add_child(_tpl_overwrite_confirm)

	var tpl := DialogicLLMConfig.normalize_template(tid, _config.templates[tid])
	_tpl_overwrite_confirm.dialog_text = "将用模板「%s」覆盖当前角色的总体设定、词条列表和结束语，确定继续吗？" % str(tpl["name"])
	_tpl_overwrite_confirm.popup_centered()


func _apply_template_overwrite(tid: String) -> void:
	if _config == null or not _config.templates.has(tid):
		return
	var tpl := DialogicLLMConfig.normalize_template(tid, _config.templates[tid])
	_char_block_editor.set_block(str(tpl["prompt_text"]), tpl["entries"], str(tpl["farewell_text"]))
	if not (tpl["param_overrides"] as Dictionary).is_empty():
		_load_param_overrides_ui(tpl["param_overrides"])
	_char_dirty = true
	_update_token_estimate()
	_top_status_label.text = "已覆盖套用模板「%s」（切换或点击保存角色自动保存）" % str(tpl["name"])


func _open_save_as_template_dialog() -> void:
	if _save_tpl_dialog == null:
		_save_tpl_dialog = ConfirmationDialog.new()
		_save_tpl_dialog.title = "将当前角色另存为模板"
		_save_tpl_dialog.ok_button_text = "保存模板"
		var vbox := VBoxContainer.new()
		vbox.custom_minimum_size = Vector2(360, 0)
		vbox.add_theme_constant_override("separation", 8)

		var lbl := Label.new()
		lbl.text = "模板名称："
		_save_tpl_name_edit = LineEdit.new()
		_save_tpl_name_edit.placeholder_text = "例如：常客角色骨架"

		_save_tpl_skeleton_check = CheckBox.new()
		_save_tpl_skeleton_check.button_pressed = true
		_save_tpl_skeleton_check.text = "清空词条内容，仅保留词条名作为骨架"

		_save_tpl_include_params_check = CheckBox.new()
		_save_tpl_include_params_check.button_pressed = true
		_save_tpl_include_params_check.text = "包含当前角色的参数覆盖设置"

		vbox.add_child(lbl)
		vbox.add_child(_save_tpl_name_edit)
		vbox.add_child(_save_tpl_skeleton_check)
		vbox.add_child(_save_tpl_include_params_check)
		_save_tpl_dialog.add_child(vbox)
		_save_tpl_dialog.confirmed.connect(_on_save_as_template_confirmed)
		add_child(_save_tpl_dialog)

	_save_tpl_name_edit.text = ""
	_save_tpl_dialog.popup_centered()
	_save_tpl_name_edit.grab_focus()


func _on_save_as_template_confirmed() -> void:
	var tname := _save_tpl_name_edit.text.strip_edges()
	if tname.is_empty() or _config == null:
		return
	var tid := _make_unique_template_id(tname)
	var blk := _char_block_editor.get_block()
	var entries: Array = DialogicLLMConfig.strip_entry_values(blk["entries"]) if _save_tpl_skeleton_check.button_pressed else blk["entries"]
	var prompt_text := "" if _save_tpl_skeleton_check.button_pressed else str(blk["prompt_text"])
	var farewell := "" if _save_tpl_skeleton_check.button_pressed else str(blk["farewell_text"])
	var overrides := _collect_param_overrides_from_ui() if _save_tpl_include_params_check.button_pressed else {}

	_config.set_template(tid, tname, prompt_text, entries, farewell, overrides)
	_save_config_from_ui()
	_top_status_label.text = "已保存模板「%s」到 dialogic_llm/templates" % tname


func _make_unique_template_id(display_name: String, pool: Variant = null) -> String:
	var target_pool: Dictionary = pool if pool is Dictionary else (_config.templates if _config != null else {})
	var base := display_name.to_snake_case()
	if base.is_empty():
		base = "tpl_%d" % Time.get_unix_time_from_system()
	if not target_pool.has(base):
		return base
	var n := 2
	while target_pool.has("%s_%d" % [base, n]):
		n += 1
	return "%s_%d" % [base, n]


func _open_template_manager_dialog() -> void:
	if _tpl_manager_dialog == null:
		_tpl_manager_dialog = AcceptDialog.new()
		_tpl_manager_dialog.title = "模板管理（dialogic_llm/templates）"
		_tpl_manager_dialog.ok_button_text = "保存并关闭"
		_tpl_manager_dialog.min_size = Vector2i(760, 500)

		var split := HSplitContainer.new()
		split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		split.size_flags_vertical = Control.SIZE_EXPAND_FILL

		var left_vbox := VBoxContainer.new()
		left_vbox.custom_minimum_size = Vector2(200, 0)
		left_vbox.add_theme_constant_override("separation", 6)

		var btn_row := HBoxContainer.new()
		var add_btn := Button.new()
		add_btn.text = "新建"
		add_btn.icon = get_theme_icon("Add", "EditorIcons")
		add_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_btn.pressed.connect(_on_tpl_manager_new_pressed)

		var del_btn := Button.new()
		del_btn.text = "删除"
		del_btn.icon = get_theme_icon("Remove", "EditorIcons")
		del_btn.pressed.connect(_on_tpl_manager_delete_pressed)

		btn_row.add_child(add_btn)
		btn_row.add_child(del_btn)
		left_vbox.add_child(btn_row)

		_tpl_manager_list = ItemList.new()
		_tpl_manager_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_tpl_manager_list.item_selected.connect(_on_tpl_manager_selected)
		left_vbox.add_child(_tpl_manager_list)

		var io_row := HBoxContainer.new()
		var imp_btn := Button.new()
		imp_btn.text = "导入 JSON"
		imp_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		imp_btn.pressed.connect(func(): _open_tpl_io_dialog("import"))
		var exp_btn := Button.new()
		exp_btn.text = "导出 JSON"
		exp_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		exp_btn.pressed.connect(func(): _open_tpl_io_dialog("export"))
		io_row.add_child(imp_btn)
		io_row.add_child(exp_btn)
		left_vbox.add_child(io_row)

		var right_vbox := VBoxContainer.new()
		right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		right_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		right_vbox.add_theme_constant_override("separation", 8)

		var name_row := HBoxContainer.new()
		var name_lbl := Label.new()
		name_lbl.text = "模板名称"
		_tpl_manager_name_edit = LineEdit.new()
		_tpl_manager_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_row.add_child(name_lbl)
		name_row.add_child(_tpl_manager_name_edit)
		right_vbox.add_child(name_row)

		var block_scene_path: String = (get_script() as Script).resource_path.get_base_dir().path_join("constraint_block_editor.tscn")
		var block_scene: PackedScene = load(block_scene_path)
		_tpl_manager_block = block_scene.instantiate()
		_tpl_manager_block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_tpl_manager_block.size_flags_vertical = Control.SIZE_EXPAND_FILL
		right_vbox.add_child(_tpl_manager_block)

		split.add_child(left_vbox)
		split.add_child(right_vbox)
		_tpl_manager_dialog.add_child(split)
		_tpl_manager_dialog.confirmed.connect(_on_tpl_manager_confirmed)
		add_child(_tpl_manager_dialog)

		_tpl_manager_block.configure(
			"模板默认总体设定（可留空，仅作词条骨架）...",
			"模板默认结束语（可留空）",
			120.0
		)

	_tpl_manager_draft = _config.templates.duplicate(true) if _config != null else {}
	_tpl_manager_selected_id = ""
	_rebuild_tpl_manager_list()
	_tpl_manager_dialog.popup_centered()


func _rebuild_tpl_manager_list() -> void:
	_tpl_manager_list.clear()
	_tpl_manager_ids = PackedStringArray()
	var keys := _tpl_manager_draft.keys()
	keys.sort()
	for raw_tid in keys:
		var tid := str(raw_tid)
		var tpl := DialogicLLMConfig.normalize_template(tid, _tpl_manager_draft[tid])
		_tpl_manager_ids.append(tid)
		_tpl_manager_list.add_item("%s (%d)" % [str(tpl["name"]), (tpl["entries"] as Array).size()])

	if _tpl_manager_ids.is_empty():
		_tpl_manager_selected_id = ""
		_tpl_manager_name_edit.text = ""
		_tpl_manager_block.set_block("", [], "")
		return

	var target := _tpl_manager_ids.find(_tpl_manager_selected_id)
	if target == -1:
		target = 0
	_tpl_manager_list.select(target)
	_load_tpl_into_manager(_tpl_manager_ids[target])


func _flush_current_manager_tpl() -> void:
	if _tpl_manager_selected_id.is_empty() or not _tpl_manager_draft.has(_tpl_manager_selected_id):
		return
	var existing := DialogicLLMConfig.normalize_template(_tpl_manager_selected_id, _tpl_manager_draft[_tpl_manager_selected_id])
	var blk := _tpl_manager_block.get_block()
	var next_name := _tpl_manager_name_edit.text.strip_edges()
	if next_name.is_empty():
		next_name = _tpl_manager_selected_id
	_tpl_manager_draft[_tpl_manager_selected_id] = {
		"name": next_name,
		"prompt_text": str(blk["prompt_text"]).strip_edges(),
		"entries": DialogicLLMConfig.normalize_entries(blk["entries"]),
		"farewell_text": str(blk["farewell_text"]).strip_edges(),
		"param_overrides": (existing["param_overrides"] as Dictionary).duplicate(true),
	}


func _on_tpl_manager_selected(idx: int) -> void:
	if idx < 0 or idx >= _tpl_manager_ids.size():
		return
	_flush_current_manager_tpl()
	_load_tpl_into_manager(_tpl_manager_ids[idx])


func _load_tpl_into_manager(tid: String) -> void:
	_tpl_manager_selected_id = tid
	var tpl := DialogicLLMConfig.normalize_template(tid, _tpl_manager_draft.get(tid, {}))
	_tpl_manager_name_edit.text = str(tpl["name"])
	_tpl_manager_block.set_block(str(tpl["prompt_text"]), tpl["entries"], str(tpl["farewell_text"]))


func _on_tpl_manager_new_pressed() -> void:
	_flush_current_manager_tpl()
	var tid := _make_unique_template_id("template", _tpl_manager_draft)
	_tpl_manager_draft[tid] = {
		"name": "新模板",
		"prompt_text": "",
		"entries": [{"key": "身份", "value": ""}],
		"farewell_text": "",
		"param_overrides": {},
	}
	_tpl_manager_selected_id = tid
	_rebuild_tpl_manager_list()


func _on_tpl_manager_delete_pressed() -> void:
	if _tpl_manager_selected_id.is_empty():
		return
	_tpl_manager_draft.erase(_tpl_manager_selected_id)
	_tpl_manager_selected_id = ""
	_rebuild_tpl_manager_list()


func _on_tpl_manager_confirmed() -> void:
	if _config == null:
		return
	_flush_current_manager_tpl()
	_config.templates = _tpl_manager_draft.duplicate(true)
	_save_config_from_ui()
	_top_status_label.text = "已保存模板配置（共 %d 个）" % _config.templates.size()


func _open_tpl_io_dialog(mode: String) -> void:
	_flush_current_manager_tpl()
	_tpl_io_mode = mode
	if _tpl_io_dialog == null:
		_tpl_io_dialog = EditorFileDialog.new()
		_tpl_io_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
		_tpl_io_dialog.filters = PackedStringArray(["*.json ; JSON Templates"])
		_tpl_io_dialog.file_selected.connect(_on_tpl_io_file_selected)
		add_child(_tpl_io_dialog)
	_tpl_io_dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE if mode == "export" else EditorFileDialog.FILE_MODE_OPEN_FILE
	_tpl_io_dialog.title = "导出模板 JSON" if mode == "export" else "导入模板 JSON"
	_tpl_io_dialog.popup_centered_ratio(0.6)


func _on_tpl_io_file_selected(path: String) -> void:
	if _tpl_io_mode == "export":
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(_tpl_manager_draft, "\t"))
			f.close()
			_top_status_label.text = "已导出模板到 " + path.get_file()
	elif _tpl_io_mode == "import":
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			var tmp_cfg := DialogicLLMConfig.new()
			tmp_cfg.templates = _tpl_manager_draft.duplicate(true)
			var count := tmp_cfg.import_templates_json(f.get_as_text())
			f.close()
			if count >= 0:
				_tpl_manager_draft = tmp_cfg.templates
				_rebuild_tpl_manager_list()
				_top_status_label.text = "已导入 %d 个模板（点击「保存并关闭」生效）" % count

#endregion


#region MODEL FILE DIALOG & IN-EDITOR SANDBOX CHAT
################################################################################

func _on_browse_model_pressed() -> void:
	if _model_dialog == null:
		_model_dialog = EditorFileDialog.new()
		_model_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
		_model_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_model_dialog.filters = PackedStringArray(["*.gguf ; GGUF Models"])
		_model_dialog.file_selected.connect(_on_model_file_selected)
		add_child(_model_dialog)
	_model_dialog.popup_centered_ratio(0.6)


func _on_model_file_selected(path: String) -> void:
	var project_root := ProjectSettings.globalize_path("res://")
	if path.begins_with(project_root):
		_model_edit.text = "res://" + path.trim_prefix(project_root)
	else:
		_model_edit.text = path
	_update_status_summary()


func _ensure_sandbox_nodes() -> void:
	if _sandbox_pm == null:
		_sandbox_pm = DialogicLLamaProcessManager.new()
		add_child(_sandbox_pm)
		_sandbox_pm.state_changed.connect(_on_sandbox_server_state_changed)
	if _sandbox_http == null:
		_sandbox_http = DialogicLLamaHttpClient.new()
		add_child(_sandbox_http)
		_sandbox_http.token_received.connect(_on_sandbox_token)
		_sandbox_http.completed.connect(_on_sandbox_completed)
		_sandbox_http.failed.connect(_on_sandbox_failed)
	if _sandbox_parser == null:
		_sandbox_parser = DialogicLLMStreamProtocolParser.new()


func _on_sandbox_send_pressed() -> void:
	var text := _sandbox_input_edit.text.strip_edges()
	if text.is_empty():
		return
	_save_config_from_ui()
	_ensure_sandbox_nodes()

	_sandbox_pending_input = text
	_sandbox_input_edit.text = ""
	_sandbox_send_btn.disabled = true

	var test_cfg := DialogicLLMConfig.load_project_defaults()
	test_cfg.enabled = true
	var next_sig := test_cfg.get_server_signature()
	if not _sandbox_pm.is_ready() or _sandbox_server_signature != next_sig:
		_sandbox_server_signature = next_sig
		_sandbox_status_label.text = "正在启动试聊后端…"
		_sandbox_pm.start_server(test_cfg)
		return

	_dispatch_sandbox_request()


func _on_sandbox_clear_pressed() -> void:
	if _sandbox_http != null and _sandbox_http.is_busy():
		_sandbox_http.cancel()
	_sandbox_pending_input = ""
	_sandbox_history.clear()
	_sandbox_active_user_msg = ""
	_sandbox_output.text = ""
	_sandbox_send_btn.disabled = false
	_sandbox_status_label.text = "已清空当前角色试聊记录"


func _on_sandbox_server_state_changed(new_state: int, detail: String) -> void:
	match new_state:
		DialogicLLamaProcessManager.ServerState.STARTING:
			_sandbox_status_label.text = "试聊后端启动中：" + detail
		DialogicLLamaProcessManager.ServerState.READY:
			_sandbox_status_label.text = "试聊后端就绪"
			if not _sandbox_pending_input.is_empty():
				_dispatch_sandbox_request()
		DialogicLLamaProcessManager.ServerState.DEGRADED:
			_sandbox_status_label.text = "启动失败：" + detail
			_sandbox_pending_input = ""
			_sandbox_send_btn.disabled = false
		_:
			_sandbox_status_label.text = "试聊后端已停止"
			_sandbox_send_btn.disabled = false


func _dispatch_sandbox_request() -> void:
	var user_msg := _sandbox_pending_input
	_sandbox_pending_input = ""
	if user_msg.is_empty():
		_sandbox_send_btn.disabled = false
		return

	_sandbox_active_user_msg = user_msg
	var profile := _collect_npc_profile_from_ui()
	var groups := _config.collect_groups_for_npc(profile)
	var gen_params := _config.resolve_generation_params(profile)
	var c: DialogicCharacter = load(_selected_character_path) if not _selected_character_path.is_empty() else null
	var display_name := c.display_name if c != null else "NPC"
	var portraits := PackedStringArray()
	if c != null and c.portraits is Dictionary:
		for k in c.portraits.keys():
			portraits.append(str(k))

	var messages := DialogicLLMPromptComposer.build_messages(
		_global_block_editor.get_block(),
		profile,
		display_name,
		portraits,
		_sandbox_history,
		user_msg,
		int(gen_params["max_history_turns"]),
		"",
		{},
		{},
		groups
	)
	var payload := _config.build_chat_payload(messages, gen_params, portraits)

	_sandbox_parser.reset()
	_sandbox_output.text = _format_sandbox_transcript(user_msg, "…")
	_sandbox_status_label.text = "正在生成回复…"
	_sandbox_http.start_chat_completion(_sandbox_pm.active_base_url, _sandbox_pm.active_api_key, payload, _config.request_timeout_sec)


func _on_sandbox_token(delta: String) -> void:
	_sandbox_parser.feed(delta)
	var live := "[%s|%s] %s" % [_sandbox_parser.action, _sandbox_parser.portrait, _sandbox_parser.accumulated_body]
	_sandbox_output.text = _format_sandbox_transcript(_sandbox_active_user_msg, live)
	_sandbox_output.scroll_vertical = _sandbox_output.get_line_count()


func _on_sandbox_completed(_full: String) -> void:
	_sandbox_parser.flush()
	var body := _sandbox_parser.accumulated_body.strip_edges()
	var tagged := "[%s|%s] %s" % [_sandbox_parser.action, _sandbox_parser.portrait, body]
	if not _sandbox_active_user_msg.is_empty():
		_sandbox_history.append({"role": "user", "content": _sandbox_active_user_msg})
		_sandbox_history.append({"role": "assistant", "content": body})
		var gen_params := _config.resolve_generation_params(_collect_npc_profile_from_ui())
		_sandbox_history = DialogicLLMPromptComposer.trim_history(_sandbox_history, int(gen_params["max_history_turns"]))
	_sandbox_active_user_msg = ""
	_sandbox_output.text = _format_sandbox_transcript("", "", tagged)
	_sandbox_output.scroll_vertical = _sandbox_output.get_line_count()
	_sandbox_status_label.text = "试聊完成（已记录 %d 轮，点击「清空对话」可重置）" % int(_sandbox_history.size() / 2)
	_sandbox_send_btn.disabled = false


func _on_sandbox_failed(code: String, msg: String) -> void:
	_sandbox_active_user_msg = ""
	_sandbox_status_label.text = "试聊失败（%s）：%s" % [code, msg]
	_sandbox_send_btn.disabled = false


func _format_sandbox_transcript(pending_user: String = "", streaming_reply: String = "", last_tagged_override: String = "") -> String:
	var c: DialogicCharacter = load(_selected_character_path) if not _selected_character_path.is_empty() else null
	var npc_name := c.display_name if (c != null and not c.display_name.is_empty()) else "NPC"
	var lines: PackedStringArray = PackedStringArray()
	var hist_size := _sandbox_history.size()
	for i in range(hist_size):
		var item: Dictionary = _sandbox_history[i]
		var role := str(item.get("role", ""))
		var content := str(item.get("content", ""))
		if role == "user":
			lines.append("你：%s" % content)
		else:
			var display_content := last_tagged_override if (i == hist_size - 1 and not last_tagged_override.is_empty()) else content
			lines.append("%s：%s" % [npc_name, display_content])
	if not pending_user.is_empty():
		lines.append("你：%s" % pending_user)
	if not streaming_reply.is_empty():
		lines.append("%s：%s" % [npc_name, streaming_reply])
	return "\n\n".join(lines)


func _stop_sandbox_server() -> void:
	_sandbox_pending_input = ""
	_sandbox_active_user_msg = ""
	_sandbox_server_signature = ""
	if _sandbox_http != null and _sandbox_http.is_busy():
		_sandbox_http.cancel()
	if _sandbox_pm != null:
		_sandbox_pm.stop_server()
	if _sandbox_send_btn != null:
		_sandbox_send_btn.disabled = false

#endregion

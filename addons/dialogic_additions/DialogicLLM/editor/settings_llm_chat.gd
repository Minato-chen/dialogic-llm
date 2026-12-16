@tool
extends DialogicSettingsPage

@onready var _enabled_check: CheckButton = %EnabledCheck
@onready var _summary_panel: PanelContainer = %SummaryPanel
@onready var _summary_label: Label = %SummaryLabel
@onready var _open_workspace_btn: Button = %OpenWorkspaceButton

var _loading: bool = false


func _get_title() -> String:
	return "LLM Chat"


func _is_feature_tab() -> bool:
	return true


func _ready() -> void:
	_open_workspace_btn.icon = get_theme_icon("Script", "EditorIcons")
	var panel_sb := get_theme_stylebox("panel", "Tree")
	if panel_sb != null:
		_summary_panel.add_theme_stylebox_override("panel", panel_sb)

	_enabled_check.toggled.connect(_on_enabled_toggled)
	_open_workspace_btn.pressed.connect(_on_open_workspace_pressed)


func _refresh() -> void:
	_loading = true
	var cfg := DialogicLLMConfig.load_project_defaults()
	_enabled_check.button_pressed = cfg.enabled
	_render_summary(cfg)
	_loading = false


func _on_enabled_toggled(pressed: bool) -> void:
	if _loading:
		return
	var cfg := DialogicLLMConfig.load_project_defaults()
	cfg.enabled = pressed
	var save_error := cfg.save_to_project_settings()
	if save_error != OK:
		push_error("Could not save DialogicLLM settings: %s" % error_string(save_error))
	_render_summary(cfg)


func _render_summary(cfg: DialogicLLMConfig) -> void:
	var mode_str := "外部 HTTP 服务（%s）" % cfg.external_base_url if cfg.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL else "自动托管 llama-server"
	var bin_found := DialogicLLMConfig.discover_llama_server_binary(cfg.server_binary_path)
	var model_found := DialogicLLMConfig.discover_model_path(cfg.model_path)

	var lines: PackedStringArray = PackedStringArray([
		"后端模式：%s" % mode_str,
		"llama-server：%s" % (bin_found if not bin_found.is_empty() else "未检测到"),
		"模型路径：%s" % (cfg.model_path + ("（已就绪）" if not model_found.is_empty() else "（文件不存在）") if not cfg.model_path.is_empty() else "未配置"),
		"对话护栏：最大输入 %d 字 | 默认上限 %d 轮 | 单次回复 %d tokens | 记忆窗口 %d 轮" % [cfg.max_input_chars, cfg.default_max_turns, cfg.max_tokens, cfg.max_history_turns],
		"约束结构：全局词条 %d 条 | 角色分组 %d 个 | 模板 %d 个" % [cfg.global_entries.size(), cfg.character_groups.size(), cfg.templates.size()],
	])
	if cfg.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL:
		lines.append("外部模型：%s | API Key：%s" % [
			cfg.external_model_name if not cfg.external_model_name.is_empty() else "（未填）",
			"已配置" if not cfg.external_api_key.is_empty() else "无"
		])
	_summary_label.text = "\n".join(lines)


func _on_open_workspace_pressed() -> void:
	var em: Node = find_parent("EditorsManager")
	if em == null:
		return
	if not ("editors" in em) or not (em.editors is Dictionary):
		return
	for info in em.editors.values():
		if info is Dictionary and info.has("node"):
			var node: Variant = info["node"]
			if node is DialogicEditor and node.has_method("open_character_from_external"):
				em.open_editor(node, true)
				return

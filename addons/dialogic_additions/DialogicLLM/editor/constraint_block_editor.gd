@tool
class_name DialogicLLMConstraintBlockEditor
extends VBoxContainer

## Unified constraint block editor shared across Global (Layer 1), Group (Layer 2), and Character (Layer 3).
## Supports two layout modes:
## - Tabbed full-height mode (default, for main LLM workspace): Tab 1 = full-height prompt, Tab 2 = HSplit entry list + full-height editor.
## - Compact vertical mode (for narrow Character Editor sidebar): larger vertical boxes without tabs.
## Both modes include a 72%-screen focus zoom modal for long prompts and entries.

signal changed

@onready var _tab_container: TabContainer = %BlockTabs
@onready var _tab_prompt_root: VBoxContainer = %TabPrompt
@onready var _tab_entries_root: VBoxContainer = %TabEntries
@onready var _entries_split: HSplitContainer = %EntriesSplit
@onready var _entries_list_pane: VBoxContainer = %EntriesListPane
@onready var _entry_detail_pane: VBoxContainer = %EntryDetailPane
@onready var _compact_root: VBoxContainer = %CompactRoot

@onready var _prompt_zoom_btn: Button = %PromptZoomButton
@onready var _prompt_edit: TextEdit = %PromptEdit
@onready var _farewell_edit: LineEdit = %FarewellEdit

@onready var _add_entry_btn: Button = %AddEntryButton
@onready var _move_up_btn: Button = %MoveUpButton
@onready var _move_down_btn: Button = %MoveDownButton
@onready var _remove_entry_btn: Button = %RemoveEntryButton
@onready var _entries_list: ItemList = %EntriesList
@onready var _entry_empty_label: Label = %EntryEmptyLabel
@onready var _entry_detail_box: VBoxContainer = %EntryDetailBox
@onready var _entry_key_edit: LineEdit = %EntryKeyEdit
@onready var _entry_zoom_btn: Button = %EntryZoomButton
@onready var _entry_value_edit: TextEdit = %EntryValueEdit

var _entries: Array = []
var _selected_idx: int = -1
var _syncing: bool = false
var _tabbed_mode: bool = true

var _zoom_dialog: AcceptDialog = null
var _zoom_edit: TextEdit = null
var _zoom_target: String = "" # "prompt" | "entry"


func _ready() -> void:
	var zoom_icon := get_theme_icon("DistractionFree", "EditorIcons")
	_prompt_zoom_btn.icon = zoom_icon
	_entry_zoom_btn.icon = zoom_icon
	_add_entry_btn.icon = get_theme_icon("Add", "EditorIcons")
	_move_up_btn.icon = get_theme_icon("MoveUp", "EditorIcons")
	_move_down_btn.icon = get_theme_icon("MoveDown", "EditorIcons")
	_remove_entry_btn.icon = get_theme_icon("Remove", "EditorIcons")

	_prompt_zoom_btn.pressed.connect(func(): _open_zoom_dialog("prompt", "放大编辑：总体设定", _prompt_edit.text))
	_entry_zoom_btn.pressed.connect(func():
		var title := "放大编辑词条：" + _entry_key_edit.text.strip_edges()
		_open_zoom_dialog("entry", title, _entry_value_edit.text)
	)

	_prompt_edit.text_changed.connect(_on_prompt_changed)
	_farewell_edit.text_changed.connect(func(_t: String): _emit_changed())

	_add_entry_btn.pressed.connect(_on_add_entry_pressed)
	_move_up_btn.pressed.connect(_on_move_up_pressed)
	_move_down_btn.pressed.connect(_on_move_down_pressed)
	_remove_entry_btn.pressed.connect(_on_remove_entry_pressed)
	_entries_list.item_selected.connect(_on_entry_selected)

	_entry_key_edit.text_changed.connect(_on_entry_key_changed)
	_entry_value_edit.text_changed.connect(_on_entry_value_changed)

	_update_entries_tab_title()
	_refresh_detail_state()


func configure(prompt_placeholder: String, farewell_placeholder: String, prompt_min_height: float = 160.0) -> void:
	if _prompt_edit != null:
		_prompt_edit.placeholder_text = prompt_placeholder
		_prompt_edit.custom_minimum_size.y = prompt_min_height
	if _farewell_edit != null:
		_farewell_edit.placeholder_text = farewell_placeholder


## Switch between full-height Tab mode (main LLM editor) and vertical compact mode (Character sidebar).
func set_tabbed_mode(enabled: bool) -> void:
	if _tabbed_mode == enabled:
		return
	_tabbed_mode = enabled
	if enabled:
		_tab_prompt_root.reparent(_tab_container)
		_tab_entries_root.reparent(_tab_container)
		_tab_container.move_child(_tab_prompt_root, 0)
		_tab_container.move_child(_tab_entries_root, 1)
		_entries_list_pane.reparent(_entries_split)
		_entry_detail_pane.reparent(_entries_split)
		_tab_container.visible = true
		_compact_root.visible = false
		_prompt_edit.custom_minimum_size.y = 160.0
		_entries_list.custom_minimum_size.y = 120.0
		_entry_value_edit.custom_minimum_size.y = 140.0
	else:
		_tab_prompt_root.reparent(_compact_root)
		_tab_entries_root.reparent(_compact_root)
		_tab_prompt_root.visible = true
		_tab_entries_root.visible = true
		_entries_list_pane.reparent(_tab_entries_root)
		_entry_detail_pane.reparent(_tab_entries_root)
		_entries_split.visible = false
		_tab_container.visible = false
		_compact_root.visible = true
		_prompt_edit.custom_minimum_size.y = 150.0
		_entries_list.custom_minimum_size.y = 110.0
		_entry_value_edit.custom_minimum_size.y = 130.0


func get_tab_container() -> TabContainer:
	return _tab_container


func set_block(prompt_text: String, entries: Array, farewell_text: String) -> void:
	_syncing = true
	_prompt_edit.text = prompt_text
	_farewell_edit.text = farewell_text
	_entries = DialogicLLMConfig.normalize_entries(entries)
	_selected_idx = 0 if not _entries.is_empty() else -1
	_rebuild_list()
	_load_selected_into_detail()
	_syncing = false


func get_block() -> Dictionary:
	return {
		"prompt_text": _prompt_edit.text,
		"entries": DialogicLLMConfig.normalize_entries(_entries),
		"farewell_text": _farewell_edit.text.strip_edges(),
	}


func get_prompt_text() -> String:
	return _prompt_edit.text


func get_entries() -> Array:
	return DialogicLLMConfig.normalize_entries(_entries)


func get_farewell_text() -> String:
	return _farewell_edit.text.strip_edges()


func _rebuild_list() -> void:
	_entries_list.clear()
	for i in range(_entries.size()):
		_entries_list.add_item(_format_entry_row(_entries[i]))
	if _selected_idx >= 0 and _selected_idx < _entries.size():
		_entries_list.select(_selected_idx)
	else:
		_selected_idx = -1
	_update_entries_tab_title()
	_refresh_detail_state()


func _update_entries_tab_title() -> void:
	if not _tabbed_mode or _tab_container == null:
		return
	var idx := _tab_entries_root.get_index()
	if idx >= 0 and idx < _tab_container.get_tab_count():
		_tab_container.set_tab_title(idx, "自定义词条 (%d)" % _entries.size())


func _load_selected_into_detail() -> void:
	var prev_sync := _syncing
	_syncing = true
	if _selected_idx >= 0 and _selected_idx < _entries.size():
		var item: Dictionary = _entries[_selected_idx]
		_entry_key_edit.text = str(item.get("key", ""))
		_entry_value_edit.text = str(item.get("value", ""))
	else:
		_entry_key_edit.text = ""
		_entry_value_edit.text = ""
	_refresh_detail_state()
	_syncing = prev_sync


func _refresh_detail_state() -> void:
	var has_sel := _selected_idx >= 0 and _selected_idx < _entries.size()
	_entry_detail_box.visible = has_sel
	_entry_empty_label.visible = not has_sel
	_remove_entry_btn.disabled = not has_sel
	_move_up_btn.disabled = not has_sel or _selected_idx <= 0
	_move_down_btn.disabled = not has_sel or _selected_idx >= _entries.size() - 1


func _on_add_entry_pressed() -> void:
	_entries.append({"key": "新词条", "value": ""})
	_selected_idx = _entries.size() - 1
	_rebuild_list()
	_load_selected_into_detail()
	_entry_key_edit.grab_focus()
	_entry_key_edit.select_all()
	_emit_changed()


func _on_remove_entry_pressed() -> void:
	if _selected_idx < 0 or _selected_idx >= _entries.size():
		return
	_entries.remove_at(_selected_idx)
	if _entries.is_empty():
		_selected_idx = -1
	else:
		_selected_idx = mini(_selected_idx, _entries.size() - 1)
	_rebuild_list()
	_load_selected_into_detail()
	_emit_changed()


func _on_move_up_pressed() -> void:
	if _selected_idx <= 0 or _selected_idx >= _entries.size():
		return
	var tmp: Variant = _entries[_selected_idx - 1]
	_entries[_selected_idx - 1] = _entries[_selected_idx]
	_entries[_selected_idx] = tmp
	_selected_idx -= 1
	_rebuild_list()
	_emit_changed()


func _on_move_down_pressed() -> void:
	if _selected_idx < 0 or _selected_idx >= _entries.size() - 1:
		return
	var tmp: Variant = _entries[_selected_idx + 1]
	_entries[_selected_idx + 1] = _entries[_selected_idx]
	_entries[_selected_idx] = tmp
	_selected_idx += 1
	_rebuild_list()
	_emit_changed()


func _on_entry_selected(idx: int) -> void:
	_selected_idx = idx
	_load_selected_into_detail()


func _on_entry_key_changed(new_text: String) -> void:
	if _syncing or _selected_idx < 0 or _selected_idx >= _entries.size():
		return
	_entries[_selected_idx]["key"] = new_text
	_entries_list.set_item_text(_selected_idx, _format_entry_row(_entries[_selected_idx]))
	_emit_changed()


func _on_entry_value_changed() -> void:
	if _syncing or _selected_idx < 0 or _selected_idx >= _entries.size():
		return
	_entries[_selected_idx]["value"] = _entry_value_edit.text
	_entries_list.set_item_text(_selected_idx, _format_entry_row(_entries[_selected_idx]))
	_emit_changed()


func _on_prompt_changed() -> void:
	_emit_changed()


func _emit_changed() -> void:
	if not _syncing:
		changed.emit()


func _open_zoom_dialog(target: String, title_text: String, initial_text: String) -> void:
	_zoom_target = target
	if _zoom_dialog == null:
		_zoom_dialog = AcceptDialog.new()
		_zoom_dialog.ok_button_text = "应用并关闭"
		_zoom_edit = TextEdit.new()
		_zoom_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		_zoom_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_zoom_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_zoom_dialog.add_child(_zoom_edit)
		_zoom_dialog.confirmed.connect(_on_zoom_dialog_confirmed)
		add_child(_zoom_dialog)

	_zoom_dialog.title = title_text
	_zoom_edit.text = initial_text
	_zoom_dialog.popup_centered_ratio(0.72)
	_zoom_edit.grab_focus()


func _on_zoom_dialog_confirmed() -> void:
	if _zoom_edit == null:
		return
	if _zoom_target == "prompt":
		_prompt_edit.text = _zoom_edit.text
		_emit_changed()
	elif _zoom_target == "entry" and _selected_idx >= 0 and _selected_idx < _entries.size():
		_entry_value_edit.text = _zoom_edit.text
		_entries[_selected_idx]["value"] = _zoom_edit.text
		_entries_list.set_item_text(_selected_idx, _format_entry_row(_entries[_selected_idx]))
		_emit_changed()


static func _format_entry_row(item: Dictionary) -> String:
	var k := str(item.get("key", "")).strip_edges()
	var v := str(item.get("value", "")).strip_edges().replace("\n", " ")
	if k.is_empty():
		return v.left(24) if not v.is_empty() else "(空词条)"
	return k

extends CanvasLayer

signal message_submitted(text: String)
signal leave_requested

@onready var _panel: PanelContainer = %Panel
@onready var _status_label: Label = %StatusLabel
@onready var _char_count_label: Label = %CharCountLabel
@onready var _input_edit: LineEdit = %InputEdit
@onready var _send_button: Button = %SendButton
@onready var _leave_button: Button = %LeaveButton

@export var close_on_escape: bool = true

var _max_input_chars: int = 0


func _ready() -> void:
	_send_button.pressed.connect(_on_send_pressed)
	_leave_button.pressed.connect(_on_leave_pressed)
	_input_edit.text_submitted.connect(_on_text_submitted)
	_input_edit.text_changed.connect(_on_input_text_changed)
	hide_bar()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not close_on_escape:
		return
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.keycode == KEY_ESCAPE:
			# Do not close the conversation when Escape is cancelling an active IME candidate window.
			if DisplayServer.has_method("ime_get_text") and not DisplayServer.ime_get_text().is_empty():
				return
			get_viewport().set_input_as_handled()
			leave_requested.emit()


func set_max_input_chars(limit: int) -> void:
	_max_input_chars = maxi(limit, 0)
	_input_edit.max_length = _max_input_chars
	_update_char_count(_input_edit.text)


func show_bar(status_text: String = "输入你想对 NPC 说的话…") -> void:
	visible = true
	_panel.visible = true
	set_status(status_text)
	set_waiting_for_reply(false)
	_update_char_count(_input_edit.text)
	_input_edit.grab_focus()


func hide_bar() -> void:
	visible = false
	_panel.visible = false
	_input_edit.text = ""
	_update_char_count("")


func set_status(text: String) -> void:
	_status_label.text = text


func set_waiting_for_reply(waiting: bool) -> void:
	_input_edit.editable = not waiting
	_send_button.disabled = waiting
	# Leave button always stays enabled so the player can hard-exit at any moment.
	_leave_button.disabled = false
	if not waiting and visible:
		_input_edit.grab_focus()


func set_ended_mode(status_text: String = "对话已结束，点击「离开」返回。") -> void:
	_input_edit.editable = false
	_send_button.disabled = true
	_leave_button.disabled = false
	_leave_button.text = "离开对话"
	_status_label.text = status_text
	if visible:
		_leave_button.grab_focus()


func reset_leave_button_label() -> void:
	_leave_button.text = "结束对话"


func _on_input_text_changed(new_text: String) -> void:
	_update_char_count(new_text)


func _update_char_count(text: String) -> void:
	if _char_count_label == null:
		return
	if _max_input_chars <= 0:
		_char_count_label.visible = false
		return
	_char_count_label.visible = true
	_char_count_label.text = "%d / %d" % [text.length(), _max_input_chars]


func _on_send_pressed() -> void:
	_submit_current_text()


func _on_text_submitted(_new_text: String) -> void:
	_submit_current_text()


func _submit_current_text() -> void:
	if not _input_edit.editable:
		return
	var text := _input_edit.text.strip_edges()
	if text.is_empty():
		return
	if _max_input_chars > 0 and text.length() > _max_input_chars:
		text = text.left(_max_input_chars)
	_input_edit.text = ""
	_update_char_count("")
	message_submitted.emit(text)


func _on_leave_pressed() -> void:
	leave_requested.emit()

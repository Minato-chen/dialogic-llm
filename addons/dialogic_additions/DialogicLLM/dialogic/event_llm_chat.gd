@tool
class_name DialogicLLMChatEvent
extends DialogicEvent

## Starts a local-LLM free chat session with a character.
## Automatically falls back to `fallback_text` when LLM is disabled or unavailable.

@export var character: DialogicCharacter = null
@export var opening_line: String = ""
@export var fallback_text: String = "今天挺忙的，改天再聊吧。"
@export var max_turns: int = -1
@export var extra_context: String = ""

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


#region EXECUTION
################################################################################

func _execute() -> void:
	var target_character := _resolve_runtime_character()

	var llm_subsystem := dialogic.get_subsystem("LLMChat")
	if llm_subsystem == null:
		push_warning("[DialogicLLM] LLMChat subsystem is not registered.")
		finish()
		return

	# Abort any previous session BEFORE connecting our one-shot listener so the old
	# session's "replaced" signal cannot prematurely finish this newly started event.
	if llm_subsystem.is_session_active():
		llm_subsystem.abort_active_session("replaced")

	if not llm_subsystem.session_finished.is_connected(_on_session_finished):
		llm_subsystem.session_finished.connect(_on_session_finished, CONNECT_ONE_SHOT)

	llm_subsystem.start_chat_session(
		target_character,
		opening_line,
		extra_context,
		max_turns,
		fallback_text
	)


func _resolve_runtime_character() -> DialogicCharacter:
	if "{" in character_identifier:
		var resolved_id := character_identifier
		if dialogic != null and dialogic.has_subsystem("VAR"):
			resolved_id = dialogic.VAR.parse_variables(resolved_id).strip_edges()
		return DialogicResourceUtil.get_character_resource(resolved_id)
	if character == null and not character_identifier.is_empty():
		character = DialogicResourceUtil.get_character_resource(character_identifier)
	return character


func _on_session_finished(reason: String) -> void:
	# External lifecycle resets (clear/load/replace) already own timeline flow; do not call finish().
	if reason == "cleared" or reason == "state_loaded" or reason == "replaced":
		return
	finish()


func _clear_state() -> void:
	# Dialogic.end_timeline() passes TIMELINE_INFO_ONLY which skips Subsystem._clear_state()
	# and only invokes event._clear_state(); ensure the floating input bar and active request clean up.
	if dialogic == null:
		return
	var llm_subsystem := dialogic.get_subsystem("LLMChat")
	if llm_subsystem == null:
		return
	if llm_subsystem.session_finished.is_connected(_on_session_finished):
		llm_subsystem.session_finished.disconnect(_on_session_finished)
	if llm_subsystem.is_session_active():
		llm_subsystem.abort_active_session("cleared")

#endregion


#region INITIALIZE
################################################################################

func _init() -> void:
	event_name = "LLM Free Chat"
	event_description = "Starts a constrained free-form chat using a local lightweight LLM, with automatic fallback when disabled."
	set_default_color("Color6")
	event_category = "Main"
	event_sorting_index = 12

#endregion


#region SAVING / LOADING
################################################################################

func get_shortcode() -> String:
	return "llm_chat"


func get_shortcode_parameters() -> Dictionary:
	return {
		"character": {"property": "character_identifier", "default": "", "ext_file": true},
		"opening": {"property": "opening_line", "default": ""},
		"fallback": {"property": "fallback_text", "default": "今天挺忙的，改天再聊吧。"},
		"max_turns": {"property": "max_turns", "default": -1},
		"extra_context": {"property": "extra_context", "default": ""},
	}


func to_text() -> String:
	var orig_opening := opening_line
	var orig_fallback := fallback_text
	var orig_extra := extra_context
	opening_line = DialogicLLMConfig.escape_shortcode_text(orig_opening)
	fallback_text = DialogicLLMConfig.escape_shortcode_text(orig_fallback)
	extra_context = DialogicLLMConfig.escape_shortcode_text(orig_extra)
	var serialized := super.to_text()
	opening_line = orig_opening
	fallback_text = orig_fallback
	extra_context = orig_extra
	return serialized


func from_text(string: String) -> void:
	super.from_text(string)
	opening_line = DialogicLLMConfig.unescape_shortcode_text(opening_line)
	fallback_text = DialogicLLMConfig.unescape_shortcode_text(fallback_text)
	extra_context = DialogicLLMConfig.unescape_shortcode_text(extra_context)

#endregion


#region EDITOR REPRESENTATION
################################################################################

func build_event_editor() -> void:
	add_header_label("Free chat with")
	add_header_edit("character_identifier", ValueType.DYNAMIC_OPTIONS, {
		"file_extension": ".dch",
		"mode": 2,
		"suggestions_func": get_character_suggestions,
		"placeholder": "Select Character",
		"icon": load("res://addons/dialogic/Editor/Images/Resources/character.svg"),
	})
	add_body_edit("opening_line", ValueType.SINGLELINE_TEXT, {"left_text": "Opening Line:"})
	add_body_edit("fallback_text", ValueType.SINGLELINE_TEXT, {"left_text": "Fallback Text (when LLM off):"})
	add_body_edit("max_turns", ValueType.NUMBER, {"left_text": "Max Turns (-1 = global default, 0 = unlimited):", "mode": 2, "min": -1, "max": 50})
	add_body_edit("extra_context", ValueType.MULTILINE_TEXT, {"left_text": "Extra Scene Context:"})


func get_character_suggestions(search_text: String) -> Dictionary:
	return DialogicUtil.get_character_suggestions(search_text, character, true, false, editor_node)

#endregion

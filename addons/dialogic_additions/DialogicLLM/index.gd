@tool
extends DialogicIndexer


func _get_events() -> Array:
	return [
		this_folder.path_join("dialogic/event_llm_chat.gd"),
		this_folder.path_join("dialogic/event_llm_fact.gd"),
	]


func _get_subsystems() -> Array[Dictionary]:
	return [
		{
			"name": "LLMChat",
			"script": this_folder.path_join("dialogic/subsystem_llm_chat.gd"),
		},
	]


func _get_editors() -> Array[String]:
	return [
		this_folder.path_join("editor/llm_editor.tscn"),
	]


func _get_settings_pages() -> Array:
	return [
		this_folder.path_join("editor/settings_llm_chat.tscn"),
	]


func _get_character_editor_sections() -> Array:
	return [
		this_folder.path_join("editor/character_section_llm.tscn"),
	]

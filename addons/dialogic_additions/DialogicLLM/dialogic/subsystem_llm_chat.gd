extends DialogicSubsystem

signal availability_changed(available: bool, detail: String)
signal server_state_changed(new_state: int, detail: String)
signal session_started(character_id: String)
signal session_finished(reason: String)

const STREAM_RENDER_INTERVAL_MS := 45
const FAREWELL_ZH_KEYWORDS := [
	"再见", "告辞", "先走了", "我走了", "该走了", "得走了", "要走了",
	"拜拜", "回头见", "回见", "下次见", "改天聊", "失陪", "慢走"
]
const FAREWELL_EN_PATTERN := "\\b(bye|goodbye|see you|farewell|gotta go|have to leave|got to leave|i(?:'m| am) leaving)\\b"

## Saved automatically by Dialogic's subsystem state packing.
@export var conversation_histories: Dictionary = {}
@export var world_facts: Dictionary = {}
@export var group_facts: Dictionary = {}
@export var character_facts: Dictionary = {}

var config: DialogicLLMConfig = null
var process_manager: DialogicLLamaProcessManager = null
var http_client: DialogicLLamaHttpClient = null
var protocol_parser: DialogicLLMStreamProtocolParser = null

var _input_bar: CanvasLayer = null
var _session_active: bool = false
var _session_character: DialogicCharacter = null
var _session_character_key: String = ""
var _session_extra_context: String = ""
var _session_opening_line: String = ""
var _session_fallback_text: String = ""
var _session_max_turns: int = 10
var _session_turns_used: int = 0
var _pending_user_message: String = ""
var _last_render_msec: int = 0
var _waiting_fallback_advance: bool = false
var _session_token: int = 0
var _paused_input_bar_was_visible: bool = false


#region LIFECYCLE & STATE
################################################################################

func _post_install() -> void:
	config = DialogicLLMConfig.load_effective()

	process_manager = DialogicLLamaProcessManager.new()
	process_manager.name = "LlamaProcessManager"
	add_child(process_manager)
	process_manager.state_changed.connect(_on_process_state_changed)

	http_client = DialogicLLamaHttpClient.new()
	http_client.name = "LlamaHttpClient"
	add_child(http_client)
	http_client.token_received.connect(_on_http_token_received)
	http_client.completed.connect(_on_http_completed)
	http_client.failed.connect(_on_http_failed)

	protocol_parser = DialogicLLMStreamProtocolParser.new()
	protocol_parser.header_parsed.connect(_on_protocol_header_parsed)
	protocol_parser.body_chunk.connect(_on_protocol_body_chunk)

	if not Engine.is_editor_hint() and config.enabled and not config.lazy_start:
		process_manager.start_server(config)
	_sync_dialogic_variable()


func _clear_state(clear_flag := DialogicGameHandler.ClearFlags.FULL_CLEAR) -> void:
	abort_active_session("cleared")
	if not (clear_flag & DialogicGameHandler.ClearFlags.KEEP_VARIABLES):
		conversation_histories = {}
		world_facts = {}
		group_facts = {}
		character_facts = {}
	_sync_dialogic_variable()


func _load_state(_load_flag := LoadFlags.FULL_LOAD) -> void:
	# Do not abort active sessions here: DialogicGameHandler.load_full_state() already runs clear()
	# before unpack_state(), and deferred layout scene.ready / ONLY_DNODES style reloads can fire
	# after start_timeline() has already started the restored [llm_chat] event.
	_sync_dialogic_variable()


func _pause() -> void:
	if _input_bar != null and is_instance_valid(_input_bar) and _input_bar.visible:
		_paused_input_bar_was_visible = true
		_input_bar.visible = false


func _resume() -> void:
	if _paused_input_bar_was_visible:
		_paused_input_bar_was_visible = false
		if _session_active and _input_bar != null and is_instance_valid(_input_bar):
			_input_bar.visible = true

#endregion


#region PUBLIC API
################################################################################

func is_enabled() -> bool:
	return config != null and config.enabled


func is_available() -> bool:
	return is_enabled() and process_manager != null and process_manager.is_ready()


func get_server_state() -> int:
	if process_manager == null:
		return DialogicLLamaProcessManager.ServerState.DISABLED
	return process_manager.state


func get_status_text() -> String:
	if not is_enabled():
		return "已关闭（传统预设对话）"
	match get_server_state():
		DialogicLLamaProcessManager.ServerState.STARTING:
			return "正在启动本地模型…"
		DialogicLLamaProcessManager.ServerState.READY:
			return "就绪（%s）" % process_manager.active_base_url
		DialogicLLamaProcessManager.ServerState.DEGRADED:
			return "已降级回预设对话（%s）" % process_manager.last_error
		_:
			return "待机中（对话时自动加载）"


func set_enabled(enabled: bool, persist_user_setting: bool = true) -> void:
	if config == null:
		config = DialogicLLMConfig.load_effective()
	config.enabled = enabled
	if persist_user_setting:
		var save_error := config.save_user_enabled_override()
		if save_error != OK:
			push_error("Could not save DialogicLLM user settings: %s" % error_string(save_error))
	if enabled and not config.lazy_start:
		process_manager.start_server(config)
	elif not enabled:
		abort_active_session("disabled")
		process_manager.stop_server()
	_sync_dialogic_variable()


func warm_up() -> void:
	if not is_enabled() or process_manager == null:
		return
	var st := get_server_state()
	if st == DialogicLLamaProcessManager.ServerState.DISABLED or st == DialogicLLamaProcessManager.ServerState.DEGRADED:
		process_manager.start_server(config)


func unload_server() -> void:
	abort_active_session("unloaded")
	if process_manager != null:
		process_manager.stop_server()
	_sync_dialogic_variable()


func apply_config(new_config: DialogicLLMConfig, persist_user_setting: bool = true) -> void:
	config = new_config
	if persist_user_setting:
		var save_error := config.save_user_overrides()
		if save_error != OK:
			push_error("Could not save DialogicLLM user settings: %s" % error_string(save_error))
	abort_active_session("reconfigured")
	if config.enabled and not config.lazy_start:
		process_manager.start_server(config)
	else:
		process_manager.stop_server()
	_sync_dialogic_variable()


func clear_character_history(character_key: String) -> void:
	conversation_histories.erase(character_key)


func clear_all_histories() -> void:
	conversation_histories.clear()


func set_world_fact(key: String, fact_text: String) -> void:
	var k := key.strip_edges()
	if k.is_empty():
		return
	world_facts[k] = _parse_dialogic_vars(fact_text.strip_edges())


func remove_world_fact(key: String) -> void:
	world_facts.erase(key.strip_edges())


func set_group_fact(group_id: String, key: String, fact_text: String) -> void:
	var gid := group_id.strip_edges()
	var k := key.strip_edges()
	if gid.is_empty() or k.is_empty():
		return
	if not group_facts.has(gid) or not (group_facts[gid] is Dictionary):
		group_facts[gid] = {}
	group_facts[gid][k] = _parse_dialogic_vars(fact_text.strip_edges())


func remove_group_fact(group_id: String, key: String) -> void:
	var gid := group_id.strip_edges()
	if group_facts.has(gid) and group_facts[gid] is Dictionary:
		group_facts[gid].erase(key.strip_edges())


func set_character_fact(character_key: String, key: String, fact_text: String) -> void:
	var k := key.strip_edges()
	if character_key.is_empty() or k.is_empty():
		return
	if not character_facts.has(character_key) or not (character_facts[character_key] is Dictionary):
		character_facts[character_key] = {}
	character_facts[character_key][k] = _parse_dialogic_vars(fact_text.strip_edges())


func remove_character_fact(character_key: String, key: String) -> void:
	if character_facts.has(character_key) and character_facts[character_key] is Dictionary:
		character_facts[character_key].erase(key.strip_edges())


func resolve_character_key(character: DialogicCharacter) -> String:
	return _migrate_legacy_character_key(character)


func is_session_active() -> bool:
	return _session_active

#endregion


#region FREE CHAT SESSION
################################################################################

func start_chat_session(
	character: DialogicCharacter,
	opening_line: String = "",
	extra_context: String = "",
	max_turns: int = -1,
	fallback_text: String = ""
) -> void:
	abort_active_session("replaced")

	_session_token += 1
	var my_token := _session_token
	_session_active = true
	_session_character = character
	_session_character_key = _migrate_legacy_character_key(character)
	_session_extra_context = _parse_dialogic_vars(extra_context)
	_session_opening_line = ""
	_session_fallback_text = _parse_dialogic_vars(fallback_text)
	var npc_profile := _extract_npc_profile(character)
	var gen_params := config.resolve_generation_params(npc_profile) if config != null else {"default_max_turns": 10}
	_session_max_turns = int(gen_params["default_max_turns"]) if max_turns < 0 else maxi(max_turns, 0)
	_session_turns_used = 0
	_pending_user_message = ""

	if dialogic.has_subsystem("Inputs"):
		dialogic.Inputs.auto_skip.enabled = false

	await _prepare_dialogic_stage(character, my_token)
	if not _session_active or _session_token != my_token:
		return

	# Boot the backend on demand whenever LLM is enabled but currently idle (lazy_start or after unload_server()).
	if is_enabled() and config != null and get_server_state() == DialogicLLamaProcessManager.ServerState.DISABLED:
		process_manager.start_server(config)

	# If the local server is still cold-starting (e.g. player talked to an NPC right after launch),
	# show a cancelable waiting state until READY/DEGRADED instead of immediately falling back.
	if is_enabled() and get_server_state() == DialogicLLamaProcessManager.ServerState.STARTING:
		dialogic.current_state = DialogicGameHandler.States.WAITING
		var wait_bar := _ensure_input_bar()
		wait_bar.reset_leave_button_label()
		wait_bar.set_max_input_chars(config.max_input_chars if config != null else 120)
		wait_bar.show_bar("正在加载本地模型，请稍候…（可随时点击结束对话）")
		wait_bar.set_waiting_for_reply(true)
		await _wait_until_server_settled(my_token)
		if not _session_active or _session_token != my_token:
			return
		if not is_available():
			wait_bar.hide_bar()

	if not is_available():
		await _run_fallback_flow()
		return

	session_started.emit(_session_character_key)
	dialogic.current_state = DialogicGameHandler.States.WAITING

	var parsed_opening := _parse_dialogic_vars(opening_line)
	if not parsed_opening.is_empty():
		_session_opening_line = parsed_opening
		if dialogic.has_subsystem("Text"):
			# Use instant=true so Dialogic keeps current_state == WAITING instead of sticking in REVEALING_TEXT.
			dialogic.Text.update_dialog_text(parsed_opening, true, false)

	var bar := _ensure_input_bar()
	bar.reset_leave_button_label()
	bar.set_max_input_chars(config.max_input_chars if config != null else 120)
	bar.show_bar(_format_turn_status("可以自由输入文字与 %s 对话" % _get_character_display_name(character)))


func _wait_until_server_settled(session_token: int) -> void:
	while _session_active and _session_token == session_token and is_inside_tree() and get_server_state() == DialogicLLamaProcessManager.ServerState.STARTING:
		await get_tree().process_frame


func abort_active_session(reason: String = "aborted") -> void:
	_session_token += 1
	_paused_input_bar_was_visible = false
	var was_active := _session_active
	_session_active = false
	_session_opening_line = ""
	_pending_user_message = ""
	if http_client != null and http_client.is_busy():
		http_client.cancel()
	_disconnect_fallback_advance()
	if _input_bar != null:
		_input_bar.hide_bar()
	if was_active:
		if dialogic != null:
			dialogic.current_state = DialogicGameHandler.States.IDLE
		session_finished.emit(reason)


func _prepare_dialogic_stage(character: DialogicCharacter, session_token: int) -> void:
	# Wait for deferred Dialogic layout creation (e.g. Dialogic.Save.load() / load_full_state())
	# so Text/Portraits nodes exist in the scene tree and scene.ready load_subsystems has run.
	if dialogic.has_subsystem("Styles") and dialogic.Styles.has_active_layout_node():
		var layout: Node = dialogic.Styles.get_layout_node()
		while _session_active and _session_token == session_token and is_inside_tree() and is_instance_valid(layout) and not layout.is_node_ready():
			await get_tree().process_frame
		if not _session_active or _session_token != session_token:
			return

	if dialogic.has_subsystem("Portraits"):
		if character != null:
			dialogic.Portraits.change_speaker(character)
		else:
			dialogic.Portraits.change_speaker(null)

	if dialogic.has_subsystem("Text"):
		dialogic.Text.update_name_label(character, true)
		await dialogic.Text.show_textbox(true)


func _run_fallback_flow() -> void:
	if _session_fallback_text.is_empty() or not dialogic.has_subsystem("Text"):
		_end_session("fallback_empty")
		return

	dialogic.current_state = DialogicGameHandler.States.REVEALING_TEXT
	_waiting_fallback_advance = true
	if not dialogic.Text.text_finished.is_connected(_on_fallback_text_finished):
		dialogic.Text.text_finished.connect(_on_fallback_text_finished)
	dialogic.Text.update_dialog_text(_session_fallback_text, false, false)
	if dialogic.has_subsystem("Inputs") and not dialogic.Inputs.dialogic_action.is_connected(_on_fallback_dialogic_action):
		dialogic.Inputs.dialogic_action.connect(_on_fallback_dialogic_action)
	else:
		_disconnect_fallback_advance()
		_end_session("fallback_done")


func _on_fallback_text_finished(_info: Dictionary) -> void:
	if _waiting_fallback_advance and dialogic != null and dialogic.current_state == DialogicGameHandler.States.REVEALING_TEXT:
		dialogic.current_state = DialogicGameHandler.States.IDLE


func _on_fallback_dialogic_action() -> void:
	if not _waiting_fallback_advance:
		return
	if dialogic.current_state == DialogicGameHandler.States.REVEALING_TEXT and dialogic.Text.is_text_reveal_skippable():
		dialogic.Text.skip_text_reveal()
		dialogic.current_state = DialogicGameHandler.States.IDLE
		return
	_disconnect_fallback_advance()
	_end_session("fallback_done")


func _disconnect_fallback_advance() -> void:
	_waiting_fallback_advance = false
	if dialogic != null and dialogic.has_subsystem("Text"):
		if dialogic.Text.text_finished.is_connected(_on_fallback_text_finished):
			dialogic.Text.text_finished.disconnect(_on_fallback_text_finished)
	if dialogic != null and dialogic.has_subsystem("Inputs"):
		if dialogic.Inputs.dialogic_action.is_connected(_on_fallback_dialogic_action):
			dialogic.Inputs.dialogic_action.disconnect(_on_fallback_dialogic_action)


func _on_input_bar_message_submitted(user_text: String) -> void:
	if not _session_active or http_client.is_busy():
		return

	if not is_available():
		_handle_mid_session_fallback("本地模型当前不可用")
		return

	var trimmed_input := user_text.strip_edges()
	if config != null and config.max_input_chars > 0 and trimmed_input.length() > config.max_input_chars:
		trimmed_input = trimmed_input.left(config.max_input_chars)

	_pending_user_message = trimmed_input
	_session_turns_used += 1
	_last_render_msec = 0
	protocol_parser.reset()

	var bar := _ensure_input_bar()
	bar.set_waiting_for_reply(true)
	bar.set_status(_format_turn_status("%s 正在思考…" % _get_character_display_name(_session_character)))

	if dialogic.has_subsystem("Text"):
		dialogic.Text.update_dialog_text("…", true, false)

	var npc_profile := _extract_npc_profile(_session_character)
	var allowed_portraits := _extract_allowed_portraits(_session_character)
	var group_entries := config.collect_groups_for_npc(npc_profile)
	var gen_params := config.resolve_generation_params(npc_profile)
	var effective_history_turns: int = int(gen_params["max_history_turns"])
	var history := _get_history_for(_session_character_key)

	var dyn_group_facts := _collect_dynamic_group_facts(group_entries)
	var npc_facts: Dictionary = {}
	var raw_npc_facts: Variant = character_facts.get(_session_character_key, {})
	if raw_npc_facts is Dictionary:
		npc_facts = raw_npc_facts

	var effective_extra := _session_extra_context
	if not _session_opening_line.is_empty():
		var opening_hint := "本轮开场你刚对玩家说过：「%s」" % _session_opening_line
		effective_extra = opening_hint if effective_extra.is_empty() else opening_hint + "\n" + effective_extra
	if _session_max_turns > 0 and _session_turns_used >= _session_max_turns:
		# Only instruct the LLM to improvise a farewell when no deterministic farewell text is configured;
		# otherwise the configured farewell is appended after the model's answer to avoid double goodbyes.
		var configured_farewell := _parse_dialogic_vars(config.resolve_farewell_text(npc_profile))
		if configured_farewell.is_empty():
			var closing_hint := "本轮为本次闲聊的最后一句，请在回答完玩家后自然收尾告别。"
			effective_extra = closing_hint if effective_extra.is_empty() else effective_extra + "\n" + closing_hint

	var messages := DialogicLLMPromptComposer.build_messages(
		config.get_global_block(),
		npc_profile,
		_get_character_display_name(_session_character),
		allowed_portraits,
		history,
		trimmed_input,
		effective_history_turns,
		effective_extra,
		world_facts,
		npc_facts,
		group_entries,
		dyn_group_facts,
		Callable(self, "_parse_dialogic_vars")
	)

	var payload := config.build_chat_payload(messages, gen_params, allowed_portraits)

	http_client.start_chat_completion(
		process_manager.active_base_url,
		process_manager.active_api_key,
		payload,
		config.request_timeout_sec
	)


func _on_input_bar_leave_requested() -> void:
	if http_client != null and http_client.is_busy():
		http_client.cancel()
	_end_session("player_left")


func _on_http_token_received(delta: String) -> void:
	if not _session_active:
		return
	protocol_parser.feed(delta)


func _on_protocol_header_parsed(_action: String, portrait_name: String) -> void:
	if not _session_active or _session_character == null:
		return
	if portrait_name.is_empty() or not dialogic.has_subsystem("Portraits"):
		return
	if portrait_name in _session_character.portraits and dialogic.Portraits.is_character_joined(_session_character):
		dialogic.Portraits.change_character_portrait(_session_character, portrait_name)


func _on_protocol_body_chunk(_chunk: String) -> void:
	if not _session_active or not dialogic.has_subsystem("Text"):
		return
	var now := Time.get_ticks_msec()
	if now - _last_render_msec >= STREAM_RENDER_INTERVAL_MS:
		_last_render_msec = now
		dialogic.Text.update_dialog_text(escape_bbcode(protocol_parser.accumulated_body), true, false)


func _on_http_completed(_full_text: String) -> void:
	if not _session_active:
		return
	protocol_parser.flush()

	var reply_body := protocol_parser.accumulated_body.strip_edges()
	if reply_body.is_empty():
		reply_body = _session_fallback_text if not _session_fallback_text.is_empty() else "……"

	var npc_profile := _extract_npc_profile(_session_character)
	var last_user_text := _pending_user_message
	var bar := _ensure_input_bar()
	# Guard against 3B models prematurely emitting [END] mid-conversation:
	# only honor model soft-exit when the player expressed farewell intent.
	var accept_soft_exit := protocol_parser.should_end_conversation() and _looks_like_farewell(last_user_text)
	var reached_turn_limit := (not accept_soft_exit) and _session_max_turns > 0 and _session_turns_used >= _session_max_turns

	var final_reply := reply_body
	if reached_turn_limit:
		var farewell := _parse_dialogic_vars(config.resolve_farewell_text(npc_profile))
		if not farewell.is_empty():
			final_reply = reply_body + "\n" + farewell

	if dialogic.has_subsystem("Text"):
		dialogic.Text.update_dialog_text(escape_bbcode(final_reply), true, false)

	var history := _get_history_for(_session_character_key)
	history.append({"role": "user", "content": last_user_text})
	history.append({"role": "assistant", "content": final_reply})
	var gen_params := config.resolve_generation_params(npc_profile)
	var trimmed := DialogicLLMPromptComposer.trim_history(history, int(gen_params["max_history_turns"]))
	conversation_histories[_session_character_key] = trimmed
	_pending_user_message = ""

	if accept_soft_exit:
		bar.set_ended_mode("%s 结束了对话，点击「离开对话」继续。" % _get_character_display_name(_session_character))
	elif reached_turn_limit:
		bar.set_ended_mode("已达到本次闲聊轮数上限，点击「离开对话」继续。")
	else:
		bar.set_waiting_for_reply(false)
		bar.set_status(_format_turn_status("轮到你回复 %s" % _get_character_display_name(_session_character)))


func _on_http_failed(error_code: String, message: String) -> void:
	if not _session_active:
		return
	push_warning("[DialogicLLM] Request failed (%s): %s" % [error_code, message])
	process_manager.report_runtime_failure(message, error_code)
	_handle_mid_session_fallback("连接中断（%s）" % error_code)


func _handle_mid_session_fallback(reason_label: String) -> void:
	var fallback := _session_fallback_text if not _session_fallback_text.is_empty() else "（对方似乎走神了，没能听清你说的话。）"
	if dialogic.has_subsystem("Text"):
		dialogic.Text.update_dialog_text(fallback, true, false)
	var bar := _ensure_input_bar()
	bar.set_ended_mode("%s，已切换为兜底台词，点击「离开对话」返回。" % reason_label)


func _end_session(reason: String) -> void:
	_session_token += 1
	_paused_input_bar_was_visible = false
	_session_active = false
	_session_opening_line = ""
	_pending_user_message = ""
	_disconnect_fallback_advance()
	if _input_bar != null:
		_input_bar.hide_bar()
	dialogic.current_state = DialogicGameHandler.States.IDLE
	session_finished.emit(reason)

#endregion


#region HELPERS
################################################################################

func _on_process_state_changed(new_state: int, detail: String) -> void:
	_sync_dialogic_variable()
	server_state_changed.emit(new_state, detail)
	availability_changed.emit(is_available(), detail)


func _sync_dialogic_variable() -> void:
	if dialogic != null and dialogic.has_subsystem("VAR"):
		if dialogic.VAR.has("llm_available"):
			dialogic.VAR.set_variable("llm_available", is_available())


func _ensure_input_bar() -> CanvasLayer:
	if _input_bar == null or not is_instance_valid(_input_bar):
		var inst: Node = null
		if config != null and not config.input_bar_scene_path.strip_edges().is_empty():
			var custom_path := config.input_bar_scene_path.strip_edges()
			if ResourceLoader.exists(custom_path):
				var loaded: Resource = load(custom_path)
				if loaded is PackedScene:
					var candidate := (loaded as PackedScene).instantiate()
					if candidate is CanvasLayer and candidate.has_signal("message_submitted") and candidate.has_signal("leave_requested"):
						inst = candidate
					else:
						push_warning("[DialogicLLM] Custom input_bar_scene_path must have a CanvasLayer root with message_submitted/leave_requested signals: " + custom_path)
						if candidate != null:
							candidate.free()
		if inst == null:
			var input_bar_path: String = (get_script() as Script).resource_path.get_base_dir().path_join("ui/llm_chat_input_bar.tscn")
			var default_scene: PackedScene = load(input_bar_path)
			inst = default_scene.instantiate()
		_input_bar = inst as CanvasLayer
		add_child(_input_bar)
		_input_bar.message_submitted.connect(_on_input_bar_message_submitted)
		_input_bar.leave_requested.connect(_on_input_bar_leave_requested)
	return _input_bar


func _get_history_for(char_key: String) -> Array:
	if not conversation_histories.has(char_key) or not (conversation_histories[char_key] is Array):
		conversation_histories[char_key] = []
	return conversation_histories[char_key]


func _collect_dynamic_group_facts(group_entries: Array) -> Dictionary:
	var merged: Dictionary = {}
	for g in group_entries:
		if not (g is Dictionary):
			continue
		var gid := str(g.get("id", ""))
		if gid.is_empty() or not group_facts.has(gid):
			continue
		var gf: Variant = group_facts[gid]
		if gf is Dictionary:
			for k in gf.keys():
				merged[str(k)] = gf[k]
	return merged


func _parse_dialogic_vars(text: String) -> String:
	if text.is_empty():
		return ""
	if dialogic != null and dialogic.has_subsystem("VAR"):
		return dialogic.VAR.parse_variables(text)
	return text


func _format_turn_status(prefix: String) -> String:
	if _session_max_turns > 0:
		return "%s  （第 %d / %d 轮）" % [prefix, _session_turns_used, _session_max_turns]
	return prefix


func _migrate_legacy_character_key(character: DialogicCharacter) -> String:
	var key := _resolve_character_key(character)
	if character == null or character.resource_path.is_empty() or character.resource_path == key:
		return key
	var legacy_key := character.resource_path
	if conversation_histories.has(legacy_key):
		if not conversation_histories.has(key):
			conversation_histories[key] = conversation_histories[legacy_key]
		conversation_histories.erase(legacy_key)
	if character_facts.has(legacy_key) and character_facts[legacy_key] is Dictionary:
		if not character_facts.has(key) or not (character_facts[key] is Dictionary):
			character_facts[key] = {}
		var dst: Dictionary = character_facts[key]
		var src: Dictionary = character_facts[legacy_key]
		for fk in src.keys():
			if not dst.has(fk):
				dst[fk] = src[fk]
		character_facts.erase(legacy_key)
	return key


static func _resolve_character_key(character: DialogicCharacter) -> String:
	if character == null:
		return "_default_npc"
	var identifier := character.get_identifier().strip_edges()
	if not identifier.is_empty():
		return identifier
	if not character.resource_path.is_empty():
		return character.resource_path
	return "_default_npc"


static func _get_character_display_name(character: DialogicCharacter) -> String:
	if character == null:
		return "NPC"
	if not character.display_name.strip_edges().is_empty():
		return character.display_name
	return character.get_identifier()


static func _extract_npc_profile(character: DialogicCharacter) -> Dictionary:
	if character == null:
		return {}
	var llm_data: Variant = character.custom_info.get("llm", {})
	if llm_data is Dictionary:
		return llm_data
	return {}


static func _looks_like_farewell(user_text: String) -> bool:
	var lower := user_text.to_lower()
	for kw in FAREWELL_ZH_KEYWORDS:
		if kw in lower:
			return true
	var re := RegEx.new()
	re.compile(FAREWELL_EN_PATTERN)
	return re.search(lower) != null


static func escape_bbcode(text: String) -> String:
	return text.replace("[", "[lb]")


static func _extract_allowed_portraits(character: DialogicCharacter) -> PackedStringArray:
	var result := PackedStringArray()
	if character != null and character.portraits is Dictionary:
		for key in character.portraits.keys():
			result.append(str(key))
	if result.is_empty():
		result.append("default")
	return result

#endregion

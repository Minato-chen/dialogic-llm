@tool
class_name DialogicLLamaHttpClient
extends Node

signal token_received(delta: String)
signal completed(full_text: String)
signal failed(error_code: String, message: String)

enum Phase {
	IDLE,
	CONNECTING,
	REQUESTING,
	READING_BODY,
}

var _http: HTTPClient = HTTPClient.new()
var _phase: Phase = Phase.IDLE

var _host: String = "127.0.0.1"
var _port: int = 8080
var _use_tls: bool = false
var _request_path: String = "/v1/chat/completions"
var _headers: PackedStringArray = PackedStringArray()
var _request_body: String = ""

var _timeout_sec: float = 25.0
var _elapsed_sec: float = 0.0
var _last_activity_sec: float = 0.0

var _raw_buffer: PackedByteArray = PackedByteArray()
var _is_sse_response: bool = false
var _response_code: int = 0
var _accumulated_text: String = ""
var _stream_done: bool = false


func is_busy() -> bool:
	return _phase != Phase.IDLE


func start_chat_completion(
	base_url: String,
	api_key: String,
	payload: Dictionary,
	timeout_sec: float = 25.0
) -> bool:
	cancel()

	var parsed := parse_url(base_url, "/v1/chat/completions")
	if parsed.is_empty():
		failed.emit("INVALID_URL", "Invalid LLM server URL: " + base_url)
		return false

	_host = parsed["host"]
	_port = parsed["port"]
	_use_tls = parsed["tls"]
	_request_path = parsed["path"]
	_timeout_sec = maxf(timeout_sec, 1.0)
	_elapsed_sec = 0.0
	_last_activity_sec = 0.0

	_headers = PackedStringArray([
		"Content-Type: application/json",
		"Accept: text/event-stream",
		"Connection: close",
	])
	if not api_key.strip_edges().is_empty():
		_headers.append("Authorization: Bearer " + api_key.strip_edges())

	_request_body = JSON.stringify(payload)
	_raw_buffer = PackedByteArray()
	_is_sse_response = false
	_response_code = 0
	_accumulated_text = ""
	_stream_done = false

	_http = HTTPClient.new()
	var tls_opts: TLSOptions = TLSOptions.client() if _use_tls else null
	var err := _http.connect_to_host(_host, _port, tls_opts)
	if err != OK:
		failed.emit("CONNECT_ERROR", "Failed to connect to %s:%d (err=%d)" % [_host, _port, err])
		return false

	_phase = Phase.CONNECTING
	set_process(true)
	return true


func cancel() -> void:
	if _phase != Phase.IDLE:
		_http.close()
	_phase = Phase.IDLE
	_raw_buffer = PackedByteArray()
	_accumulated_text = ""
	_stream_done = false
	set_process(false)


func _ready() -> void:
	set_process(false)


func _process(delta: float) -> void:
	if _phase == Phase.IDLE:
		set_process(false)
		return

	_elapsed_sec += delta
	if _elapsed_sec - _last_activity_sec > _timeout_sec:
		_fail_and_reset("TIMEOUT", "LLM request timed out after %.1fs" % _timeout_sec)
		return

	var poll_err := _http.poll()
	if poll_err != OK:
		_fail_and_reset("POLL_ERROR", "HTTP poll error: %d" % poll_err)
		return

	var status := _http.get_status()
	match _phase:
		Phase.CONNECTING:
			match status:
				HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING:
					return
				HTTPClient.STATUS_CONNECTED:
					_last_activity_sec = _elapsed_sec
					var req_err := _http.request(HTTPClient.METHOD_POST, _request_path, _headers, _request_body)
					if req_err != OK:
						_fail_and_reset("REQUEST_ERROR", "HTTP request failed: %d" % req_err)
						return
					_phase = Phase.REQUESTING
				_:
					_fail_and_reset("CONNECT_FAILED", "Could not connect to LLM server (status=%d)" % status)

		Phase.REQUESTING:
			match status:
				HTTPClient.STATUS_REQUESTING:
					return
				HTTPClient.STATUS_BODY, HTTPClient.STATUS_CONNECTED:
					_last_activity_sec = _elapsed_sec
					if not _http.has_response():
						if status == HTTPClient.STATUS_CONNECTED:
							_fail_and_reset("EMPTY_RESPONSE", "Server closed without HTTP response")
						return
					_response_code = _http.get_response_code()
					var resp_headers := _http.get_response_headers_as_dictionary()
					var content_type := _get_header_ci(resp_headers, "content-type").to_lower()
					_is_sse_response = "text/event-stream" in content_type
					_phase = Phase.READING_BODY
					_drain_body_chunks()
					if _phase != Phase.IDLE and _http.get_status() != HTTPClient.STATUS_BODY:
						_finalize_response()
				_:
					_fail_and_reset("REQUEST_ABORTED", "Connection lost while waiting for headers (status=%d)" % status)

		Phase.READING_BODY:
			_drain_body_chunks()
			if _phase == Phase.IDLE:
				return
			status = _http.get_status()
			if status != HTTPClient.STATUS_BODY:
				_finalize_response()


func _drain_body_chunks() -> void:
	while _http.get_status() == HTTPClient.STATUS_BODY:
		var chunk := _http.read_response_body_chunk()
		if chunk.is_empty():
			break
		_last_activity_sec = _elapsed_sec
		_raw_buffer.append_array(chunk)
		if _is_sse_response and _response_code >= 200 and _response_code < 300:
			_consume_sse_lines()
			if _phase == Phase.IDLE:
				return
			if _stream_done:
				_finalize_response()
				return


func _consume_sse_lines() -> void:
	while true:
		var nl_pos := _raw_buffer.find(10) # '\n'
		if nl_pos == -1:
			break
		var line_bytes := _raw_buffer.slice(0, nl_pos)
		_raw_buffer = _raw_buffer.slice(nl_pos + 1)
		var line := line_bytes.get_string_from_utf8().strip_edges()
		if line.is_empty() or line.begins_with(":"):
			continue
		if not line.begins_with("data:"):
			continue
		var data_str := line.substr(5).strip_edges()
		if data_str == "[DONE]":
			_stream_done = true
			return
		var parsed: Variant = JSON.parse_string(data_str)
		if parsed is Dictionary:
			var inline_err := _extract_error_message(parsed)
			if not inline_err.is_empty():
				_fail_and_reset("SSE_ERROR", inline_err.left(240))
				return
			var token := _extract_delta_token(parsed)
			if not token.is_empty():
				_accumulated_text += token
				token_received.emit(token)


func _finalize_response() -> void:
	if _is_sse_response and _response_code >= 200 and _response_code < 300:
		if not _raw_buffer.is_empty():
			_raw_buffer.append(10)
			_consume_sse_lines()
			if _phase == Phase.IDLE:
				return
		if not _stream_done and _accumulated_text.is_empty():
			_fail_and_reset("PREMATURE_EOF", "SSE stream closed before receiving any data or [DONE]")
			return
		var full := _accumulated_text
		_reset_idle()
		completed.emit(full)
		return

	var body_text := _raw_buffer.get_string_from_utf8()
	if _response_code < 200 or _response_code >= 300:
		_fail_and_reset("HTTP_%d" % _response_code, "Server returned HTTP %d: %s" % [_response_code, body_text.left(240)])
		return

	var parsed: Variant = JSON.parse_string(body_text)
	if parsed is Dictionary:
		var body_err := _extract_error_message(parsed)
		if not body_err.is_empty():
			_fail_and_reset("API_ERROR", body_err.left(240))
			return
		var content := _extract_non_stream_content(parsed)
		if not content.is_empty():
			_accumulated_text = content
			token_received.emit(content)
		var full := _accumulated_text
		_reset_idle()
		completed.emit(full)
		return

	_fail_and_reset("PARSE_ERROR", "Unexpected response body: " + body_text.left(240))


func _fail_and_reset(code: String, message: String) -> void:
	_reset_idle()
	failed.emit(code, message)


func _reset_idle() -> void:
	_http.close()
	_phase = Phase.IDLE
	_raw_buffer = PackedByteArray()
	_stream_done = false
	set_process(false)


static func _extract_error_message(payload: Dictionary) -> String:
	if not payload.has("error"):
		return ""
	var err_val: Variant = payload.get("error", null)
	if err_val == null or (err_val is bool and not err_val):
		return ""
	if err_val is Dictionary:
		var msg := str(err_val.get("message", "")).strip_edges()
		var raw_code: Variant = err_val.get("code", err_val.get("type", ""))
		var code_part := ""
		if raw_code is float and is_equal_approx(raw_code, round(raw_code)):
			code_part = str(int(raw_code))
		elif raw_code != null:
			code_part = str(raw_code).strip_edges()
		if not msg.is_empty() and not code_part.is_empty():
			return "%s: %s" % [code_part, msg]
		if not msg.is_empty():
			return msg
		if not code_part.is_empty():
			return code_part
		return JSON.stringify(err_val)
	return str(err_val).strip_edges()


static func _extract_delta_token(payload: Dictionary) -> String:
	var choices: Variant = payload.get("choices", null)
	if choices is Array and not choices.is_empty():
		var first: Variant = choices[0]
		if first is Dictionary:
			var delta: Variant = first.get("delta", null)
			if delta is Dictionary:
				var content: Variant = delta.get("content", null)
				if content is String:
					return content
			var msg: Variant = first.get("message", null)
			if msg is Dictionary and msg.get("content", null) is String:
				return msg["content"]
	return ""


static func _extract_non_stream_content(payload: Dictionary) -> String:
	var choices: Variant = payload.get("choices", null)
	if choices is Array and not choices.is_empty():
		var first: Variant = choices[0]
		if first is Dictionary:
			var msg: Variant = first.get("message", null)
			if msg is Dictionary and msg.get("content", null) is String:
				return msg["content"]
			var text_val: Variant = first.get("text", null)
			if text_val is String:
				return text_val
	return ""


static func _get_header_ci(headers: Dictionary, target_lower: String) -> String:
	for key in headers.keys():
		if str(key).to_lower() == target_lower:
			return str(headers[key])
	return ""


static func parse_url(base_url: String, append_path: String = "") -> Dictionary:
	var raw := base_url.strip_edges()
	if raw.is_empty():
		return {}

	var use_tls := false
	var rest := raw
	if rest.begins_with("https://"):
		use_tls = true
		rest = rest.substr(8)
	elif rest.begins_with("http://"):
		rest = rest.substr(7)
	else:
		return {}

	var slash_idx := rest.find("/")
	var authority := rest if slash_idx == -1 else rest.substr(0, slash_idx)
	var base_path := "" if slash_idx == -1 else rest.substr(slash_idx).trim_suffix("/")
	if authority.is_empty():
		return {}

	var host := authority
	var port := 443 if use_tls else 80
	if authority.begins_with("["):
		var close_bracket := authority.find("]")
		if close_bracket == -1:
			return {}
		host = authority.substr(1, close_bracket - 1)
		var after := authority.substr(close_bracket + 1)
		if not after.is_empty():
			if not after.begins_with(":"):
				return {}
			var port_str := after.substr(1)
			if not port_str.is_valid_int():
				return {}
			port = port_str.to_int()
	else:
		var colon_idx := authority.rfind(":")
		if colon_idx != -1:
			host = authority.substr(0, colon_idx)
			var port_str := authority.substr(colon_idx + 1)
			if not port_str.is_valid_int():
				return {}
			port = port_str.to_int()
	if host.is_empty() or port <= 0 or port > 65535:
		return {}

	var full_path := base_path
	if not append_path.is_empty():
		var suffix := append_path if append_path.begins_with("/") else "/" + append_path
		if full_path.ends_with("/v1/chat/completions"):
			full_path = full_path.substr(0, full_path.length() - "/chat/completions".length())
		if full_path.ends_with("/chat/completions"):
			var prefix := full_path.substr(0, full_path.length() - "/chat/completions".length())
			if suffix.ends_with("/chat/completions"):
				full_path = full_path
			elif suffix.ends_with("/models"):
				full_path = prefix + "/models"
			elif suffix == "/health":
				full_path = prefix + "/health"
			else:
				full_path = prefix + suffix
		else:
			if full_path.ends_with("/v1") and suffix.begins_with("/v1/"):
				suffix = suffix.substr(3)
			full_path += suffix
	if full_path.is_empty():
		full_path = "/"

	return {
		"host": host,
		"port": port,
		"tls": use_tls,
		"path": full_path,
	}

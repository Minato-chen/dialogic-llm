@tool
class_name DialogicLLMStreamProtocolParser
extends RefCounted

signal header_parsed(action: String, portrait: String)
signal body_chunk(text: String)

enum State {
	PARSING_HEADER,
	STREAMING_BODY,
}

const MAX_HEADER_BUFFER_CHARS := 64

var state: State = State.PARSING_HEADER
var action: String = "CONTINUE"
var portrait: String = ""
var accumulated_body: String = ""

var _header_buffer: String = ""
var _in_think_block: bool = false
var _think_tail_buffer: String = ""
var _trim_leading_body_ws: bool = false
var _header_regex: RegEx


func _init() -> void:
	_header_regex = RegEx.new()
	_header_regex.compile("^\\[\\s*(CONTINUE|END)\\s*(?:\\|\\s*([^\\]\\r\\n]*))?\\]$")


func reset() -> void:
	state = State.PARSING_HEADER
	action = "CONTINUE"
	portrait = ""
	accumulated_body = ""
	_header_buffer = ""
	_in_think_block = false
	_think_tail_buffer = ""
	_trim_leading_body_ws = false


func feed(delta: String) -> void:
	if delta.is_empty():
		return
	var filtered := _strip_think_tags(delta)
	if filtered.is_empty():
		return

	if state == State.STREAMING_BODY:
		_emit_body(filtered)
		return

	_header_buffer += filtered
	_header_buffer = _lstrip_ws(_header_buffer)
	if _header_buffer.is_empty():
		return

	if not _header_buffer.begins_with("["):
		state = State.STREAMING_BODY
		header_parsed.emit(action, portrait)
		var passthrough := _header_buffer
		_header_buffer = ""
		_emit_body(passthrough)
		return

	var nl_idx := _header_buffer.find("\n")
	var close_idx := _header_buffer.find("]")
	if close_idx != -1 and (nl_idx == -1 or close_idx < nl_idx):
		var tag_part := _header_buffer.substr(0, close_idx + 1)
		var remainder := _header_buffer.substr(close_idx + 1)
		var m := _header_regex.search(tag_part)
		if m != null:
			action = m.get_string(1).to_upper()
			portrait = m.get_string(2).strip_edges()
			state = State.STREAMING_BODY
			_trim_leading_body_ws = true
			header_parsed.emit(action, portrait)
			_header_buffer = ""
			if not remainder.is_empty():
				_emit_body(remainder)
		else:
			# Bracketed text that is not a protocol header (e.g. "[轻叹一声] ...").
			state = State.STREAMING_BODY
			header_parsed.emit(action, portrait)
			var fallback_text := _header_buffer
			_header_buffer = ""
			_emit_body(fallback_text)
		return

	if nl_idx != -1 or _header_buffer.length() > MAX_HEADER_BUFFER_CHARS:
		# Guard against stalling when a line starts with '[' but is not a valid protocol header.
		state = State.STREAMING_BODY
		header_parsed.emit(action, portrait)
		var fallback := _header_buffer
		_header_buffer = ""
		_emit_body(fallback)


func flush() -> void:
	if not _think_tail_buffer.is_empty() and not _in_think_block:
		var leftover := _think_tail_buffer
		_think_tail_buffer = ""
		if state == State.STREAMING_BODY:
			_emit_body(leftover)
		else:
			_header_buffer += leftover

	if state == State.PARSING_HEADER:
		_header_buffer = _lstrip_ws(_header_buffer)
		var close_idx := _header_buffer.find("]")
		if _header_buffer.begins_with("[") and close_idx != -1:
			var tag_part := _header_buffer.substr(0, close_idx + 1)
			var remainder := _header_buffer.substr(close_idx + 1)
			var m := _header_regex.search(tag_part)
			if m != null:
				action = m.get_string(1).to_upper()
				portrait = m.get_string(2).strip_edges()
				state = State.STREAMING_BODY
				_trim_leading_body_ws = true
				header_parsed.emit(action, portrait)
				_header_buffer = ""
				if not remainder.is_empty():
					_emit_body(remainder)
				return

		state = State.STREAMING_BODY
		header_parsed.emit(action, portrait)
		var text := _header_buffer
		_header_buffer = ""
		if not text.is_empty():
			_emit_body(text)


func should_end_conversation() -> bool:
	return action == "END"


func _emit_body(chunk: String) -> void:
	if _trim_leading_body_ws:
		chunk = _lstrip_ws(chunk)
		if chunk.is_empty():
			return
		_trim_leading_body_ws = false
	if chunk.is_empty():
		return
	accumulated_body += chunk
	body_chunk.emit(chunk)


func _strip_think_tags(chunk: String) -> String:
	var text := _think_tail_buffer + chunk
	_think_tail_buffer = ""
	var out := ""

	while not text.is_empty():
		if _in_think_block:
			var close_idx := text.findn("</think>")
			if close_idx != -1:
				text = text.substr(close_idx + 8)
				_in_think_block = false
			else:
				if text.length() >= 7:
					_think_tail_buffer = text.substr(text.length() - 7)
				else:
					_think_tail_buffer = text
				break
		else:
			var open_idx := text.findn("<think>")
			var stray_close_idx := text.findn("</think>")
			if stray_close_idx != -1 and (open_idx == -1 or stray_close_idx < open_idx):
				# Some chat templates prefill "<think>\n" on the prompt side so only "</think>"
				# appears in the completion stream; discard everything emitted before it.
				out = ""
				state = State.PARSING_HEADER
				action = "CONTINUE"
				portrait = ""
				accumulated_body = ""
				_header_buffer = ""
				_trim_leading_body_ws = false
				text = text.substr(stray_close_idx + 8)
				continue
			if open_idx != -1:
				out += text.substr(0, open_idx)
				text = text.substr(open_idx + 7)
				_in_think_block = true
			else:
				# Hold back a potential partial "<think>" or "</think>" prefix at chunk boundary.
				var partial_len := maxi(
					_partial_tag_suffix_len(text, "<think>"),
					_partial_tag_suffix_len(text, "</think>")
				)
				if partial_len > 0:
					out += text.substr(0, text.length() - partial_len)
					_think_tail_buffer = text.substr(text.length() - partial_len)
				else:
					out += text
				break

	return out


static func _lstrip_ws(text: String) -> String:
	var idx := 0
	var length := text.length()
	while idx < length:
		var code := text.unicode_at(idx)
		if code == 32 or code == 9 or code == 10 or code == 13 or code == 0xFEFF:
			idx += 1
		else:
			break
	return text if idx == 0 else text.substr(idx)


static func _partial_tag_suffix_len(text: String, tag: String) -> int:
	var lower_text := text.to_lower()
	var lower_tag := tag.to_lower()
	var max_check := mini(lower_text.length(), lower_tag.length() - 1)
	for length in range(max_check, 0, -1):
		if lower_text.ends_with(lower_tag.substr(0, length)):
			return length
	return 0

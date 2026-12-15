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
var _header_regex: RegEx


func _init() -> void:
	_header_regex = RegEx.new()
	_header_regex.compile("^\\s*\\[\\s*(CONTINUE|END)\\s*(?:\\|\\s*([^\\]\\r\\n]*))?\\]\\s*$")


func reset() -> void:
	state = State.PARSING_HEADER
	action = "CONTINUE"
	portrait = ""
	accumulated_body = ""
	_header_buffer = ""
	_in_think_block = false
	_think_tail_buffer = ""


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

	var nl_idx := _header_buffer.find("\n")
	if nl_idx != -1:
		var first_line := _header_buffer.substr(0, nl_idx).strip_edges()
		var remainder := _header_buffer.substr(nl_idx + 1)
		var m := _header_regex.search(first_line)
		if m != null:
			action = m.get_string(1).to_upper()
			portrait = m.get_string(2).strip_edges()
			state = State.STREAMING_BODY
			header_parsed.emit(action, portrait)
			_header_buffer = ""
			if not remainder.is_empty():
				_emit_body(remainder)
		else:
			# Fallback for backends that ignore grammar or omit the protocol header
			state = State.STREAMING_BODY
			header_parsed.emit(action, portrait)
			var fallback_text := _header_buffer
			_header_buffer = ""
			_emit_body(fallback_text)
		return

	# Guard against stalling when a backend does not emit a protocol header line
	if _header_buffer.length() > MAX_HEADER_BUFFER_CHARS:
		state = State.STREAMING_BODY
		header_parsed.emit(action, portrait)
		var passthrough := _header_buffer
		_header_buffer = ""
		_emit_body(passthrough)


func flush() -> void:
	if not _think_tail_buffer.is_empty() and not _in_think_block:
		var leftover := _think_tail_buffer
		_think_tail_buffer = ""
		if state == State.STREAMING_BODY:
			_emit_body(leftover)
		else:
			_header_buffer += leftover

	if state == State.PARSING_HEADER:
		state = State.STREAMING_BODY
		var trimmed := _header_buffer.strip_edges()
		var m := _header_regex.search(trimmed)
		if m != null:
			action = m.get_string(1).to_upper()
			portrait = m.get_string(2).strip_edges()
			header_parsed.emit(action, portrait)
			_header_buffer = ""
		else:
			header_parsed.emit(action, portrait)
			var text := _header_buffer
			_header_buffer = ""
			if not text.is_empty():
				_emit_body(text)


func should_end_conversation() -> bool:
	return action == "END"


func _emit_body(chunk: String) -> void:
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
			var close_idx := text.find("</think>")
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
			var open_idx := text.find("<think>")
			if open_idx != -1:
				out += text.substr(0, open_idx)
				text = text.substr(open_idx + 7)
				_in_think_block = true
			else:
				# Hold back a potential partial "<think>" prefix at chunk boundary
				var partial_len := _partial_tag_suffix_len(text, "<think>")
				if partial_len > 0:
					out += text.substr(0, text.length() - partial_len)
					_think_tail_buffer = text.substr(text.length() - partial_len)
				else:
					out += text
				break

	return out


static func _partial_tag_suffix_len(text: String, tag: String) -> int:
	var max_check := mini(text.length(), tag.length() - 1)
	for length in range(max_check, 0, -1):
		if text.ends_with(tag.substr(0, length)):
			return length
	return 0

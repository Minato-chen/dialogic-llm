@tool
class_name DialogicLLamaProcessManager
extends Node

signal state_changed(new_state: int, detail: String)

enum ServerState {
	DISABLED,
	STARTING,
	READY,
	DEGRADED,
}

# Legacy shared record; scanned for cleanup after upgrading to per-manager records.
const RUNTIME_STATE_PATH := "user://dialogic_llm/runtime.json"
const HEALTH_POLL_INTERVAL_SEC := 0.35
const PROBE_TIMEOUT_SEC := 2.0

var state: ServerState = ServerState.DISABLED
var last_error: String = ""
var active_base_url: String = ""
var active_api_key: String = ""

var _config: DialogicLLMConfig = null
var _pid: int = -1
var _port: int = 0
var _runtime_owner_id: String = ""
var _using_cpu_fallback: bool = false
var _restart_attempts: int = 0

var _startup_elapsed: float = 0.0
var _poll_cooldown: float = 0.0
var _probe_http: HTTPClient = null
var _probe_phase: int = 0 # 0=idle, 1=connecting, 2=requesting
var _probe_elapsed: float = 0.0
var _probe_path: String = "/health"
var _probe_host: String = "127.0.0.1"
var _probe_port: int = 8080
var _probe_tls: bool = false


func _ready() -> void:
	_ensure_runtime_owner_id()
	set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		stop_server()


func _exit_tree() -> void:
	stop_server()


func is_ready() -> bool:
	if state != ServerState.READY:
		return false
	if _config and _config.backend_mode == DialogicLLMConfig.BACKEND_MANAGED:
		if _pid <= 0 or not OS.is_process_running(_pid):
			_set_state(ServerState.DEGRADED, "llama-server process exited unexpectedly")
			return false
	return true


func start_server(config: DialogicLLMConfig) -> void:
	stop_server()
	_cleanup_stale_process_if_verified()
	_config = config
	_using_cpu_fallback = false
	_restart_attempts = 0
	last_error = ""

	if _config == null or not _config.enabled:
		_set_state(ServerState.DISABLED, "LLM disabled")
		return

	if _config.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL:
		_start_external_probe()
	else:
		_launch_managed_process(_config.gpu_layers)


func stop_server() -> void:
	_reset_probe()
	set_process(false)
	var stopped_pid := _pid
	var stopped_port := _port
	if _pid > 0:
		if OS.is_process_running(_pid):
			OS.kill(_pid)
		_pid = -1
	_clear_runtime_file_if_owned(stopped_pid, stopped_port)
	_port = 0
	active_base_url = ""
	active_api_key = ""
	if state != ServerState.DISABLED:
		_set_state(ServerState.DISABLED, "Server stopped")


func report_runtime_failure(reason: String, error_code: String = "") -> void:
	if state == ServerState.DISABLED:
		return
	var is_transient := _is_transient_request_error(error_code)
	if _config and _config.backend_mode == DialogicLLMConfig.BACKEND_MANAGED:
		if _pid <= 0 or not OS.is_process_running(_pid):
			if _restart_attempts < 1:
				_restart_attempts += 1
				var next_gpu_layers := 0 if _config.gpu_layers > 0 else _config.gpu_layers
				_using_cpu_fallback = next_gpu_layers == 0
				_launch_managed_process(next_gpu_layers)
				return
			_cleanup_dead_or_degraded_managed_process()
			_set_state(ServerState.DEGRADED, "llama-server crashed: " + reason)
			return
		if is_transient:
			# Managed server is still alive; keep READY so subsequent chats recover instead of stranding a zombie process.
			last_error = reason
			return
		_cleanup_dead_or_degraded_managed_process()
		_set_state(ServerState.DEGRADED, reason)
		return

	if is_transient and state == ServerState.READY:
		last_error = reason
		return
	_set_state(ServerState.DEGRADED, reason)


func _cleanup_dead_or_degraded_managed_process() -> void:
	var old_pid := _pid
	var old_port := _port
	if _pid > 0:
		if OS.is_process_running(_pid):
			OS.kill(_pid)
		_pid = -1
	_clear_runtime_file_if_owned(old_pid, old_port)
	_port = 0


static func _is_transient_request_error(error_code: String) -> bool:
	return error_code in [
		"TIMEOUT",
		"PREMATURE_EOF",
		"SSE_ERROR",
		"API_ERROR",
		"HTTP_429",
		"HTTP_500",
		"HTTP_502",
		"HTTP_503",
		"HTTP_504",
	]


func _start_external_probe() -> void:
	var parsed := DialogicLLamaHttpClient.parse_url(_config.external_base_url, "/health")
	if parsed.is_empty():
		_set_state(ServerState.DEGRADED, "Invalid external_base_url: " + _config.external_base_url)
		return

	active_base_url = _config.external_base_url.strip_edges().trim_suffix("/")
	active_api_key = _config.external_api_key.strip_edges()
	_probe_host = parsed["host"]
	_probe_port = parsed["port"]
	_probe_tls = parsed["tls"]
	_probe_path = parsed["path"]
	_startup_elapsed = 0.0
	_poll_cooldown = 0.0
	_set_state(ServerState.STARTING, "Probing external LLM server: " + active_base_url)
	set_process(true)


func _launch_managed_process(gpu_layers: int) -> void:
	var bin_path := DialogicLLMConfig.discover_llama_server_binary(_config.server_binary_path)
	if bin_path.is_empty():
		_set_state(ServerState.DEGRADED, "llama-server binary not found")
		return

	var model_abs := DialogicLLMConfig.discover_model_path(_config.model_path)
	if model_abs.is_empty():
		_set_state(ServerState.DEGRADED, "GGUF model file not found: " + _config.model_path)
		return

	_ensure_executable_permission(bin_path)

	_port = _find_free_local_port()
	if _port <= 0:
		_set_state(ServerState.DEGRADED, "Failed to allocate local TCP port")
		return

	active_api_key = _generate_ephemeral_api_key()
	active_base_url = "http://127.0.0.1:%d" % _port

	var args := PackedStringArray([
		"--model", model_abs,
		"--host", "127.0.0.1",
		"--port", str(_port),
		"--api-key", active_api_key,
		"--ctx-size", str(maxi(_config.ctx_size, 512)),
		"--gpu-layers", str(maxi(gpu_layers, 0)),
		"--parallel", "1",
	])

	_pid = OS.create_process(bin_path, args, false)
	if _pid <= 0:
		_set_state(ServerState.DEGRADED, "OS.create_process failed for: " + bin_path)
		return

	_write_runtime_file(_pid, _port)
	_probe_host = "127.0.0.1"
	_probe_port = _port
	_probe_tls = false
	_probe_path = "/health"
	_startup_elapsed = 0.0
	_poll_cooldown = 0.15

	var mode_label := "CPU fallback" if gpu_layers == 0 else "GPU layers=%d" % gpu_layers
	_set_state(ServerState.STARTING, "Starting llama-server (%s, port %d)" % [mode_label, _port])
	set_process(true)


func _process(delta: float) -> void:
	if state != ServerState.STARTING:
		set_process(false)
		return

	_startup_elapsed += delta
	var timeout_limit := _config.startup_timeout_sec if _config else 30.0
	if _config and _config.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL:
		timeout_limit = minf(timeout_limit, 6.0)

	if _config and _config.backend_mode == DialogicLLMConfig.BACKEND_MANAGED:
		if _pid <= 0 or not OS.is_process_running(_pid):
			_handle_startup_failure("llama-server exited during startup", true)
			return

	if _startup_elapsed > timeout_limit:
		_handle_startup_failure("Server startup health check timed out")
		return

	if _probe_phase == 0:
		_poll_cooldown -= delta
		if _poll_cooldown <= 0.0:
			_begin_health_probe()
		return

	_step_health_probe(delta)


func _begin_health_probe() -> void:
	_probe_http = HTTPClient.new()
	var tls_opts: TLSOptions = TLSOptions.client() if _probe_tls else null
	var err := _probe_http.connect_to_host(_probe_host, _probe_port, tls_opts)
	if err != OK:
		_reset_probe()
		_poll_cooldown = HEALTH_POLL_INTERVAL_SEC
		return
	_probe_phase = 1
	_probe_elapsed = 0.0


func _step_health_probe(delta: float) -> void:
	_probe_elapsed += delta
	if _probe_elapsed > PROBE_TIMEOUT_SEC:
		_reset_probe()
		_poll_cooldown = HEALTH_POLL_INTERVAL_SEC
		return

	if _probe_http.poll() != OK:
		_reset_probe()
		_poll_cooldown = HEALTH_POLL_INTERVAL_SEC
		return

	var status := _probe_http.get_status()
	if _probe_phase == 1:
		if status == HTTPClient.STATUS_CONNECTED:
			var probe_headers := PackedStringArray(["Connection: close"])
			if not active_api_key.is_empty():
				probe_headers.append("Authorization: Bearer " + active_api_key)
			var req_err := _probe_http.request(HTTPClient.METHOD_GET, _probe_path, probe_headers)
			if req_err != OK:
				_reset_probe()
				_poll_cooldown = HEALTH_POLL_INTERVAL_SEC
				return
			_probe_phase = 2
		elif status != HTTPClient.STATUS_CONNECTING and status != HTTPClient.STATUS_RESOLVING:
			_reset_probe()
			_poll_cooldown = HEALTH_POLL_INTERVAL_SEC
	elif _probe_phase == 2:
		if status == HTTPClient.STATUS_REQUESTING:
			return
		if _probe_http.has_response():
			var code := _probe_http.get_response_code()
			_reset_probe()
			if code == 200:
				set_process(false)
				_set_state(ServerState.READY, "LLM server ready at " + active_base_url)
				return
			if code == 401 and _config and _config.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL:
				set_process(false)
				_set_state(ServerState.DEGRADED, "External LLM authentication failed (HTTP 401: check API key)")
				return
			# 503 means llama-server is still loading the GGUF model; keep polling.
			# External OpenAI-compatible servers/proxies often return 400/403/404/405 on .../health; fall back to /v1/models.
			if (code == 400 or code == 403 or code == 404 or code == 405) and _config and _config.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL and _probe_path.ends_with("/health"):
				var fallback := DialogicLLamaHttpClient.parse_url(_config.external_base_url, "/v1/models")
				if not fallback.is_empty() and fallback["path"] != _probe_path:
					_probe_path = fallback["path"]
					_poll_cooldown = 0.05
					return
			# Some external cloud proxies disable /v1/models (403/404) while /v1/chat/completions works.
			# Keep 401 strictly failing so invalid API keys still degrade cleanly.
			if (code == 403 or code == 404) and _config and _config.backend_mode == DialogicLLMConfig.BACKEND_EXTERNAL and _probe_path.ends_with("/models"):
				set_process(false)
				_set_state(ServerState.READY, "LLM server reachable at %s (models probe HTTP %d)" % [active_base_url, code])
				return
			_poll_cooldown = HEALTH_POLL_INTERVAL_SEC
		else:
			_reset_probe()
			_poll_cooldown = HEALTH_POLL_INTERVAL_SEC


func _handle_startup_failure(reason: String, process_already_exited: bool = false) -> void:
	_reset_probe()
	var failed_pid := _pid
	var failed_port := _port
	if _pid > 0:
		if not process_already_exited and OS.is_process_running(_pid):
			OS.kill(_pid)
		_pid = -1
	_clear_runtime_file_if_owned(failed_pid, failed_port)

	if _config and _config.backend_mode == DialogicLLMConfig.BACKEND_MANAGED and not _using_cpu_fallback and _config.gpu_layers > 0:
		_using_cpu_fallback = true
		push_warning("[DialogicLLM] %s; retrying in CPU-only mode (--gpu-layers 0)." % reason)
		_launch_managed_process(0)
		return

	_port = 0
	set_process(false)
	_set_state(ServerState.DEGRADED, reason)


func _reset_probe() -> void:
	if _probe_http != null:
		_probe_http.close()
		_probe_http = null
	_probe_phase = 0
	_probe_elapsed = 0.0


func _set_state(new_state: ServerState, detail: String) -> void:
	state = new_state
	if new_state == ServerState.DEGRADED:
		last_error = detail
	elif new_state == ServerState.READY:
		last_error = ""
	state_changed.emit(new_state, detail)


func _cleanup_stale_process_if_verified() -> void:
	var runtime_dir := RUNTIME_STATE_PATH.get_base_dir()
	var state_paths: Array[String] = [RUNTIME_STATE_PATH, _get_runtime_state_path()]
	var directory := DirAccess.open(runtime_dir)
	if directory != null:
		for file_name in directory.get_files():
			if file_name.begins_with("runtime_") and file_name.ends_with(".json"):
				var path := runtime_dir.path_join(file_name)
				if not state_paths.has(path):
					state_paths.append(path)

	for path in state_paths:
		_cleanup_runtime_record_if_stale(path)


func _cleanup_runtime_record_if_stale(path: String) -> void:
	var contents := _read_runtime_file(path)
	if contents.is_empty():
		return

	var parsed: Variant = JSON.parse_string(contents)
	if not (parsed is Dictionary):
		_clear_runtime_file_if_contents_match(path, contents)
		return
	var stale_pid := int(parsed.get("pid", -1))
	var stale_port := int(parsed.get("port", 0))
	if stale_pid <= 0 or stale_port <= 0:
		_clear_runtime_file_if_contents_match(path, contents)
		return
	var owner_pid := int(parsed.get("owner_pid", -1))
	if owner_pid > 0 and _is_external_pid_running(owner_pid):
		return
	if stale_pid == OS.get_process_id():
		_clear_runtime_file_if_contents_match(path, contents)
		return
	if not _is_external_pid_running(stale_pid):
		_clear_runtime_file_if_contents_match(path, contents)
		return

	# Verify the recorded port still responds like a llama-server before killing to guard against OS PID reuse.
	# If the owner is dead and the port is no longer a llama-server, remove the stale record so it stops
	# wasting health-probe time on every future launch.
	if not _quick_verify_local_health(stale_port):
		_clear_runtime_file_if_contents_match(path, contents)
		return
	if not _runtime_file_matches_contents(path, contents):
		return
	if _terminate_external_pid(stale_pid):
		_clear_runtime_file_if_contents_match(path, contents)


func _quick_verify_local_health(port: int) -> bool:
	var http := HTTPClient.new()
	if http.connect_to_host("127.0.0.1", port) != OK:
		return false
	var deadline := Time.get_ticks_msec() + 400
	while Time.get_ticks_msec() < deadline:
		http.poll()
		var st := http.get_status()
		if st == HTTPClient.STATUS_CONNECTED:
			if http.request(HTTPClient.METHOD_GET, "/health", PackedStringArray(["Connection: close"])) != OK:
				http.close()
				return false
			break
		elif st != HTTPClient.STATUS_CONNECTING and st != HTTPClient.STATUS_RESOLVING:
			http.close()
			return false
		OS.delay_msec(10)

	while Time.get_ticks_msec() < deadline:
		http.poll()
		var st := http.get_status()
		if st == HTTPClient.STATUS_BODY or st == HTTPClient.STATUS_CONNECTED:
			if http.has_response():
				var code := http.get_response_code()
				http.close()
				return code == 200 or code == 503
		elif st != HTTPClient.STATUS_REQUESTING:
			break
		OS.delay_msec(10)
	http.close()
	return false


func _write_runtime_file(pid: int, port: int) -> void:
	_ensure_runtime_owner_id()
	var runtime_path := _get_runtime_state_path()
	var dir_path := runtime_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir_path):
		DirAccess.make_dir_recursive_absolute(dir_path)
	var file := FileAccess.open(runtime_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({
			"pid": pid,
			"port": port,
			"owner_pid": OS.get_process_id(),
			"owner_id": _runtime_owner_id,
			"started_at": Time.get_unix_time_from_system(),
		}))
		file.close()


func _clear_runtime_file_if_owned(pid: int, port: int) -> void:
	_ensure_runtime_owner_id()
	if pid <= 0 or port <= 0 or _runtime_owner_id.is_empty():
		return
	var runtime_path := _get_runtime_state_path()
	var contents := _read_runtime_file(runtime_path)
	if contents.is_empty():
		return
	var parsed: Variant = JSON.parse_string(contents)
	if not (parsed is Dictionary):
		return
	if int(parsed.get("pid", -1)) != pid or int(parsed.get("port", 0)) != port:
		return
	if str(parsed.get("owner_id", "")) != _runtime_owner_id:
		return
	_clear_runtime_file_if_contents_match(runtime_path, contents)


func _clear_runtime_file_if_contents_match(path: String, expected_contents: String) -> void:
	if not _runtime_file_matches_contents(path, expected_contents):
		return
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _runtime_file_matches_contents(path: String, expected_contents: String) -> bool:
	var current_contents := _read_runtime_file(path)
	return not current_contents.is_empty() and current_contents == expected_contents


func _read_runtime_file(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var contents := file.get_as_text()
	file.close()
	return contents


func _get_runtime_state_path() -> String:
	_ensure_runtime_owner_id()
	return "%s/runtime_%s.json" % [RUNTIME_STATE_PATH.get_base_dir(), _runtime_owner_id]


func _ensure_runtime_owner_id() -> void:
	if _runtime_owner_id.is_empty():
		var crypto := Crypto.new()
		var random_part := crypto.generate_random_bytes(8).hex_encode()
		_runtime_owner_id = "%d-%d-%s" % [OS.get_process_id(), get_instance_id(), random_part]


static func _find_free_local_port() -> int:
	var tcp := TCPServer.new()
	if tcp.listen(0, "127.0.0.1") != OK:
		return -1
	var port := tcp.get_local_port()
	tcp.stop()
	return port


static func _generate_ephemeral_api_key() -> String:
	var crypto := Crypto.new()
	return "dlg-" + crypto.generate_random_bytes(16).hex_encode()


static func _is_external_pid_running(pid: int) -> bool:
	if pid <= 0:
		return false
	if pid == OS.get_process_id():
		return true
	match OS.get_name():
		"macOS", "Linux":
			return OS.execute("kill", PackedStringArray(["-0", str(pid)])) == 0
		"Windows":
			var out: Array = []
			var code := OS.execute("tasklist", PackedStringArray(["/FI", "PID eq %d" % pid, "/NH"]), out)
			return code == 0 and not out.is_empty() and str(pid) in str(out[0])
		_:
			return false


static func _terminate_external_pid(pid: int) -> bool:
	if pid <= 0:
		return false
	if OS.kill(pid) == OK:
		return true
	if OS.get_name() == "Windows":
		return OS.execute("taskkill", PackedStringArray(["/PID", str(pid), "/T", "/F"])) == 0
	return false


static func _ensure_executable_permission(bin_path: String) -> void:
	if OS.get_name() == "macOS" or OS.get_name() == "Linux":
		if OS.execute("test", PackedStringArray(["-x", bin_path])) != 0:
			OS.execute("chmod", PackedStringArray(["+x", bin_path]))

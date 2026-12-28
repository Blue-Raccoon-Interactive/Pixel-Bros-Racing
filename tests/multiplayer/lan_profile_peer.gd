extends "res://tests/multiplayer/lobby_peer.gd"
## Coleta dados da corrida em processos de teste, sem alterar a cena distribuída.

class MeasuredReplica extends "res://scripts/race/lan_kart_replica.gd":
	var collecting := false
	var high_water := 0
	var received: Array = []
	var frames: Array = []
	var _last_state: PackedFloat32Array
	var _last_host := 0
	var _last_arrival := 0

	func _init(kart: Kart, buffer_ms: int) -> void:
		super(kart, buffer_ms)

	func push(host_time: int, arrival_time: int, state: PackedFloat32Array) -> void:
		super(host_time, arrival_time, state)
		high_water = maxi(high_water, _samples.size())
		if not collecting:
			return
		if not _last_state.is_empty():
			var displacement := Vector2(state[0] - _last_state[0], state[1] - _last_state[1]).length()
			var delta_v := Vector2(state[3] - _last_state[3], state[4] - _last_state[4]).length()
			received.append([host_time - _last_host, arrival_time - _last_arrival, displacement,
				angle_difference(_last_state[2], state[2]), delta_v])
		_last_state = state
		_last_host = host_time
		_last_arrival = arrival_time

	func render(now: int, delta: float) -> void:
		var previous_time := _render_time
		super(now, delta)
		if not collecting:
			return
		# A linha de apresentação chegou ao último estado disponível.
		var exhausted: bool = _samples.is_empty() or _render_time == _samples.back().time
		frames.append([now, _kart.global_position.x, _kart.global_position.y, _kart.velocity.length(),
			exhausted, _render_time == previous_time])

	func restart() -> void:
		received.clear()
		frames.clear()
		_last_state = PackedFloat32Array()
		collecting = true


var _profile: Dictionary
var _camera_probe: Dictionary = {}
var _camera_ms := -1.0
var _trace := {}
var _tracing := false
var _trace_start := 0
var _trace_name := ""
var _monitor_clock: Array[int] = []
var _physics_ticks := 0
var _ended_at := 0


func _setup() -> void:
	var arguments := OS.get_cmdline_user_args()
	_profile = JSON.parse_string(FileAccess.get_file_as_string(arguments[2]))
	node_added.connect(_set_profile)
	physics_frame.connect(_count_physics_tick)
	scene_changed.connect(_record_menu_return)
	super()


func _set_profile(node: Node) -> void:
	if not node is LanRace:
		return
	for key: String in ["input_hz", "snapshot_hz", "local_buffer_ms", "remote_buffer_ms",
			"input_messages_per_second", "input_burst", "input_expiry_ms"]:
		if _profile.has(key):
			node.set(key, _profile[key])


func _poll_command() -> void:
	var filename := _directory.path_join("%s-bench-%d.json" % [_peer_label, _sequence + 1])
	if not FileAccess.file_exists(filename):
		super()
		return
	var command: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(filename))
	_sequence += 1
	var race := current_scene as LanRace
	match command.action:
		"watch":
			var camera := root.get_camera_2d()
			if _profile.get("smooth_client_camera", false) and race._local_peer != 1:
				camera.position_smoothing_enabled = true
				camera.position_smoothing_speed = 12.0
				camera.reset_smoothing()
			for peer: int in race._replicas:
				var local := peer == race._local_peer
				if not local and peer != 1 and not command.get("all_buffers", false):
					continue
				var original = race._replicas[peer]
				var buffer_ms := race.local_buffer_ms if local else race.remote_buffer_ms
				var measured := MeasuredReplica.new(race._karts[peer], buffer_ms)
				measured._samples = original._samples
				measured._render_time = original._render_time
				measured.high_water = measured._samples.size()
				race._replicas[peer] = measured
				if local or peer == 1:
					_trace["local" if local else "remote"] = measured
		"pulse":
			var camera := root.get_camera_2d()
			_camera_ms = -1.0
			_camera_probe = {"node": camera, "x": camera.get_screen_center_position().x, "started": Time.get_ticks_usec()}
			_drive({"pressed": ["accelerate"], "measure": true})
		"reset":
			_arrange_karts(command.poses)
			root.get_camera_2d().reset_smoothing()
		"trace_start":
			_monitor_clock.clear()
			_physics_ticks = 0
			_trace_start = Time.get_ticks_usec()
			_tracing = true
			for result: MeasuredReplica in _trace.values():
				result.restart()
		"trace_stop":
			_tracing = false
			var output := {"elapsed_us": Time.get_ticks_usec() - _trace_start,
				"physics_ticks": _physics_ticks, "frames": _monitor_clock, "karts": {}}
			for key: String in _trace:
				var result: MeasuredReplica = _trace[key]
				result.collecting = false
				output.karts[key] = {"received": result.received, "frames": result.frames}
			_trace_name = "%s-%d-trace.json" % [_peer_label, _sequence]
			var file := FileAccess.open(_directory.path_join(_trace_name), FileAccess.WRITE)
			file.store_string(JSON.stringify(output))
	_queue_report()


func _observe_race() -> void:
	if _tracing:
		_monitor_clock.append(Time.get_ticks_usec())
	if DisplayServer.get_name() == "headless":
		_measure_camera()
	super()


func _after_draw() -> void:
	_measure_camera()
	super()


func _measure_camera() -> void:
	if _camera_probe.is_empty() or not is_instance_valid(_camera_probe.node):
		return
	if _camera_probe.node.get_screen_center_position().x - _camera_probe.x >= 0.1:
		_camera_ms = (Time.get_ticks_usec() - int(_camera_probe.started)) / 1000.0
		_camera_probe.clear()
		_queue_report()


func _count_physics_tick() -> void:
	if _tracing:
		_physics_ticks += 1


func _on_ending(reason: String) -> void:
	var race := current_scene as LanRace
	if race != null:
		_ended_at = Time.get_ticks_usec()
		print("LAN_PROFILE_CLEANUP " + JSON.stringify([race._karts.size(), race._replicas.size(),
			race._remote_inputs.size()]))
	_trace.clear()
	_tracing = false
	super(reason)


func _record_menu_return() -> void:
	if _ended_at > 0 and current_scene.scene_file_path == "res://scenes/ui/multiplayer_menu.tscn":
		print("LAN_PROFILE_MENU_MS ", (Time.get_ticks_usec() - _ended_at) / 1000.0)
		_ended_at = 0


func _race_state(race: LanRace) -> Dictionary:
	var state: Dictionary = super(race)
	var camera := root.get_camera_2d()
	if camera != null:
		state["camera_x"] = camera.get_screen_center_position().x
		state["camera_smoothing"] = camera.position_smoothing_enabled
	state["camera_ms"] = _camera_ms
	state["trace"] = _trace_name
	state["rates"] = [race.input_hz, race.snapshot_hz, race.local_buffer_ms, race.remote_buffer_ms,
		race.input_messages_per_second, race.input_burst, race.input_expiry_ms]
	state["buffers"] = {}
	for peer: int in race._replicas:
		var measured := race._replicas[peer] as MeasuredReplica
		if measured != null:
			state.buffers[str(peer)] = [measured._samples.size(), measured.high_water]
	return state

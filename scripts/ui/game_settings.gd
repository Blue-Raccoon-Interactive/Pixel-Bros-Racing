extends Node

signal fullscreen_changed(enabled: bool)

const SETTINGS_PATH := "user://settings.cfg"
const AUDIO_BUSES := {&"music": &"Music", &"sfx": &"SFX"}
const SAVE_DELAY := 0.6
const LOCK_SUFFIX := ".write-lock"
const PROCESS_ABSENT := "absent"
const KeyboardBindings := preload("res://scripts/ui/race_keyboard_bindings.gd")
const KEY_HELD := -1

var keyboard := KeyboardBindings.new()
var camera_shake := true
var _blocked_keys: Dictionary[Key, int] = {}
var _path: String
var _volumes := {}
var _pending := ConfigFile.new()
var _save_timer := Timer.new()
var _last_save_error := OK
var _lock_marker := ""
var _lock_identity := ""
var _has_window := false
var _fullscreen := false
var _windowed_rect := Rect2i()
var _return_mode := DisplayServer.WINDOW_MODE_WINDOWED


func _init(path := SETTINGS_PATH) -> void:
	_path = ProjectSettings.globalize_path(path)
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	set_process_input(false)
	set_physics_process(false)
	_save_timer.one_shot = true
	_save_timer.timeout.connect(flush)
	add_child(_save_timer)

	var config := ConfigFile.new()
	var error := _load(config)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		push_warning("Opções: erro ao ler o arquivo de preferências (%s)." % error_string(error))

	var bindings := keyboard.resolve(config)
	for action in bindings:
		keyboard.apply(action, bindings[action])

	for key in AUDIO_BUSES:
		var index := AudioServer.get_bus_index(AUDIO_BUSES[key])
		var default_volume := db_to_linear(AudioServer.get_bus_volume_db(index)) if index >= 0 else 1.0
		var value: Variant = config.get_value("audio", key, default_volume)
		_volumes[key] = default_volume
		if (value is float or value is int) and is_finite(value) and value >= 0.0 and value <= 1.0:
			_volumes[key] = float(value)
			if index >= 0 and config.has_section_key("audio", key):
				_apply_volume(index, _volumes[key])

	var shake: Variant = config.get_value("video", "camera_shake", true)
	if shake is bool:
		camera_shake = shake
	_has_window = DisplayServer.get_name() != "headless"
	set_process(_has_window)
	if _has_window:
		_remember_window()
		var saved: Variant = config.get_value("video", "fullscreen", "")
		if saved is bool and not OS.has_feature("web"):
			_set_window_mode(saved)
		_fullscreen = _read_fullscreen()


func _process(_delta: float) -> void:
	_sync_fullscreen()
	_remember_window()


func _physics_process(_delta: float) -> void:
	var frame := Engine.get_physics_frames()
	for code in _blocked_keys.keys():
		var released_at := _blocked_keys[code]
		if released_at == KEY_HELD:
			# O Godot também pode limpar o estado da tecla ao perder o foco da janela.
			if not Input.is_key_pressed(code):
				_blocked_keys[code] = frame
		elif frame > released_at + 1:
			_blocked_keys.erase(code)
	if _blocked_keys.is_empty():
		set_process_input(false)
		set_physics_process(false)


func _input(event: InputEvent) -> void:
	if get_tree().paused or event is not InputEventKey or event.echo:
		return
	var code: Key = event.keycode
	if not _blocked_keys.has(code):
		return
	if event.pressed:
		if _blocked_keys[code] != KEY_HELD:
			_blocked_keys.erase(code)
	else:
		# Mantém o bloqueio por um quadro se a pressão no menu ainda estiver
		# registrada por is_action_just_pressed(), mas aceita uma nova pressão.
		_blocked_keys[code] = Engine.get_physics_frames()


func suppress_gameplay_key(code: Key) -> void:
	_blocked_keys[code] = KEY_HELD
	set_process_input(true)
	set_physics_process(true)


func suppress_held_gameplay_keys() -> void:
	var frame := Engine.get_physics_frames()
	for code in _blocked_keys:
		if not Input.is_key_pressed(code):
			_blocked_keys[code] = frame
	for action in KeyboardBindings.ACTIONS:
		for event in InputMap.action_get_events(action):
			if event is InputEventKey and Input.is_key_pressed(event.keycode):
				suppress_gameplay_key(event.keycode)


func is_keyboard_action_suppressed(action: StringName) -> bool:
	if _blocked_keys.is_empty():
		return false
	for event in InputMap.action_get_events(action):
		if event is InputEventKey and _blocked_keys.has(event.keycode):
			return true
	return false


func set_primary_key(action: StringName, code: Key) -> void:
	if keyboard.current[action] != code:
		keyboard.apply(action, code)
		_queue_save(KeyboardBindings.SECTION, action, code)


func restore_primary_keys() -> void:
	for action in keyboard.defaults:
		set_primary_key(action, keyboard.defaults[action])


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		flush()


func _exit_tree() -> void:
	flush()


func get_volume(key: StringName) -> float:
	return _volumes[key]


func set_volume(key: StringName, value: float) -> void:
	if is_equal_approx(get_volume(key), value):
		return
	_volumes[key] = value
	var index := AudioServer.get_bus_index(AUDIO_BUSES[key])
	if index >= 0:
		_apply_volume(index, value)
	_queue_save("audio", key, value)


func _apply_volume(index: int, value: float) -> void:
	AudioServer.set_bus_volume_db(index, linear_to_db(maxf(value, 0.0001)))
	AudioServer.set_bus_mute(index, is_zero_approx(value))


func is_fullscreen() -> bool:
	return _fullscreen


func set_camera_shake(enabled: bool) -> void:
	camera_shake = enabled
	_queue_save("video", "camera_shake", enabled)


func request_fullscreen(enabled: bool) -> void:
	if _has_window:
		_remember_window()
		_set_window_mode(enabled)
		_sync_fullscreen()


func _set_window_mode(fullscreen: bool) -> void:
	if fullscreen == _read_fullscreen():
		return
	if fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	else:
		DisplayServer.window_set_mode(_return_mode)
		if _return_mode == DisplayServer.WINDOW_MODE_WINDOWED and _windowed_rect.has_area():
			DisplayServer.window_set_size(_windowed_rect.size)
			DisplayServer.window_set_position(_windowed_rect.position)


func _read_fullscreen() -> bool:
	if OS.has_feature("web"):
		# A solicitação do navegador é assíncrona e pode ser recusada.
		var active: Variant = JavaScriptBridge.eval("Boolean(document.fullscreenElement)")
		return (active is bool or active is int) and bool(active)
	var mode := DisplayServer.window_get_mode()
	return mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


func _remember_window() -> void:
	if OS.has_feature("web"):
		return
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_WINDOWED:
		_windowed_rect = Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())
		_return_mode = mode
	elif mode == DisplayServer.WINDOW_MODE_MAXIMIZED:
		_return_mode = mode


func _sync_fullscreen() -> void:
	var actual := _read_fullscreen()
	if actual != _fullscreen:
		_fullscreen = actual
		_queue_save("video", "fullscreen", actual)
		fullscreen_changed.emit(actual)


func _queue_save(section: String, key: StringName, value: Variant) -> void:
	_pending.set_value(section, key, value)
	_save_timer.start(SAVE_DELAY)


func _load(config: ConfigFile) -> Error:
	var error := config.load(_path)
	if error == ERR_FILE_NOT_FOUND and FileAccess.file_exists(_path + ".bak"):
		return config.load(_path + ".bak")
	return error


func flush() -> void:
	if _pending.get_sections().is_empty():
		return

	var error: Error
	if OS.has_feature("web"):
		# O sistema de arquivos em memória do Godot Web pertence à página.
		error = _save_pending()
	else:
		var lock := _path + LOCK_SUFFIX
		error = _acquire_lock(lock)
		if error == OK:
			error = _save_pending()
			DirAccess.remove_absolute(lock.path_join(_lock_marker))
			DirAccess.remove_absolute(lock)

	if error == OK:
		_pending.clear()
		_save_timer.stop()
	else:
		if error != _last_save_error:
			push_warning("Opções: preferências ainda não gravadas (%s)." % error_string(error))
		if _save_timer.is_inside_tree():
			_save_timer.start(SAVE_DELAY)
	_last_save_error = error


func _acquire_lock(lock: String) -> Error:
	if _lock_marker.is_empty():
		var pid := OS.get_process_id()
		_lock_identity = _process_identity(pid)
		if _lock_identity.is_empty() or _lock_identity == PROCESS_ABSENT:
			return ERR_UNAVAILABLE
		_lock_marker = "owner-%d-%s" % [pid, Crypto.new().generate_random_bytes(16).hex_encode()]

	# Publica o diretório com o marcador já escrito, em uma única operação.
	var candidate := "%s.%s.pending" % [lock, _lock_marker]
	var error := DirAccess.make_dir_absolute(candidate)
	if error != OK:
		return error
	var marker_path := candidate.path_join(_lock_marker)
	var marker := FileAccess.open(marker_path, FileAccess.WRITE)
	if marker == null:
		error = FileAccess.get_open_error()
	else:
		marker.store_string(_lock_identity)
		error = marker.get_error()
		marker.close()
		if error == OK and FileAccess.get_file_as_string(marker_path) != _lock_identity:
			error = ERR_FILE_CANT_WRITE
		if error == OK:
			error = DirAccess.rename_absolute(candidate, lock)
			if error != OK and DirAccess.dir_exists_absolute(lock):
				if _recover_lock(lock):
					error = DirAccess.rename_absolute(candidate, lock)
				if error != OK and DirAccess.dir_exists_absolute(lock):
					error = ERR_BUSY
	if error != OK:
		DirAccess.remove_absolute(marker_path)
		DirAccess.remove_absolute(candidate)
	return error


func _recover_lock(lock: String) -> bool:
	var files := DirAccess.get_files_at(lock)
	if files.is_empty():
		# Um diretório sem marcador só fica visível durante a liberação.
		return DirAccess.remove_absolute(lock) == OK or not DirAccess.dir_exists_absolute(lock)
	if files.size() != 1:
		return false
	var parts := files[0].split("-", false)
	if parts.size() != 3 or parts[0] != "owner" or not parts[1].is_valid_int():
		return false
	var pid := parts[1].to_int()
	if pid <= 0:
		return false
	var marker_path := lock.path_join(files[0])
	var recorded := FileAccess.get_file_as_string(marker_path)
	if recorded.is_empty():
		return false
	var current := _process_identity(pid)
	if current.is_empty() or current == recorded:
		return false
	# Remove somente o marcador inspecionado. Um novo proprietário publica outro nome.
	DirAccess.remove_absolute(marker_path)
	return DirAccess.remove_absolute(lock) == OK or not DirAccess.dir_exists_absolute(lock)


func _process_identity(pid: int) -> String:
	var output := []
	match OS.get_name():
		"Windows":
			var powershell := OS.get_environment("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
			var command := """
try {
	$process = Get-Process -Id %d -ErrorAction Stop
	$process.StartTime.ToFileTimeUtc()
} catch {
	if ($_.FullyQualifiedErrorId -like 'NoProcessFoundForGivenId,*') { 'absent' }
}
""" % pid
			if OS.execute(powershell, ["-NoProfile", "-NonInteractive", "-Command", command], output) == 0 and not output.is_empty():
				var result := str(output[0]).strip_edges()
				if result == PROCESS_ABSENT or result.is_valid_int():
					return result
		"Linux":
			var boot := FileAccess.open("/proc/sys/kernel/random/boot_id", FileAccess.READ)
			if boot == null:
				return ""
			var process := "/proc/%d" % pid
			var stat := FileAccess.open(process.path_join("stat"), FileAccess.READ)
			if stat == null:
				return "" if DirAccess.dir_exists_absolute(process) else PROCESS_ABSENT
			# O nome do processo pode conter espaços e parênteses. O campo 22 é seu início.
			var line := stat.get_line()
			var fields := line.substr(line.rfind(")") + 1).split(" ", false)
			if fields.size() > 19 and fields[19].is_valid_int():
				if fields[0] in ["Z", "X"]:
					return PROCESS_ABSENT
				var boot_id := boot.get_line().strip_edges()
				if not boot_id.is_empty():
					return "%s:%s" % [boot_id, fields[19]]
		_:
			var status := OS.execute("/usr/bin/env", ["LC_ALL=C", "/bin/ps", "-p", str(pid), "-o", "lstart="], output)
			if status == 1:
				return PROCESS_ABSENT
			if status == 0 and not output.is_empty():
				return str(output[0]).strip_edges()
	return ""


func _save_pending() -> Error:
	var config := ConfigFile.new()
	var error := _load(config)
	if error == ERR_PARSE_ERROR:
		var source := _path if FileAccess.file_exists(_path) else _path + ".bak"
		var archive := "%s.invalid.%s-%s" % [_path, OS.get_process_id(), Time.get_ticks_usec()]
		error = DirAccess.copy_absolute(source, archive)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		return error

	# Cada instância grava apenas o que alterou, sobre a última versão em disco.
	for section in _pending.get_sections():
		if section == KeyboardBindings.SECTION:
			keyboard.merge_saved(config, _pending)
			continue
		for key in _pending.get_section_keys(section):
			config.set_value(section, key, _pending.get_value(section, key))

	var temporary := _path + ".tmp"
	var backup := _path + ".bak"
	error = config.save(temporary)
	if error != OK:
		return error
	# Garante que o temporário pode ser lido por inteiro antes da substituição.
	var written := ConfigFile.new()
	error = written.load(temporary)
	if error != OK or written.encode_to_text() != config.encode_to_text():
		return ERR_FILE_CANT_WRITE
	if FileAccess.file_exists(_path):
		error = DirAccess.copy_absolute(_path, backup)
		if error != OK:
			return error
	error = DirAccess.rename_absolute(temporary, _path)
	if error == OK and FileAccess.file_exists(backup):
		DirAccess.remove_absolute(backup)
	elif error != OK and not FileAccess.file_exists(_path) and FileAccess.file_exists(backup):
		DirAccess.rename_absolute(backup, _path)
	return error

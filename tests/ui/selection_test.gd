extends SceneTree
## godot --headless --script tests/ui/selection_test.gd
const SELECTION := "res://scenes/ui/selection.tscn"


func _initialize() -> void:
	call_deferred("_run")


func _tap(event: InputEvent) -> void:
	for down in [true, false]:
		event.pressed = down
		root.push_input(event, true)


func _key(code: Key) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	_tap(key)


func _pad(button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	_tap(event)


func _click(button: Control) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = button.get_global_rect().get_center()
	root.push_input(motion, true)
	var mouse := InputEventMouseButton.new()
	mouse.position = motion.position
	mouse.button_index = MOUSE_BUTTON_LEFT
	_tap(mouse)


func _verify(screen, index: int, settled: bool) -> void:
	var state = root.get_node("GameState")
	var kart = state.KART_SCENES[index].instantiate()
	assert(screen._kart_index == index)
	assert(screen.kart_center.texture == kart.kart_sprite_texture)
	assert(screen.name_label.text == kart.kart_name.to_upper())
	assert(not screen.get_node("Podium/Category").text.is_empty())
	assert(screen.get_node("%Preview").texture == state.TRACKS[state.selected_track].preview)
	if settled:
		assert(is_equal_approx(screen.bar_speed.value, 100.0 * kart.max_speed / screen._max.speed))
		assert(is_equal_approx(screen.bar_accel.value, 100.0 * kart.acceleration / screen._max.accel))
		assert(is_equal_approx(screen.bar_handling.value, 100.0 * kart.rotation_speed / screen._max.handling))
		assert(screen.kart_center.scale.is_equal_approx(Vector2.ONE))
	kart.free()


func _run() -> void:
	var state = root.get_node("GameState")
	assert(state.KART_SCENES.size() == 8)
	for device in ["keyboard", "mouse", "gamepad"]:
		state.selected_kart = 0
		change_scene_to_file(SELECTION)
		await scene_changed
		var screen = current_scene
		await process_frame
		_key(KEY_W)
		_key(KEY_S)
		assert(state.selected_track == 0)
		for i in 8:
			_key(KEY_D)
			_verify(screen, (i + 1) % 8, false)
			await process_frame
		for i in 8:
			_pad(JOY_BUTTON_DPAD_RIGHT)
			await create_timer(0.30).timeout
			_verify(screen, (i + 1) % 8, true)
		_key(KEY_A)
		await create_timer(0.32).timeout
		_verify(screen, 7, true)
		_click(screen.btn_right)
		_verify(screen, 0, false)
		_pad(JOY_BUTTON_DPAD_LEFT)
		_verify(screen, 7, false)
		for value in [0.7, 0.9, 0.8, 0.0]:
			var axis := InputEventJoypadMotion.new()
			axis.axis = JOY_AXIS_LEFT_X
			axis.axis_value = value
			root.push_input(axis, true)
		_verify(screen, 0, false)
		_key(KEY_D)
		match device:
			"keyboard": _key(KEY_ENTER)
			"mouse": _click(screen.start_button)
			"gamepad": _pad(JOY_BUTTON_A)
		_key(KEY_D)
		_verify(screen, 1, true)
		assert(screen._is_transitioning and state.selected_kart == 1)
		await scene_changed
		assert(current_scene.track.scene_file_path == state.TRACKS[0].path)
		assert(current_scene.get_node("Kart").scene_file_path == state.KART_SCENES[1].resource_path)
		print("OK seleção, pista e corrida: ", device)
	current_scene.queue_free()
	root.get_node("MenuMusic").stop_menu_music()
	await process_frame
	for i in 8:
		OS.delay_msec(20)
		await process_frame
	quit()

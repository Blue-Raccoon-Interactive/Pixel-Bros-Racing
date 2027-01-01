extends SceneTree
## Rodar com --fixed-fps 30 --disable-vsync --script tools/preview_race_effects.gd.
## Mesmos seis karts, posições e sinais nas duas revisões. Sem simulação da IA.

class Strip extends Node2D:
	func _draw() -> void:
		draw_rect(Rect2(-500,-400,3500,800), Color("439050"))
		draw_rect(Rect2(-500,-105,3500,210), Color("42445a"))
		for y in [-105, 99]:
			for i in range(-20, 120):
				draw_rect(Rect2(i*24,y,24,6), Color("e75249") if i%2 else Color("fff1d4"))
		for i in range(-10, 60):
			for y in [-34, 34]:
				draw_rect(Rect2(i*52,y,24,2), Color("85869a"))
		draw_rect(Rect2(250,-99,360,198), Color("4a9e53"))
		var rng := RandomNumberGenerator.new()
		rng.seed = 84
		for i in 1300:
			var p := Vector2(rng.randi_range(-400,2500), rng.randi_range(-140,140))
			if absf(p.y)>106 or (p.x>250 and p.x<605 and absf(p.y)<99):
				draw_rect(Rect2(p,Vector2(4,2)), Color("71bd52"))
		for i in range(-16, 17):
			for j in 3:
				draw_rect(Rect2(1590+j*6,i*6,6,6), Color.WHITE if (i+j)%2 else Color("171a2b"))
		for i in range(-8, 48):
			draw_rect(Rect2(i*60,-123,42,5), Color("25654a"))
			draw_rect(Rect2(i*60,117,42,5), Color("25654a"))

var racers: Array[Kart] = []
var manager := RaceManager.new()
var zone := GrassZone.new()
var samples: Array[int] = []
var previous := 0
var camera: Camera2D
var peak := 0
var updated := false
var heard_pass := false


func _initialize() -> void:
	call_deferred("setup")


func setup() -> void:
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(960,540)
	root.content_scale_size = Vector2i(960,540)
	var stage := Strip.new()
	root.add_child(stage)
	current_scene = stage
	stage.add_child(zone)
	var wall := StaticBody2D.new()
	wall.add_to_group("colisao_barreira")
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	shape.shape.size = Vector2(5000,12)
	wall.position = Vector2(1000,-105)
	wall.add_child(shape)
	stage.add_child(wall)
	var checkpoint := Area2D.new()
	checkpoint.set_script(load("res://scripts/race/checkpoint.gd"))
	checkpoint.position.x = 1590
	stage.add_child(checkpoint)
	manager.checkpoints.append(checkpoint)
	manager.auto_begin = false
	manager.total_laps = 1
	for i in 6:
		var kart := load("res://scenes/karts/kart_0%d.tscn" % (i+1)).instantiate() as Kart
		kart.get_node("PlayerController").free()
		if i != 0:
			kart.get_node("Camera2D").free()
		kart.rotation = PI/2
		kart.position = pose(i,0)
		stage.add_child(kart)
		kart.engine_audio.volume_db = -28
		racers.append(kart)
		if i == 0:
			camera = kart.get_node("Camera2D")
			camera.position_smoothing_enabled = false
			camera.process_callback = Camera2D.CAMERA2D_PROCESS_IDLE
			manager.kart = kart
		else:
			manager.register_kart(kart)
	stage.add_child(manager)
	if not manager.initialize_race():
		quit(1)
		return
	manager.has_started = true
	manager.race_started.emit()
	updated = racers[0].effects.has_method("start_visuals")
	advance()


func pose(i: int, t: float) -> Vector2:
	var x := maxf(0, t-0.6)*160
	var lead := smoothstep(4.2,6.4,t)*148
	if i == 0:
		var bump := smoothstep(7,7.65,t)-smoothstep(8,8.6,t)
		var passing := smoothstep(4.2,4.95,t)-smoothstep(6.35,7.0,t)
		return Vector2(x-65+lead,-55-34*bump-38*passing)
	return Vector2(x + [0,30,-78,40,-65,60][i], [0,-47,0,0,55,55][i])


func advance() -> void:
	for n in 360:
		var t := n/30.0
		for i in 6:
			var kart := racers[i]
			var pos := pose(i,t)
			kart.velocity = (pos - pose(i,t-1.0/30))*30
			kart.position = pos
			kart.set_controls(0,1 if n>=18 else 0)
			if pos.x >= 250 and pos.x < 610:
				kart.enter_surface(zone)
			else:
				kart.exit_surface(zone)
			if n == 126 or n == 195:
				kart.present_item_effect(Kart.ItemEffectEvent.NITRO_STARTED if n == 126 else Kart.ItemEffectEvent.NITRO_ENDED)
			if i == 0 and n in range(225,243):
				kart.velocity.y = -150
				kart.move_and_slide()
				kart._handle_collisions(1.0/30)
			kart.presentation.update_all(kart,1.0/30,Vector2.RIGHT,Vector2.DOWN)
			if updated:
				peak = maxi(peak,kart.effects.trails._bits.size())
		camera.position = Vector2(maxf(0,t-0.6)*160+15,0).rotated(-PI/2) - racers[0].position.rotated(-PI/2)
		if n == 18:
			for racer in racers:
				manager.checkpoints[0].checkpoint_passed.emit(manager.checkpoints[0], racer)
		if n == 301:
			manager.checkpoints[0].checkpoint_passed.emit(manager.checkpoints[0], racers[0])
		if updated and manager._feedback._cooldown > 0.0:
			heard_pass = true
		await process_frame
		var now := Time.get_ticks_usec()
		if n >= 12:
			samples.append(now-previous)
		previous = now
	samples.sort()
	print("BENCH median_us=",samples[samples.size()/2]," p95_us=",samples[int(samples.size()*0.95)]," peak=",peak)
	if updated:
		print("Impactos ",racers[0].effects.trails.impact_id," confetes ",manager._feedback._confetti.size()," som ",heard_pass)
		assert(heard_pass and peak > 0 and peak <= 32)
		assert(racers[0].effects.trails.impact_id == 1)
		assert(manager._feedback._confetti.size() == 2)
		var settings = root.get_node("GameState").settings
		var saved: bool = settings.camera_shake
		settings.camera_shake = false
		racers[0].effects.trails.impact(racers[0].position, Vector2.UP)
		assert(racers[0].effects.trails._shake == 0)
		settings.camera_shake = saved
	manager.stop_race()
	if updated:
		assert(manager._feedback._confetti.is_empty() and not manager._feedback._sound.playing)
		for kart in racers:
			assert(kart.effects.trails._bits.is_empty() and not kart.effects.trails.is_processing())
	for kart in racers:
		kart.engine_audio.stop()
		kart.brake_audio.stop()
	current_scene.queue_free()
	await process_frame
	# Com FPS fixo, a simulação pode terminar antes do mixer de áudio.
	for i in 8:
		OS.delay_msec(20)
		await process_frame
	quit()

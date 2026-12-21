class_name KartPresentation
extends Node

const SFX_COLISAO_KART: AudioStream = preload(
	"res://sound/sfx/impacts/colisao_karts.wav"
)
const SFX_COLISAO_BARREIRA: AudioStream = preload(
	"res://sound/sfx/impacts/colisao_barreira_pista.wav"
)

@export var idle_pitch: float = 0.80
@export var max_pitch: float = 2.0
@export var engine_brake_pitch: float = 0.75
@export var brake_threshold: float = 120.0

@export_group("Nitro")
@export var nitro_flame_scene: PackedScene
@export var exhaust_anchors: Array[Marker2D] = []
@export var fallback_exhaust_offset: Vector2 = Vector2(-28.0, 0.0)

var _sprite: AnimatedSprite2D
var _engine_audio: AudioStreamPlayer2D
var _brake_audio: AudioStreamPlayer2D
var _bound_effects: KartEffects
var _flame_instances: Array[Node2D] = []


func setup(
	sprite: AnimatedSprite2D,
	engine_audio: AudioStreamPlayer2D,
	brake_audio: AudioStreamPlayer2D
) -> void:
	_sprite = sprite
	_engine_audio = engine_audio
	_brake_audio = brake_audio

	if _engine_audio != null and _engine_audio.stream != null:
		_engine_audio.play()


func bind_effects(effects: KartEffects) -> void:
	if _bound_effects == effects:
		return

	if _bound_effects != null and _bound_effects.boost_state_changed.is_connected(_on_boost_state_changed):
		_bound_effects.boost_state_changed.disconnect(_on_boost_state_changed)

	_bound_effects = effects
	if _bound_effects != null and not _bound_effects.boost_state_changed.is_connected(_on_boost_state_changed):
		_bound_effects.boost_state_changed.connect(_on_boost_state_changed)


func set_nitro_active(active: bool) -> void:
	if active:
		_ensure_flames()
	for flame in _flame_instances:
		if flame == null or not is_instance_valid(flame):
			continue
		_set_flame_active(flame, active)


func _on_boost_state_changed(active: bool, _multiplier: float) -> void:
	set_nitro_active(active)


func _ensure_flames() -> void:
	_prune_invalid_flames()
	if not _flame_instances.is_empty() or nitro_flame_scene == null:
		return

	var targets: Array[Node] = []
	for anchor in exhaust_anchors:
		if anchor != null and is_instance_valid(anchor):
			targets.append(anchor)

	if targets.is_empty():
		var kart_node := get_parent()
		var auto_anchor := kart_node.get_node_or_null("ExhaustAnchor") if kart_node != null else null
		if auto_anchor != null:
			targets.append(auto_anchor)

	if targets.is_empty():
		var parent: Node = get_parent() if get_parent() != null else self
		var flame := nitro_flame_scene.instantiate() as Node2D
		if flame != null:
			flame.position = fallback_exhaust_offset
			parent.add_child(flame)
			_flame_instances.append(flame)
		return

	for target in targets:
		var flame := nitro_flame_scene.instantiate() as Node2D
		if flame != null:
			target.add_child(flame)
			_flame_instances.append(flame)


func _set_flame_active(flame: Node2D, active: bool) -> void:
	if flame.has_method("set_active"):
		flame.call("set_active", active)
		return

	flame.visible = active
	if flame is AnimatedSprite2D:
		var sprite := flame as AnimatedSprite2D
		if active:
			sprite.frame = 0
			sprite.play()
		else:
			sprite.stop()
	elif flame is GPUParticles2D:
		(flame as GPUParticles2D).emitting = active


func _prune_invalid_flames() -> void:
	var kept: Array[Node2D] = []
	for flame in _flame_instances:
		if flame != null and is_instance_valid(flame):
			kept.append(flame)
	_flame_instances = kept


func _exit_tree() -> void:
	for flame in _flame_instances:
		if flame != null and is_instance_valid(flame):
			flame.queue_free()
	_flame_instances.clear()


func update_all(kart: Kart, delta: float, forward: Vector2, right: Vector2) -> void:
	if kart == null:
		return
	_update_animation(kart, forward)
	_update_audio(kart, delta, forward, right)


func play_collision_sound(kart: Kart, collision: KinematicCollision2D) -> bool:
	if kart == null or collision == null:
		return false
	var collider := collision.get_collider() as Node
	if collider == null:
		return false

	var sound: AudioStream
	if collider.is_in_group("race_kart"):
		if kart.get_instance_id() > collider.get_instance_id():
			return false
		sound = SFX_COLISAO_KART
	elif collider.is_in_group("colisao_barreira"):
		sound = SFX_COLISAO_BARREIRA
	else:
		return false

	var player := AudioStreamPlayer2D.new()
	player.stream = sound
	player.bus = "SFX"
	kart.add_child(player)
	player.finished.connect(player.queue_free)
	player.play()
	return true


func _update_animation(kart: Kart, forward: Vector2) -> void:
	if _sprite == null or _sprite.sprite_frames == null:
		return

	var current_speed: float = kart.velocity.dot(forward)
	var target_animation: String
	var is_idle: bool = false

	if kart.steer_input < -0.2:
		target_animation = "steering_left"
	elif kart.steer_input > 0.2:
		target_animation = "steering_right"
	elif kart.throttle_input > 0.0:
		target_animation = "accelerating"
	elif kart.throttle_input < 0.0:
		target_animation = "braking"
	elif absf(current_speed) > 10.0 and is_zero_approx(kart.throttle_input):
		target_animation = "stopping"
	elif current_speed < -5.0:
		target_animation = "reverse"
	else:
		target_animation = "reverse"
		is_idle = true

	if not _sprite.sprite_frames.has_animation(target_animation):
		return

	if is_idle:
		if _sprite.animation != target_animation:
			_sprite.play(target_animation)
		_sprite.stop()
		_sprite.frame = maxi(_sprite.sprite_frames.get_frame_count(target_animation) - 1, 0)
		return

	if _sprite.animation != target_animation:
		_sprite.play(target_animation)
	elif not _sprite.is_playing():
		_sprite.play()


func _update_audio(kart: Kart, delta: float, forward: Vector2, right: Vector2) -> void:
	var forward_speed: float = kart.velocity.dot(forward)
	var abs_speed: float = absf(forward_speed)
	var lateral_speed: float = absf(kart.velocity.dot(right))
	var speed_ratio: float = clampf(abs_speed / maxf(kart.max_speed, 1.0), 0.0, 1.0)
	var is_braking: bool = kart.throttle_input < 0.0 and forward_speed > 40.0

	_update_brake_audio(delta, is_braking, lateral_speed)
	_update_engine_audio(delta, kart.throttle_input, forward_speed, abs_speed, speed_ratio, is_braking)


func _update_brake_audio(delta: float, is_braking: bool, _lateral_speed: float) -> void:
	if _brake_audio == null or _brake_audio.stream == null:
		return

	if is_braking:
		if not _brake_audio.playing:
			_brake_audio.volume_db = -2.0
			_brake_audio.play()
		_brake_audio.volume_db = move_toward(_brake_audio.volume_db, 0.0, 80.0 * delta)
	else:
		_brake_audio.volume_db = move_toward(_brake_audio.volume_db, -40.0, 100.0 * delta)
		if _brake_audio.volume_db <= -38.0 and _brake_audio.playing:
			_brake_audio.stop()


func _update_engine_audio(
	delta: float,
	throttle_input: float,
	forward_speed: float,
	abs_speed: float,
	speed_ratio: float,
	is_braking: bool
) -> void:
	if _engine_audio == null:
		return

	var target_pitch: float = idle_pitch
	var target_volume: float = -18.0

	if throttle_input > 0.0:
		target_pitch = lerpf(idle_pitch, max_pitch, speed_ratio)
		target_volume = 0.0
	elif is_braking:
		target_pitch = engine_brake_pitch
		target_volume = -16.0
	elif throttle_input < 0.0 and forward_speed <= 10.0:
		target_pitch = 0.6
		target_volume = -12.0
	elif is_zero_approx(throttle_input) and abs_speed > 80.0:
		target_pitch = engine_brake_pitch
		target_volume = -12.0

	_engine_audio.pitch_scale = clampf(move_toward(_engine_audio.pitch_scale, target_pitch, 6.0 * delta), 0.1, 4.0)
	_engine_audio.volume_db = move_toward(_engine_audio.volume_db, target_volume, 15.0 * delta)

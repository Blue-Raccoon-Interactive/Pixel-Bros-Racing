class_name KartEffects
extends Node

const Trails := preload("res://scripts/vehicles/kart/kart_trails.gd")
var trails: Trails
var _separation := 1.0


func update_contact(hit: KinematicCollision2D, delta: float) -> void:
	if hit == null:
		_separation += delta
		return
	# Ignora breves lacunas do slide ao raspar na mesma parede.
	if trails != null and _separation >= 0.18:
		trails.impact(hit.get_position(), hit.get_normal())
	_separation = 0.0


func start_visuals(kart: Kart, mirror: bool) -> void:
	if trails != null:
		return
	trails = Trails.new(kart)
	trails.replica = mirror
	add_child(trails)
	kart.item_effect_presented.connect(_on_item_visual)


func _on_item_visual(event: Kart.ItemEffectEvent, _sound: AudioStream) -> void:
	match event:
		Kart.ItemEffectEvent.NITRO_STARTED:
			trails.turbo = true
		Kart.ItemEffectEvent.NITRO_ENDED, Kart.ItemEffectEvent.CLEANUP:
			trails.turbo = false

signal boost_state_changed(active: bool, multiplier: float)
signal oil_slick_state_changed(active: bool, spin_speed: float)

@export var bump_damping: float = 1050.0
@export var post_collision_grip_scale: float = 0.42
@export var post_collision_grip_duration: float = 0.10
@export var boost_grip_multiplier: float = 1.45
@export var boost_launch_accel: float = 520.0
@export_range(0.0, 1.0, 0.05) var boost_base_speed_floor: float = 0.65

var external_velocity: Vector2 = Vector2.ZERO
var bump_grip_timer: float = 0.0

var _speed_multiplier: float = 1.0
var _speed_timer: float = 0.0
var _boost_active: bool = false

var _oil_timer: float = 0.0
var _oil_grip_scale: float = 1.0
var _oil_spin_speed: float = 0.0
var _oil_speed_multiplier: float = 1.0
var _oil_slide_speed: float = 0.0
var _oil_slide_dir: Vector2 = Vector2.ZERO
var _oil_active: bool = false


func bind_sprite(_sprite: Node) -> void:
	pass


func apply_external_impulse(impulse: Vector2, grip_reduction_time: float = -1.0) -> void:
	external_velocity += impulse
	var duration: float = grip_reduction_time if grip_reduction_time >= 0.0 else post_collision_grip_duration
	if duration > 0.0:
		bump_grip_timer = maxf(bump_grip_timer, duration)


func apply_speed_multiplier(multiplier: float, duration: float, _tint: Color = Color.TRANSPARENT) -> void:
	_speed_multiplier = maxf(_speed_multiplier, multiplier)
	_speed_timer = maxf(_speed_timer, duration)
	_set_boost_active(true)


func apply_oil_slick(
	duration: float,
	spin_speed: float,
	grip_scale: float,
	speed_multiplier: float = 1.0,
	entry_velocity: Vector2 = Vector2.ZERO,
	max_allowed_speed: float = 0.0
) -> void:
	if duration <= 0.0:
		return

	var was_active: bool = _oil_active
	_oil_timer = maxf(_oil_timer, duration)
	_oil_grip_scale = minf(_oil_grip_scale if was_active else 1.0, clampf(grip_scale, 0.05, 1.0))
	_oil_spin_speed = spin_speed if absf(spin_speed) > absf(_oil_spin_speed) or not was_active else _oil_spin_speed
	_oil_speed_multiplier = clampf(speed_multiplier, 0.5, 1.0)

	if not was_active and entry_velocity.length_squared() > 1.0:
		var speed: float = entry_velocity.length() * _oil_speed_multiplier
		if max_allowed_speed > 0.0:
			speed = minf(speed, max_allowed_speed)
		_oil_slide_dir = entry_velocity.normalized()
		_oil_slide_speed = speed

	_set_oil_active(true)


func is_oil_slick_active() -> bool:
	return _oil_active


func is_boost_active() -> bool:
	return _boost_active


func get_boost_launch_accel() -> float:
	return boost_launch_accel if _boost_active else 0.0


func get_boost_base_speed_floor() -> float:
	return boost_base_speed_floor if _boost_active else 0.0


func get_oil_spin_speed() -> float:
	return _oil_spin_speed if _oil_active else 0.0


func get_oil_slide_velocity() -> Vector2:
	if not _oil_active or _oil_slide_speed <= 0.0:
		return Vector2.ZERO
	return _oil_slide_dir * _oil_slide_speed


func get_speed_multiplier() -> float:
	return _speed_multiplier if _speed_timer > 0.0 else 1.0


func clear_effects() -> void:
	if trails != null:
		trails.reset()
	_separation = 1.0
	_speed_timer = 0.0
	_speed_multiplier = 1.0
	bump_grip_timer = 0.0
	external_velocity = Vector2.ZERO
	_set_boost_active(false)
	clear_oil_slick()


func step(delta: float) -> float:
	if bump_grip_timer > 0.0:
		bump_grip_timer = maxf(bump_grip_timer - delta, 0.0)

	external_velocity = external_velocity.move_toward(Vector2.ZERO, bump_damping * delta)

	if _speed_timer > 0.0:
		_speed_timer = maxf(_speed_timer - delta, 0.0)
		if _speed_timer <= 0.0:
			_speed_multiplier = 1.0
			_set_boost_active(false)

	if _oil_timer > 0.0:
		_oil_timer = maxf(_oil_timer - delta, 0.0)
		if _oil_timer <= 0.0:
			clear_oil_slick()

	var grip_scale: float = 1.0
	if bump_grip_timer > 0.0:
		grip_scale = minf(grip_scale, post_collision_grip_scale)
	if _oil_active:
		grip_scale = minf(grip_scale, _oil_grip_scale)
	elif _boost_active:
		grip_scale *= boost_grip_multiplier

	return grip_scale


func clear_oil_slick() -> void:
	_oil_timer = 0.0
	_oil_grip_scale = 1.0
	_oil_spin_speed = 0.0
	_oil_speed_multiplier = 1.0
	_oil_slide_speed = 0.0
	_oil_slide_dir = Vector2.ZERO
	_set_oil_active(false)


func _set_boost_active(active: bool) -> void:
	if _boost_active == active:
		return
	_boost_active = active
	boost_state_changed.emit(active, _speed_multiplier if active else 1.0)


func _set_oil_active(active: bool) -> void:
	if _oil_active == active:
		return
	_oil_active = active
	oil_slick_state_changed.emit(active, _oil_spin_speed if active else 0.0)

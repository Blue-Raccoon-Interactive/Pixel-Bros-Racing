class_name KartEffects
extends Node

signal boost_state_changed(active: bool, multiplier: float)

@export var bump_damping: float = 1050.0
@export var post_collision_grip_scale: float = 0.42
@export var post_collision_grip_duration: float = 0.10

var external_velocity: Vector2 = Vector2.ZERO
var bump_grip_timer: float = 0.0

var _speed_multiplier: float = 1.0
var _speed_timer: float = 0.0
var _boost_active: bool = false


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


func get_speed_multiplier() -> float:
	return _speed_multiplier if _speed_timer > 0.0 else 1.0


func clear_effects() -> void:
	_speed_timer = 0.0
	_speed_multiplier = 1.0
	bump_grip_timer = 0.0
	external_velocity = Vector2.ZERO
	_set_boost_active(false)


func step(delta: float) -> float:
	if bump_grip_timer > 0.0:
		bump_grip_timer = maxf(bump_grip_timer - delta, 0.0)

	external_velocity = external_velocity.move_toward(Vector2.ZERO, bump_damping * delta)

	if _speed_timer > 0.0:
		_speed_timer = maxf(_speed_timer - delta, 0.0)
		if _speed_timer <= 0.0:
			_speed_multiplier = 1.0
			_set_boost_active(false)

	return post_collision_grip_scale if bump_grip_timer > 0.0 else 1.0


func _set_boost_active(active: bool) -> void:
	if _boost_active == active:
		return
	_boost_active = active
	boost_state_changed.emit(active, _speed_multiplier if active else 1.0)

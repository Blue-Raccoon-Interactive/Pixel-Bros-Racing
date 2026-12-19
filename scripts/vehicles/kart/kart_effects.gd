class_name KartEffects
extends Node

@export var bump_damping: float = 1050.0
@export var post_collision_grip_scale: float = 0.42
@export var post_collision_grip_duration: float = 0.10
@export var default_effect_color: Color = Color(1.0, 0.8, 0.2, 1.0)

var external_velocity: Vector2 = Vector2.ZERO
var bump_grip_timer: float = 0.0

var _speed_multiplier: float = 1.0
var _speed_timer: float = 0.0
var _sprite: AnimatedSprite2D
var _original_modulate: Color = Color.WHITE
var _has_tinted_sprite: bool = false


func bind_sprite(sprite: AnimatedSprite2D) -> void:
	_sprite = sprite
	if _sprite != null:
		_original_modulate = _sprite.modulate


func apply_external_impulse(impulse: Vector2, grip_reduction_time: float = -1.0) -> void:
	external_velocity += impulse
	var duration: float = grip_reduction_time if grip_reduction_time >= 0.0 else post_collision_grip_duration
	bump_grip_timer = maxf(bump_grip_timer, duration)


func apply_speed_multiplier(multiplier: float, duration: float, tint: Color = Color.TRANSPARENT) -> void:
	_speed_multiplier = maxf(_speed_multiplier, multiplier)
	_speed_timer = maxf(_speed_timer, duration)

	if _sprite != null:
		if not _has_tinted_sprite:
			_original_modulate = _sprite.modulate
			_has_tinted_sprite = true
		_sprite.modulate = tint if tint != Color.TRANSPARENT else default_effect_color


func get_speed_multiplier() -> float:
	return _speed_multiplier if _speed_timer > 0.0 else 1.0


func clear_effects() -> void:
	_speed_timer = 0.0
	_speed_multiplier = 1.0
	bump_grip_timer = 0.0
	external_velocity = Vector2.ZERO
	_restore_sprite_tint()


func step(delta: float) -> float:
	if bump_grip_timer > 0.0:
		bump_grip_timer = maxf(bump_grip_timer - delta, 0.0)

	external_velocity = external_velocity.move_toward(Vector2.ZERO, bump_damping * delta)

	if _speed_timer > 0.0:
		_speed_timer = maxf(_speed_timer - delta, 0.0)
		if _speed_timer <= 0.0:
			_speed_multiplier = 1.0
			_restore_sprite_tint()

	return post_collision_grip_scale if bump_grip_timer > 0.0 else 1.0


func _restore_sprite_tint() -> void:
	if _sprite != null and _has_tinted_sprite:
		_sprite.modulate = _original_modulate
		_has_tinted_sprite = false

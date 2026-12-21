class_name NitroFlame
extends Node2D

enum State { IDLE, STARTING, LOOPING, ENDING }

@export var anim_start: StringName = &"start"
@export var anim_loop: StringName = &"loop"
@export var anim_end: StringName = &"end"

@onready var flame_sprite: AnimatedSprite2D = get_node_or_null("FlameSprite") as AnimatedSprite2D
@onready var sparks: GPUParticles2D = get_node_or_null("Sparks") as GPUParticles2D

var _state: State = State.IDLE
var _want_active: bool = false


func _ready() -> void:
	if flame_sprite != null and not flame_sprite.animation_finished.is_connected(_on_animation_finished):
		flame_sprite.animation_finished.connect(_on_animation_finished)
	_apply_immediate_off()


func set_active(active: bool, immediate: bool = false) -> void:
	_want_active = active

	if active:
		visible = true
		if sparks != null:
			sparks.emitting = true

		if flame_sprite == null or flame_sprite.sprite_frames == null:
			_state = State.LOOPING
			return

		if _state == State.STARTING or _state == State.LOOPING:
			return

		if _has_anim(anim_start):
			_state = State.STARTING
			flame_sprite.play(anim_start)
		elif _has_anim(anim_loop):
			_state = State.LOOPING
			flame_sprite.play(anim_loop)
		else:
			_state = State.LOOPING
	else:
		if sparks != null:
			sparks.emitting = false

		if immediate:
			_apply_immediate_off()
			return

		if _state == State.IDLE or _state == State.ENDING:
			return

		if _has_anim(anim_end):
			_state = State.ENDING
			flame_sprite.play(anim_end)
		else:
			_apply_immediate_off()


func _has_anim(anim_name: StringName) -> bool:
	return flame_sprite != null and flame_sprite.sprite_frames != null and flame_sprite.sprite_frames.has_animation(anim_name)


func _on_animation_finished() -> void:
	if flame_sprite == null:
		return

	var finished_anim: StringName = flame_sprite.animation

	match _state:
		State.STARTING:
			if finished_anim != anim_start:
				return
			if not _want_active:
				set_active(false)
				return
			if _has_anim(anim_loop):
				_state = State.LOOPING
				flame_sprite.play(anim_loop)
			else:
				_apply_immediate_off()

		State.ENDING:
			if finished_anim != anim_end:
				return
			if _want_active:
				_state = State.IDLE
				set_active(true)
			else:
				_apply_immediate_off()


func _apply_immediate_off() -> void:
	_state = State.IDLE
	visible = false
	if sparks != null:
		sparks.emitting = false
	if flame_sprite != null:
		flame_sprite.stop()

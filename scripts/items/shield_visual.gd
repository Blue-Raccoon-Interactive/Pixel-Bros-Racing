class_name ShieldVisual
extends AnimatedSprite2D

const ANIM_START := &"start"
const ANIM_LOOP := &"loop"
const ANIM_END := &"end"

var _is_playing_end: bool = false


func _ready() -> void:
	visible = false
	animation_finished.connect(_on_animation_finished)


func play_activate() -> void:
	_is_playing_end = false
	visible = true

	if sprite_frames != null and sprite_frames.has_animation(ANIM_START):
		play(ANIM_START)
	elif sprite_frames != null and sprite_frames.has_animation(ANIM_LOOP):
		play(ANIM_LOOP)


func play_deactivate() -> void:
	if not visible or _is_playing_end:
		return

	if sprite_frames != null and sprite_frames.has_animation(ANIM_END):
		_is_playing_end = true
		play(ANIM_END)
	else:
		hide_immediately()


func hide_immediately() -> void:
	_is_playing_end = false
	stop()
	visible = false


func _on_animation_finished() -> void:
	if animation == ANIM_START:
		if sprite_frames != null and sprite_frames.has_animation(ANIM_LOOP):
			play(ANIM_LOOP)
	elif animation == ANIM_END:
		hide_immediately()

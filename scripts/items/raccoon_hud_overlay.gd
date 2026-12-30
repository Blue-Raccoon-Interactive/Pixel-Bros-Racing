class_name RaccoonHudOverlay
extends Control

@export var target_kart: Kart = null
@export var cling_duration: float = 2.2
@export var slide_out_duration: float = 0.38
@export var active_scale: Vector2 = Vector2(5.0, 5.0)
@export var vignette_alpha: float = 0.22
@export_range(0.0, 1.0, 0.05) var anchor_y_ratio: float = 0.58

@onready var pivot: Control = $RaccoonPivot
@onready var sprite: AnimatedSprite2D = $RaccoonPivot/RaccoonSprite
@onready var blur_layer: ColorRect = get_node_or_null("BlurLayer")
@onready var overlay_audio: AudioStreamPlayer = get_node_or_null("AudioStreamPlayer")

var _tween: Tween = null
var _remaining_hold: float = 0.0
var _is_active: bool = false


func _ready() -> void:
	add_to_group("raccoon_hud_overlay")
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	if blur_layer != null:
		blur_layer.visible = false
		blur_layer.modulate.a = 0.0


func bind_kart(kart: Kart) -> void:
	if kart == null or not is_instance_valid(kart):
		return
	target_kart = kart


func is_local_target(kart: Kart) -> bool:
	if kart == null or not is_instance_valid(kart):
		return false
	if target_kart == null or not is_instance_valid(target_kart):
		return false
	return kart == target_kart


func try_trigger_for_kart(kart: Kart, data: RaccoonBagItemData, _world_pos: Vector2 = Vector2.ZERO) -> bool:
	if not is_local_target(kart):
		return false
	trigger_cling(data)
	return true


func trigger_cling(data: RaccoonBagItemData = null) -> void:
	var hold_time: float = cling_duration
	var out_time: float = slide_out_duration
	var target_scale: Vector2 = active_scale

	if data != null:
		hold_time = data.cling_duration
		out_time = data.slide_out_duration
		target_scale = data.active_scale
		if data.cling_audio != null and overlay_audio != null:
			overlay_audio.stream = data.cling_audio
			overlay_audio.play()

	if _tween != null and _tween.is_valid():
		_tween.kill()

	visible = true
	modulate.a = 1.0
	_is_active = true
	_remaining_hold = hold_time
	slide_out_duration = out_time
	set_process(false)

	var vp_size: Vector2 = _get_overlay_viewport_size()
	var base_size: Vector2 = _resolve_pivot_base_size()
	var center_pos := Vector2(vp_size.x * 0.5, vp_size.y * clampf(anchor_y_ratio, 0.35, 0.85))
	var pivot_pos: Vector2 = center_pos

	if pivot != null:
		pivot.set_anchors_preset(Control.PRESET_TOP_LEFT)
		pivot.size = base_size
		pivot.pivot_offset = base_size * 0.5
		pivot_pos = center_pos - pivot.pivot_offset
		pivot.position = pivot_pos
		pivot.scale = target_scale
		pivot.rotation_degrees = 0.0
		pivot.modulate.a = 1.0

	if sprite != null:
		sprite.centered = true
		sprite.position = pivot.pivot_offset if pivot != null else Vector2.ZERO
		sprite.offset = Vector2.ZERO
		sprite.visible = true
		sprite.modulate.a = 1.0

	if blur_layer != null:
		blur_layer.visible = true
		blur_layer.modulate.a = 1.0

	if sprite != null and sprite.sprite_frames != null and sprite.sprite_frames.has_animation(&"cling_active"):
		sprite.play(&"cling_active")
	else:
		push_warning("RaccoonHudOverlay: animação 'cling_active' não encontrada no RaccoonSprite.")

	_start_cling_loop(pivot_pos)


func _start_cling_loop(base_pos: Vector2) -> void:
	if not _is_active or pivot == null:
		return

	_tween = create_tween()
	_tween.set_loops()
	_tween.tween_property(pivot, "position", base_pos + Vector2(4.0, -3.0), 0.22).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_property(pivot, "rotation_degrees", 3.0, 0.22).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_property(pivot, "position", base_pos + Vector2(-4.0, 3.0), 0.22).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_property(pivot, "rotation_degrees", -3.0, 0.22).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

	set_process(true)


func _process(delta: float) -> void:
	if not _is_active:
		set_process(false)
		return

	_remaining_hold -= delta
	if _remaining_hold <= 0.0:
		set_process(false)
		_slide_out()


func _slide_out() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()

	# Encerra o efeito do BlurLayer imediatamente ao ativar a saída.
	if blur_layer != null:
		blur_layer.visible = false
		blur_layer.modulate.a = 0.0

	var anim_name := &"slide_out"
	var has_slide_anim := sprite != null and sprite.sprite_frames != null and sprite.sprite_frames.has_animation(anim_name)
	var out_duration: float = maxf(slide_out_duration, 0.05)

	if has_slide_anim:
		sprite.play(anim_name)
		var anim_len := _get_sprite_animation_duration(anim_name)
		if anim_len > 0.0:
			out_duration = anim_len

	var vp_size: Vector2 = _get_overlay_viewport_size()
	var sprite_height: float = pivot.size.y * pivot.scale.y if pivot != null else 240.0
	var exit_y: float = vp_size.y + maxf(sprite_height * 0.85, 220.0)

	if pivot != null:
		pivot.modulate.a = 1.0

	_tween = create_tween()
	if pivot != null:
		_tween.tween_property(pivot, "position:y", exit_y, out_duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	else:
		_tween.tween_interval(out_duration)

	_tween.chain().tween_callback(reset_overlay)


func _get_sprite_animation_duration(anim_name: StringName) -> float:
	if sprite == null or sprite.sprite_frames == null:
		return 0.0
	var frames := sprite.sprite_frames
	var count := frames.get_frame_count(anim_name)
	var fps := frames.get_animation_speed(anim_name)
	if count <= 0 or fps <= 0.0:
		return 0.0
	var total := 0.0
	for i in range(count):
		total += frames.get_frame_duration(anim_name, i) / fps
	return total


func reset_overlay() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	set_process(false)
	_is_active = false
	_remaining_hold = 0.0
	visible = false
	if overlay_audio != null:
		overlay_audio.stop()
	if sprite != null:
		sprite.stop()
	if blur_layer != null:
		blur_layer.visible = false
		blur_layer.modulate.a = 0.0
	if pivot != null:
		pivot.modulate.a = 1.0
		pivot.rotation_degrees = 0.0
		pivot.scale = Vector2.ONE
		

func dismiss_for_kart(kart: Kart) -> void:
	if not is_local_target(kart):
		return
	if not _is_active and not visible:
		return
	reset_overlay()


func _get_overlay_viewport_size() -> Vector2:
	var vp := get_viewport()
	if vp != null:
		var rect_size := vp.get_visible_rect().size
		if rect_size.x > 1.0 and rect_size.y > 1.0:
			return rect_size
	if size.x > 1.0 and size.y > 1.0:
		return size
	return get_viewport_rect().size


func _resolve_pivot_base_size() -> Vector2:
	if sprite != null and sprite.sprite_frames != null:
		var anim := &"cling_active"
		if not sprite.sprite_frames.has_animation(anim):
			var names := sprite.sprite_frames.get_animation_names()
			if names.size() > 0:
				anim = names[0]
		if sprite.sprite_frames.has_animation(anim) and sprite.sprite_frames.get_frame_count(anim) > 0:
			var tex := sprite.sprite_frames.get_frame_texture(anim, 0)
			if tex != null:
				return tex.get_size()
	if pivot != null and pivot.size.x > 1.0 and pivot.size.y > 1.0:
		return pivot.size
	return Vector2(48.0, 48.0)

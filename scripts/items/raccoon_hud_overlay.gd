class_name RaccoonHudOverlay
extends Control

@export var target_kart: Kart = null
@export var cling_duration: float = 2.2
@export var slide_out_duration: float = 0.38
@export var active_scale: Vector2 = Vector2(5.0, 5.0)
@export var vignette_alpha: float = 0.22
@export var blur_strength: float = 1.2
@export_range(0.0, 1.0, 0.05) var anchor_y_ratio: float = 0.58

@onready var pivot: Control = $RaccoonPivot
@onready var sprite: AnimatedSprite2D = $RaccoonPivot/RaccoonSprite
@onready var vignette: CanvasItem = get_node_or_null("Vignette")
@onready var blur_layer: ColorRect = get_node_or_null("BlurLayer")
@onready var overlay_audio: AudioStreamPlayer = get_node_or_null("OverlayAudio")

var _tween: Tween = null
var _remaining_hold: float = 0.0
var _is_active: bool = false


func _ready() -> void:
	add_to_group("raccoon_hud_overlay")
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	_set_blur_strength(0.0)


func bind_kart(kart: Kart) -> void:
	target_kart = kart


func is_local_target(kart: Kart) -> bool:
	if kart == null or not is_instance_valid(kart):
		return false

	# Em split-screen ou HUD vinculado: exige bater exatamente com o Kart deste HUD.
	if target_kart != null and is_instance_valid(target_kart):
		return kart == target_kart

	# Em multiplayer com peer ativo: só o dono/autoridade do Kart dispara o próprio HUD.
	if multiplayer != null and multiplayer.has_multiplayer_peer():
		return kart.is_multiplayer_authority()

	# Fallback apenas para single-player sem bind explícito:
	return kart.is_in_group("player_kart") or kart.name == "PlayerKart"


func try_trigger_for_kart(kart: Kart, data: RaccoonBagItemData, _world_pos: Vector2 = Vector2.ZERO) -> bool:
	if not is_local_target(kart):
		return false
	trigger_cling(data)
	return true


func trigger_cling(data: RaccoonBagItemData = null) -> void:
	var hold_time: float = cling_duration
	var out_time: float = slide_out_duration
	var target_scale: Vector2 = active_scale
	var target_vignette: float = vignette_alpha
	var target_blur: float = blur_strength

	if data != null:
		hold_time = data.cling_duration
		out_time = data.slide_out_duration
		target_scale = data.active_scale
		target_vignette = data.vignette_alpha
		target_blur = data.blur_strength
		if data.cling_audio != null and overlay_audio != null:
			overlay_audio.stream = data.cling_audio
			overlay_audio.play()

	if _tween != null and _tween.is_valid():
		_tween.kill()

	visible = true
	_is_active = true
	_remaining_hold = hold_time
	set_process(false)

	var center_pos := Vector2(size.x * 0.5, size.y * anchor_y_ratio)
	if pivot != null:
		pivot.position = center_pos
		pivot.scale = target_scale
		pivot.rotation_degrees = 0.0
		pivot.modulate.a = 1.0

	if vignette != null:
		vignette.modulate.a = target_vignette
	_set_blur_strength(target_blur)

	if sprite != null and sprite.sprite_frames != null and sprite.sprite_frames.has_animation(&"cling_active"):
		sprite.play(&"cling_active")

	_start_cling_loop(center_pos)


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

	if sprite != null and sprite.sprite_frames != null and sprite.sprite_frames.has_animation(&"slide_out"):
		sprite.play(&"slide_out")

	var sprite_height: float = pivot.size.y * pivot.scale.y if pivot != null else 240.0
	var exit_y: float = size.y + maxf(sprite_height * 0.85, 220.0)

	_tween = create_tween()
	_tween.set_parallel(true)
	_tween.tween_property(pivot, "position:y", exit_y, slide_out_duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_property(pivot, "modulate:a", 0.0, slide_out_duration * 0.85)
	if vignette != null:
		_tween.tween_property(vignette, "modulate:a", 0.0, slide_out_duration * 0.75)
	_tween.tween_method(_set_blur_strength, _get_blur_strength(), 0.0, slide_out_duration * 0.8)

	_tween.chain().tween_callback(reset_overlay)


func reset_overlay() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	set_process(false)
	_is_active = false
	visible = false
	_set_blur_strength(0.0)
	if vignette != null:
		vignette.modulate.a = 0.0
	if pivot != null:
		pivot.modulate.a = 1.0
		pivot.rotation_degrees = 0.0
		pivot.scale = Vector2.ONE


func _get_blur_strength() -> float:
	if blur_layer != null and blur_layer.material is ShaderMaterial:
		return float((blur_layer.material as ShaderMaterial).get_shader_parameter("blur_strength"))
	return 0.0


func _set_blur_strength(value: float) -> void:
	if blur_layer == null:
		return
	if blur_layer.material is ShaderMaterial:
		var mat := blur_layer.material as ShaderMaterial
		mat.set_shader_parameter("blur_strength", value)
		blur_layer.visible = value > 0.001
	else:
		blur_layer.modulate.a = clampf(value * 0.22, 0.0, 0.55)
		blur_layer.visible = blur_layer.modulate.a > 0.001

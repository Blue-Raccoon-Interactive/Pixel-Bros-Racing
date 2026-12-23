class_name OilSlick
extends Area2D

@export var owner_grace_time: float = 0.35
@export var spin_duration: float = 1.2
@export var spin_speed: float = 10.0
@export_range(0.1, 1.0, 0.05) var slip_drag_multiplier: float = 0.55
@export_range(0.8, 2.0, 0.05) var slide_speed_multiplier: float = 1.05

@export var spawn_anim_name: StringName = &"spawn"
@export var loop_anim_name: StringName = &"loop"

@onready var anim_sprite: AnimatedSprite2D = get_node_or_null("AnimatedSprite2D")

var owner_kart: Kart = null
var item_data: OilSlickItemData = null

var _age: float = 0.0
var _consumed: bool = false


func setup(data: OilSlickItemData, creator: Kart) -> void:
	item_data = data
	owner_kart = creator
	if data != null:
		owner_grace_time = data.owner_grace_time
		spin_duration = data.spin_duration
		spin_speed = data.spin_speed
		slip_drag_multiplier = data.slip_drag_multiplier
		if "slide_speed_multiplier" in data:
			slide_speed_multiplier = float(data.get("slide_speed_multiplier"))


func _ready() -> void:
	monitoring = true
	monitorable = false
	body_entered.connect(_on_body_entered)
	area_entered.connect(_on_area_entered)

	_setup_animations()


func _setup_animations() -> void:
	if anim_sprite == null or anim_sprite.sprite_frames == null:
		return

	anim_sprite.animation_finished.connect(_on_animation_finished)

	if anim_sprite.sprite_frames.has_animation(spawn_anim_name):
		anim_sprite.play(spawn_anim_name)
	elif anim_sprite.sprite_frames.has_animation(loop_anim_name):
		anim_sprite.play(loop_anim_name)


func _on_animation_finished() -> void:
	if _consumed or anim_sprite == null or anim_sprite.sprite_frames == null:
		return

	if anim_sprite.animation == spawn_anim_name and anim_sprite.sprite_frames.has_animation(loop_anim_name):
		anim_sprite.play(loop_anim_name)


func _process(delta: float) -> void:
	_age += delta


func _on_body_entered(body: Node) -> void:
	_try_affect_kart(body)


func _on_area_entered(area: Area2D) -> void:
	_try_affect_kart(area.get_parent())


func _try_affect_kart(node: Node) -> void:
	if _consumed:
		return

	var kart := node as Kart
	if kart == null:
		return

	# Ignora quem lançou apenas nos primeiros instantes; depois ele pode ativar.
	if kart == owner_kart and _age < owner_grace_time:
		return

	_consumed = true
	set_deferred("monitoring", false)

	var duration: float = spin_duration
	var speed: float = spin_speed
	var drag: float = slip_drag_multiplier
	var speed_mult: float = slide_speed_multiplier

	if item_data != null:
		duration = item_data.spin_duration
		speed = item_data.spin_speed
		drag = item_data.slip_drag_multiplier
		if "slide_speed_multiplier" in item_data:
			speed_mult = float(item_data.get("slide_speed_multiplier"))

	if kart.has_method("apply_oil_slick"):
		kart.call("apply_oil_slick", duration, speed, drag, speed_mult)
	elif kart.has_node("KartEffects"):
		var effects := kart.get_node("KartEffects")
		if effects.has_method("apply_oil_slick"):
			effects.call("apply_oil_slick", duration, speed, drag, speed_mult)

	queue_free()

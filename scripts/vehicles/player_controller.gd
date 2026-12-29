extends Node

@export var kart: Kart
@onready var _settings = get_node("/root/GameState").settings

const USE_ITEM_ACTION := &"use_item"


func _physics_process(_delta: float) -> void:
	if kart == null:
		return

	var steering := _steering_strength(&"steer_right") - _steering_strength(&"steer_left")

	var throttle: float = 0.0

	if Input.is_action_pressed(&"accelerate") and not _settings.is_keyboard_action_suppressed(&"accelerate"):
		throttle = 1.0
	elif Input.is_action_pressed(&"brake") and not _settings.is_keyboard_action_suppressed(&"brake"):
		throttle = -1.0

	kart.set_controls(steering, throttle)

	# Usa o item equipado ao pressionar a ação (só no pressionar, não segurado).
	if Input.is_action_just_pressed(USE_ITEM_ACTION) and not _settings.is_keyboard_action_suppressed(USE_ITEM_ACTION):
		kart.use_item()


func _steering_strength(action: StringName) -> float:
	return 0.0 if _settings.is_keyboard_action_suppressed(action) else Input.get_action_strength(action)

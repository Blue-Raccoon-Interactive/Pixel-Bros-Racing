extends Node

@export var kart: Kart

## Tecla de uso de item (definida em project.godot).
const USE_ITEM_ACTION: String = "use_item"


func _physics_process(_delta: float) -> void:
	if kart == null:
		return

	var steering: float = Input.get_axis(
		"steer_left", "steer_right"
	)

	var throttle: float = 0.0

	if Input.is_action_pressed("accelerate"):
		throttle = 1.0
	elif Input.is_action_pressed("brake"):
		throttle = -1.0

	kart.set_controls(steering, throttle)

	# Usa o item equipado ao pressionar a ação (só no pressionar, não segurado).
	if Input.is_action_just_pressed(USE_ITEM_ACTION):
		kart.use_item()

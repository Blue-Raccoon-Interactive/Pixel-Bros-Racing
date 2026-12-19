class_name NitroItemData
extends TimedItemData

@export var speed_multiplier: float = 1.6


func _init() -> void:
	if id == &"":
		id = &"nitro"
	if display_name.is_empty():
		display_name = "Nitro"


func activate(kart: Kart) -> void:
	if kart == null or not is_instance_valid(kart) or kart.effects == null:
		return
	kart.effects.apply_speed_multiplier(speed_multiplier, duration, effect_color)

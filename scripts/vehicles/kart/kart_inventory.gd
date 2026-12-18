class_name KartInventory
extends Node

signal item_equipped(item_type: String)
signal item_used(item_type: String)

var equipped_item_type: String = ""
var _effect_duration: float = 0.0


func equip_item(item_type: String, effect_duration: float) -> bool:
	if equipped_item_type != "":
		return false
	equipped_item_type = item_type
	_effect_duration = effect_duration
	item_equipped.emit(item_type)
	return true


func has_item() -> bool:
	return equipped_item_type != ""


func get_equipped_item() -> String:
	return equipped_item_type


func clear_slot() -> void:
	equipped_item_type = ""
	_effect_duration = 0.0


func use_item(kart: Kart, effects: KartEffects) -> bool:
	if equipped_item_type == "":
		return false

	var used_type: String = equipped_item_type
	var duration: float = _effect_duration
	clear_slot()

	_activate_item_effect(used_type, duration, kart, effects)
	item_used.emit(used_type)
	return true


func _activate_item_effect(
	item_type: String,
	duration: float,
	_kart: Kart,
	effects: KartEffects
) -> void:
	match item_type:
		"melzition_and_chupeticion":
			if effects != null:
				effects.apply_speed_effect(1.6, duration)
		_:
			push_warning("Kart: efeito de item não implementado para '%s'." % item_type)

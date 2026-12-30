class_name KartInventory
extends Node

signal item_equipped(item: ItemData)
signal item_used(item: ItemData)

var equipped_item: ItemData
var _grant_revision := 0
var _activating := false


func equip_item_data(item: ItemData) -> bool:
	if equipped_item != null or item == null or _activating:
		return false
	equipped_item = item
	_grant_revision += 1
	item_equipped.emit(item)
	return true


func has_item() -> bool:
	return equipped_item != null


func get_equipped_item() -> ItemData:
	return equipped_item


## Zero representa um slot vazio; equipar novamente gera outra concessão.
func get_grant_revision() -> int:
	return _grant_revision if equipped_item != null else 0


func clear_slot() -> void:
	equipped_item = null


func reset_race_inventory() -> void:
	clear_slot()
	_grant_revision = 0


func use_item(kart: Kart) -> bool:
	if equipped_item == null or _activating:
		return false

	var used: ItemData = equipped_item
	_activating = true
	var activated := used.activate(kart)
	_activating = false
	if not activated:
		return false
	clear_slot()
	item_used.emit(used)
	return true

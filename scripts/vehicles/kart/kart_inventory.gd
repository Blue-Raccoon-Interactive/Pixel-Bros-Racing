class_name KartInventory
extends Node

signal item_equipped(item: ItemData)
signal item_used(item: ItemData)

var equipped_item: ItemData


func equip_item_data(item: ItemData) -> bool:
	if equipped_item != null or item == null:
		return false
	equipped_item = item
	item_equipped.emit(item)
	return true


func has_item() -> bool:
	return equipped_item != null


func get_equipped_item() -> ItemData:
	return equipped_item


func clear_slot() -> void:
	equipped_item = null


func use_item(kart: Kart) -> bool:
	if equipped_item == null:
		return false

	var used: ItemData = equipped_item
	clear_slot()
	used.activate(kart)
	item_used.emit(used)
	return true

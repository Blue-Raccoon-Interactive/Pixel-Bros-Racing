class_name ShieldItemData
extends TimedItemData

@export var max_hits: int = 1
@export var break_on_hit: bool = true
@export var activate_audio: AudioStream
@export var block_audio: AudioStream
@export var expire_audio: AudioStream


func _init() -> void:
	duration = 6.0


func activate(kart: Kart) -> bool:
	if not is_instance_valid(kart) or not kart.is_inside_tree():
		return false
	kart.activate_shield(self)
	return true

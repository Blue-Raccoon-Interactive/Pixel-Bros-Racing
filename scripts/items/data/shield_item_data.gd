class_name ShieldItemData
extends TimedItemData

@export var max_hits: int = 1
@export var break_on_hit: bool = true
@export var activate_audio: AudioStream
@export var block_audio: AudioStream
@export var expire_audio: AudioStream

@export_group("Configuração de áudio")
@export var audio_bus: StringName = &"SFX"
@export_range(-40.0, 15.0, 0.5) var audio_volume_db: float = -3.0
@export_range(50.0, 5000.0, 10.0) var audio_max_distance: float = 600.0
@export_range(0.1, 5.0, 0.1) var audio_attenuation: float = 1.0


func _init() -> void:
	duration = 6.0


func activate(kart: Kart) -> bool:
	if not is_instance_valid(kart) or not kart.is_inside_tree():
		return false
	kart.activate_shield(self)
	return true

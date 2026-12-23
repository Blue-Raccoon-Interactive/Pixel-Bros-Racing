class_name RaccoonBagItemData
extends DeployableItemData

@export_group("Guaxinim na Tela")
@export var cling_duration: float = 2.2
@export var slide_out_duration: float = 0.38
@export var active_scale: Vector2 = Vector2(5.0, 5.0)
@export var vignette_alpha: float = 0.22
@export var blur_strength: float = 1.2

@export_group("Colisao do Saco")
@export_range(0.5, 1.5, 0.05) var consume_distance_ratio: float = 0.85
@export var kart_hit_margin: float = 18.0
@export var idle_anim_name: StringName = &"idle"
@export var pop_anim_name: StringName = &"pop"

@export_group("Audio Opcional")
@export var trigger_audio: AudioStream
@export var cling_audio: AudioStream


func _init() -> void:
	display_name = "Saco de Guaxinim"
	drop_distance = 36.0
	owner_grace_time = 0.35

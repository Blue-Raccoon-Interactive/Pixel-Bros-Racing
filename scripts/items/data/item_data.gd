class_name ItemData
extends Resource

@export var id: StringName = &""
@export var display_name: String = ""
@export var icon: Texture2D


func activate(_kart: Kart) -> void:
	push_warning("ItemData '%s' não implementa activate()." % String(id))

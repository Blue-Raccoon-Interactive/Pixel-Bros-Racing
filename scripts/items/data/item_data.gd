class_name ItemData
extends Resource

@export var id: StringName = &""
@export var display_name: String = ""
@export var icon: Texture2D


## Retorna true quando a ativação foi executada e o slot pode ser consumido.
func activate(_kart: Kart) -> bool:
	push_warning("ItemData '%s' não implementa activate()." % String(id))
	return false

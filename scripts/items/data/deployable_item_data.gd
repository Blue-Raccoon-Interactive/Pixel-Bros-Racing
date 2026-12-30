class_name DeployableItemData
extends ItemData

## Cena instanciada na pista (ex.: oil_slick.tscn).
@export var hazard_scene: PackedScene

## Distância para trás do kart ao soltar (+Y local, já que a frente é Vector2.UP).
@export var drop_distance: float = 36.0

## Tempo de imunidade do dono após soltar para não ativar na hora.
@export var owner_grace_time: float = 0.35


func activate(kart: Kart) -> bool:
	if not is_instance_valid(kart) or not kart.is_inside_tree() or hazard_scene == null:
		return false

	var hazard := hazard_scene.instantiate()
	if hazard == null:
		return false

	var parent_node: Node = kart.get_tree().current_scene
	if parent_node == null:
		parent_node = kart.get_parent()

	var offset := Vector2(0.0, drop_distance).rotated(kart.global_rotation)
	if hazard is Node2D:
		var node_2d := hazard as Node2D
		node_2d.global_position = kart.global_position + offset
		node_2d.rotation = kart.global_rotation

	if hazard.has_method("setup"):
		if self is OilSlickItemData and hazard is OilSlick:
			(hazard as OilSlick).setup(self as OilSlickItemData, kart)
		else:
			hazard.call("setup", self, kart)
	elif "owner_kart" in hazard:
		hazard.set("owner_kart", kart)

	parent_node.add_child(hazard)
	return true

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

	var angle := kart.global_rotation
	var position := kart.global_position + Vector2(0.0, drop_distance).rotated(angle)
	if kart.race_id != 0:
		return kart.deploy_race_hazard.is_valid() and kart.deploy_race_hazard.call(self, position, angle, kart)

	var parent_node: Node = kart.get_tree().current_scene
	if parent_node == null:
		parent_node = kart.get_parent()
	return create_hazard(parent_node, position, angle, kart) != null


func create_hazard(parent_node: Node, position: Vector2, angle: float, creator: Kart,
		can_hit: Callable = Callable(), replica: bool = false) -> Area2D:
	if hazard_scene == null:
		return null
	var node = hazard_scene.instantiate()
	if node == null:
		return null
	if self is OilSlickItemData and node is OilSlick:
		node.setup(self as OilSlickItemData, creator if not can_hit.is_valid() else null)
	elif self is RaccoonBagItemData and node is RaccoonBag:
		node.setup(self as RaccoonBagItemData, creator if not can_hit.is_valid() else null)
	else:
		node.free()
		return null

	node.can_hit = can_hit
	node.visual_replica = replica
	if can_hit.is_valid():
		node.owner_race_id = creator.race_id
	var world := Transform2D(angle, node.scale, node.skew, position)
	node.transform = parent_node.global_transform.affine_inverse() * world if parent_node is Node2D else world
	parent_node.add_child(node)
	return node

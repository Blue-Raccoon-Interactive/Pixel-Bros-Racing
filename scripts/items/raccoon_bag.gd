class_name RaccoonBag
extends Area2D

signal triggered(kart: Kart, data: RaccoonBagItemData, world_position: Vector2)

@export var owner_grace_time: float = 0.35

@export_group("Colisao do Saco")
@export_range(0.5, 1.5, 0.05) var consume_distance_ratio: float = 0.85
@export var kart_hit_margin: float = 18.0

@export_group("Animacoes")
@export var idle_anim_name: StringName = &"idle"

@export_group("Audio Opcional")
@export var trigger_audio: AudioStream

@onready var anim_sprite: AnimatedSprite2D = get_node_or_null("AnimatedSprite2D")
@onready var collision_shape: CollisionShape2D = get_node_or_null("CollisionShape2D")

var owner_kart: Kart = null
var item_data: RaccoonBagItemData = null

var _age: float = 0.0
var _consumed: bool = false
var _tracked_karts: Array[Kart] = []


func setup(data: RaccoonBagItemData, creator: Kart) -> void:
	item_data = data
	owner_kart = creator

	if data != null:
		owner_grace_time = data.owner_grace_time
		consume_distance_ratio = data.consume_distance_ratio
		kart_hit_margin = data.kart_hit_margin
		idle_anim_name = data.idle_anim_name
		if data.trigger_audio != null:
			trigger_audio = data.trigger_audio


func _ready() -> void:
	monitoring = true
	monitorable = false

	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	area_entered.connect(_on_area_entered)
	area_exited.connect(_on_area_exited)

	_play_idle_animation()


func _play_idle_animation() -> void:
	if anim_sprite == null or anim_sprite.sprite_frames == null:
		return
	if anim_sprite.sprite_frames.has_animation(idle_anim_name):
		anim_sprite.play(idle_anim_name)
	else:
		push_warning("RaccoonBag: animacao '%s' nao encontrada. Disponiveis: %s" % [
			String(idle_anim_name),
			str(anim_sprite.sprite_frames.get_animation_names())
		])


func _process(delta: float) -> void:
	_age += delta
	if _consumed:
		return

	var radius: float = _get_collision_radius()
	var threshold: float = radius * consume_distance_ratio + kart_hit_margin

	for i in range(_tracked_karts.size() - 1, -1, -1):
		var kart: Kart = _tracked_karts[i]
		if kart == null or not is_instance_valid(kart):
			_tracked_karts.remove_at(i)
			continue

		if kart == owner_kart and _age < owner_grace_time:
			continue

		if kart.global_position.distance_to(global_position) <= threshold:
			_consume_for_kart(kart)
			return


func _get_collision_radius() -> float:
	if collision_shape == null or collision_shape.shape == null:
		return 24.0
	if collision_shape.shape is CircleShape2D:
		return (collision_shape.shape as CircleShape2D).radius * maxf(scale.x, scale.y)
	if collision_shape.shape is CapsuleShape2D:
		var cap := collision_shape.shape as CapsuleShape2D
		return cap.radius * maxf(scale.x, scale.y)
	return 24.0


func _on_body_entered(body: Node) -> void:
	_track_node(body)


func _on_body_exited(body: Node) -> void:
	_untrack_node(body)


func _on_area_entered(area: Area2D) -> void:
	_track_node(area)


func _on_area_exited(area: Area2D) -> void:
	_untrack_node(area)


func _track_node(node: Node) -> void:
	if _consumed or node == null:
		return
	var kart := _resolve_kart(node)
	if kart == null:
		return
	if not _tracked_karts.has(kart):
		_tracked_karts.append(kart)


func _untrack_node(node: Node) -> void:
	var kart := _resolve_kart(node)
	if kart != null:
		_tracked_karts.erase(kart)


func _resolve_kart(node: Node) -> Kart:
	var current: Node = node
	while current != null:
		if current is Kart:
			return current as Kart
		current = current.get_parent()
	return null


func _consume_for_kart(kart: Kart) -> void:
	if _consumed:
		return

	_consumed = true
	set_deferred("monitoring", false)
	if collision_shape != null:
		collision_shape.set_deferred("disabled", true)
	_tracked_karts.clear()

	var hit_pos: Vector2 = global_position

	if kart != null and is_instance_valid(kart):
		if kart.has_method("try_absorb_hazard") and kart.call("try_absorb_hazard", self, hit_pos):
			queue_free()
			return

	triggered.emit(kart, item_data, hit_pos)

	_notify_hud_or_kart(kart, hit_pos)
	_play_trigger_audio(hit_pos)

	queue_free()


func _get_animation_duration(anim_name: StringName) -> float:
	if anim_sprite == null or anim_sprite.sprite_frames == null:
		return 0.0
	var frames := anim_sprite.sprite_frames
	var count: int = frames.get_frame_count(anim_name)
	var fps: float = frames.get_animation_speed(anim_name)
	if count <= 0 or fps <= 0.0:
		return 0.0
	var total: float = 0.0
	for i in range(count):
		total += frames.get_frame_duration(anim_name, i) / fps
	return total


func _notify_hud_or_kart(kart: Kart, _hit_pos: Vector2) -> void:
	if kart == null or not is_instance_valid(kart):
		return

	var overlays := get_tree().get_nodes_in_group("raccoon_hud_overlay")

	for node in overlays:
		if node is RaccoonHudOverlay:
			var overlay := node as RaccoonHudOverlay
			var ok := overlay.is_local_target(kart)
			if ok:
				overlay.trigger_cling(item_data)
				return

func _trigger_local_overlay_for_kart(kart: Kart, data: RaccoonBagItemData) -> void:
	var overlays := get_tree().get_nodes_in_group("raccoon_hud_overlay")

	for node in overlays:
		if node is RaccoonHudOverlay:
			var overlay := node as RaccoonHudOverlay
			push_warning("Bag kart=%s (%s) | overlay_target=%s (%s)" % [
				kart.name,
				str(kart.get_instance_id()),
				overlay.target_kart.name if overlay.target_kart != null else "NULL",
				str(overlay.target_kart.get_instance_id()) if overlay.target_kart != null else "0"
			])
			if overlay.is_local_target(kart):
				overlay.trigger_cling(data)
				return


@rpc("any_peer", "call_local", "reliable")
func _rpc_client_trigger_raccoon(kart_path: NodePath, data_path: String) -> void:
	var hit_kart := get_node_or_null(kart_path) as Kart
	if hit_kart == null:
		return

	var data: RaccoonBagItemData = null
	if data_path != "" and ResourceLoader.exists(data_path):
		data = load(data_path) as RaccoonBagItemData

	_trigger_local_overlay_for_kart(hit_kart, data)


func _play_trigger_audio(hit_pos: Vector2) -> void:
	if trigger_audio == null:
		return
	var parent_node: Node = get_tree().current_scene
	if parent_node == null:
		parent_node = get_parent()
	if parent_node == null:
		return

	var player := AudioStreamPlayer2D.new()
	player.stream = trigger_audio
	player.global_position = hit_pos
	parent_node.add_child(player)
	player.play()
	player.finished.connect(player.queue_free)

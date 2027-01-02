class_name RaccoonBag
extends Area2D

signal triggered(kart: Kart, data: RaccoonBagItemData, world_position: Vector2)
signal impacted(kart: Kart, result: Kart.HazardImpact, origin: Vector2, angle: float)

@export var owner_grace_time: float = 0.35

@export_group("Colisao do Saco")
@export_range(0.5, 1.5, 0.05) var consume_distance_ratio: float = 0.85
@export var kart_hit_margin: float = 18.0

@export_group("Animacoes")
@export var idle_anim_name: StringName = &"idle"

@export_group("Audio Opcional")
@export var trigger_audio: AudioStream

@export_range(-40.0, 20.0, 0.5) var trigger_volume_db: float = -6.0
@export_range(100.0, 5000.0, 50.0) var trigger_max_distance: float = 1000.0

@onready var anim_sprite: AnimatedSprite2D = get_node_or_null("AnimatedSprite2D")
@onready var collision_shape: CollisionShape2D = get_node_or_null("CollisionShape2D")
@onready var audio_soltar_saco: AudioStreamPlayer2D = $AudioSoltarSaco


var owner_kart: Kart = null
var item_data: RaccoonBagItemData = null
var owner_race_id := 0
var can_hit: Callable
var visual_replica := false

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
	monitoring = not visual_replica
	monitorable = false
	set_process(not visual_replica)
	if not visual_replica:
		body_entered.connect(_on_body_entered)
		body_exited.connect(_on_body_exited)
		area_entered.connect(_on_area_entered)
		area_exited.connect(_on_area_exited)

	_play_idle_animation()
	audio_soltar_saco.play()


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

		if (kart == owner_kart or (owner_race_id != 0 and kart.race_id == owner_race_id)) \
				and _age < owner_grace_time:
			continue

		if kart.global_position.distance_to(global_position) <= threshold:
			if _consume_for_kart(kart):
				return


func _get_collision_radius() -> float:
	if collision_shape == null or collision_shape.shape == null:
		return 24.0
	if collision_shape.shape is CircleShape2D:
		return (collision_shape.shape as CircleShape2D).radius * maxf(global_scale.x, global_scale.y)
	if collision_shape.shape is CapsuleShape2D:
		var cap := collision_shape.shape as CapsuleShape2D
		return cap.radius * maxf(global_scale.x, global_scale.y)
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


func _consume_for_kart(kart: Kart) -> bool:
	if _consumed or visual_replica or (can_hit.is_valid() and not can_hit.call(self, kart)):
		return false

	_consumed = true
	set_deferred("monitoring", false)
	if collision_shape != null:
		collision_shape.set_deferred("disabled", true)
	_tracked_karts.clear()

	var hit_pos: Vector2 = global_position

	var blocked := kart.try_absorb_hazard(self, hit_pos)
	if not blocked:
		triggered.emit(kart, item_data, hit_pos)
	if can_hit.is_valid():
		impacted.emit(kart, Kart.HazardImpact.BLOCKED if blocked else Kart.HazardImpact.APPLIED, hit_pos, global_rotation)
	elif not blocked:
		_notify_hud(kart, hit_pos)
		if _is_local_player(kart):
			play_trigger_audio(hit_pos)

	queue_free()
	return true


func _notify_hud(kart: Kart, hit_pos: Vector2) -> void:
	for overlay: RaccoonHudOverlay in get_tree().get_nodes_in_group("raccoon_hud_overlay"):
		if overlay.try_trigger_for_kart(kart, item_data, hit_pos):
			return


func play_trigger_audio(hit_pos: Vector2) -> void:
	if trigger_audio == null:
		return

	var parent_node := get_tree().current_scene
	if parent_node == null:
		return

	var player := AudioStreamPlayer2D.new()
	player.stream = trigger_audio
	player.bus = &"SFX"
	player.volume_db = trigger_volume_db
	player.max_distance = trigger_max_distance

	parent_node.add_child(player)
	player.global_position = hit_pos
	player.finished.connect(player.queue_free)
	player.play()


func _is_local_player(kart: Kart) -> bool:
	for node in get_tree().get_nodes_in_group("raccoon_hud_overlay"):
		if node is RaccoonHudOverlay:
			if node.is_local_target(kart):
				return true

	return false

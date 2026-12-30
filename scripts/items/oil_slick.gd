class_name OilSlick
extends Area2D

signal impacted(kart: Kart, result: Kart.HazardImpact, origin: Vector2, angle: float)

@export var owner_grace_time: float = 0.35
@export var spin_duration: float = 1.2
@export var spin_speed: float = 10.0
@export_range(0.1, 1.0, 0.05) var slip_drag_multiplier: float = 0.55
@export_range(0.5, 1.0, 0.05) var slide_speed_multiplier: float = 1.0

## Fração do raio da poça (0.0 a 1.0+) usada no threshold.
@export_range(0.5, 1.5, 0.05) var consume_distance_ratio: float = 0.85
## Margem extra (em px) para compensar a largura do kart ao raspar na poça.
@export var kart_hit_margin: float = 18.0

@export var spawn_anim_name: StringName = &"spawn"
@export var loop_anim_name: StringName = &"loop"

@export_group("Particulas de Respingo (GPU)")
@export var align_to_kart_sides: bool = true
@export var cleanup_extra_time: float = 0.35

@onready var anim_sprite: AnimatedSprite2D = get_node_or_null("AnimatedSprite2D")
@onready var collision_shape: CollisionShape2D = get_node_or_null("CollisionShape2D")
@onready var splash_particles: GPUParticles2D = get_node_or_null("SplashParticles")
@onready var audio_soltar: AudioStreamPlayer2D = $AudioSoltarOleo
@onready var audio_derrapar: AudioStreamPlayer2D = $AudioDerraparOleo

var owner_kart: Kart = null
var item_data: OilSlickItemData = null
var owner_race_id := 0
var can_hit: Callable
var visual_replica := false

var _age: float = 0.0
var _consumed: bool = false
var _tracked_karts: Array[Kart] = []


func setup(data: OilSlickItemData, creator: Kart) -> void:
	item_data = data
	owner_kart = creator
	if data != null:
		owner_grace_time = data.owner_grace_time
		spin_duration = data.spin_duration
		spin_speed = data.spin_speed
		slip_drag_multiplier = data.slip_drag_multiplier
		if "slide_speed_multiplier" in data:
			slide_speed_multiplier = float(data.get("slide_speed_multiplier"))


func _ready() -> void:
	monitoring = not visual_replica
	monitorable = false
	set_process(not visual_replica)
	if not visual_replica:
		body_entered.connect(_on_body_entered)
		body_exited.connect(_on_body_exited)
		area_entered.connect(_on_area_entered)
		area_exited.connect(_on_area_exited)

	if splash_particles != null:
		splash_particles.emitting = false
		splash_particles.one_shot = true
		splash_particles.local_coords = false

	_setup_animations()
	audio_soltar.play()


func _setup_animations() -> void:
	if anim_sprite == null or anim_sprite.sprite_frames == null:
		return

	anim_sprite.animation_finished.connect(_on_animation_finished)

	if anim_sprite.sprite_frames.has_animation(spawn_anim_name):
		anim_sprite.play(spawn_anim_name)
	elif anim_sprite.sprite_frames.has_animation(loop_anim_name):
		anim_sprite.play(loop_anim_name)


func _on_animation_finished() -> void:
	if _consumed or anim_sprite == null or anim_sprite.sprite_frames == null:
		return

	if anim_sprite.animation == spawn_anim_name and anim_sprite.sprite_frames.has_animation(loop_anim_name):
		anim_sprite.play(loop_anim_name)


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
	_track_node(area.get_parent())


func _on_area_exited(area: Area2D) -> void:
	_untrack_node(area.get_parent())


func _track_node(node: Node) -> void:
	if _consumed:
		return
	var kart := node as Kart
	if kart == null:
		return
	if not _tracked_karts.has(kart):
		_tracked_karts.append(kart)


func _untrack_node(node: Node) -> void:
	var kart := node as Kart
	if kart != null:
		_tracked_karts.erase(kart)


func _consume_for_kart(kart: Kart) -> bool:
	if _consumed or visual_replica or (can_hit.is_valid() and not can_hit.call(self, kart)):
		return false
	_consumed = true
	var result := kart.apply_oil_slick(spin_duration, spin_speed, slip_drag_multiplier, slide_speed_multiplier)
	if result == Kart.HazardImpact.INVALID:
		_consumed = false
		return false
	set_deferred("monitoring", false)
	_tracked_karts.clear()

	var origin := splash_particles.global_position if splash_particles != null else global_position
	var angle := _splash_angle(kart)
	if can_hit.is_valid():
		impacted.emit(kart, result, origin, angle)
	else:
		var parent_node := get_tree().current_scene
		play_splash(parent_node if parent_node != null else get_parent(), origin, angle)
	queue_free()
	return true


func _splash_angle(kart: Kart) -> float:
	if not align_to_kart_sides:
		return splash_particles.global_rotation if splash_particles != null else global_rotation
	var direction := kart.velocity.normalized() if kart.velocity.length_squared() > 1.0 else Vector2.UP.rotated(kart.global_rotation)
	return Vector2(-direction.y, direction.x).angle()


func play_splash(parent_node: Node, origin: Vector2, angle: float) -> void:
	if parent_node == null:
		return

	# Deixa o som terminar mesmo depois que a poça for removida.
	if audio_derrapar != null and audio_derrapar.stream != null:
		audio_derrapar.reparent(parent_node, false)
		audio_derrapar.global_position = origin
		audio_derrapar.finished.connect(audio_derrapar.queue_free)
		audio_derrapar.play()
		audio_derrapar = null

	if splash_particles == null:
		return
	var lifetime: float = maxf(splash_particles.lifetime, 0.1)

	# Desanexa da poça antes do queue_free() para o burst terminar na pista.
	splash_particles.reparent(parent_node, false)
	splash_particles.global_position = origin
	splash_particles.global_rotation = angle
	splash_particles.one_shot = true
	splash_particles.restart()
	splash_particles.emitting = true

	var fx := splash_particles
	splash_particles = null
	var cleanup := fx.create_tween()
	cleanup.tween_interval(lifetime + cleanup_extra_time)
	cleanup.tween_callback(fx.queue_free)

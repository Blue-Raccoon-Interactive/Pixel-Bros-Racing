class_name OilSlick
extends Area2D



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

##Audios
@onready var audio_soltar: AudioStreamPlayer2D = $AudioSoltarOleo
@onready var audio_derrapar: AudioStreamPlayer2D = $AudioDerraparOleo

var owner_kart: Kart = null
var item_data: OilSlickItemData = null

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
	monitoring = true
	monitorable = false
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


func _consume_for_kart(kart: Kart) -> void:
	if _consumed:
		return

	_consumed = true
	set_deferred("monitoring", false)
	_tracked_karts.clear()

	var duration: float = spin_duration
	var speed: float = spin_speed
	var drag: float = slip_drag_multiplier
	var speed_mult: float = slide_speed_multiplier

	if item_data != null:
		duration = item_data.spin_duration
		speed = item_data.spin_speed
		drag = item_data.slip_drag_multiplier
		if "slide_speed_multiplier" in item_data:
			speed_mult = float(item_data.get("slide_speed_multiplier"))

	if kart.has_method("apply_oil_slick"):
		kart.call("apply_oil_slick", duration, speed, drag, speed_mult)
	elif kart.has_node("Effects"):
		var effects := kart.get_node("Effects")
		if effects.has_method("apply_oil_slick"):
			effects.call("apply_oil_slick", duration, speed, drag, speed_mult)

		_trigger_scene_splash_particles(kart)
	visible = false

	if audio_derrapar.stream != null:
		var audio_fx := AudioStreamPlayer2D.new()
		var audio_parent: Node = get_tree().current_scene
		if audio_parent == null:
			audio_parent = get_parent()

		audio_parent.add_child(audio_fx)
		audio_fx.global_position = global_position
		audio_fx.stream = audio_derrapar.stream
		audio_fx.bus = &"SFX"
		audio_fx.volume_db = audio_derrapar.volume_db
		audio_fx.max_distance = audio_derrapar.max_distance
		audio_fx.finished.connect(audio_fx.queue_free)
		audio_fx.play()

	queue_free()


func _trigger_scene_splash_particles(kart: Kart) -> void:
	if splash_particles == null:
		return

	var parent_node: Node = get_tree().current_scene
	if parent_node == null:
		parent_node = get_parent()
	if parent_node == null:
		return

	var origin: Vector2 = splash_particles.global_position
	var world_z: int = splash_particles.z_index
	var lifetime: float = maxf(splash_particles.lifetime, 0.1)

	# Desanexa da poça antes do queue_free() para o burst terminar na pista.
	splash_particles.reparent(parent_node, false)
	splash_particles.global_position = origin
	splash_particles.z_index = world_z

	if align_to_kart_sides and kart != null:
		var move_dir: Vector2 = kart.velocity.normalized() if kart.velocity.length_squared() > 1.0 else Vector2.UP.rotated(kart.global_rotation)
		var right_dir: Vector2 = Vector2(-move_dir.y, move_dir.x)
		splash_particles.rotation = right_dir.angle()

	splash_particles.one_shot = true
	splash_particles.restart()
	splash_particles.emitting = true

	var fx := splash_particles
	splash_particles = null
	_schedule_cleanup(fx, lifetime + cleanup_extra_time)


func _schedule_cleanup(node: Node, delay: float) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var timer := tree.create_timer(delay, false)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(node):
			node.queue_free()
	)
	

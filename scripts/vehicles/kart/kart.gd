class_name Kart
extends CharacterBody2D

signal item_equipped(item: ItemData)
signal item_used(item: ItemData)
signal shield_state_changed(active: bool, remaining_ratio: float, charges: int)
signal item_effect_presented(event: ItemEffectEvent, sound: AudioStream)

enum ItemEffectEvent {
	INITIAL, NITRO_STARTED, NITRO_ENDED, SHIELD_ACTIVATED, SHIELD_BLOCKED,
	SHIELD_BROKEN, SHIELD_EXPIRED, SHIELD_CLEARED, CLEANUP,
}
enum HazardImpact { INVALID, APPLIED, BLOCKED }

@export_group("Identidade")
@export var kart_name: String = "Kart"
@export var archetype: String = "Equilibrado"
@export var kart_sprite_texture: Texture2D

@export_group("Fisica e Dirigibilidade")
@export var max_speed: float = 400.0
@export var acceleration: float = 350.0
@export var brake_force: float = 400.0
@export var reverse_max_speed: float = 150.0
@export var rotation_speed: float = 3.5
@export var friction: float = 160.0
@export var grip: float = 800.0
@export var steer_full_speed: float = 120.0
@export var wall_speed_factor: float = 0.8
@export_range(0.5, 1.2, 0.05) var boost_steer_scale: float = 0.85

@export_group("Colisao entre Karts")
@export var kart_bump_impulse: float = 65.0
@export_range(0.0, 0.8, 0.02) var kart_restitution: float = 0.16
@export var kart_continuous_push: float = 220.0


@export_group("Escudo")
@export var default_shield_data: ShieldItemData

@onready var animated_sprite: AnimatedSprite2D = $AnimatedSprite2D

#Audios:
@onready var turbo_audio: AudioStreamPlayer2D = $TurboAudio
@onready var engine_audio: AudioStreamPlayer2D = $EngineAudio
@onready var brake_audio: AudioStreamPlayer2D = $BrakeAudio
@onready var shield_visual: ShieldVisual = get_node_or_null("ShieldVisual") as ShieldVisual
@onready var shield_audio: AudioStreamPlayer2D = get_node_or_null("ShieldAudio") as AudioStreamPlayer2D

@onready var effects: KartEffects = get_node_or_null("Effects") as KartEffects
@onready var inventory: KartInventory = get_node_or_null("Inventory") as KartInventory
@onready var drift_marks: KartDriftMarks = get_node_or_null("DriftMarks") as KartDriftMarks
@onready var presentation: KartPresentation = get_node_or_null("Presentation") as KartPresentation

## ID estável na corrida LAN: peer ID humano, negativo para IA; 0 no single-player.
var race_id: int = 0
var deploy_race_hazard: Callable

var surface_multiplier: float = 1.0
var steer_input: float = 0.0
var throttle_input: float = 0.0

var _surface_zones: Array[GrassZone] = []
var _was_colliding: bool = false

var _shield_active: bool = false
var _shield_time_left: float = 0.0
var _shield_duration: float = 0.0
var _shield_charges: int = 0
var _shield_break_on_hit: bool = true
var _shield_block_audio: AudioStream = null
var _shield_expire_audio: AudioStream = null


func _ready() -> void:
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	add_to_group("race_kart")
	_ensure_components()
	
	if not effects.boost_state_changed.is_connected(_on_boost_state_changed):
		effects.boost_state_changed.connect(_on_boost_state_changed)

	effects.bind_sprite(animated_sprite)
	drift_marks.setup(self)
	presentation.setup(animated_sprite, engine_audio, brake_audio)
	if not inventory.item_equipped.is_connected(item_equipped.emit):
		inventory.item_equipped.connect(item_equipped.emit)
	if not inventory.item_used.is_connected(item_used.emit):
		inventory.item_used.connect(item_used.emit)


func _ensure_components() -> void:
	if effects == null:
		effects = KartEffects.new()
		effects.name = "Effects"
		add_child(effects)
	if inventory == null:
		inventory = KartInventory.new()
		inventory.name = "Inventory"
		add_child(inventory)
	if drift_marks == null:
		drift_marks = KartDriftMarks.new()
		drift_marks.name = "DriftMarks"
		add_child(drift_marks)
	if presentation == null:
		presentation = KartPresentation.new()
		presentation.name = "Presentation"
		add_child(presentation)


func _physics_process(delta: float) -> void:
	_step_shield(delta)
	_step_physics(delta)

	var forward: Vector2 = Vector2.UP.rotated(rotation)
	var right: Vector2 = Vector2.RIGHT.rotated(rotation)
	drift_marks.update_marks(self, forward, right)
	presentation.update_all(self, delta, forward, right)


# --- Itens e Efeitos (fachada pública) ---

func equip_item_data(item: ItemData) -> bool:
	return inventory.equip_item_data(item)

func has_item() -> bool:
	return inventory.has_item()

func get_equipped_item() -> ItemData:
	return inventory.get_equipped_item()

func use_item() -> bool:
	return inventory.use_item(self)

func apply_oil_slick(duration: float, spin_speed: float, grip_scale: float,
		speed_multiplier: float = 1.0) -> HazardImpact:
	if effects == null or duration <= 0.0:
		return HazardImpact.INVALID
	if try_absorb_hazard(null, global_position):
		return HazardImpact.BLOCKED
	var speed_cap := max_speed * surface_multiplier
	effects.apply_oil_slick(duration, spin_speed, grip_scale, speed_multiplier, velocity, speed_cap)
	return HazardImpact.APPLIED

func clear_item_effect() -> void:
	inventory.clear_slot()
	effects.clear_effects()
	deactivate_shield(false)
	item_used.emit(null)


func clear_race_effects() -> void:
	effects.clear_effects()
	deactivate_shield()
	present_item_effect(ItemEffectEvent.CLEANUP)


# --- Escudo ---

func has_active_shield() -> bool:
	return _shield_active and _shield_charges > 0


func get_shield_charges() -> int:
	return _shield_charges


func activate_shield(data: ShieldItemData = null) -> void:
	effects.clear_oil_slick()
	
	var cfg: ShieldItemData = data if data != null else default_shield_data
	var duration: float = cfg.duration if cfg != null else 6.0
	var charges: int = maxi(cfg.max_hits if cfg != null else 1, 1)

	_shield_active = true
	_shield_duration = maxf(duration, 0.1)
	_shield_time_left = _shield_duration
	_shield_charges = charges
	_shield_break_on_hit = cfg.break_on_hit if cfg != null else true
	_shield_block_audio = cfg.block_audio if cfg != null else null
	_shield_expire_audio = cfg.expire_audio if cfg != null else null
	
	if cfg != null and shield_audio != null:
		shield_audio.bus = cfg.audio_bus
		shield_audio.volume_db = cfg.audio_volume_db
		shield_audio.max_distance = cfg.audio_max_distance
		shield_audio.attenuation = cfg.audio_attenuation

	present_item_effect(ItemEffectEvent.SHIELD_ACTIVATED, cfg.activate_audio if cfg != null else null)
	shield_state_changed.emit(true, 1.0, _shield_charges)


func _dismiss_raccoon_overlay() -> void:
	var overlays := get_tree().get_nodes_in_group("raccoon_hud_overlay")
	for node in overlays:
		if node is RaccoonHudOverlay:
			var overlay := node as RaccoonHudOverlay
			if overlay.is_local_target(self):
				overlay.dismiss_for_kart(self)
				

## Retorna true se o escudo bloqueou o impacto (evitando stun/spin/overlay).
func try_absorb_hazard(_source: Node = null, _hit_pos: Vector2 = Vector2.ZERO) -> bool:
	if not has_active_shield():
		return false

	if _shield_break_on_hit:
		_shield_charges -= 1
		if _shield_charges <= 0:
			_end_shield(ItemEffectEvent.SHIELD_BROKEN, _shield_block_audio)
			return true

	present_item_effect(ItemEffectEvent.SHIELD_BLOCKED, _shield_block_audio)
	shield_state_changed.emit(true, clampf(_shield_time_left / maxf(_shield_duration, 0.1), 0.0, 1.0), _shield_charges)
	return true


func deactivate_shield(play_expire_sound: bool = false) -> void:
	if not _shield_active:
		return
	if play_expire_sound:
		_end_shield(ItemEffectEvent.SHIELD_EXPIRED, _shield_expire_audio)
	else:
		_end_shield(ItemEffectEvent.SHIELD_CLEARED, null)


func _end_shield(event: ItemEffectEvent, sound: AudioStream) -> void:
	_shield_active = false
	_shield_time_left = 0.0
	_shield_charges = 0
	_shield_duration = 0.0
	_shield_block_audio = null
	_shield_expire_audio = null
	present_item_effect(event, sound)
	shield_state_changed.emit(false, 0.0, 0)


func _step_shield(delta: float) -> void:
	if not _shield_active:
		return

	_shield_time_left -= delta
	if _shield_time_left <= 0.0:
		deactivate_shield(true)
		return

	shield_state_changed.emit(true, clampf(_shield_time_left / _shield_duration, 0.0, 1.0), _shield_charges)


## Usado pela simulação e pelas réplicas. Não altera física, proteção ou temporizadores.
func present_item_effect(event: ItemEffectEvent, sound: AudioStream = null) -> void:
	match event:
		ItemEffectEvent.NITRO_STARTED:
			presentation.set_nitro_active(true)
			turbo_audio.play()
		ItemEffectEvent.NITRO_ENDED:
			presentation.set_nitro_active(false)
		ItemEffectEvent.SHIELD_ACTIVATED:
			_dismiss_raccoon_overlay()
			if shield_visual != null:
				shield_visual.play_activate()
		ItemEffectEvent.SHIELD_BROKEN, ItemEffectEvent.SHIELD_EXPIRED, ItemEffectEvent.SHIELD_CLEARED:
			if shield_visual != null:
				shield_visual.play_deactivate()
		ItemEffectEvent.CLEANUP:
			_dismiss_raccoon_overlay()
			presentation.set_nitro_active(false, true)
			turbo_audio.stop()
			if shield_visual != null:
				shield_visual.hide_immediately()
			if shield_audio != null:
				shield_audio.stop()
	if sound != null:
		if shield_audio == null:
			shield_audio = AudioStreamPlayer2D.new()
			shield_audio.name = "ShieldAudio"
			shield_audio.bus = &"SFX"
			
			add_child(shield_audio)
		shield_audio.stream = sound
		shield_audio.play()
	item_effect_presented.emit(event, sound)


# --- Controles e Superfícies ---

func set_controls(steering: float, throttle: float) -> void:
	steer_input = clampf(steering, -1.0, 1.0)
	throttle_input = clampf(throttle, -1.0, 1.0)


func enter_surface(zone: GrassZone) -> void:
	if not _surface_zones.has(zone):
		_surface_zones.append(zone)
	_update_surface_multiplier()


func exit_surface(zone: GrassZone) -> void:
	_surface_zones.erase(zone)
	_update_surface_multiplier()


func get_surface_name() -> StringName:
	var slowest: GrassZone = null
	for zone in _surface_zones:
		if not is_instance_valid(zone):
			continue
		if slowest == null or zone.multiplier < slowest.multiplier:
			slowest = zone
	return slowest.surface_name if slowest != null else drift_marks.default_surface


func _update_surface_multiplier() -> void:
	var result: float = 1.0
	for zone in _surface_zones:
		if is_instance_valid(zone):
			result = minf(result, zone.multiplier)
	surface_multiplier = result


# --- Física e Colisões ---

func apply_external_impulse(impulse: Vector2, grip_reduction_time: float = -1.0) -> void:
	effects.apply_external_impulse(impulse, grip_reduction_time)


func _step_physics(delta: float) -> void:
	var grip_scale: float = effects.step(delta)
	var speed_mult: float = effects.get_speed_multiplier()
	var oil_spinning: bool = effects != null and effects.is_oil_slick_active()
	var boost_active: bool = effects != null and effects.is_boost_active()

	var forward: Vector2 = Vector2.UP.rotated(rotation)
	var raw_forward_speed: float = velocity.dot(forward) / maxf(speed_mult, 1.0)
	var base_forward_speed: float = clampf(raw_forward_speed, -reverse_max_speed, max_speed * surface_multiplier)
	var steer_factor: float = clampf(base_forward_speed / steer_full_speed, -1.0, 1.0)

	if oil_spinning:
		rotation += effects.get_oil_spin_speed() * delta
	else:
		var steer_scale: float = boost_steer_scale if boost_active else 1.0
		rotation += steer_input * rotation_speed * steer_factor * steer_scale * delta

	forward = Vector2.UP.rotated(rotation)
	var right: Vector2 = Vector2.RIGHT.rotated(rotation)

	var forward_speed: float = _compute_forward_speed(base_forward_speed, delta)
	var effective_grip: float = grip * grip_scale
	var lateral_speed: float = move_toward(velocity.dot(right), 0.0, effective_grip * delta)

	if oil_spinning:
		var slide_vel: Vector2 = effects.get_oil_slide_velocity()
		if slide_vel == Vector2.ZERO:
			slide_vel = forward * forward_speed
		var current_speed: float = velocity.length()
		var target_speed: float = minf(slide_vel.length(), max_speed * surface_multiplier)
		var blended_speed: float = move_toward(current_speed, target_speed, friction * delta)
		var dir: Vector2 = velocity.normalized() if velocity.length_squared() > 1.0 else slide_vel.normalized()
		velocity = dir * blended_speed + effects.external_velocity * 0.25
	else:
		var base_vel: Vector2 = forward * (forward_speed * speed_mult) + right * lateral_speed
		var speed_cap: float = max_speed * surface_multiplier * (speed_mult if boost_active else 1.0)
		if base_vel.length() > speed_cap:
			base_vel = base_vel.normalized() * speed_cap
		velocity = base_vel + effects.external_velocity

	move_and_slide()
	_handle_collisions(delta)


func _compute_forward_speed(current_speed: float, delta: float) -> float:
	var speed: float = current_speed
	var boost_active: bool = effects != null and effects.is_boost_active()

	if throttle_input > 0.0:
		var accel: float = acceleration * throttle_input
		if boost_active:
			accel = maxf(accel, effects.get_boost_launch_accel())
		speed = move_toward(speed, max_speed, accel * delta)
	elif throttle_input < 0.0:
		speed = move_toward(speed, -reverse_max_speed, brake_force * absf(throttle_input) * delta)
	elif boost_active:
		var target_base_speed: float = max_speed * effects.get_boost_base_speed_floor()
		var accel: float = maxf(effects.get_boost_launch_accel(), acceleration * 0.8)
		speed = move_toward(speed, target_base_speed, accel * delta)
	else:
		speed = move_toward(speed, 0.0, friction * delta)

	return clampf(speed, -reverse_max_speed, max_speed * surface_multiplier)


func _handle_collisions(delta: float) -> void:
	var collision_count: int = get_slide_collision_count()
	var colliding: bool = collision_count > 0
	var is_new_collision: bool = colliding and not _was_colliding
	effects.update_contact(get_slide_collision(0) if colliding else null, delta)

	var hit_wall: bool = false
	var played_sound: bool = false

	for i in collision_count:
		var collision: KinematicCollision2D = get_slide_collision(i)
		var collider := collision.get_collider() as Node

		if is_new_collision and not played_sound and presentation.play_collision_sound(self, collision):
			played_sound = true

		if collider is Kart:
			_resolve_kart_collision(collision, is_new_collision, delta)
		elif collider != null and collider.is_in_group("colisao_barreira"):
			hit_wall = true

	if is_new_collision and hit_wall:
		velocity *= wall_speed_factor
		effects.external_velocity *= 0.35
	elif colliding and hit_wall:
		var speed_cap: float = max_speed * surface_multiplier * effects.get_speed_multiplier()
		velocity = velocity.limit_length(speed_cap)

	_was_colliding = colliding


func _resolve_kart_collision(collision: KinematicCollision2D, is_initial_hit: bool, delta: float) -> void:
	var other_kart := collision.get_collider() as Kart
	if other_kart == null or not is_instance_valid(other_kart):
		return

	if get_instance_id() > other_kart.get_instance_id():
		return

	var to_other: Vector2 = other_kart.global_position - global_position
	var normal: Vector2 = to_other.normalized() if to_other.length_squared() > 0.0001 else collision.get_normal().normalized()
	if normal == Vector2.ZERO:
		normal = Vector2.RIGHT

	var relative_velocity: Vector2 = velocity - other_kart.velocity
	var closing_speed: float = maxf(relative_velocity.dot(normal), 0.0)

	var my_push_speed: float = maxf(velocity.dot(normal), 0.0)
	var other_push_speed: float = maxf(-other_kart.velocity.dot(normal), 0.0)
	var total_push: float = my_push_speed + other_push_speed
	var other_share: float = 0.70 if total_push <= 0.01 else clampf(my_push_speed / total_push, 0.25, 0.80)
	var my_share: float = 1.0 - other_share

	if is_initial_hit:
		var impulse_magnitude: float = closing_speed * kart_restitution + kart_bump_impulse
		var impulse: Vector2 = normal * impulse_magnitude
		apply_external_impulse(-impulse * my_share)
		other_kart.apply_external_impulse(impulse * other_share)
	elif closing_speed > 5.0:
		var push_step: Vector2 = normal * (kart_continuous_push * delta)
		apply_external_impulse(-push_step * my_share, 0.06)
		other_kart.apply_external_impulse(push_step * other_share, 0.06)


func trigger_raccoon_overlay(data: RaccoonBagItemData, hit_pos: Vector2 = Vector2.ZERO) -> void:
	if try_absorb_hazard(null, hit_pos):
		return

	var overlays := get_tree().get_nodes_in_group("raccoon_hud_overlay")
	for node in overlays:
		if node is RaccoonHudOverlay:
			var overlay := node as RaccoonHudOverlay
			if overlay.is_local_target(self):
				overlay.trigger_cling(data)
				return
				
func _on_boost_state_changed(active: bool, _multiplier: float) -> void:
	present_item_effect(ItemEffectEvent.NITRO_STARTED if active else ItemEffectEvent.NITRO_ENDED)

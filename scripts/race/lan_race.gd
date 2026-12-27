class_name LanRace
extends Node2D
## Corrida LAN montada a partir da pista e da grade confirmadas pelo lobby.

signal leave_requested

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const RaceInput := preload("res://scripts/network/lan_race_input.gd")
const KartReplica := preload("res://scripts/race/lan_kart_replica.gd")
const HOST_ID := MultiplayerPeer.TARGET_PEER_SERVER

@export_group("Inputs LAN")
@export_range(1.0, 60.0, 1.0) var input_hz := 60.0
@export_range(50, 1500, 10) var input_expiry_ms := 250
@export_range(1.0, 120.0, 1.0) var input_messages_per_second := 90.0
@export_range(1, 60) var input_burst := 12

@export_group("Snapshots LAN")
@export_range(1.0, 60.0, 1.0) var snapshot_hz := 30.0
@export_range(0, 500, 1) var remote_buffer_ms := 100
@export_range(0, 500, 1) var local_buffer_ms := 33

@onready var _grid: Node2D = $Karts

var _karts: Dictionary[int, Kart] = {}
var _room_id := 0
var _start_id := 0
var _roster_revision := 0
var _local_peer := 0
var _active := false
var _remote_inputs: Dictionary[int, RaceInput] = {}
var _send_input_in := 0.0
var _input_sequence := 0
var _replicas: Dictionary[int, KartReplica] = {}
var _snapshot_timer: Timer
var _last_snapshot_at := 0


func configure(snapshot: Dictionary, track_scene: PackedScene) -> bool:
	if _room_id != 0 or track_scene == null:
		return false
	var track_node := track_scene.instantiate()
	if not track_node is RaceTrack:
		track_node.free()
		return false
	var track := track_node as RaceTrack
	add_child(track)
	move_child(track, 0)
	var positions := track.get_start_positions()
	var players: Dictionary = snapshot.players
	var peers := players.keys()
	peers.sort_custom(func(a: int, b: int) -> bool: return players[a].slot < players[b].slot)
	_local_peer = multiplayer.get_unique_id()
	for peer: int in peers:
		var player: Dictionary = players[peer]
		if player.slot >= positions.size() or not _spawn_kart(peer, player.kart_id, positions[player.slot]):
			return false
	_room_id = snapshot.room_id
	_start_id = snapshot.start_id
	_roster_revision = snapshot.revision
	return _karts.has(_local_peer)


func apply_roster(snapshot: Dictionary) -> void:
	if snapshot.room_id != _room_id or snapshot.start_id != _start_id or snapshot.revision <= _roster_revision:
		return
	_roster_revision = snapshot.revision
	for peer: int in _karts.keys():
		if not snapshot.players.has(peer):
			_remove_kart(peer)
	_begin()


func stop() -> void:
	_active = false
	if is_instance_valid(_snapshot_timer):
		_snapshot_timer.stop()
	for peer: int in _karts.keys():
		_remove_kart(peer)
	_room_id = 0
	_start_id = 0
	_roster_revision = 0
	_last_snapshot_at = 0
	_input_sequence = 0
	_send_input_in = 0.0


func _remove_kart(peer: int) -> void:
	var kart: Kart = _karts[peer]
	kart.set_physics_process(false)
	kart.collision_layer = 0
	kart.collision_mask = 0
	kart.hide()
	kart.queue_free()
	_karts.erase(peer)
	_remote_inputs.erase(peer)
	_replicas.erase(peer)


func _begin() -> void:
	if _active or _room_id == 0:
		return
	_active = true
	if _local_peer == HOST_ID:
		var now := Time.get_ticks_msec()
		for peer: int in _karts:
			_karts[peer].set_physics_process(true)
			if peer != HOST_ID:
				_remote_inputs[peer] = RaceInput.new(now, input_burst)
		_snapshot_timer = Timer.new()
		_snapshot_timer.process_callback = Timer.TIMER_PROCESS_PHYSICS
		_snapshot_timer.process_physics_priority = 1
		_snapshot_timer.timeout.connect(_send_snapshot)
		add_child(_snapshot_timer)
		_snapshot_timer.start(1.0 / snapshot_hz)


func _ready() -> void:
	# Os comandos precisam ser aplicados antes da física dos karts neste tick.
	process_physics_priority = -1


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		leave_requested.emit()


func _physics_process(delta: float) -> void:
	if not _active:
		return
	if _local_peer == HOST_ID:
		var local := _read_controls()
		_karts[HOST_ID].set_controls(local.x, local.y)
		var now := Time.get_ticks_msec()
		for peer: int in _remote_inputs:
			var controls := _remote_inputs[peer].controls(now, input_expiry_ms)
			_karts[peer].set_controls(controls.x, controls.y)
		return
	_send_input_in -= delta
	if _send_input_in <= 0.000001:
		_send_input_in += 1.0 / input_hz
		_input_sequence += 1
		var controls := _read_controls()
		_receive_input.rpc_id(HOST_ID, _room_id, _start_id, _input_sequence, controls.x, controls.y)


func _process(delta: float) -> void:
	if not _active or _local_peer == HOST_ID:
		return
	var now := Time.get_ticks_usec()
	for replica: KartReplica in _replicas.values():
		replica.render(now, delta)


func _read_controls() -> Vector2:
	var steering := Input.get_axis("steer_left", "steer_right")
	var throttle := 0.0
	if Input.is_action_pressed("accelerate"):
		throttle = 1.0
	elif Input.is_action_pressed("brake"):
		throttle = -1.0
	return Vector2(steering, throttle)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _receive_input(room_id: Variant, start_id: Variant, sequence: Variant, steering: Variant, throttle: Variant) -> void:
	if not _active or _local_peer != HOST_ID:
		return
	var input: RaceInput = _remote_inputs.get(multiplayer.get_remote_sender_id())
	if input == null:
		return
	var now := Time.get_ticks_msec()
	if input.allow_message(now, input_messages_per_second, input_burst) \
			and room_id is int and room_id == _room_id and start_id is int and start_id == _start_id:
		input.accept(sequence, steering, throttle, now)


func _send_snapshot() -> void:
	if not _active or _remote_inputs.is_empty():
		return
	var states := {}
	for peer: int in _karts:
		var kart: Kart = _karts[peer]
		var position_now := kart.global_position
		states[peer] = PackedFloat32Array([
			position_now.x, position_now.y, kart.global_rotation,
			kart.velocity.x, kart.velocity.y, kart.steer_input, kart.throttle_input,
		])
	var now := Time.get_ticks_usec()
	for peer: int in _remote_inputs:
		_receive_snapshot.rpc_id(peer, _room_id, _start_id, _roster_revision, now, states)


@rpc("authority", "call_remote", "unreliable")
func _receive_snapshot(room_id: Variant, start_id: Variant, revision: Variant, time: Variant, states: Variant) -> void:
	if not _active or _local_peer == HOST_ID or not room_id is int or room_id != _room_id \
			or not start_id is int or start_id != _start_id or not revision is int or revision != _roster_revision \
			or not time is int or time <= _last_snapshot_at or time >= (1 << 53) \
			or not states is Dictionary or states.size() != _replicas.size():
		return
	for peer: Variant in states:
		if not peer is int or not _replicas.has(peer) or not KartReplica.valid_state(states[peer]):
			return
	_last_snapshot_at = time
	var arrival := Time.get_ticks_usec()
	for peer: int in _replicas:
		_replicas[peer].push(time, arrival, states[peer])


func _spawn_kart(peer: int, kart_id: String, marker: Marker2D) -> bool:
	var scene := Catalog.kart_scene(kart_id)
	if scene == null:
		return false
	var node := scene.instantiate()
	if not node is Kart:
		node.free()
		return false
	var kart := node as Kart
	kart.name = "Kart_%d" % peer
	kart.transform = _grid.global_transform.affine_inverse() * marker.global_transform
	var controller := kart.get_node_or_null("PlayerController")
	if controller != null:
		controller.free()
	var camera := kart.get_node_or_null("Camera2D") as Camera2D
	if camera == null and peer == _local_peer:
		kart.free()
		return false
	if camera != null and peer != _local_peer:
		camera.free()
	if _local_peer != HOST_ID:
		if peer == _local_peer:
			# O buffer já suaviza o movimento apresentado ao jogador.
			camera.position_smoothing_enabled = false
			camera.process_callback = Camera2D.CAMERA2D_PROCESS_IDLE
		kart.collision_layer = 0
		kart.collision_mask = 0
		for shape in kart.find_children("*", "CollisionShape2D", true, false):
			(shape as CollisionShape2D).disabled = true
		for shape in kart.find_children("*", "CollisionPolygon2D", true, false):
			(shape as CollisionPolygon2D).disabled = true
	_grid.add_child(kart)
	kart.set_physics_process(false)
	_karts[peer] = kart
	if _local_peer != HOST_ID:
		_replicas[peer] = KartReplica.new(kart, local_buffer_ms if peer == _local_peer else remote_buffer_ms)
	return true

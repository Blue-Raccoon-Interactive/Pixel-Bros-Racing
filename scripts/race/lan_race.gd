class_name LanRace
extends Node2D
## Corrida LAN montada a partir da pista e da grade confirmadas pelo lobby.
## O host executa o RaceManager (largada, checkpoints, voltas, classificação) e a IA.
## Os clientes recebem o estado por RPC e o RaceManager local só espelha esse estado.

signal leave_requested

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const RaceInput := preload("res://scripts/network/lan_race_input.gd")
const Items := preload("res://scripts/network/lan_item_manager.gd")
const KartReplica := preload("res://scripts/race/lan_kart_replica.gd")
const HudScene := preload("res://scenes/ui/hud.tscn")
const ControlsScene := preload("res://scenes/ui/lan_race_controls.tscn")
const ResultsScene := preload("res://scenes/ui/race_results_panel.tscn")
const HOST_ID := MultiplayerPeer.TARGET_PEER_SERVER
const MAX_RACERS := 6
const COUNTDOWN_STEPS: Array[String] = ["3", "2", "1", "VAI!", ""]
## Intervalo mínimo entre envios do estado da corrida (HUD e resultados).
const STATE_INTERVAL := 0.1
const GRID_ACK_TIMEOUT := 8.0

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

# Jogadores usam o peer id (> 0). Karts de IA usam IDs negativos (-1, -2...), iguais em todas as máquinas.
var _karts: Dictionary[int, Kart] = {}
var _room_id := 0
var _start_id := 0
var _roster_revision := 0
var _local_peer := 0
# _begun = lobby liberou a cena; _active = host anunciou VAI.
var _begun := false
var _active := false
var _remote_inputs: Dictionary[int, RaceInput] = {}
var _send_input_in := 0.0
var _input_sequence := 0
var _replicas: Dictionary[int, KartReplica] = {}
var _snapshot_timer: Timer
var _last_snapshot_at := 0

var _track: RaceTrack
var _race_manager: RaceManager
var _item_manager: Items
var _hud: Hud
var _local_controls: LanRaceControls
var _results: RaceResultsPanel
var _human_slots: Array[int] = []
var _fill_with_ai := false
var _ai_info: Array[Dictionary] = []
var _ai_received := false
var _grid_acks: Dictionary = {}
var _grid_timer: Timer
var _countdown_started := false
var _leaving := false
var _last_race_state: Dictionary = {}
var _state_cooldown := 0.0


func configure(snapshot: Dictionary, track_scene: PackedScene) -> bool:
	if _room_id != 0 or track_scene == null or not snapshot.get("fill_with_ai") is bool:
		return false
	# Configuração congelada no lobby, não mais uma propriedade do Inspector.
	_fill_with_ai = snapshot.fill_with_ai
	var track_node := track_scene.instantiate()
	if not track_node is RaceTrack:
		track_node.free()
		return false
	var track := track_node as RaceTrack
	add_child(track)
	move_child(track, 0)
	_track = track
	var positions := track.get_start_positions()
	var players: Dictionary = snapshot.players
	var peers := players.keys()
	peers.sort_custom(func(a: int, b: int) -> bool: return players[a].slot < players[b].slot)
	_local_peer = multiplayer.get_unique_id()
	for peer: int in peers:
		var player: Dictionary = players[peer]
		if player.slot >= positions.size() or not _spawn_kart(peer, player.kart_id, positions[player.slot], player.name):
			return false
		_human_slots.append(player.slot)
	if not _karts.has(_local_peer):
		return false
	_room_id = snapshot.room_id
	_start_id = snapshot.start_id
	_roster_revision = snapshot.revision
	return _setup_race()


# RaceManager e HUD existem nos dois lados. No host o RaceManager decide tudo;
# no cliente ele é um espelho (is_mirror) que só emite os sinais para o HUD.
func _setup_race() -> bool:
	_race_manager = RaceManager.new()
	_race_manager.name = "RaceManager"
	_race_manager.is_mirror = _local_peer != HOST_ID
	_race_manager.auto_begin = false
	_race_manager.uses_network_ids = true
	_race_manager.place_karts_at_start = false
	_race_manager.track = _track
	_race_manager.kart = _karts[_local_peer]
	for peer: int in _karts:
		if peer != _local_peer:
			_race_manager.register_kart(_karts[peer])

	if _local_peer == HOST_ID:
		_race_manager.countdown_changed.connect(_on_host_countdown)

	_race_manager.race_started.connect(_on_race_started)
	add_child(_race_manager)
	_setup_presentation()
	# Inclui a configuração de checkpoints e HUD no ACK original do lobby.
	if not _race_manager.initialize_race():
		return false
	_item_manager = Items.new()
	_item_manager.name = "LanItemManager"
	add_child(_item_manager)
	if not _item_manager.configure(_race_manager, _karts, _room_id, _start_id, _hud.raccoon_overlay):
		return false
	_item_manager.local_item_changed.connect(_hud.set_equipped_item)
	_local_controls.use_item_requested.connect(_item_manager.request_local_use)
	_hud.set_equipped_item(null)
	if _race_manager.is_mirror:
		_hud.set_position(0)
	_hud.set_countdown("AGUARDANDO...")
	return true


func _setup_presentation() -> void:
	_hud = HudScene.instantiate() as Hud
	add_child(_hud)
	_hud.set_local_kart(_race_manager.kart)
	_hud.item_slot.hide()
	_race_manager.countdown_changed.connect(_hud.set_countdown)
	_race_manager.lap_changed.connect(_hud.set_lap)
	_race_manager.placement_changed.connect(_hud.set_position.unbind(1))
	_race_manager.track_waypoints_ready.connect(_on_track_waypoints_ready)
	_race_manager.race_finished.connect(_hud.finish_race)

	_local_controls = ControlsScene.instantiate() as LanRaceControls
	add_child(_local_controls)
	_local_controls.configure(_local_peer == HOST_ID)
	_local_controls.leave_requested.connect(_request_leave)

	_results = ResultsScene.instantiate() as RaceResultsPanel
	add_child(_results)
	_results.configure_lan(_local_peer == HOST_ID)
	_results.navigation_requested.connect(_on_results_navigation)
	_race_manager.finish_results_opened.connect(_on_finish_results_opened)
	_race_manager.finish_results_updated.connect(_on_finish_results_updated)


func _on_track_waypoints_ready(waypoints: TrackWaypoints) -> void:
	_hud.set_minimap(waypoints.get_waypoint_positions(), _race_manager.get_racers())


func _on_finish_results_opened(finished_karts: Array[Kart]) -> void:
	_local_controls.dismiss()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_results.open(finished_karts, _race_manager.kart, _race_manager.get_standings().size())


func _on_finish_results_updated(finished_karts: Array[Kart]) -> void:
	_results.update_standings(finished_karts, _race_manager.get_standings().size())


func _on_results_navigation(restart: bool) -> void:
	if not restart:
		_request_leave()


func _request_leave() -> void:
	if _leaving or _room_id == 0:
		return
	_leaving = true
	leave_requested.emit()


func apply_roster(snapshot: Dictionary) -> void:
	if snapshot.room_id != _room_id or snapshot.start_id != _start_id or snapshot.revision <= _roster_revision:
		return
	_roster_revision = snapshot.revision
	for peer: int in _karts.keys():
		# IDs <= 0 são karts de IA: não fazem parte do lobby.
		if peer > 0 and not snapshot.players.has(peer):
			_remove_kart(peer)
	if _local_peer == HOST_ID:
		# Força publicação para a nova revisão (inclusive saídas sem mudança de ordem).
		_last_race_state.clear()
	_begin()
	if _local_peer == HOST_ID:
		_maybe_start_countdown()


func stop() -> void:
	_active = false
	_begun = false
	_countdown_started = false
	if is_instance_valid(_snapshot_timer):
		_snapshot_timer.stop()
	if is_instance_valid(_grid_timer):
		_grid_timer.stop()
	if is_instance_valid(_item_manager):
		_item_manager.stop()
	if is_instance_valid(_race_manager):
		_race_manager.stop_race()
	if is_instance_valid(_hud):
		_hud.hide()
	if is_instance_valid(_local_controls):
		_local_controls.dismiss()
	if is_instance_valid(_results):
		_results.hide()
	for kart: Node in _grid.get_children():
		kart.set_physics_process(false)
		kart.hide()
		kart.queue_free()
	_karts.clear()
	_remote_inputs.clear()
	_replicas.clear()
	_room_id = 0
	_start_id = 0
	_roster_revision = 0
	_last_snapshot_at = 0
	_input_sequence = 0
	_send_input_in = 0.0
	_ai_info.clear()
	_ai_received = false
	_grid_acks.clear()
	_last_race_state.clear()


func _remove_kart(peer: int) -> void:
	var kart: Kart = _karts[peer]
	kart.set_physics_process(false)
	kart.set_deferred("collision_layer", 0)
	kart.set_deferred("collision_mask", 0)
	kart.remove_from_group("race_kart")
	kart.engine_audio.stop()
	kart.brake_audio.stop()
	kart.hide()
	# Mantém o nó somente como registro de classificação, inclusive se o pacote
	# da última chegada ainda estiver a caminho do cliente.
	_race_manager.remove_racer(peer)
	_karts.erase(peer)
	_item_manager.remove_racer(kart)
	_remote_inputs.erase(peer)
	_replicas.erase(peer)
	_grid_acks.erase(peer)


# RACING só é publicado após todos confirmarem o carregamento da cena.
# A grade opcional de IA tem seu próprio ACK antes da contagem regressiva.
func _begin() -> void:
	if _begun or _room_id == 0:
		return
	_begun = true
	_item_manager.begin_sync()
	if _local_peer != HOST_ID:
		return
	var now := Time.get_ticks_msec()
	for peer: int in _karts:
		if peer != HOST_ID:
			_remote_inputs[peer] = RaceInput.new(now, input_burst)
	_spawn_ai_karts()
	_grid_timer = Timer.new()
	_grid_timer.one_shot = true
	_grid_timer.timeout.connect(_on_grid_timeout)
	add_child(_grid_timer)
	_grid_timer.start(GRID_ACK_TIMEOUT)
	_send_ai_roster()
	_maybe_start_countdown()


func _maybe_start_countdown() -> void:
	if not _begun or _local_peer != HOST_ID or _countdown_started:
		return
	for peer: int in _remote_inputs:
		if not _grid_acks.has(peer):
			return
	_countdown_started = true
	_grid_timer.stop()
	_item_manager.publish_state()
	_item_manager.publish_initial_effects()
	_send_race_state()
	_race_manager.begin_race()


func _on_grid_timeout() -> void:
	if _begun and not _countdown_started:
		push_warning("LanRace: tempo limite aguardando a grade de IA.")
		_request_leave()


func _on_race_started() -> void:
	_active = true
	if _local_peer == HOST_ID:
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
	if _room_id != 0 and not _leaving and not _race_manager.is_finished \
			and not _local_controls.blocks_driving() and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_local_controls.open()


func _physics_process(delta: float) -> void:
	if not _begun:
		return
	if _local_peer == HOST_ID:
		if _active:
			var local := _read_controls()
			if not _race_manager.is_racer_finished(_karts[HOST_ID]):
				_karts[HOST_ID].set_controls(local.x, local.y)
			var now := Time.get_ticks_msec()
			for peer: int in _remote_inputs:
				if not _race_manager.is_racer_finished(_karts[peer]):
					var controls := _remote_inputs[peer].controls(now, input_expiry_ms)
					_karts[peer].set_controls(controls.x, controls.y)
		if _countdown_started:
			_state_cooldown -= delta
			if _state_cooldown <= 0.0:
				_state_cooldown = STATE_INTERVAL
				_send_race_state()
		return
	if not _active or _race_manager.is_finished:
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
	if _race_manager.is_finished or _local_controls.blocks_driving():
		return Vector2.ZERO
	var left := _local_controls.driving_strength(&"steer_left")
	var right := _local_controls.driving_strength(&"steer_right")
	var accelerate := _local_controls.driving_strength(&"accelerate") > 0.0
	var brake := _local_controls.driving_strength(&"brake") > 0.0
	var throttle := 1.0 if accelerate else (-1.0 if brake else 0.0)
	return Vector2(right - left, throttle)


func _valid_race(room_id: Variant, start_id: Variant) -> bool:
	return _room_id != 0 and room_id is int and room_id == _room_id \
			and start_id is int and start_id == _start_id


# Clientes ainda conectados que participam da corrida.
func _client_peers() -> PackedInt32Array:
	var result := PackedInt32Array()
	var connected := multiplayer.get_peers()
	for peer: int in _remote_inputs:
		if peer in connected:
			result.append(peer)
	return result


# ---------- IA (somente o host simula) ----------

func _spawn_ai_karts() -> void:
	if not _fill_with_ai:
		return
	var wanted := MAX_RACERS - _human_slots.size()
	if wanted <= 0 or _track == null:
		return

	var waypoints: Array[Marker2D] = _track.get_waypoints()
	if waypoints.size() < 3:
		push_warning("LanRace: a pista tem %d waypoints (mínimo 3); IA não criada." % waypoints.size())
		return

	var positions := _track.get_start_positions()
	var free_slots: Array[int] = []
	for slot in positions.size():
		if not _human_slots.has(slot):
			free_slots.append(slot)

	var kart_ids: Array[String] = Catalog.kart_ids()
	if kart_ids.is_empty():
		return
	kart_ids.shuffle()

	var count := mini(wanted, free_slots.size())
	for i in count:
		var ai_id := -(i + 1)
		var kart_id: String = kart_ids[i % kart_ids.size()]
		var ai_name := "IA %d" % (i + 1)
		if not _spawn_kart(ai_id, kart_id, positions[free_slots[i]], ai_name):
			continue

		var ai_kart: Kart = _karts[ai_id]
		var ai := AiController.new()
		ai.item_use_requested = _item_manager.request_ai_use.bind(ai_kart)
		ai.kart = ai_kart
		ai.waypoints = waypoints
		ai_kart.add_child(ai)

		_race_manager.register_kart(ai_kart)
		_race_manager.race_started.connect(ai.pick_start_target)
		_ai_info.append({"id": ai_id, "kart_id": kart_id, "slot": free_slots[i], "name": ai_name})
	_hud.set_minimap_racers(_race_manager.get_racers())


func _send_ai_roster() -> void:
	for peer in _client_peers():
		_receive_ai_roster.rpc_id(peer, _room_id, _start_id, _ai_info)


@rpc("authority", "call_remote", "reliable")
func _receive_ai_roster(room_id: Variant, start_id: Variant, roster: Variant) -> void:
	if _local_peer == HOST_ID or not _begun or _ai_received or _track == null or not _valid_race(room_id, start_id):
		return
	if not _apply_ai_roster(roster):
		push_warning("LanRace: não foi possível carregar a grade de IA.")
		_request_leave()
		return
	_ai_received = true
	_ack_grid.rpc_id(HOST_ID, _room_id, _start_id)


func _apply_ai_roster(roster: Variant) -> bool:
	if not roster is Array or roster.size() + _human_slots.size() > MAX_RACERS \
			or (not _fill_with_ai and not roster.is_empty()):
		return false
	var positions := _track.get_start_positions()
	var used_slots := _human_slots.duplicate()
	var used_ids: Array[int] = []
	for entry: Variant in roster:
		if not entry is Dictionary:
			return false
		var id: Variant = entry.get("id")
		var kart_id: Variant = entry.get("kart_id")
		var slot: Variant = entry.get("slot")
		var ai_name: Variant = entry.get("name")
		if not id is int or id >= 0 or id < -MAX_RACERS or _karts.has(id) or used_ids.has(id):
			return false
		if not kart_id is String or Catalog.kart_scene(kart_id) == null or not ai_name is String:
			return false
		if not slot is int or slot < 0 or slot >= positions.size() or used_slots.has(slot):
			return false
		used_ids.append(id)
		used_slots.append(slot)
	for entry: Dictionary in roster:
		if not _spawn_kart(entry.id, entry.kart_id, positions[entry.slot], entry.name.left(16)):
			return false
		_race_manager.register_kart(_karts[entry.id])
	_hud.set_minimap_racers(_race_manager.get_racers())
	return true


@rpc("any_peer", "call_remote", "reliable")
func _ack_grid(room_id: Variant, start_id: Variant) -> void:
	if _local_peer != HOST_ID or not _begun or _countdown_started or not _valid_race(room_id, start_id):
		return
	var sender := multiplayer.get_remote_sender_id()
	if _remote_inputs.has(sender):
		_grid_acks[sender] = true
		_maybe_start_countdown()


# ---------- Largada e estado da corrida (host -> clientes) ----------

func _on_host_countdown(text: String) -> void:
	for peer in _client_peers():
		_receive_countdown.rpc_id(peer, _room_id, _start_id, text)


@rpc("authority", "call_remote", "reliable")
func _receive_countdown(room_id: Variant, start_id: Variant, text: Variant) -> void:
	if _local_peer == HOST_ID or not _begun or not _ai_received or not _valid_race(room_id, start_id):
		return
	if text is String and COUNTDOWN_STEPS.has(text):
		_race_manager.mirror_countdown(text)


func _send_race_state() -> void:
	var state := _race_manager.get_network_state()
	if state == _last_race_state:
		return
	_last_race_state = state
	for peer in _client_peers():
		_receive_race_state.rpc_id(peer, _room_id, _start_id, _roster_revision, state)


@rpc("authority", "call_remote", "reliable")
func _receive_race_state(room_id: Variant, start_id: Variant, revision: Variant, state: Variant) -> void:
	if _local_peer == HOST_ID or not _begun or not _ai_received or not _valid_race(room_id, start_id):
		return
	if revision is int and revision == _roster_revision and state is Dictionary:
		_race_manager.apply_network_state(state)


# ---------- Controles e snapshots de movimento ----------

@rpc("any_peer", "call_remote", "unreliable_ordered")
func _receive_input(room_id: Variant, start_id: Variant, sequence: Variant, steering: Variant, throttle: Variant) -> void:
	if not _active or _local_peer != HOST_ID:
		return
	var sender := multiplayer.get_remote_sender_id()
	var input: RaceInput = _remote_inputs.get(sender)
	if input == null or _race_manager.is_racer_finished(_karts[sender]):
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
		var trails := kart.effects.trails
		states[peer] = PackedFloat32Array([
			position_now.x, position_now.y, kart.global_rotation,
			kart.velocity.x, kart.velocity.y, kart.steer_input, kart.throttle_input,
			float(kart.get_surface_name() == &"grass"), trails.impact_id, trails.impact_angle,
		])
	var now := Time.get_ticks_usec()
	for peer in _client_peers():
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


func _spawn_kart(peer: int, kart_id: String, marker: Marker2D, display_name: String) -> bool:
	var scene := Catalog.kart_scene(kart_id)
	if scene == null:
		return false
	var node := scene.instantiate()
	if not node is Kart:
		node.free()
		return false
	var kart := node as Kart
	kart.name = "Kart_%d" % peer if peer > 0 else "Kart_IA_%d" % -peer
	# ID de rede: igual em todas as máquinas (nunca o instance_id).
	kart.race_id = peer
	kart.kart_name = display_name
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

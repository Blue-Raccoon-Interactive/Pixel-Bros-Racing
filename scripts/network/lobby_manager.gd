extends Node

signal snapshot_changed
signal admission_started
signal entered_lobby
signal request_failed(reason: String)
signal session_ended(reason: String)

enum Phase { OFFLINE, CONNECTING, ADMITTING, OPEN, PREPARING, AUTHORIZING, LOADING, RACING, VALIDATION }

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const Network := preload("res://scripts/network/network_manager.gd")
const RaceScene := preload("res://scripts/race/lan_race.gd")
const HOST_ID := MultiplayerPeer.TARGET_PEER_SERVER
const PROTOCOL_VERSION := 9
const MAX_NAME_LENGTH := 16
const MAX_PASSWORD_LENGTH := 64
const REJECTION_GRACE_MSEC := 500
const RACE_PATH := "res://scenes/race/lan_race.tscn"
const MENU_PATH := "res://scenes/ui/multiplayer_menu.tscn"

@export_range(0.1, 60.0, 0.1) var admission_timeout_seconds := 5.0
@export_range(0.1, 60.0, 0.1) var preparation_timeout_seconds := 8.0
@export_range(0.1, 60.0, 0.1) var authorization_timeout_seconds := 5.0
@export_range(0.1, 60.0, 0.1) var scene_timeout_seconds := 8.0

var phase := Phase.OFFLINE
var host_port := 0
var _kart_ids: Array[String]
var _tracks: Dictionary
var _name_pattern := RegEx.create_from_string("^[\\p{L}\\p{M}\\p{N} ._-]+$")
var _name := ""
var _room_password := ""
var _room_id := 0
var _request_id := 0
var _next_id := 0
var _revision := 0
var _config_revision := 0
var _track_id := ""
var _fill_with_ai := false
var _players := {}
var _pending_peers := {}
var _rejected_peers := {}
var _admission_deadline := 0
var _start_id := 0
var _start_deadline := 0
var _start_acks := {}
var _prepared_scene: PackedScene
var _prepared_track: PackedScene
var _scene_handoff := false
var _race: RaceScene
var _notice := ""


func _ready() -> void:
	_kart_ids = Catalog.kart_ids()
	_tracks = Catalog.tracks()
	NetworkManager.server_created.connect(_on_server_created)
	NetworkManager.online_admission_requested.connect(_admit)
	NetworkManager.connection_succeeded.connect(_on_transport_connected)
	NetworkManager.connection_failed.connect(_on_transport_failed)
	NetworkManager.player_connected.connect(_on_peer_connected)
	NetworkManager.player_disconnected.connect(_on_peer_disconnected)
	NetworkManager.session_ended.connect(_on_transport_ended)
	set_process(false)


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if phase == Phase.ADMITTING and now >= _admission_deadline:
		_fail_admission("Tempo limite para entrar na sala.")
		return
	if _start_deadline > 0 and now >= _start_deadline:
		_on_start_timeout()
	elif NetworkManager.is_host():
		for peer: int in _pending_peers.keys():
			if now >= int(_pending_peers[peer]):
				_reject_peer(peer, 0, "Tempo limite para entrar na sala.")
		for peer: int in _rejected_peers.keys():
			if now >= int(_rejected_peers[peer]):
				_rejected_peers.erase(peer)
				if peer in multiplayer.get_peers():
					multiplayer.multiplayer_peer.disconnect_peer(peer)


func create_room(player_name: String, port: int = Network.DEFAULT_PORT) -> void:
	if not _begin_request(player_name):
		return
	NetworkManager.host_game(port)


func create_online_room(player_name: String, password: String) -> void:
	if _valid_password_request(password) and _begin_request(player_name):
		_room_password = password
		NetworkManager.host_online()


func join_online_room(player_name: String, code: String, password: String) -> void:
	if _valid_password_request(password) and _begin_request(player_name):
		_room_password = password
		_request_id = _new_id()
		NetworkManager.join_online(code)


func _valid_password_request(password: String) -> bool:
	if password.strip_edges().is_empty() or password.length() > MAX_PASSWORD_LENGTH:
		request_failed.emit("Informe uma senha de sala de 1 a %d caracteres." % MAX_PASSWORD_LENGTH)
		return false
	return true


func _on_server_created(port: int) -> void:
	if phase != Phase.CONNECTING:
		return
	phase = Phase.OPEN
	host_port = port
	_room_id = _new_id()
	_track_id = _tracks.keys()[0]
	_fill_with_ai = false
	_players[HOST_ID] = _new_player(_name, 0)
	_config_revision = 1
	_publish()
	entered_lobby.emit()


func join_room(player_name: String, address: String, port: int = Network.DEFAULT_PORT) -> void:
	if _begin_request(player_name):
		_request_id = _new_id()
		NetworkManager.join_game(address, port)


func leave_room() -> void:
	if phase != Phase.OFFLINE:
		_close_session("Sala encerrada pelo host." if NetworkManager.is_host() else "")


func get_snapshot() -> Dictionary:
	if _room_id == 0:
		return {}
	return {
		"room_id": _room_id,
		"revision": _revision,
		"config_revision": _config_revision,
		"phase": phase,
		"track_id": _track_id,
		"fill_with_ai": _fill_with_ai,
		"start_id": _start_id,
		"notice": _notice,
		"players": _players.duplicate(true),
	}


func has_admitted_peer(peer_id: int) -> bool:
	return _players.has(peer_id)


func get_local_player() -> Dictionary:
	if _room_id == 0:
		return {}
	return _players.get(multiplayer.get_unique_id(), {}).duplicate()


func get_host_endpoints() -> PackedStringArray:
	var addresses := PackedStringArray()
	if NetworkManager.is_online() or not NetworkManager.is_host() or _room_id == 0:
		return addresses
	for address in IP.get_local_addresses():
		if address.is_valid_ip_address() and ":" not in address and not address.begins_with("127."):
			var endpoint := "%s:%d" % [address, host_port]
			if endpoint not in addresses:
				addresses.append(endpoint)
	addresses.sort()
	addresses.append("127.0.0.1:%d" % host_port)
	return addresses


func choose_kart(kart_id: String) -> void:
	if phase != Phase.OPEN or not _known_kart(kart_id):
		return
	if NetworkManager.is_host():
		_apply_kart(HOST_ID, kart_id)
	else:
		_request_kart.rpc_id(HOST_ID, _room_id, kart_id)


func choose_track(track_id: String) -> void:
	if not NetworkManager.is_host() or phase != Phase.OPEN or track_id not in _tracks:
		return
	if track_id != _track_id:
		_track_id = track_id
		_reset_readiness()
		_publish()


## Somente o host pode configurar a grade, enquanto a sala está aberta.
## A escolha é publicada junto com a pista e invalida os ACKs de prontidão.
func set_fill_with_ai(enabled: bool) -> void:
	if not NetworkManager.is_host() or phase != Phase.OPEN or enabled == _fill_with_ai:
		return
	_fill_with_ai = enabled
	_reset_readiness()
	_publish()


func set_ready(ready: bool) -> void:
	if phase != Phase.OPEN:
		return
	var kart_id: String = get_local_player().get("kart_id", "")
	if NetworkManager.is_host():
		_apply_ready(HOST_ID, ready, _config_revision, kart_id)
	else:
		_request_ready.rpc_id(HOST_ID, _room_id, ready, _config_revision, kart_id)


func can_start() -> bool:
	if not NetworkManager.is_host() or phase != Phase.OPEN or _players.size() < 2:
		return false
	for player: Dictionary in _players.values():
		if not player.ready:
			return false
	return true


func start_game() -> void:
	if not can_start():
		return
	_start_id = _new_id()
	_notice = ""
	# Tube needs a data channel to deliver the lobby's explicit refusal.
	multiplayer.multiplayer_peer.refuse_new_connections = not NetworkManager.is_online()
	for peer: int in _pending_peers.keys():
		_reject_peer(peer, 0, "A sala está iniciando a partida.")
	_set_start_phase(Phase.PREPARING)


func _set_start_phase(next_phase: Phase) -> void:
	phase = next_phase
	_start_acks.clear()
	_set_start_deadline()
	_publish()
	if phase != Phase.RACING:
		_run_start_phase.call_deferred(phase, _start_id)


func _set_start_deadline() -> void:
	# O host decide se a tentativa falhou. O prazo local também cobre a perda de resposta do host.
	var factor := 1.0 if NetworkManager.is_host() else 2.0
	match phase:
		Phase.PREPARING:
			_start_deadline = _deadline(preparation_timeout_seconds * factor)
		Phase.AUTHORIZING:
			_start_deadline = _deadline(authorization_timeout_seconds * factor)
		Phase.LOADING:
			_start_deadline = _deadline(scene_timeout_seconds * factor)
		_:
			_start_deadline = 0


func _run_start_phase(expected_phase: Phase, start_id: int) -> void:
	if phase != expected_phase or start_id != _start_id:
		return
	match phase:
		Phase.PREPARING:
			_prepared_scene = load(RACE_PATH) as PackedScene
			_prepared_track = load(_tracks[_track_id].path) as PackedScene
			_ack_start(expected_phase, start_id, _prepared_scene != null and _prepared_track != null)
		Phase.AUTHORIZING:
			_ack_start(expected_phase, start_id, _prepared_scene != null and _prepared_track != null)
		Phase.LOADING:
			if _prepared_scene == null or get_tree().change_scene_to_packed(_prepared_scene) != OK:
				_ack_start(expected_phase, start_id, false)
				return
			_scene_handoff = true
			await get_tree().scene_changed
			if phase != expected_phase or start_id != _start_id:
				return
			_race = get_tree().current_scene as RaceScene
			var loaded := _race != null and _race.configure(get_snapshot(), _prepared_track)
			if _race != null:
				_race.leave_requested.connect(leave_room)
			_ack_start(expected_phase, start_id, loaded)


func _ack_start(expected_phase: Phase, start_id: int, success: bool) -> void:
	if phase != expected_phase or _start_id != start_id:
		return
	if NetworkManager.is_host():
		_apply_start_ack(HOST_ID, success)
	else:
		_receive_start_ack.rpc_id(HOST_ID, _room_id, start_id, expected_phase, success)


func _apply_start_ack(peer: int, success: bool) -> void:
	if _start_acks.has(peer):
		return
	if Time.get_ticks_msec() >= _start_deadline:
		_on_start_timeout()
		return
	if not success:
		_start_failed("Um participante não conseguiu preparar ou carregar a cena.")
		return
	_start_acks[peer] = true
	if _start_acks.size() == _players.size():
		_set_start_phase((phase + 1) as Phase)


func _on_start_timeout() -> void:
	var stage: String = {
		Phase.PREPARING: "preparação da partida",
		Phase.AUTHORIZING: "autorização da troca de cena",
		Phase.LOADING: "confirmação da troca de cena",
	}[phase]
	var reason := "Tempo limite na %s." % stage
	if NetworkManager.is_host():
		_start_failed(reason)
	else:
		_close_session(reason)


func _start_failed(reason: String) -> void:
	if phase == Phase.LOADING:
		if _start_deadline == 0:
			return
		_start_deadline = 0
		var failed_start := _start_id
		for peer: int in _players:
			if peer != HOST_ID and peer in multiplayer.get_peers():
				_end_start.rpc_id(peer, _room_id, _start_id, reason)
		await get_tree().create_timer(REJECTION_GRACE_MSEC / 1000.0).timeout
		if phase == Phase.LOADING and _start_id == failed_start:
			_close_session(reason)
		return
	phase = Phase.OPEN
	_clear_start()
	_notice = reason
	multiplayer.multiplayer_peer.refuse_new_connections = false
	_reset_readiness()
	_publish()


func _clear_start() -> void:
	_start_id = 0
	_start_deadline = 0
	_start_acks.clear()
	_prepared_scene = null
	_prepared_track = null
	_notice = ""


func _begin_request(player_name: String) -> bool:
	if phase != Phase.OFFLINE or NetworkManager.get_connection_state() != Network.State.OFFLINE:
		request_failed.emit("Já existe uma sessão ou tentativa de conexão.")
		return false
	var normalized := player_name.strip_edges()
	if not _valid_name(normalized):
		request_failed.emit("Use de 1 a %d caracteres: letras, números, espaço, ponto, hífen ou _." % MAX_NAME_LENGTH)
		return false
	if _kart_ids.is_empty() or _tracks.is_empty():
		request_failed.emit("O catálogo do lobby está indisponível.")
		return false
	phase = Phase.CONNECTING
	_name = normalized
	set_process(true)
	return true


func _valid_name(value: Variant) -> bool:
	return value is String and value.length() > 0 and value.length() <= MAX_NAME_LENGTH \
		and value == value.strip_edges() \
		and _name_pattern.search(value) != null


func _new_id() -> int:
	_next_id = maxi(Time.get_ticks_usec(), _next_id + 1)
	return _next_id


func _deadline(seconds: float) -> int:
	return Time.get_ticks_msec() + ceili(seconds * 1000.0)


func _new_player(player_name: String, slot: int) -> Dictionary:
	return {"name": player_name, "slot": slot, "kart_id": _kart_ids[0], "ready": false}


func _next_free_slot() -> int:
	var taken := []
	for player: Dictionary in _players.values():
		taken.append(player.slot)
	for slot in Network.MAX_PLAYERS:
		if slot not in taken:
			return slot
	return -1


func _close_session(reason: String) -> void:
	_finish_session(reason, true)


func _finish_session(reason: String, close_transport: bool) -> void:
	var return_from_race := _scene_handoff
	_clear()
	if close_transport:
		NetworkManager.leave_game()
	session_ended.emit(reason)
	if return_from_race:
		_return_from_race.call_deferred(reason)


func _return_from_race(reason: String) -> void:
	var tree := get_tree()
	if tree.current_scene == null:
		await tree.scene_changed
	if phase != Phase.OFFLINE or tree.current_scene.scene_file_path != RACE_PATH:
		return
	if tree.change_scene_to_file(MENU_PATH) == OK:
		await tree.scene_changed
		if tree.current_scene.has_method("show_notice"):
			tree.current_scene.show_notice(reason)


func _clear() -> void:
	if is_instance_valid(_race):
		_race.stop()
	_race = null
	_scene_handoff = false
	phase = Phase.OFFLINE
	set_process(false)
	host_port = 0
	_name = ""
	_room_password = ""
	_room_id = 0
	_request_id = 0
	_revision = 0
	_config_revision = 0
	_track_id = ""
	_fill_with_ai = false
	_players.clear()
	_pending_peers.clear()
	_rejected_peers.clear()
	_admission_deadline = 0
	_clear_start()
	snapshot_changed.emit()


func _on_transport_connected() -> void:
	if phase != Phase.CONNECTING:
		return
	phase = Phase.ADMITTING
	_admission_deadline = _deadline(admission_timeout_seconds)
	admission_started.emit()
	if phase != Phase.ADMITTING:
		return
	if NetworkManager.is_online():
		NetworkManager.send_online_admission(PROTOCOL_VERSION, _request_id, _name, _room_password)
		_room_password = ""
	else:
		_request_admission.rpc_id(HOST_ID, PROTOCOL_VERSION, _request_id, _name)


func _on_transport_failed(reason: String) -> void:
	if phase == Phase.CONNECTING:
		_clear()
		request_failed.emit(reason)


func _on_transport_ended(reason: String) -> void:
	if phase == Phase.CONNECTING or phase == Phase.ADMITTING:
		_clear()
		request_failed.emit(reason)
	elif phase != Phase.OFFLINE:
		_finish_session(reason, false)


func _fail_admission(reason: String) -> void:
	_clear()
	NetworkManager.leave_game()
	request_failed.emit(reason)


func _on_peer_connected(peer: int) -> void:
	if phase != Phase.OFFLINE and NetworkManager.is_host():
		_pending_peers[peer] = _deadline(admission_timeout_seconds)


func _on_peer_disconnected(peer: int) -> void:
	if not NetworkManager.is_host():
		return
	_pending_peers.erase(peer)
	_rejected_peers.erase(peer)
	if _players.erase(peer):
		if phase == Phase.OPEN:
			_reset_readiness()
			_publish()
		elif phase == Phase.RACING:
			_publish()
		else:
			_start_failed("Um participante saiu durante o início da partida.")


func _reject_peer(peer: int, request_id: int, reason: String) -> void:
	_pending_peers.erase(peer)
	_rejected_peers[peer] = Time.get_ticks_msec() + REJECTION_GRACE_MSEC
	_admission_failed.rpc_id(peer, request_id, reason)


func _reset_readiness() -> void:
	_config_revision += 1
	for player: Dictionary in _players.values():
		player.ready = false


func _publish(admitted_peer: int = 0, request_id: int = 0) -> void:
	_revision += 1
	var snapshot := get_snapshot()
	for peer: int in _players.keys():
		if peer == admitted_peer:
			_admission_accepted.rpc_id(peer, request_id, snapshot)
		elif peer != HOST_ID:
			_receive_snapshot.rpc_id(peer, snapshot)
	_update_race(snapshot)
	snapshot_changed.emit()


func _update_race(snapshot: Dictionary) -> void:
	if phase == Phase.RACING and is_instance_valid(_race):
		_race.apply_roster(snapshot)


func _apply_kart(peer: int, kart_id: String) -> void:
	var player: Dictionary = _players[peer]
	if kart_id != player.kart_id:
		player.kart_id = kart_id
		player.ready = false
		_publish()


func _apply_ready(peer: int, ready: bool, config_revision: int, kart_id: String) -> void:
	var player: Dictionary = _players[peer]
	if config_revision == _config_revision and kart_id == player.kart_id and ready != player.ready:
		player.ready = ready
		_publish()


func _valid_request(peer: int, room_id: Variant) -> bool:
	return NetworkManager.is_host() and phase == Phase.OPEN and _players.has(peer) \
		and room_id is int and room_id == _room_id


func _valid_snapshot(data: Variant) -> bool:
	if not data is Dictionary or data.size() != 9:
		return false
	if not _positive_int(data.get("room_id")) or not _positive_int(data.get("revision")) \
			or not _positive_int(data.get("config_revision")) or not data.get("phase") is int \
			or data.phase < Phase.OPEN or data.phase > Phase.RACING or not data.get("track_id") is String \
			or data.track_id not in _tracks or not data.get("fill_with_ai") is bool \
			or not data.get("players") is Dictionary:
		return false
	if not data.get("start_id") is int or not data.get("notice") is String or data.notice.length() > 120:
		return false
	if data.start_id < 0 or (data.phase == Phase.OPEN) != (data.start_id == 0):
		return false
	var players: Dictionary = data.players
	if players.size() > Network.MAX_PLAYERS or not players.has(HOST_ID) or not players.has(multiplayer.get_unique_id()):
		return false
	var slots := []
	for peer: Variant in players:
		var player: Variant = players[peer]
		if not _positive_int(peer) or peer > 0x7fffffff or not player is Dictionary or player.size() != 4:
			return false
		var slot: Variant = player.get("slot")
		if not slot is int or slot < 0 or slot >= Network.MAX_PLAYERS or slot in slots \
				or (slot == 0) != (peer == HOST_ID) or not _valid_name(player.get("name")) \
				or not _known_kart(player.get("kart_id")) or not player.get("ready") is bool:
			return false
		slots.append(slot)
	return true


func _positive_int(value: Variant) -> bool:
	return value is int and value > 0


func _known_kart(value: Variant) -> bool:
	return value is String and value in _kart_ids


func _apply_snapshot(data: Dictionary) -> void:
	var previous_phase := phase
	_room_id = data.room_id
	_revision = data.revision
	_config_revision = data.config_revision
	_track_id = data.track_id
	_fill_with_ai = data.fill_with_ai
	_players = data.players
	phase = data.phase
	if phase == Phase.OPEN:
		_clear_start()
	_start_id = data.start_id
	_notice = data.notice
	if phase != previous_phase:
		_set_start_deadline()
		if phase > Phase.OPEN and phase != Phase.RACING:
			_run_start_phase.call_deferred(phase, _start_id)
	_update_race(data)
	snapshot_changed.emit()


@rpc("any_peer", "call_remote", "reliable")
func _request_admission(version: Variant, request_id: Variant, player_name: Variant) -> void:
	if not NetworkManager.is_online():
		_admit(multiplayer.get_remote_sender_id(), version, request_id, player_name, null)


func _admit(peer: int, version: Variant, request_id: Variant, player_name: Variant, password: Variant) -> void:
	if not NetworkManager.is_host() or not _pending_peers.has(peer):
		return
	var id: int = request_id if _positive_int(request_id) else 0
	if phase != Phase.OPEN or _players.size() >= Network.MAX_PLAYERS:
		_reject_peer(peer, id, "A sala está cheia ou fechada.")
	elif Time.get_ticks_msec() >= int(_pending_peers[peer]):
		_reject_peer(peer, id, "Tempo limite para entrar na sala.")
	elif not version is int or version != PROTOCOL_VERSION:
		_reject_peer(peer, id, "Versão do lobby incompatível.")
	elif id == 0 or not _valid_name(player_name):
		_reject_peer(peer, id, "Solicitação de entrada inválida.")
	elif NetworkManager.is_online() and (not password is String or password.length() > MAX_PASSWORD_LENGTH \
			or password != _room_password):
		_reject_peer(peer, id, "Senha da sala incorreta.")
	else:
		_pending_peers.erase(peer)
		_players[peer] = _new_player(player_name, _next_free_slot())
		_reset_readiness()
		_publish(peer, id)


@rpc("authority", "call_remote", "reliable")
func _admission_accepted(request_id: Variant, snapshot: Variant) -> void:
	if phase != Phase.ADMITTING or not request_id is int or request_id != _request_id \
			or Time.get_ticks_msec() >= _admission_deadline or not _valid_snapshot(snapshot) \
			or snapshot.phase != Phase.OPEN:
		return
	_admission_deadline = 0
	_request_id = 0
	_apply_snapshot(snapshot)
	entered_lobby.emit()


@rpc("authority", "call_remote", "reliable")
func _admission_failed(request_id: Variant, reason: Variant) -> void:
	if phase == Phase.ADMITTING and request_id is int and request_id in [0, _request_id] \
			and reason is String and reason.length() <= 120:
		_fail_admission(reason)


@rpc("authority", "call_remote", "reliable")
func _receive_snapshot(snapshot: Variant) -> void:
	if _room_id != 0 and _valid_snapshot(snapshot) and snapshot.room_id == _room_id \
			and snapshot.revision > _revision and snapshot.config_revision >= _config_revision \
			and _valid_phase_change(snapshot):
		_apply_snapshot(snapshot)


func _valid_phase_change(snapshot: Dictionary) -> bool:
	if phase == Phase.OPEN:
		if snapshot.phase == Phase.OPEN:
			return snapshot.fill_with_ai == _fill_with_ai or snapshot.config_revision > _config_revision
		return snapshot.phase == Phase.PREPARING and snapshot.fill_with_ai == _fill_with_ai
	if snapshot.fill_with_ai != _fill_with_ai:
		return false
	if snapshot.phase == Phase.OPEN:
		return phase in [Phase.PREPARING, Phase.AUTHORIZING]
	if snapshot.start_id != _start_id or snapshot.track_id != _track_id or snapshot.config_revision != _config_revision:
		return false
	if phase == Phase.RACING:
		if snapshot.phase != Phase.RACING or snapshot.players.size() >= _players.size():
			return false
		for peer: int in snapshot.players:
			if snapshot.players[peer] != _players.get(peer):
				return false
		return true
	return snapshot.phase == phase + 1 and snapshot.players == _players


@rpc("any_peer", "call_remote", "reliable")
func _receive_start_ack(room_id: Variant, start_id: Variant, stage: Variant, success: Variant) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if NetworkManager.is_host() and _players.has(peer) and _start_deadline > 0 \
			and room_id is int and room_id == _room_id and start_id is int and start_id == _start_id \
			and stage is int and stage == phase and success is bool:
		_apply_start_ack(peer, success)


@rpc("authority", "call_remote", "reliable")
func _end_start(room_id: Variant, start_id: Variant, reason: Variant) -> void:
	if phase == Phase.LOADING and room_id is int and room_id == _room_id \
			and start_id is int and start_id == _start_id and reason is String and reason.length() <= 120:
		_close_session(reason)


@rpc("any_peer", "call_remote", "reliable")
func _request_kart(room_id: Variant, kart_id: Variant) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if _valid_request(peer, room_id) and _known_kart(kart_id):
		_apply_kart(peer, kart_id)


@rpc("any_peer", "call_remote", "reliable")
func _request_ready(room_id: Variant, ready: Variant, config_revision: Variant, kart_id: Variant) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if _valid_request(peer, room_id) and ready is bool and _positive_int(config_revision) and _known_kart(kart_id):
		_apply_ready(peer, ready, config_revision, kart_id)

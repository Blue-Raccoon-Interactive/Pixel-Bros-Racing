extends Node

signal snapshot_changed
signal admission_started
signal entered_lobby
signal request_failed(reason: String)
signal session_ended(reason: String)

enum Phase { OFFLINE, CONNECTING, ADMITTING, OPEN }

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const Network := preload("res://scripts/network/network_manager.gd")
const HOST_ID := MultiplayerPeer.TARGET_PEER_SERVER
const PROTOCOL_VERSION := 1
const MAX_NAME_LENGTH := 16
const REJECTION_GRACE_MSEC := 500

@export_range(0.1, 60.0, 0.1) var admission_timeout_seconds := 5.0

var phase := Phase.OFFLINE
var host_port := 0
var _kart_ids: Array[String]
var _tracks: Dictionary
var _name_pattern := RegEx.create_from_string("^[\\p{L}\\p{M}\\p{N} ._-]+$")
var _name := ""
var _room_id := 0
var _request_id := 0
var _next_id := 0
var _revision := 0
var _config_revision := 0
var _track_id := ""
var _players := {}
var _pending_peers := {}
var _rejected_peers := {}
var _admission_deadline := 0


func _ready() -> void:
	_kart_ids = Catalog.kart_ids()
	_tracks = Catalog.tracks()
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
	if NetworkManager.host_game(port) != OK:
		return
	phase = Phase.OPEN
	host_port = port
	_room_id = _new_id()
	_track_id = _tracks.keys()[0]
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
		"players": _players.duplicate(true),
	}


func get_local_player() -> Dictionary:
	if _room_id == 0:
		return {}
	return _players.get(multiplayer.get_unique_id(), {}).duplicate()


func get_host_endpoints() -> PackedStringArray:
	var addresses := PackedStringArray()
	if not NetworkManager.is_host() or _room_id == 0:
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
	_clear()
	NetworkManager.leave_game()
	session_ended.emit(reason)


func _clear() -> void:
	phase = Phase.OFFLINE
	set_process(false)
	host_port = 0
	_name = ""
	_room_id = 0
	_request_id = 0
	_revision = 0
	_config_revision = 0
	_track_id = ""
	_players.clear()
	_pending_peers.clear()
	_rejected_peers.clear()
	_admission_deadline = 0
	snapshot_changed.emit()


func _on_transport_connected() -> void:
	if phase != Phase.CONNECTING:
		return
	phase = Phase.ADMITTING
	_admission_deadline = _deadline(admission_timeout_seconds)
	admission_started.emit()
	if phase == Phase.ADMITTING:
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
		_clear()
		session_ended.emit(reason)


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
		_reset_readiness()
		_publish()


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
	snapshot_changed.emit()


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
	if not data is Dictionary or data.size() != 6:
		return false
	if not _positive_int(data.get("room_id")) or not _positive_int(data.get("revision")) \
			or not _positive_int(data.get("config_revision")) or not data.get("phase") is int \
			or data.phase != Phase.OPEN or not data.get("track_id") is String \
			or data.track_id not in _tracks or not data.get("players") is Dictionary:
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
	_room_id = data.room_id
	_revision = data.revision
	_config_revision = data.config_revision
	_track_id = data.track_id
	_players = data.players
	phase = data.phase
	snapshot_changed.emit()


@rpc("any_peer", "call_remote", "reliable")
func _request_admission(version: Variant, request_id: Variant, player_name: Variant) -> void:
	var peer := multiplayer.get_remote_sender_id()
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
	else:
		_pending_peers.erase(peer)
		_players[peer] = _new_player(player_name, _next_free_slot())
		_reset_readiness()
		_publish(peer, id)


@rpc("authority", "call_remote", "reliable")
func _admission_accepted(request_id: Variant, snapshot: Variant) -> void:
	if phase != Phase.ADMITTING or not request_id is int or request_id != _request_id \
			or Time.get_ticks_msec() >= _admission_deadline or not _valid_snapshot(snapshot):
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
			and snapshot.revision > _revision and snapshot.config_revision >= _config_revision:
		_apply_snapshot(snapshot)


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

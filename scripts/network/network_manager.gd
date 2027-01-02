extends Node
## Ciclo de vida da conexão LAN ou online. A sessão começa somente por chamada explícita.

signal server_created(port: int)
signal server_closed
signal connection_succeeded
signal connection_failed(reason: String)
signal player_connected(peer_id: int)
signal player_disconnected(peer_id: int)
signal session_ended(reason: String)
signal connection_state_changed(state: int)

signal online_admission_requested(peer: int, version: Variant, request_id: Variant, player_name: Variant, password: Variant)

const TubeTransport := preload("res://scripts/network/online_tube_transport.gd")

enum Transport { LAN, ONLINE }
enum State { OFFLINE, HOSTING, CONNECTING, CONNECTED }

const DEFAULT_PORT := 7000
const MAX_PLAYERS := 6
const MAX_CLIENTS := MAX_PLAYERS - 1

@export_range(0.1, 60.0, 0.1) var connection_timeout_seconds := 10.0

var _state := State.OFFLINE
var _peer: MultiplayerPeer
var _transport := Transport.LAN
var _tube: TubeTransport
var _invite_code := ""
var _latency_request_msec := -1
var _latency_ms := -1
var _latency_received_msec := -1

const LATENCY_INTERVAL_MS := 2500
var _api: MultiplayerAPI
var _connect_deadline_msec := 0


func _enter_tree() -> void:
	_api = multiplayer
	_api.connected_to_server.connect(_on_connected_to_server)
	_api.connection_failed.connect(_on_connection_failed)
	_api.server_disconnected.connect(_on_server_disconnected)
	_api.peer_connected.connect(_on_peer_connected)
	_api.peer_disconnected.connect(_on_peer_disconnected)
	set_process(false)


func _exit_tree() -> void:
	_api.connected_to_server.disconnect(_on_connected_to_server)
	_api.connection_failed.disconnect(_on_connection_failed)
	_api.server_disconnected.disconnect(_on_server_disconnected)
	_api.peer_connected.disconnect(_on_peer_connected)
	_api.peer_disconnected.disconnect(_on_peer_disconnected)
	_close_peer()
	_api = null
	if _state != State.OFFLINE:
		_set_state(State.OFFLINE)


func _process(_delta: float) -> void:
	if _state == State.CONNECTING and Time.get_ticks_msec() >= _connect_deadline_msec:
		_fail_connection("Tempo limite de conexão atingido.")


func host_game(port: int = DEFAULT_PORT) -> Error:
	var request_error := _validate_request(port)
	if request_error != OK:
		return request_error

	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_server(port, MAX_CLIENTS)
	if result != OK:
		return _report_error(result, "Falha ao abrir a porta UDP %d (%s)." % [
			port, error_string(result)
		])

	_peer = peer
	_api.multiplayer_peer = peer
	_set_state(State.HOSTING)
	if _peer == peer:
		server_created.emit(port)
	return OK


func join_game(ip: String, port: int = DEFAULT_PORT) -> Error:
	var request_error := _validate_request(port)
	if request_error != OK:
		return request_error

	var address := ip.strip_edges()
	if not address.is_valid_ip_address():
		return _report_error(ERR_INVALID_PARAMETER, "Informe um endereço IP válido.")

	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(address, port)
	if result != OK:
		return _report_error(result, "Falha ao iniciar o cliente (%s)." % error_string(result))

	_peer = peer
	_api.multiplayer_peer = peer
	_begin_connecting()
	return OK


func host_online() -> Error:
	return _start_online(true, "")


func join_online(code: String) -> Error:
	return _start_online(false, code.strip_edges())


func is_online() -> bool:
	return _transport == Transport.ONLINE


func get_invite_code() -> String:
	return _invite_code


func _start_online(hosting: bool, code: String) -> Error:
	var error := _validate_request(DEFAULT_PORT)
	if error != OK:
		return error
	if not hosting and not TubeTransport.valid_invite(code):
		return _report_error(ERR_INVALID_PARAMETER, "Informe um código de convite de cinco caracteres.")
	var adapter := TubeTransport.new()
	add_child(adapter)
	var failure := adapter.configure(_api as SceneMultiplayer)
	if not failure.is_empty():
		adapter.queue_free()
		return _report_error(ERR_UNAVAILABLE, failure)

	_tube = adapter
	_transport = Transport.ONLINE
	_invite_code = code
	_peer = adapter.get_peer()
	adapter.room_created.connect(_on_online_created.bind(adapter))
	adapter.transport_failed.connect(_on_online_failed.bind(adapter))
	adapter.transport_ended.connect(_on_online_ended.bind(adapter))
	_begin_connecting()
	if _tube == adapter:
		adapter.start(hosting, code)
	return OK


func _begin_connecting() -> void:
	_connect_deadline_msec = Time.get_ticks_msec() + ceili(connection_timeout_seconds * 1000.0)
	set_process(true)
	_set_state(State.CONNECTING)


func _on_online_created(code: String, adapter: TubeTransport) -> void:
	if _tube != adapter or _state != State.CONNECTING or not _owns_peer():
		return
	if _api.get_unique_id() != MultiplayerPeer.TARGET_PEER_SERVER or not TubeTransport.valid_invite(code):
		_fail_connection("Identificação do host online inválida.")
		return
	_invite_code = code
	set_process(false)
	_connect_deadline_msec = 0
	_set_state(State.HOSTING)
	if _tube == adapter:
		server_created.emit(0)


func _on_online_failed(reason: String, adapter: TubeTransport) -> void:
	if _tube == adapter and _state == State.CONNECTING:
		_fail_connection(reason)


func _on_online_ended(adapter: TubeTransport) -> void:
	if _tube != adapter:
		return
	if _state == State.CONNECTING:
		_fail_connection("Conexão online encerrada durante a sinalização.")
	elif is_session_active():
		_close_peer()
		_set_state(State.OFFLINE)
		session_ended.emit("Conexão online encerrada.")


func send_online_admission(version: int, request_id: int, player_name: String, password: String) -> void:
	_online_admission.rpc_id(MultiplayerPeer.TARGET_PEER_SERVER, version, request_id, player_name, password)


@rpc("any_peer", "call_remote", "reliable")
func _online_admission(version: Variant, request_id: Variant, player_name: Variant, password: Variant) -> void:
	if is_online() and is_host() and _owns_peer():
		online_admission_requested.emit(_api.get_remote_sender_id(), version, request_id, player_name, password)


func online_lobby_latency() -> int:
	if not is_online() or _state != State.CONNECTED or not _owns_peer():
		return -1
	var now := Time.get_ticks_msec()
	if _latency_request_msec < 0 or now - _latency_request_msec >= LATENCY_INTERVAL_MS:
		if now - _latency_received_msec >= 2 * LATENCY_INTERVAL_MS:
			_latency_ms = -1
		_latency_request_msec = now
		_online_latency_probe.rpc_id(MultiplayerPeer.TARGET_PEER_SERVER, now)
	return _latency_ms


@rpc("any_peer", "call_remote", "unreliable")
func _online_latency_probe(sent_at: int) -> void:
	if is_online() and is_host() and _owns_peer():
		var sender := _api.get_remote_sender_id()
		if LobbyManager.phase == LobbyManager.Phase.OPEN and LobbyManager.has_admitted_peer(sender):
			_online_latency_reply.rpc_id(sender, sent_at)


@rpc("authority", "call_remote", "unreliable")
func _online_latency_reply(sent_at: int) -> void:
	if is_online() and _state == State.CONNECTED and sent_at == _latency_request_msec:
		_latency_received_msec = Time.get_ticks_msec()
		_latency_ms = _latency_received_msec - sent_at


func leave_game() -> void:
	if _state == State.OFFLINE:
		return

	var was_host := is_host()
	_close_peer()
	_set_state(State.OFFLINE)
	if was_host:
		server_closed.emit()
	session_ended.emit("Sala encerrada pelo host." if was_host else "Saída solicitada localmente.")


func is_host() -> bool:
	return _state == State.HOSTING


func is_session_active() -> bool:
	return _state == State.HOSTING or _state == State.CONNECTED


func get_player_count() -> int:
	return get_player_ids().size()


func get_player_ids() -> PackedInt32Array:
	if not is_session_active() or not _owns_peer():
		return PackedInt32Array()

	var ids := _api.get_peers()
	ids.append(_api.get_unique_id())
	ids.sort()
	return ids


func get_connection_state() -> State:
	return _state


func _validate_request(port: int) -> Error:
	if _api == null or not is_inside_tree():
		return _report_error(ERR_UNCONFIGURED, "O gerenciador precisa estar na árvore de cenas.")
	if _state != State.OFFLINE:
		return _report_error(ERR_BUSY, "Já existe uma sessão ou tentativa de conexão.")
	if _api.has_multiplayer_peer() and not _api.multiplayer_peer is OfflineMultiplayerPeer:
		return _report_error(ERR_BUSY, "A MultiplayerAPI já está em uso.")
	if port < 1 or port > 65535:
		return _report_error(ERR_INVALID_PARAMETER, "A porta deve estar entre 1 e 65535.")
	return OK


func _report_error(code: Error, reason: String) -> Error:
	connection_failed.emit(reason)
	return code


func _set_state(state: State) -> void:
	_state = state
	connection_state_changed.emit(state)


func _owns_peer() -> bool:
	return _peer != null and _api.multiplayer_peer == _peer


func _close_peer() -> void:
	set_process(false)
	_connect_deadline_msec = 0
	if _peer == null:
		return

	var peer := _peer
	var owns_peer := _owns_peer()
	_peer = null
	if _tube != null:
		var adapter := _tube
		_tube = null
		_invite_code = ""
		_latency_request_msec = -1
		_latency_ms = -1
		_latency_received_msec = -1
		_transport = Transport.LAN
		if owns_peer:
			_api.multiplayer_peer = OfflineMultiplayerPeer.new()
		adapter.close()
	else:
		peer.close()
		if owns_peer:
			_api.multiplayer_peer = OfflineMultiplayerPeer.new()


func _fail_connection(reason: String) -> void:
	_close_peer()
	_set_state(State.OFFLINE)
	connection_failed.emit(reason)


func _on_connected_to_server() -> void:
	if _state != State.CONNECTING or not _owns_peer():
		return

	var peer := _peer
	set_process(false)
	_connect_deadline_msec = 0
	_set_state(State.CONNECTED)
	if _peer == peer:
		connection_succeeded.emit()


func _on_connection_failed() -> void:
	if _state == State.CONNECTING and _owns_peer():
		_fail_connection("O host não aceitou a conexão ou ficou indisponível.")


func _on_server_disconnected() -> void:
	if _state == State.CONNECTED and _owns_peer():
		_close_peer()
		_set_state(State.OFFLINE)
		session_ended.emit("Conexão com o host encerrada.")


func _on_peer_connected(peer_id: int) -> void:
	if _owns_peer():
		player_connected.emit(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	if _owns_peer():
		player_disconnected.emit(peer_id)

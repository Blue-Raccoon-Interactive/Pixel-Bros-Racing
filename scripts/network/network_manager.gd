extends Node
## Ciclo de vida da conexão LAN. A sessão começa somente por chamada explícita.

signal server_created(port: int)
signal server_closed
signal connection_succeeded
signal connection_failed(reason: String)
signal player_connected(peer_id: int)
signal player_disconnected(peer_id: int)
signal session_ended(reason: String)
signal connection_state_changed(state: int)

enum State { OFFLINE, HOSTING, CONNECTING, CONNECTED }

const DEFAULT_PORT := 7000
const MAX_PLAYERS := 6
const MAX_CLIENTS := MAX_PLAYERS - 1

@export_range(0.1, 60.0, 0.1) var connection_timeout_seconds := 10.0

var _state := State.OFFLINE
var _peer: ENetMultiplayerPeer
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
	_connect_deadline_msec = Time.get_ticks_msec() + ceili(connection_timeout_seconds * 1000.0)
	set_process(true)
	_set_state(State.CONNECTING)
	return OK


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

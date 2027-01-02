extends Node

signal room_created(code: String)
signal transport_failed(reason: String)
signal transport_ended

const CLIENT := "res://addons/tube/pbr_tracker_client.gd"
const CONTEXT := "res://addons/tube/tube_context.gd"
const APP_ID := "PBR_ONLINE_56_1"
const INVITE_LENGTH := 5
const TRACKER_UNAVAILABLE := "O serviço Online não respondeu. Tente novamente mais tarde."
const TURN_UNAVAILABLE := "O serviço de retransmissão ainda não está disponível."

var _client: Node
var _api: SceneMultiplayer
var _server_relay := true
var _turn_url := ""
var _credentials_url := ""
var _credentials_request: HTTPRequest


static func valid_invite(code: String) -> bool:
	if code.length() != INVITE_LENGTH:
		return false
	for character in code:
		if not "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".contains(character):
			return false
	return true


static func is_development() -> bool:
	return ProjectSettings.get_setting("online/development", true)


static func _setting(key: String, environment: String) -> String:
	if OS.has_feature("editor") and OS.has_environment(environment):
		return OS.get_environment(environment).strip_edges()
	return String(ProjectSettings.get_setting("online/" + key, "")).strip_edges()


static func tracker_url() -> String:
	return _setting("tracker_url", "PBR_TUBE_TRACKER")


func configure(api: SceneMultiplayer) -> String:
	var tracker := tracker_url()
	if not tracker.begins_with("wss://") and not (is_development() and tracker.begins_with("ws://")):
		return "Online indisponível nesta versão. Use a Rede Local para jogar."
	_turn_url = _setting("turn_url", "PBR_TURN_URL")
	_credentials_url = _setting("turn_credentials_url", "PBR_TURN_CREDENTIALS_URL")
	var turn_user := OS.get_environment("PBR_TURN_USER") if OS.has_feature("editor") else ""
	var turn_credential := OS.get_environment("PBR_TURN_CREDENTIAL") if OS.has_feature("editor") else ""
	if not _credentials_url.is_empty():
		var local_http := OS.has_feature("editor") and is_development() \
			and _credentials_url.begins_with("http://127.0.0.1:")
		if _turn_url.is_empty() or not (_credentials_url.begins_with("https://") or local_http):
			return TURN_UNAVAILABLE
	elif not _turn_url.is_empty() and (turn_user.is_empty() or turn_credential.is_empty()):
		return TURN_UNAVAILABLE
	if not ResourceLoader.exists(CLIENT) or not ResourceLoader.exists(CONTEXT):
		return "Os componentes Online não estão instalados."
	var client_script := load(CLIENT) as GDScript
	var context_script := load(CONTEXT) as GDScript
	if client_script == null or not client_script.can_instantiate() \
			or context_script == null or not context_script.can_instantiate():
		return "A instalação do Tube está incompleta."
	if not ClassDB.class_exists("WebRTCLibPeerConnection"):
		return "O componente WebRTC não está disponível nesta instalação."
	var probe := WebRTCPeerConnection.new()
	if probe.initialize() != OK:
		return "WebRTC Native indisponível nesta plataforma."
	probe.close()

	var context: Resource = context_script.new()
	context.app_id = APP_ID
	context.trackers_urls.assign([tracker])
	for url in _setting("stun_urls", "PBR_STUN_URLS").split(",", false):
		if not url.strip_edges().is_empty():
			context.stun_servers_urls.append(url.strip_edges())
	if not _turn_url.is_empty() and _credentials_url.is_empty():
		context.turn_servers.append({"urls": _turn_url, "username": turn_user, "credential": turn_credential})

	_client = client_script.new()
	_client.context = context
	_client.multiplayer_api = api
	_client.session_created.connect(_on_room_created)
	_client.session_left.connect(_on_session_left)
	_client.error_raised.connect(_on_tube_error)
	_client._peer_initiated.connect(_disable_port_mapping)
	_api = api
	_server_relay = api.server_relay
	api.server_relay = false
	add_child(_client)
	return ""


func get_peer() -> MultiplayerPeer:
	return _client.multiplayer_peer


func start(hosting: bool, code: String) -> void:
	if _credentials_url.is_empty():
		_start_session(hosting, code)
		return

	var request := HTTPRequest.new()
	request.timeout = 4.0
	request.max_redirects = 0
	request.body_size_limit = 2048
	_credentials_request = request
	add_child(request)
	request.request_completed.connect(_on_credentials_received.bind(request, hosting, code), CONNECT_ONE_SHOT)
	if request.request(_credentials_url, [], HTTPClient.METHOD_POST) != OK:
		_credentials_request = null
		request.queue_free()
		transport_failed.emit.call_deferred(TURN_UNAVAILABLE)


func _on_credentials_received(result: int, status: int, _headers: PackedStringArray, body: PackedByteArray,
		request: HTTPRequest, hosting: bool, code: String) -> void:
	if _credentials_request != request or _client == null:
		return
	_credentials_request = null
	request.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS or status != HTTPClient.RESPONSE_OK:
		transport_failed.emit.call_deferred(TURN_UNAVAILABLE)
		return

	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	var credentials := _parse_credentials(data)
	if credentials.is_empty():
		transport_failed.emit.call_deferred(TURN_UNAVAILABLE)
		return
	_client.context.turn_servers.append(credentials)
	_start_session(hosting, code)


func _parse_credentials(data: Variant) -> Dictionary:
	if not data is Dictionary:
		return {}
	var username: Variant = data.get("username")
	var credential: Variant = data.get("credential")
	var expires: Variant = data.get("expires_at")
	if not username is String or not credential is String or not (expires is int or expires is float):
		return {}
	var now := Time.get_unix_time_from_system()
	# A validade emitida é de até uma hora, com margem para relógios adiantados no servidor.
	if expires <= now or expires > now + 3900 or expires != floor(expires):
		return {}
	var prefix := str(int(expires)) + ":"
	if not username.begins_with(prefix) or username.length() <= prefix.length() or username.length() > 128 \
			or credential.is_empty() or credential.length() > 128:
		return {}
	return {"urls": _turn_url, "username": username, "credential": credential}


func _start_session(hosting: bool, code: String) -> void:
	if hosting:
		_client.create_session()
	else:
		_client.join_session(code)


func close() -> void:
	if _credentials_request != null:
		var request := _credentials_request
		_credentials_request = null
		request.cancel_request()
		request.queue_free()
	if _client == null:
		return
	var client := _client
	_client = null
	_api.server_relay = _server_relay
	client.leave_session()
	# A queued adapter from the previous attempt must stop polling immediately.
	client.set_process(false)
	queue_free()


func _on_room_created() -> void:
	if _client != null:
		room_created.emit.call_deferred(_client.session_id)


func _on_session_left() -> void:
	if _client != null:
		transport_ended.emit.call_deferred()


func _on_tube_error(code: int, _description: String) -> void:
	if _client == null:
		return
	if code in [_client.SessionError.CREATE_SESSION_FAILED, _client.SessionError.JOIN_SESSION_FAILED] \
			and not _client.has_connected_tracker():
		transport_failed.emit.call_deferred(TRACKER_UNAVAILABLE)
		return
	match code:
		_client.SessionError.CREATE_SESSION_FAILED:
			transport_failed.emit.call_deferred("Não foi possível criar a sala online.")
		_client.SessionError.JOIN_SESSION_FAILED:
			transport_failed.emit.call_deferred("Não foi possível entrar na sala online.")
		_client.SessionError.SIGNALING_FAILED, _client.SessionError.ONLINE_SIGNALING_FAILED:
			transport_failed.emit.call_deferred(TRACKER_UNAVAILABLE)


func _disable_port_mapping(peer: WebRTCPeerConnection) -> void:
	var mapping := Callable(_client._upnp, "add_port_mapping")
	if peer.is_connected("port_mapped", mapping):
		peer.disconnect("port_mapped", mapping)

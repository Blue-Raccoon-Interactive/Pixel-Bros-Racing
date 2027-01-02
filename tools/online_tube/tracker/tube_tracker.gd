extends SceneTree
## Tracker privado atrás de um proxy WSS. Não registra mensagens ou salas.

const MAX_SOCKETS := 36
const MAX_HEALTH_CLIENTS := 8
const MAX_PACKET_BYTES := 16384
const MAX_PACKETS_PER_SECOND := 96
const ANNOUNCE_SECONDS := 30
const PENDING_TIMEOUT_MS := 12000
const SESSION_TIMEOUT_MS := 120000
const TUBE_APP := "PBR_ONLINE_56_1"
const TUBE_HOST := "00000000000000000001"

var tcp := TCPServer.new()
var health := TCPServer.new()
var clients := {}
var rooms := {}
var health_clients := {}
var stop_file := ""
var next_stop_check := 0
var shutdown_at := 0
var closing: Array[WebSocketPeer] = []


func _initialize() -> void:
	var port_text := OS.get_environment("PBR_TRACKER_PORT")
	var bind_ip := OS.get_environment("PBR_TRACKER_BIND")
	var health_text := OS.get_environment("PBR_TRACKER_HEALTH_PORT")
	var health_bind := OS.get_environment("PBR_TRACKER_HEALTH_BIND")
	stop_file = OS.get_environment("PBR_TRACKER_STOP_FILE")
	if port_text.is_empty():
		port_text = "17702"
	if bind_ip.is_empty():
		bind_ip = "127.0.0.1"
	if health_bind.is_empty():
		health_bind = "127.0.0.1"
	if health_text.is_empty():
		health_text = "0"
	for option in OS.get_cmdline_user_args():
		if option.begins_with("--port="):
			port_text = option.trim_prefix("--port=")
		elif option.begins_with("--bind="):
			bind_ip = option.trim_prefix("--bind=")
	var port := port_text.to_int()
	var health_port := health_text.to_int()
	if not port_text.is_valid_int() or port < 1 or port > 65535 or not _allowed_bind(bind_ip) \
			or not health_text.is_valid_int() or health_port < 0 or health_port > 65535 \
			or not _allowed_bind(health_bind):
		printerr("Endereço de bind ou portas do tracker inválidos.")
		quit(ERR_INVALID_PARAMETER)
		return
	var result := tcp.listen(port, bind_ip)
	if result == OK and health_port != 0:
		result = health.listen(health_port, health_bind)
	if result != OK:
		tcp.stop()
		printerr("Falha ao iniciar sinalização: ", error_string(result))
		quit(result)
		return
	print("SIGNAL_READY ", bind_ip, ":", port)


func _allowed_bind(address: String) -> bool:
	return _private_ipv4(address) or (
		address == "0.0.0.0" and OS.get_environment("PBR_TRACKER_ALLOW_WILDCARD") == "1"
	)


func _private_ipv4(address: String) -> bool:
	if not address.is_valid_ip_address() or ":" in address:
		return false
	var octets := address.split(".")
	var first := int(octets[0])
	var second := int(octets[1])
	return first in [10, 127] or (first == 172 and second >= 16 and second <= 31) \
		or (first == 192 and second == 168) or (first == 100 and second >= 64 and second <= 127)


func _process(_delta: float) -> bool:
	var now := Time.get_ticks_msec()
	if shutdown_at != 0:
		for ws in closing:
			ws.poll()
		return now >= shutdown_at
	if now >= next_stop_check:
		next_stop_check = now + 250
		if not stop_file.is_empty() and FileAccess.file_exists(stop_file):
			_begin_shutdown(now)
			return false
	_poll_health(now)
	for _attempt in MAX_SOCKETS:
		if not tcp.is_connection_available():
			break
		var stream := tcp.take_connection()
		if clients.size() >= MAX_SOCKETS:
			stream.disconnect_from_host()
			continue
		var ws := WebSocketPeer.new()
		ws.inbound_buffer_size = 65536
		ws.outbound_buffer_size = 65536
		if ws.accept_stream(stream) == OK:
			clients[ws] = {"room": "", "tube_id": "", "last_seen": now, "quota_time": now, "quota": 0}
	for ws: WebSocketPeer in clients.keys():
		if not clients.has(ws):
			continue
		ws.poll()
		var state: Dictionary = clients[ws]
		var timeout := PENDING_TIMEOUT_MS if state.room.is_empty() else SESSION_TIMEOUT_MS
		if ws.get_ready_state() == WebSocketPeer.STATE_CLOSED or now - int(state.last_seen) > timeout:
			_disconnect(ws)
			continue
		while ws.get_available_packet_count() > 0 and clients.has(ws):
			if now - int(state.quota_time) >= 1000:
				state.quota_time = now
				state.quota = 0
			state.quota += 1
			var raw := ws.get_packet()
			if state.quota > MAX_PACKETS_PER_SECOND or raw.size() > MAX_PACKET_BYTES or not ws.was_string_packet():
				_disconnect(ws)
				break
			var packet: Variant = JSON.parse_string(raw.get_string_from_utf8())
			if packet is Dictionary:
				_receive_tube(ws, state, packet)
	return false


func _poll_health(now: int) -> void:
	for _attempt in MAX_HEALTH_CLIENTS:
		if not health.is_connection_available():
			break
		var stream := health.take_connection()
		if health_clients.size() >= MAX_HEALTH_CLIENTS:
			stream.disconnect_from_host()
		else:
			health_clients[stream] = {"at": now, "request": ""}
	for stream: StreamPeerTCP in health_clients.keys():
		stream.poll()
		var state: Dictionary = health_clients[stream]
		if stream.get_status() != StreamPeerTCP.STATUS_CONNECTED or now - int(state.at) > 1500:
			_close_health(stream)
			continue
		var bytes := stream.get_available_bytes()
		if bytes == 0:
			continue
		if state.request.length() + bytes > 2048:
			_close_health(stream)
			continue
		state.request += stream.get_utf8_string(bytes)
		if not state.request.contains("\r\n\r\n"):
			continue
		var line: String = state.request.get_slice("\r\n", 0)
		var ok := line == "GET /healthz HTTP/1.1" or line == "GET /healthz HTTP/1.0"
		var status := "200 OK" if ok else "404 Not Found"
		var body := "ok\n" if ok else "not found\n"
		var response := "HTTP/1.1 %s\r\nConnection: close\r\nContent-Type: text/plain\r\nContent-Length: %d\r\n\r\n%s" % [status, body.length(), body]
		stream.put_data(response.to_utf8_buffer())
		_close_health(stream)


func _close_health(stream: StreamPeerTCP) -> void:
	health_clients.erase(stream)
	stream.disconnect_from_host()


func _begin_shutdown(now: int) -> void:
	tcp.stop()
	health.stop()
	for stream: StreamPeerTCP in health_clients.keys():
		_close_health(stream)
	for ws: WebSocketPeer in clients:
		ws.close(1001, "service stopping")
		closing.append(ws)
	clients.clear()
	rooms.clear()
	shutdown_at = now + 350
	print("SIGNAL_STOPPING")


func _send(ws: WebSocketPeer, packet: Dictionary) -> void:
	if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send_text(JSON.stringify(packet))

func _receive_tube(ws: WebSocketPeer, state: Dictionary, packet: Dictionary) -> void:
	# Subset used by the pinned Tube client. Pass SDP/ICE only between the host and its client.
	var room: Variant = packet.get("info_hash")
	var peer: Variant = packet.get("peer_id")
	if packet.get("action") != "announce" or not room is String or not peer is String:
		return
	if not room.begins_with(TUBE_APP) or room.length() != TUBE_APP.length() + 5 or not _valid_code(room.substr(TUBE_APP.length())):
		return
	if peer.length() != 20 or not peer.is_valid_int() or int(peer) < 1 \
			or int(peer) > 0x7fffffff or peer != "%020d" % int(peer):
		return
	if state.room.is_empty():
		if peer == TUBE_HOST and not rooms.has(room):
			rooms[room] = {}
		if not rooms.has(room) or rooms[room].has(peer) or rooms[room].size() >= 7:
			return
		rooms[room][peer] = ws
		state.room = room
		state.tube_id = peer
	if state.room != room or state.tube_id != peer:
		return
	state.last_seen = Time.get_ticks_msec()
	if packet.get("event") == "stopped":
		_disconnect(ws)
		return
	var target: Variant = packet.get("to_peer_id")
	var answer: Variant = packet.get("answer")
	if answer == null:
		_send(ws, {"action": "announce", "interval": ANNOUNCE_SECONDS})
		return
	if not target is String or not answer is Dictionary or not rooms[room].has(target):
		return
	if (peer == TUBE_HOST) == (target == TUBE_HOST):
		return
	var expected := "answer" if peer == TUBE_HOST else "offer"
	if answer.get("type") != expected or not answer.get("sdp") is String or not answer.get("ice_candidates") is Array:
		return
	_send(rooms[room][target], {"action": "announce", "peer_id": peer, "answer": answer})

func _disconnect(ws: WebSocketPeer) -> void:
	var state: Dictionary = clients[ws]
	clients.erase(ws)
	ws.close()
	if rooms.has(state.room):
		var peers: Dictionary = rooms[state.room]
		peers.erase(state.tube_id)
		if state.tube_id == TUBE_HOST:
			rooms.erase(state.room)
			for remote: WebSocketPeer in peers.values():
				_disconnect(remote)


func _valid_code(code: String) -> bool:
	for character in code:
		if not "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".contains(character):
			return false
	return true

extends SceneTree
## Instância real do jogo, comandada pelo executor através de arquivos temporários.

const MAIN := "res://scenes/main/main_menu.tscn"
const MENU := "res://scenes/ui/multiplayer_menu.tscn"
const KART_CATALOG := preload("res://scripts/network/lobby_catalog.gd")

var _lobby: Node
var _network: Node
var _directory: String
var _peer_label: String
var _sequence := 0
var _delay_phase := -1
var _failure := ""
var _ending := ""
var _report_queued := false


func _initialize() -> void:
	_setup.call_deferred()


func _setup() -> void:
	var arguments := OS.get_cmdline_user_args()
	_directory = arguments[0]
	_peer_label = arguments[1]
	_lobby = root.get_node("LobbyManager")
	_network = root.get_node("NetworkManager")
	_lobby.snapshot_changed.connect(_on_snapshot_changed)
	_lobby.admission_started.connect(_queue_report)
	_lobby.request_failed.connect(_on_failure)
	_lobby.session_ended.connect(_on_ending)
	_network.connection_state_changed.connect(func(_state: int): _queue_report())
	scene_changed.connect(_queue_report)
	process_frame.connect(_poll_command)
	_report()


func _poll_command() -> void:
	var filename := _directory.path_join("%s-%d.json" % [_peer_label, _sequence + 1])
	if not FileAccess.file_exists(filename):
		return
	var command: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(filename))
	_sequence += 1
	match command.action:
		"host", "join":
			_failure = ""
			_ending = ""
			_network.connection_timeout_seconds = float(command.get("connection_timeout", 10))
			_lobby.admission_timeout_seconds = float(command.get("admission_timeout", 5))
			_lobby.preparation_timeout_seconds = float(command.get("preparation_timeout", 8))
			_lobby.authorization_timeout_seconds = float(command.get("authorization_timeout", 5))
			_lobby.scene_timeout_seconds = float(command.get("scene_timeout", 8))
			if command.action == "host":
				_lobby.create_room(command.name, int(command.port))
			else:
				_lobby.join_room(command.name, "127.0.0.1", int(command.port))
		"raw_host":
			_network.host_game(int(command.port))
		"raw_join":
			_network.join_game("127.0.0.1", int(command.port))
		"raw_admission":
			var version: Variant = command.version
			if version is float:
				version = int(version)
			_lobby._request_admission.rpc_id(1, version, int(command.request_id), command.name)
		"ready":
			_lobby.set_ready(command.value)
		"kart":
			_lobby.choose_kart(KART_CATALOG.kart_ids()[int(command.index)])
		"invalid_requests":
			var snapshot: Dictionary = _lobby.get_snapshot()
			var peer: Dictionary = _lobby.get_local_player()
			var other_kart: String = KART_CATALOG.kart_ids()[1]
			_lobby._request_kart.rpc_id(1, snapshot.room_id + 1, other_kart)
			_lobby._request_kart.rpc_id(1, snapshot.room_id, 99)
			_lobby._request_kart.rpc_id(1, snapshot.room_id, "kart_inexistente")
			_lobby._request_ready.rpc_id(1, snapshot.room_id, "true", snapshot.config_revision, peer.kart_id)
			_lobby._request_ready.rpc_id(1, snapshot.room_id, true, snapshot.config_revision + 1, peer.kart_id)
			_lobby._request_ready.rpc_id(1, snapshot.room_id, true, snapshot.config_revision, other_kart)
			_lobby._receive_start_ack.rpc_id(1, snapshot.room_id, 1, _lobby.Phase.LOADING, true)
		"pending_request":
			_lobby._request_kart.rpc_id(1, int(command.room_id), KART_CATALOG.kart_ids()[1])
		"track":
			_lobby.choose_track(command.track)
		"start":
			_lobby.start_game()
		"delay_phase":
			_delay_phase = int(command.phase)
		"shorten_enet_timeout":
			var enet_peer: ENetMultiplayerPeer = get_multiplayer().multiplayer_peer
			enet_peer.get_peer(1).set_timeout(4, 1000, 2500)
		"leave":
			_lobby.leave_room()
			_network.leave_game()
		"main_menu":
			change_scene_to_file(MAIN)
		"multiplayer_button":
			current_scene.get_node("MainButtons/MultiplayerButton").pressed.emit()
		"open_join_form":
			current_scene.call("_show_form", true)
		"fill_join_form":
			var form: Dictionary = current_scene._join_form
			if command.has("name"):
				form.name_field.text = command.name
			if command.has("port"):
				form.port.text = command.port
			# Simula a inserção nativa sem alterar a área de transferência do sistema.
			var paste: String = command.get("paste", "")
			if paste == "shortcut":
				var event := InputEventAction.new()
				event.action = &"ui_paste"
				event.pressed = true
				form.address.gui_input.emit(event)
			if command.has("address"):
				form.address.text = command.address
			if paste == "menu":
				form.address.get_menu().id_pressed.emit(LineEdit.MENU_PASTE)
		"submit_join_form":
			current_scene._join_form.submit.pressed.emit()
		"back_to_main":
			current_scene.call("_go_back")
		"options":
			current_scene.get_node("MainButtons/Options").pressed.emit()
		"close_options":
			current_scene.get_node("Options").emit_signal("closed")
		"single_player":
			current_scene.get_node("MainButtons/StartButton").pressed.emit()
		"start_single_player":
			current_scene.get_node("%StartButton").pressed.emit()
		"quit":
			quit()
	_queue_report()


func _on_snapshot_changed() -> void:
	if _lobby.phase == _delay_phase:
		_delay_phase = -1
		# Suspende apenas esta instância antes do ACK para simular um participante sem resposta.
		OS.delay_msec(1500)
	_queue_report()


func _on_failure(reason: String) -> void:
	_failure = reason
	_queue_report()


func _on_ending(reason: String) -> void:
	_ending = reason
	_queue_report()


func _queue_report() -> void:
	if not _report_queued:
		_report_queued = true
		_report.call_deferred()


func _report() -> void:
	_report_queued = false
	var scene_path := "" if current_scene == null else current_scene.scene_file_path
	var in_main := scene_path == MAIN
	var state := {
		"sequence": _sequence,
		"phase": _lobby.phase,
		"snapshot": _lobby.get_snapshot(),
		"local": _lobby.get_local_player(),
		"failure": _failure,
		"ending": _ending,
		"network": _network.get_connection_state(),
		"started_allowed": _lobby.can_start(),
		"endpoints": Array(_lobby.get_host_endpoints()),
		"scene": scene_path,
		"options": in_main and current_scene.get_node("Options").visible,
		"palette": in_main and current_scene.get_node("MainButtons/MultiplayerButton").has_theme_stylebox_override("normal"),
	}
	if scene_path == MENU and current_scene._join_form.panel.visible:
		var form: Dictionary = current_scene._join_form
		state["join_form"] = {"address": form.address.text, "port": form.port.text, "status": form.status.text}
	print("LOBBY_STATE " + JSON.stringify(state))

extends Control

const NetworkManagerScript := preload("res://scripts/network/network_manager.gd")

const MAX_EVENT_LINES := 120

@onready var _network: NetworkManagerScript = get_node("/root/NetworkManager")

var _address := LineEdit.new()
var _port := SpinBox.new()
var _status := Label.new()
var _events := RichTextLabel.new()
var _event_history: Array[String] = []


func _ready() -> void:
	_build_interface()
	_network.connection_state_changed.connect(_on_state_changed)
	_network.server_created.connect(_on_server_created)
	_network.connection_succeeded.connect(_on_connection_succeeded)
	_network.connection_failed.connect(_on_connection_failed)
	_network.player_connected.connect(_on_peer_joined)
	_network.player_disconnected.connect(_on_peer_left)
	_network.session_ended.connect(_on_session_ended)
	_refresh_status()
	_start_from_arguments.call_deferred()


func _on_server_created(port: int) -> void:
	_log("HOST UDP %d" % port)


func _on_connection_succeeded() -> void:
	_log("CONNECTED")


func _on_connection_failed(reason: String) -> void:
	_log("ERROR %s" % reason)


func _on_session_ended(reason: String) -> void:
	_log("ENDED %s" % reason)


func _build_interface() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	add_child(margin)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	margin.add_child(content)

	var title := Label.new()
	title.text = "Teste de conexão LAN"
	title.add_theme_font_size_override("font_size", 24)
	content.add_child(title)

	var inputs := HBoxContainer.new()
	content.add_child(inputs)

	var ip_label := Label.new()
	ip_label.text = "IP do host"
	inputs.add_child(ip_label)
	_address.text = "127.0.0.1"
	_address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inputs.add_child(_address)

	var port_label := Label.new()
	port_label.text = "Porta UDP"
	inputs.add_child(port_label)
	_port.min_value = 1
	_port.max_value = 65535
	_port.value = NetworkManagerScript.DEFAULT_PORT
	inputs.add_child(_port)

	var actions := HBoxContainer.new()
	content.add_child(actions)
	_add_button(actions, "Criar sala", _host)
	_add_button(actions, "Conectar", _join)
	_add_button(actions, "Sair / encerrar sala", _network.leave_game)

	content.add_child(_status)
	_events.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_events.custom_minimum_size.y = 160
	_events.scroll_following = true
	content.add_child(_events)


func _add_button(parent: Control, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)


func _host() -> void:
	_network.host_game(int(_port.value))


func _join() -> void:
	_network.join_game(_address.text, int(_port.value))


func _on_state_changed(_state: int) -> void:
	_refresh_status()
	_log(_status.text)


func _on_peer_joined(peer_id: int) -> void:
	_refresh_status()
	_log("JOIN %d %s" % [peer_id, _status.text])


func _on_peer_left(peer_id: int) -> void:
	_refresh_status()
	_log("LEFT %d %s" % [peer_id, _status.text])


func _refresh_status() -> void:
	var state_name: String = NetworkManagerScript.State.keys()[_network.get_connection_state()]
	_status.text = "%s | %d/%d jogadores | IDs %s" % [
		state_name, _network.get_player_count(), NetworkManagerScript.MAX_PLAYERS,
		str(_network.get_player_ids())
	]


func _log(message: String) -> void:
	print("LAN ", message)
	_event_history.append(message)
	if _event_history.size() > MAX_EVENT_LINES:
		_event_history.pop_front()
	_events.text = "\n".join(_event_history)
	_events.scroll_to_line(_events.get_line_count() - 1)


func _start_from_arguments() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		return

	# O modo headless usa o mesmo nó e os mesmos eventos da interface.
	var mode := args[0]
	var hosting := mode == "lan-host" and args.size() in [2, 3]
	var joining := mode == "lan-join" and args.size() in [3, 4]
	if not hosting and not joining:
		_log("Uso: lan-host PORTA [DURAÇÃO] ou lan-join IP PORTA [DURAÇÃO]")
		get_tree().quit(2)
		return

	var port_index := 1 if hosting else 2
	if not args[port_index].is_valid_int():
		_log("A porta precisa ser um número inteiro.")
		get_tree().quit(2)
		return

	var keep_seconds := 0.0
	if args.size() > port_index + 1:
		var duration := args[port_index + 1]
		keep_seconds = duration.to_float()
		if not duration.is_valid_float() or not is_finite(keep_seconds) or keep_seconds <= 0.0:
			_log("A duração deve ser um número finito maior que zero.")
			get_tree().quit(2)
			return

	var port := args[port_index].to_int()
	_network.connection_failed.connect(_quit_after_cli_failure)
	_network.session_ended.connect(_quit_after_cli_session)
	var result := _network.host_game(port) if hosting else _network.join_game(args[1], port)
	if result != OK:
		return
	if keep_seconds > 0.0:
		var timer := Timer.new()
		timer.one_shot = true
		timer.timeout.connect(_network.leave_game)
		add_child(timer)
		timer.start(keep_seconds)


func _quit_after_cli_failure(_reason: String) -> void:
	get_tree().quit(1)


func _quit_after_cli_session(_reason: String) -> void:
	get_tree().quit()

extends "res://scripts/ui/multiplayer_screen.gd"

const BACKGROUND := preload("res://assets/background/Background.PNG")
const Network := preload("res://scripts/network/network_manager.gd")
const INVALID_ADDRESS := "Informe o endereço IP do host."
const INVALID_PORT := "Informe uma porta UDP entre 1 e 65535."

var _options: Control
var _create_form: Dictionary
var _join_form: Dictionary
var _online_create_form: Dictionary
var _online_join_form: Dictionary
static var _transport := Network.Transport.LAN

var _local_button: Button
var _online_button: Button
var _transport_note: Label
var _form := {}
var _first_button: Button
var _notice: Label
var _player_name := ""
var _pending := false
var _changing_scene := false


func _ready() -> void:
	setup_screen(BACKGROUND, Color(0.52, 0.52, 0.52))
	_options = Control.new()
	place(layout, _options, Rect2(0, 0, 1280, 720))
	var heading := label(_options, "MULTIPLAYER", Rect2(0, 130, 1280, 67), 48, UIPalette.GOLD)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UIPalette.style_label(heading, UIPalette.GOLD, true)
	_local_button = button(_options, "REDE LOCAL", Rect2(430, 218, 202, 47),
		_select_transport.bind(Network.Transport.LAN), false, 20)
	_local_button.name = "LocalMode"
	_online_button = button(_options, "ONLINE", Rect2(648, 218, 202, 47),
		_select_transport.bind(Network.Transport.ONLINE), false, 20)
	_online_button.name = "OnlineMode"
	var mode_group := ButtonGroup.new()
	for mode_button in [_local_button, _online_button]:
		mode_button.toggle_mode = true
		mode_button.button_group = mode_group
	_local_button.focus_neighbor_right = _local_button.get_path_to(_online_button)
	_online_button.focus_neighbor_left = _online_button.get_path_to(_local_button)
	_transport_note = label(_options, "", Rect2(305, 269, 670, 31), 15, UIPalette.GOLD)
	_transport_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UIPalette.style_label(_transport_note, UIPalette.GOLD, true)
	_first_button = button(_options, "CRIAR SALA", Rect2(430, 306, 420, 55), _show_form.bind(false), true, 24)
	_first_button.name = "CreateRoomAction"
	_first_button.icon = preload("res://assets/interface/icone_criar.png")
	var join := button(_options, "ENTRAR NA SALA", Rect2(430, 372, 420, 55), _show_form.bind(true), false, 24)
	join.name = "JoinRoomAction"
	join.icon = preload("res://assets/interface/icone_entrar.png")
	button(_options, "VOLTAR", Rect2(430, 438, 420, 55), _go_back, false, 24)
	_notice = label(_options, "", Rect2(305, 508, 670, 68), 18, UIPalette.GOLD)
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UIPalette.style_label(_notice, UIPalette.GOLD, true)
	_update_transport()
	_create_form = _make_form(false)
	_join_form = _make_form(true)
	_online_create_form = _make_form(false, true)
	_online_join_form = _make_form(true, true)
	LobbyManager.admission_started.connect(func(): show_notice("Conectado. Aguardando entrada na sala..."))
	LobbyManager.request_failed.connect(_on_failure)
	LobbyManager.entered_lobby.connect(_enter_lobby)
	_first_button.grab_focus()


func _select_transport(transport: Network.Transport) -> void:
	_transport = transport
	play_sound(SOUND_SELECT)
	_update_transport()


func _update_transport() -> void:
	var online := _transport == Network.Transport.ONLINE
	var selected := _online_button if online else _local_button
	var inactive := _local_button if online else _online_button
	selected.set_pressed_no_signal(true)
	inactive.set_pressed_no_signal(false)
	UIPalette.primary_button(selected)
	UIPalette.secondary_button(inactive)
	selected.add_theme_stylebox_override("focus", focus_outline())
	inactive.add_theme_stylebox_override("focus", focus_outline())
	var tracker := Network.TubeTransport.tracker_url()
	if online and tracker.is_empty():
		_transport_note.text = "Online indisponível nesta versão."
	elif online and Network.TubeTransport.is_development():
		_transport_note.text = "AMBIENTE DE DESENVOLVIMENTO"
	else:
		_transport_note.text = ""


func _make_form(joining: bool, online: bool = false) -> Dictionary:
	var form_height := 494 if joining else 418
	var frame := panel(layout, Rect2(335, (720 - form_height) / 2.0, 610, form_height))
	frame.name = "JoinRoom" if joining else "CreateRoom"
	if online:
		frame.name += "Online"
	var heading_text := "ENTRAR NA SALA" if joining else "CRIAR SALA"
	if online:
		heading_text += " ONLINE"
	var heading := label(frame, heading_text, Rect2(30, 18, 550, 52), 32, UIPalette.GOLD)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var name_field := _field(frame, "Nome do jogador", 76, "Seu nome", LobbyManager.MAX_NAME_LENGTH)
	var address: LineEdit
	var port_y := 228 if joining else 152
	if joining and online:
		address = _field(frame, "Código de convite", 152, "Cinco caracteres, com maiúsculas e minúsculas", 0)
		address.add_theme_font_override("font", INVITE_FONT)
	elif joining:
		address = _field(frame, "IP do host", 152, "Ex. 192.168.1.10:7000", 0)
		address.gui_input.connect(_on_address_input)
		address.get_menu().id_pressed.connect(func(id: int):
			if id == LineEdit.MENU_PASTE:
				_normalize_pasted_address.call_deferred()
		)
	var port: LineEdit
	var password: LineEdit
	if online:
		password = _field(frame, "Senha da sala", port_y, "Senha", LobbyManager.MAX_PASSWORD_LENGTH)
		password.secret = true
	else:
		port = _field(frame, "Porta UDP", port_y, "7000", 0 if joining else 5)
		port.text = str(Network.DEFAULT_PORT)
	var status := label(frame, "", Rect2(30, form_height - 190, 550, 49), 16, UIPalette.GOLD)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var submit := button(frame, "CONECTAR" if joining else "CRIAR SALA",
		Rect2(30, form_height - 136, 550, 49), _submit, true)
	var back := button(frame, "VOLTAR", Rect2(30, form_height - 74, 550, 49), _go_back)
	frame.hide()
	return {
		"panel": frame, "name_field": name_field, "address": address,
		"port": port, "password": password, "status": status, "submit": submit, "back": back,
	}


func _field(parent: Control, title: String, top: int, placeholder: String, limit: int) -> LineEdit:
	label(parent, title, Rect2(30, top, 550, 23), 17)
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.max_length = limit
	style_field(field)
	place(parent, field, Rect2(30, top + 26, 550, 43))
	field.text_submitted.connect(func(_text: String): _submit())
	return field


func _show_form(joining: bool) -> void:
	if _changing_scene:
		return
	play_sound(SOUND_SELECT)
	if _transport == Network.Transport.ONLINE:
		_form = _online_join_form if joining else _online_create_form
	else:
		_form = _join_form if joining else _create_form
	_options.hide()
	_notice.text = ""
	_form.status.text = ""
	_form.name_field.text = _player_name
	_form.panel.show()
	_form.name_field.grab_focus()


func _on_address_input(event: InputEvent) -> void:
	var middle_paste: bool = (
		event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_MIDDLE
		and _join_form.address.middle_mouse_paste_enabled
		and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD_PRIMARY)
	)
	if event.is_action_pressed("ui_paste", true, true) or middle_paste:
		# Leia o campo depois que o LineEdit processar a colagem nativa.
		_normalize_pasted_address.call_deferred()


func _normalize_pasted_address() -> void:
	if _form == _join_form and not _pending and not _changing_scene:
		show_notice(_validate_join_address())


func _validate_join_address() -> String:
	var raw: String = _join_form.address.text.strip_edges()
	var has_port := raw.count(":") == 1
	var address := raw.get_slice(":", 0).strip_edges() if has_port else raw
	if not address.is_valid_ip_address():
		return INVALID_ADDRESS
	if has_port:
		var port := _parse_udp_port(raw.get_slice(":", 1))
		if port == 0:
			return INVALID_PORT
		_join_form.address.text = address
		_join_form.address.caret_column = address.length()
		_join_form.port.text = str(port)
	return ""


func _parse_udp_port(text: String) -> int:
	var clean := text.strip_edges()
	if not clean.is_valid_int() or clean.begins_with("-"):
		return 0
	var digits := clean.trim_prefix("+").lstrip("0")
	if digits.length() > 5:
		return 0
	var port := digits.to_int()
	return port if port <= 65535 else 0


func _submit() -> void:
	if _form.is_empty() or _pending or _changing_scene:
		return
	if _form.password != null:
		_submit_online()
		return
	var address := ""
	if _form.address != null:
		var error := _validate_join_address()
		if not error.is_empty():
			show_notice(error)
			_form.address.grab_focus()
			return
		address = _form.address.text.strip_edges()
	var udp_port := _parse_udp_port(_form.port.text)
	if udp_port == 0:
		show_notice(INVALID_PORT)
		_form.port.grab_focus()
		return
	_player_name = _form.name_field.text
	play_sound(SOUND_SELECT)
	_set_pending(true)
	show_notice("Conectando ao host..." if _form.address != null else "Abrindo sala...")
	if _form.address != null:
		LobbyManager.join_room(_player_name, address, udp_port)
	else:
		LobbyManager.create_room(_player_name, udp_port)


func _submit_online() -> void:
	var password: String = _form.password.text
	_form.password.clear()
	_player_name = _form.name_field.text
	play_sound(SOUND_SELECT)
	_set_pending(true)
	if _form.address != null:
		show_notice("Conectando à sala online...")
		LobbyManager.join_online_room(_player_name, _form.address.text, password)
	else:
		show_notice("Abrindo sala online...")
		LobbyManager.create_online_room(_player_name, password)


func _set_pending(pending: bool) -> void:
	_pending = pending
	_form.submit.disabled = pending
	_form.name_field.editable = not pending
	if _form.port != null:
		_form.port.editable = not pending
	if _form.password != null:
		_form.password.editable = not pending
	if _form.address != null:
		_form.address.editable = not pending
	_form.back.text = "CANCELAR" if pending else "VOLTAR"
	if pending:
		_form.back.grab_focus()


func show_notice(reason: String) -> void:
	var target: Label = _notice if _form.is_empty() else _form.status
	target.text = reason


func _on_failure(reason: String) -> void:
	if not _form.is_empty():
		_set_pending(false)
		_form.submit.grab_focus()
	show_notice(reason)


func _enter_lobby() -> void:
	_changing_scene = true
	_open_lobby.call_deferred()


func _open_lobby() -> void:
	if LobbyManager.phase == LobbyManager.Phase.OPEN and get_tree().change_scene_to_file(LOBBY_SCENE) == OK:
		return
	_changing_scene = false
	LobbyManager.leave_room()
	_on_failure("Não foi possível abrir o lobby.")


func _go_back() -> void:
	if _changing_scene:
		return
	play_sound(SOUND_BACK)
	if not _form.is_empty():
		_player_name = _form.name_field.text
		if _pending:
			LobbyManager.leave_room()
			_set_pending(false)
		if _form.password != null:
			_form.password.clear()
		_form.panel.hide()
		_form = {}
		_options.show()
		_first_button.grab_focus()
		return
	_changing_scene = true
	await get_tree().create_timer(0.16).timeout
	get_tree().change_scene_to_file(MAIN_SCENE)


func _unhandled_input(event: InputEvent) -> void:
	var controller_back: bool = event is InputEventJoypadButton and event.button_index == JOY_BUTTON_B and event.pressed
	if event.is_action_pressed("ui_cancel") or controller_back:
		accept_event()
		_go_back()

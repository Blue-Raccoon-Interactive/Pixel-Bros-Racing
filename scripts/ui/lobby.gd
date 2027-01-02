extends "res://scripts/ui/multiplayer_screen.gd"

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const Network := preload("res://scripts/network/network_manager.gd")
const BACKGROUND := preload("res://assets/sprites/ui/selection_background.png")
const SPOTLIGHT := preload("res://assets/interface/podio_lan_luz.png")
const PODIUM_LEFT := preload("res://assets/interface/podio_lan_esquerdo.png")
const PODIUM_CENTER := preload("res://assets/interface/podio_lan_central.png")
const PODIUM_RIGHT := preload("res://assets/interface/podio_lan_direito.png")
const PODIUM_GRID := preload("res://assets/interface/podio_lan_grade.png")
const KART_SHADOW := preload("res://assets/interface/podio_lan_sombra.png")
const ARROW_LEFT := "esquerda"
const ARROW_RIGHT := "direita"
const ATTRIBUTE_NAMES := {"speed": "VEL", "accel": "ACE", "handling": "CTR"}
const ATTRIBUTE_ICONS := {
	"speed": preload("res://assets/interface/podio_lan_velocidade.png"),
	"accel": preload("res://assets/interface/podio_lan_aceleracao.png"),
	"handling": preload("res://assets/interface/podio_lan_controle.png"),
}
const READY_COLOR := Color("#8bd5a2")
const VIRTUAL_ADAPTER_MARKERS := [
	"virtual", "vmware", "vbox", "hyper-v", "vethernet", "wsl", "docker",
	"vpn", "tailscale", "zerotier", "wireguard", "host-only", "tunnel",
]
const VIRTUAL_ADAPTER_PREFIXES := ["veth", "virbr", "tun", "utun", "tap", "wg"]

enum AddressKind { POSSIBLE_LAN, UNKNOWN, VIRTUAL, LINK_LOCAL, LOOPBACK }

const ADDRESS_LABELS := {
	AddressKind.POSSIBLE_LAN: "Possível LAN",
	AddressKind.UNKNOWN: "Interface a verificar",
	AddressKind.VIRTUAL: "Possível virtual/VPN",
	AddressKind.LINK_LOCAL: "Link-local",
	AddressKind.LOOPBACK: "Loopback local",
}

var _karts := Catalog.kart_details()
var _kart_ids := Catalog.kart_ids()
var _tracks := Catalog.tracks()
var _slots: Array[Dictionary] = []
var _kart_sprites: Array[TextureRect] = []
var _kart_name: Label
var _bars := {}
var _arrows: Array[Button] = []
var _track_arrows: Array[Button] = []
var _track_image: TextureRect
var _track_name: Label
var _ready_button: Button
var _start_button: Button
var _ai_button: Button
var _ai_status: Label
var _count: Label
var _status: Label
var _leaving := false
var _starting := false


func _ready() -> void:
	if LobbyManager.get_snapshot().is_empty():
		_return_to_menu.call_deferred("")
		return
	setup_screen(BACKGROUND)
	var title := "LOBBY MULTIPLAYER ONLINE" if NetworkManager.is_online() else "LOBBY MULTIPLAYER LAN"
	label(layout, title, Rect2(28, 23, 920, 55), 36, UIPalette.GOLD)
	_count = label(layout, "", Rect2(974, 33, 277, 40), 18, UIPalette.GOLD)
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_build_players()
	_build_karts()
	_build_track_and_actions()
	var keyboard := GameState.settings.keyboard
	var shortcuts := "%s/%s KART" % [
		keyboard.key_name(keyboard.current[&"steer_left"]),
		keyboard.key_name(keyboard.current[&"steer_right"]),
	]
	if not _track_arrows.is_empty():
		shortcuts += "   •   %s/%s PISTA" % [
			keyboard.key_name(keyboard.current[&"accelerate"]),
			keyboard.key_name(keyboard.current[&"brake"]),
		]
	shortcuts += "   •   TAB NAVEGAR   •   ENTER CONFIRMAR   •   ESC SAIR"
	var hints := label(layout, shortcuts, Rect2(24, 675, 1232, 30), 15, UIPalette.TEXT_MUTED)
	hints.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	LobbyManager.snapshot_changed.connect(_refresh)
	LobbyManager.session_ended.connect(_return_to_menu)
	_refresh()
	_ready_button.grab_focus()


func _build_players() -> void:
	var players := panel(layout, Rect2(24, 90, 315, 577))
	label(players, "JOGADORES", Rect2(18, 11, 278, 42), 26, UIPalette.GOLD)
	for slot in Network.MAX_PLAYERS:
		var row := panel(players, Rect2(18, 58 + slot * 82, 279, 73))
		var icon := texture_rect(row, null, Rect2(10, 14, 43, 43))
		var name_text := label(row, "", Rect2(63, 6, 207, 23), 17)
		var role := label(row, "", Rect2(63, 28, 101, 20), 13, UIPalette.TEXT_MUTED)
		var state := label(row, "", Rect2(153, 28, 115, 20), 13)
		state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var kart := label(row, "", Rect2(63, 49, 207, 18), 13, UIPalette.TEXT_MUTED)
		_slots.append({
			"panel": row, "icon": icon, "name_text": name_text,
			"role": role, "state": state, "kart": kart,
		})


func _build_karts() -> void:
	var center := Control.new()
	place(layout, center, Rect2(351, 90, 537, 577))
	texture_rect(center, PODIUM_GRID, Rect2(8, 492, 520, 84))
	texture_rect(center, SPOTLIGHT, Rect2(84, 50, 368, 264))
	var title := label(center, "SEU KART", Rect2(0, 6, 537, 42), 26, UIPalette.GOLD)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# As três bases terminam na mesma linha, com 8 px de intervalo.
	texture_rect(center, PODIUM_LEFT, Rect2(28, 382, 120, 124))
	texture_rect(center, PODIUM_CENTER, Rect2(156, 298, 224, 208))
	texture_rect(center, PODIUM_RIGHT, Rect2(388, 410, 120, 96))
	for bounds in [Rect2(56, 378, 64, 8), Rect2(220, 292, 96, 12), Rect2(416, 406, 64, 8)]:
		texture_rect(center, KART_SHADOW, bounds)
	_kart_sprites.append(texture_rect(center, null, Rect2(48, 302, 80, 80)))
	_kart_sprites.append(texture_rect(center, null, Rect2(204, 170, 128, 128)))
	_kart_sprites.append(texture_rect(center, null, Rect2(408, 330, 80, 80)))
	_kart_name = label(center, "", Rect2(190, 323, 156, 34), 19)
	_kart_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for key: String in ATTRIBUTE_NAMES:
		var y := 371 + _bars.size() * 34
		texture_rect(center, ATTRIBUTE_ICONS[key], Rect2(174, y - 2, 20, 20))
		label(center, ATTRIBUTE_NAMES[key], Rect2(199, y - 4, 36, 24), 15)
		var bar := TextureProgressBar.new()
		bar.max_value = 1.0
		bar.step = 0.0
		bar.texture_under = preload("res://assets/interface/podio_lan_barra_fundo.png")
		bar.texture_progress = preload("res://assets/interface/podio_lan_barra_carga.png")
		bar.nine_patch_stretch = true
		place(center, bar, Rect2(242, y, 120, 16))
		_bars[key] = bar
	_arrows.append(_arrow(center, ARROW_LEFT, Rect2(26, 209, 58, 62), _move_kart.bind(-1), "Kart anterior"))
	_arrows.append(_arrow(center, ARROW_RIGHT, Rect2(453, 209, 58, 62), _move_kart.bind(1), "Próximo kart"))


func _arrow(parent: Control, direction: String, bounds: Rect2, action: Callable, title: String) -> Button:
	var arrow := button(parent, "", bounds, action)
	UIPalette.sprite_button(arrow, direction)
	arrow.tooltip_text = title
	arrow.accessibility_name = title
	return arrow


func _build_track_and_actions() -> void:
	var right := panel(layout, Rect2(900, 90, 356, 577))
	label(right, "PISTA", Rect2(18, 11, 318, 42), 26, UIPalette.GOLD)
	var track := panel(right, Rect2(18, 58, 320, 151))
	var card := StyleBoxTexture.new()
	card.texture = preload("res://assets/interface/card_selecionado.png")
	track.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	track.add_theme_stylebox_override("panel", card)
	_track_image = texture_rect(track, null, Rect2(13, 13, 122, 124))
	_track_name = label(track, "", Rect2(146, 58, 166, 33), 19, UIPalette.GOLD)
	var host := NetworkManager.is_host()
	var online := NetworkManager.is_online()
	if host and _tracks.size() > 1:
		_track_arrows.append(_arrow(right, ARROW_LEFT, Rect2(27, 216, 47, 36), _move_track.bind(-1), "Pista anterior"))
		_track_arrows.append(_arrow(right, ARROW_RIGHT, Rect2(281, 216, 47, 36), _move_track.bind(1), "Próxima pista"))
	var track_caption := "PISTA DISPONÍVEL" if host and _tracks.size() == 1 else "SELEÇÃO DO HOST"
	var caption := label(right, track_caption, Rect2(77, 219, 202, 28), 14, UIPalette.TEXT_MUTED)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if host or online:
		_build_endpoints(right)
	if host:
		_ai_button = button(right, "", Rect2(18, 349, 320, 38), _toggle_ai, false, 14)
		_ai_button.name = "FillAiButton"
		_ai_button.tooltip_text = "Preenche os lugares livres com IA apenas quando a corrida começar."
	else:
		_ai_status = label(right, "", Rect2(18, 349 if online else 255, 320, 36), 15, UIPalette.TEXT_MUTED)
		_ai_status.name = "FillAiStatus"
		_ai_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status = label(right, "", Rect2(18, 387 if host or online else 309, 320, 37), 14)
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ready_button = button(right, "ESTOU PRONTO", Rect2(18, 425 if host or online else 360, 320, 44 if host else 49), _toggle_ready, true)
	if host:
		_start_button = button(right, "INICIAR PARTIDA", Rect2(18, 473, 320, 44), _start, true)
	button(right, "SAIR DA SALA", Rect2(18, 521 if host else (485 if online else 420), 320, 44 if host else 49), _leave)


func _build_endpoints(parent: Control) -> void:
	var online := NetworkManager.is_online()
	var endpoints := [] if online else _classify_endpoints(LobbyManager.get_host_endpoints(), IP.get_local_interfaces())
	var caption := label(parent, "", Rect2(18, 251, 320, 20), 13, UIPalette.TEXT_MUTED)
	var field := LineEdit.new()
	field.name = "HostEndpoint"
	field.accessibility_name = "Código de convite" if online else "IPv4 e porta UDP do host"
	field.editable = false
	field.focus_entered.connect(field.select_all)
	field.add_theme_font_size_override("font_size", 16)
	field.add_theme_color_override("font_uneditable_color", UIPalette.TEXT_LIGHT)
	field.add_theme_color_override("selection_color", UIPalette.CARD_BORDER)
	field.add_theme_color_override("font_selected_color", UIPalette.TEXT_LIGHT)
	style_field(field)
	place(parent, field, Rect2(18, 273, 214, 34))
	var feedback := label(parent, "", Rect2(208, 311, 130, 35), 11, UIPalette.TEXT_MUTED)
	feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var show_endpoint := func(index: int) -> void:
		var entry: Dictionary = endpoints[index]
		caption.text = "IPv4 DO HOST   •   " + ADDRESS_LABELS[entry.kind]
		field.text = entry.endpoint
		field.tooltip_text = entry.interfaces
		feedback.text = "Confirme o IP na sua rede." if entry.kind != AddressKind.LOOPBACK else "Só neste computador."
	var copy_endpoint := func() -> void:
		DisplayServer.clipboard_set(field.text)
		play_sound(SOUND_SELECT)
		feedback.text = "Código copiado." if online else "IP e porta copiados."
	var copy := button(parent, "COPIAR", Rect2(240, 273, 98, 34), copy_endpoint, false, 13)
	copy.icon = preload("res://assets/interface/icone_copiar.png")
	if online:
		copy.name = "CopyInvite"
		caption.text = "CÓDIGO DE CONVITE"
		field.add_theme_font_override("font", INVITE_FONT)
		field.text = NetworkManager.get_invite_code()
		if not NetworkManager.is_host():
			var latency := label(parent, "", Rect2(18, 313, 183, 29), 13, UIPalette.TEXT_MUTED)
			latency.name = "OnlineLatency"
			var timer := Timer.new()
			timer.wait_time = 0.5
			latency.add_child(timer)
			timer.timeout.connect(func() -> void:
				var milliseconds := NetworkManager.online_lobby_latency()
				latency.text = "LATÊNCIA AO HOST  %d ms" % milliseconds if milliseconds >= 0 else ""
			)
			timer.start()
		return
	if endpoints.size() > 1:
		var choices := MenuButton.new()
		choices.name = "HostEndpointChoices"
		choices.text = "OUTROS ENDEREÇOS"
		choices.flat = false
		choices.focus_mode = Control.FOCUS_ALL
		choices.add_theme_font_size_override("font_size", 13)
		UIPalette.secondary_button(choices)
		choices.add_theme_stylebox_override("focus", focus_outline())
		place(parent, choices, Rect2(18, 312, 180, 34))
		var popup := choices.get_popup()
		popup.add_theme_font_override("font", FONT)
		popup.add_theme_font_size_override("font_size", 14)
		popup.add_theme_stylebox_override("panel", UIPalette.box(UIPalette.TEXT_DARK, UIPalette.CARD_BORDER, 2))
		popup.add_theme_stylebox_override("hover", UIPalette.box(UIPalette.CARD_BG, UIPalette.GOLD, 1))
		for entry: Dictionary in endpoints:
			popup.add_radio_check_item("%s   •   %s" % [ADDRESS_LABELS[entry.kind], entry.endpoint])
			popup.set_item_tooltip(popup.item_count - 1, entry.interfaces)
		popup.set_item_checked(0, true)
		popup.index_pressed.connect(func(index: int) -> void:
			for item in popup.item_count:
				popup.set_item_checked(item, item == index)
			show_endpoint.call(index)
			field.grab_focus.call_deferred()
			field.select_all.call_deferred()
		)
	else:
		feedback.position.x = 18
		feedback.size.x = 320
	show_endpoint.call(0)


static func _classify_endpoints(endpoints: PackedStringArray, interfaces: Array[Dictionary]) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for endpoint in endpoints:
		var address := endpoint.get_slice(":", 0)
		var kind := AddressKind.UNKNOWN
		var adapter_labels := PackedStringArray()
		for adapter in interfaces:
			if address not in adapter.addresses:
				continue
			var name: String = adapter.name
			var friendly: String = adapter.friendly
			var adapter_label := friendly if not friendly.is_empty() else name
			if not adapter_label.is_empty() and adapter_label not in adapter_labels:
				adapter_labels.append(adapter_label)
			if _looks_virtual(name, friendly):
				kind = AddressKind.VIRTUAL
			elif kind == AddressKind.UNKNOWN and not adapter_label.is_empty():
				kind = AddressKind.POSSIBLE_LAN
		if address.begins_with("127."):
			kind = AddressKind.LOOPBACK
		elif address.begins_with("169.254."):
			kind = AddressKind.LINK_LOCAL
		entries.append({"endpoint": endpoint, "kind": kind, "interfaces": ", ".join(adapter_labels)})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.endpoint < b.endpoint if a.kind == b.kind else a.kind < b.kind
	)
	return entries


static func _looks_virtual(name: String, friendly: String) -> bool:
	var identifier := ("%s %s" % [name, friendly]).to_lower()
	if VIRTUAL_ADAPTER_MARKERS.any(func(marker: String) -> bool: return marker in identifier):
		return true
	var system_name := name.to_lower()
	return VIRTUAL_ADAPTER_PREFIXES.any(func(prefix: String) -> bool:
		return system_name.begins_with(prefix) and system_name.substr(prefix.length(), 1).is_valid_int()
	)


func _refresh() -> void:
	var snapshot := LobbyManager.get_snapshot()
	if snapshot.is_empty():
		return
	var local_id := multiplayer.get_unique_id()
	var local_player: Dictionary = snapshot.players[local_id]
	var phase_value: int = snapshot.phase
	var open := phase_value == LobbyManager.Phase.OPEN
	var vacancies: int = Network.MAX_PLAYERS - snapshot.players.size()
	var vacancy_label := "VAGA" if vacancies == 1 else "VAGAS"
	_count.text = "%d/%d  |  %d %s" % [snapshot.players.size(), Network.MAX_PLAYERS, vacancies, vacancy_label]
	_refresh_players(snapshot.players, local_id, snapshot.fill_with_ai)
	var ai_text := "PREENCHER COM IA: SIM (%d)" % vacancies if snapshot.fill_with_ai else "PREENCHER COM IA: NÃO"
	if _ai_button != null:
		_ai_button.text = ai_text
		_ai_button.disabled = not open or _starting
		if snapshot.fill_with_ai:
			UIPalette.primary_button(_ai_button)
		else:
			UIPalette.secondary_button(_ai_button)
		_ai_button.add_theme_stylebox_override("focus", focus_outline())
	else:
		_ai_status.text = ai_text
		UIPalette.style_label(_ai_status, UIPalette.GOLD if snapshot.fill_with_ai else UIPalette.TEXT_MUTED)
	_refresh_karts(local_player.kart_id)
	var track: Dictionary = _tracks[snapshot.track_id]
	_track_image.texture = track.thumbnail
	_track_name.text = track.name
	var ready_label := "CANCELAR PRONTIDÃO" if local_player.ready else "ESTOU PRONTO"
	if _ready_button.text != ready_label:
		_ready_button.text = ready_label
		if local_player.ready:
			UIPalette.secondary_button(_ready_button)
		else:
			UIPalette.primary_button(_ready_button)
		_ready_button.add_theme_stylebox_override("focus", focus_outline())
	_ready_button.disabled = not open
	if _start_button != null:
		_start_button.disabled = _starting or not LobbyManager.can_start()
	for arrow in _arrows + _track_arrows:
		arrow.disabled = not open
	_refresh_status(snapshot)


func _refresh_status(snapshot: Dictionary) -> void:
	var color := UIPalette.GOLD
	match snapshot.phase:
		LobbyManager.Phase.PREPARING:
			_status.text = "Preparando partida..."
		LobbyManager.Phase.AUTHORIZING:
			_status.text = "Autorizando troca de cena..."
		LobbyManager.Phase.LOADING:
			_status.text = "Confirmando troca de cena..."
		_:
			var total: int = snapshot.players.size()
			var ready_count := 0
			for player: Dictionary in snapshot.players.values():
				if player.ready:
					ready_count += 1
			if not snapshot.notice.is_empty():
				_status.text = snapshot.notice
			elif total < 2:
				_status.text = "Aguardando outro jogador."
			elif ready_count == total:
				_status.text = "Todos os jogadores estão prontos."
				color = READY_COLOR
			else:
				_status.text = "%d/%d jogadores prontos." % [ready_count, total]
				color = UIPalette.TEXT_MUTED
	UIPalette.style_label(_status, color)


func _refresh_players(players: Dictionary, local_id: int, fill_with_ai: bool) -> void:
	for row in _slots:
		row.panel.add_theme_stylebox_override("panel", UIPalette.frame(preload("res://assets/interface/linha_vazia.png"), 8))
		row.icon.texture = null
		row.name_text.text = "VAGA LIVRE"
		row.role.text = "IA prevista" if fill_with_ai else "Aguardando..."
		row.state.text = "NA LARGADA" if fill_with_ai else ""
		UIPalette.style_label(row.state, UIPalette.TEXT_MUTED)
		row.kart.text = ""
		UIPalette.style_label(row.name_text, UIPalette.TEXT_MUTED)
	for peer: int in players:
		var player: Dictionary = players[peer]
		var row := _slots[player.slot]
		var local := peer == local_id
		var kart: Dictionary = _karts[player.kart_id]
		var art := preload("res://assets/interface/linha_local.png") if local else preload("res://assets/interface/linha_piloto.png")
		row.panel.add_theme_stylebox_override("panel", UIPalette.frame(art, 8))
		row.icon.texture = kart.texture
		row.name_text.text = player.name
		var host := peer == LobbyManager.HOST_ID
		row.role.text = "HOST" if host else ""
		if local:
			row.role.text = "HOST · VOCÊ" if host else "VOCÊ"
		row.state.text = "PRONTO" if player.ready else "SELECIONANDO"
		row.kart.text = kart.name
		UIPalette.style_label(row.name_text)
		UIPalette.style_label(row.state, READY_COLOR if player.ready else UIPalette.GOLD)


func _refresh_karts(selected: String) -> void:
	var index := _kart_ids.find(selected)
	for preview in _kart_sprites.size():
		var kart: Dictionary = _karts[_kart_ids[wrapi(index + preview - 1, 0, _kart_ids.size())]]
		_kart_sprites[preview].texture = kart.texture
	var chosen: Dictionary = _karts[selected]
	_kart_name.text = chosen.name
	for key: String in _bars:
		var highest := 0.0001
		for kart: Dictionary in _karts.values():
			highest = maxf(highest, kart[key])
		_bars[key].value = chosen[key] / highest


func _move_kart(direction: int) -> void:
	if LobbyManager.phase != LobbyManager.Phase.OPEN:
		return
	play_sound(SOUND_SELECT)
	var index := _kart_ids.find(LobbyManager.get_local_player().kart_id)
	LobbyManager.choose_kart(_kart_ids[wrapi(index + direction, 0, _kart_ids.size())])


func _move_track(direction: int) -> void:
	if LobbyManager.phase != LobbyManager.Phase.OPEN or _track_arrows.is_empty():
		return
	var ids := _tracks.keys()
	var index := ids.find(LobbyManager.get_snapshot().track_id)
	play_sound(SOUND_SELECT)
	LobbyManager.choose_track(ids[wrapi(index + direction, 0, ids.size())])


func _toggle_ai() -> void:
	if not NetworkManager.is_host() or LobbyManager.phase != LobbyManager.Phase.OPEN or _starting:
		return
	play_sound(SOUND_SELECT)
	LobbyManager.set_fill_with_ai(not LobbyManager.get_snapshot().fill_with_ai)


func _toggle_ready() -> void:
	if LobbyManager.phase == LobbyManager.Phase.OPEN:
		play_sound(SOUND_SELECT)
		LobbyManager.set_ready(not LobbyManager.get_local_player().ready)


func _start() -> void:
	if _starting or not LobbyManager.can_start():
		return
	_starting = true
	_start_button.disabled = true
	_ai_button.disabled = true
	play_sound(SOUND_START)
	await get_tree().create_timer(0.18).timeout
	_starting = false
	LobbyManager.start_game()
	_refresh()


func _leave() -> void:
	if _leaving:
		return
	play_sound(SOUND_BACK)
	_leaving = true
	LobbyManager.leave_room()
	await get_tree().create_timer(0.16).timeout
	get_tree().change_scene_to_file(MENU_SCENE)


func _return_to_menu(reason: String) -> void:
	if _leaving:
		return
	_leaving = true
	var tree := get_tree()
	if tree.change_scene_to_file(MENU_SCENE) == OK:
		await tree.scene_changed
		if tree.current_scene.has_method("show_notice"):
			tree.current_scene.show_notice(reason)


func _unhandled_input(event: InputEvent) -> void:
	if _leaving or event.is_echo():
		return
	if event is InputEventKey and (event.ctrl_pressed or event.meta_pressed):
		return
	if event.is_action_pressed("steer_left"):
		_move_kart(-1)
	elif event.is_action_pressed("steer_right"):
		_move_kart(1)
	elif event.is_action_pressed("accelerate") and not _track_arrows.is_empty():
		_move_track(-1)
	elif event.is_action_pressed("brake") and not _track_arrows.is_empty():
		_move_track(1)
	elif event.is_action_pressed("ui_accept"):
		_toggle_ready()
	elif event.is_action_pressed("ui_cancel"):
		_leave()
	else:
		return
	accept_event()

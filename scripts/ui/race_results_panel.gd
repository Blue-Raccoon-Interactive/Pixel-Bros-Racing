class_name RaceResultsPanel
extends CanvasLayer

signal navigation_requested(restart: bool)

const RESTART_SOUND := preload("res://sound/sfx/menu/menu_startGame.wav")
const BACK_SOUND := preload("res://sound/sfx/menu/menu_back.wav")
const SCREEN_MARGIN := 16.0
const PANEL_WIDTH := 400.0
const POSITION_WIDTH := 48.0
const MEDALS := [
	preload("res://assets/interface/medalha_ouro.png"),
	preload("res://assets/interface/medalha_prata.png"),
	preload("res://assets/interface/medalha_bronze.png"),
]
const ROW_HEIGHT := 30.0

@onready var _overlay: ColorRect = $Overlay
@onready var _panel: PanelContainer = %Panel
@onready var _title: Label = %Title
@onready var _count: Label = %Count
@onready var _error: Label = %NavigationError
@onready var _list: ScrollContainer = %List
@onready var _rows: VBoxContainer = %Rows
@onready var _back: Button = %Back
@onready var _retry: Button = %Retry
@onready var _sound: AudioStreamPlayer = $InterfaceSound

var _local_kart: Kart
var _total_racers := 0
var _accept_ready := false
var _accept_press: InputEvent
var _accept_focus: Button
var _navigation_focus: Button


func _ready() -> void:
	_overlay.color = Color(UIPalette.TEXT_DARK, 0.64)
	UIPalette.style_panel(_panel)
	UIPalette.style_label(%Subtitle, UIPalette.SILVER)
	UIPalette.style_label(%PositionCaption, UIPalette.TEXT_MUTED)
	UIPalette.style_label(%DriverCaption, UIPalette.TEXT_MUTED)
	UIPalette.style_label(_count, UIPalette.TEXT_MUTED)
	UIPalette.style_label(_error, UIPalette.GOLD)
	%PositionCaption.custom_minimum_size.x = POSITION_WIDTH
	%Divider.color = UIPalette.CARD_BORDER
	UIPalette.secondary_button(_back)
	UIPalette.sprite_button(_retry, "reiniciar")
	_set_button_focus(_back, _retry)
	_set_button_focus(_retry, _back)
	_back.pressed.connect(navigation_requested.emit.bind(false))
	_retry.pressed.connect(navigation_requested.emit.bind(true))
	_overlay.resized.connect(_fit_panel)
	_list.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	get_window().focus_exited.connect(func() -> void: _accept_press = null)


func configure_lan(is_host: bool) -> void:
	_back.text = "ENCERRAR SALA" if is_host else "SAIR DA SALA"
	_retry.hide()
	_set_button_focus(_back, _back)


func open(finished_karts: Array[Kart], local_kart: Kart, total_racers: int) -> void:
	if _overlay.visible:
		return
	_local_kart = local_kart
	_total_racers = total_racers
	_overlay.show()
	update_standings(finished_karts)
	var initial_focus := _retry if _retry.visible else _back
	initial_focus.grab_focus()
	await get_tree().process_frame
	_accept_ready = true


func update_standings(finished_karts: Array[Kart], total_racers: int = -1) -> void:
	if not _overlay.visible:
		return
	if total_racers >= 0:
		_total_racers = total_racers
	var local_rank := finished_karts.find(_local_kart) + 1 if is_instance_valid(_local_kart) else 0
	if not _retry.visible and local_rank > 0 and finished_karts.size() < _total_racers:
		_title.text = "AGUARDANDO PILOTOS"
		UIPalette.style_label(_title, UIPalette.GOLD)
	else:
		_update_title(local_rank)

	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()

	# A lista do RaceManager já está em ordem de chegada e contém cada kart uma vez.
	for index in finished_karts.size():
		var racer := finished_karts[index]
		_rows.add_child(_create_row(index + 1, racer.kart_name, racer == _local_kart))

	_count.text = "%d DE %d FINALIZARAM" % [finished_karts.size(), _total_racers]
	_fit_panel()


func play_navigation_sound(restart: bool) -> void:
	_navigation_focus = _retry if restart else _back
	_accept_press = null
	_back.disabled = true
	_retry.disabled = true
	_error.hide()
	_fit_panel()
	_sound.stream = RESTART_SOUND if restart else BACK_SOUND
	_sound.play()
	await _sound.finished


func show_navigation_error() -> void:
	_error.show()
	_back.disabled = false
	_retry.disabled = false
	_navigation_focus.grab_focus()
	_fit_panel()


func _set_button_focus(button: Button, other: Button) -> void:
	var path := button.get_path_to(other)
	button.focus_neighbor_left = path
	button.focus_neighbor_right = path
	button.focus_previous = path
	button.focus_next = path
	var focus := UIPalette.box(Color.TRANSPARENT, UIPalette.TEXT_LIGHT, 2)
	focus.set_expand_margin_all(2)
	button.add_theme_stylebox_override("focus", focus)


func _update_title(local_rank: int) -> void:
	match local_rank:
		0:
			_title.text = "CLASSIFICAÇÃO"
		1:
			_title.text = "VITÓRIA!"
		2, 3:
			_title.text = "%dº LUGAR" % local_rank
		_:
			_title.text = "TENTE DE NOVO!"
	var color := UIPalette.place_color(local_rank) if local_rank in [1, 2, 3] else UIPalette.TEXT_LIGHT
	UIPalette.style_label(_title, color)


func _create_row(rank: int, driver_name: String, is_local: bool) -> PanelContainer:
	var row := PanelContainer.new()
	row.custom_minimum_size.y = ROW_HEIGHT
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var art := preload("res://assets/interface/linha_local.png") if is_local else preload("res://assets/interface/linha_piloto.png")
	var style := UIPalette.frame(art, 8)
	style.set_content_margin_all(10)
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	row.add_theme_stylebox_override("panel", style)

	var columns := HBoxContainer.new()
	columns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	columns.add_theme_constant_override("separation", 8)
	row.add_child(columns)

	var position := Label.new()
	position.text = "%dº" % rank
	position.custom_minimum_size.x = POSITION_WIDTH
	if rank >= 1 and rank <= MEDALS.size():
		var medal := TextureRect.new()
		medal.texture = MEDALS[rank - 1]
		medal.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		medal.mouse_filter = Control.MOUSE_FILTER_IGNORE
		position.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		position.add_child(medal)
		medal.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	UIPalette.style_label(position, UIPalette.place_color(rank))
	columns.add_child(position)

	var driver := Label.new()
	driver.text = driver_name.to_upper()
	driver.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	driver.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	columns.add_child(driver)

	if is_local:
		var tag := Label.new()
		tag.text = "VOCÊ"
		UIPalette.style_label(tag, UIPalette.GOLD)
		columns.add_child(tag)
	return row


func _fit_panel() -> void:
	_panel.custom_minimum_size.x = clampf(_overlay.size.x - SCREEN_MARGIN * 2, 0.0, PANEL_WIDTH)
	var fixed_height := _panel.get_combined_minimum_size().y - _list.get_combined_minimum_size().y
	var available := maxf(ROW_HEIGHT, _overlay.size.y - SCREEN_MARGIN * 2 - fixed_height)
	_list.custom_minimum_size.y = minf(_rows.get_combined_minimum_size().y, available)


func _input(event: InputEvent) -> void:
	if not _overlay.is_visible_in_tree():
		return
	if not _accept_ready and event is InputEventMouseButton:
		get_viewport().set_input_as_handled()
		return
	var joy_button := event as InputEventJoypadButton
	var gamepad_accept := joy_button != null and joy_button.button_index == JOY_BUTTON_A
	if event.is_action(&"ui_accept") or gamepad_accept:
		_handle_accept(event, gamepad_accept)
	elif _list.get_v_scroll_bar().visible:
		var step := int(event.is_action_pressed(&"ui_down", true)) - int(event.is_action_pressed(&"ui_up", true))
		if step != 0:
			_list.scroll_vertical += step * int(ROW_HEIGHT)
			get_viewport().set_input_as_handled()


func _handle_accept(event: InputEvent, gamepad_accept: bool) -> void:
	# Só aceita uma pressão nova iniciada no painel. Espaço e A também usam itens.
	if _accept_ready and not event.is_echo():
		if event.is_pressed() and _accept_press == null:
			_accept_press = event
			_accept_focus = get_viewport().gui_get_focus_owner() as Button
			if not gamepad_accept:
				return
		elif event.is_released() and _accept_press != null \
				and event.device == _accept_press.device and event.is_match(_accept_press, false):
			_accept_press = null
			if not gamepad_accept:
				return
			# Mesmo fallback para o botão A usado nos menus de pausa e de opções.
			if _accept_focus in [_back, _retry] and _accept_focus.has_focus() and not _accept_focus.disabled:
				_accept_focus.pressed.emit()
	get_viewport().set_input_as_handled()

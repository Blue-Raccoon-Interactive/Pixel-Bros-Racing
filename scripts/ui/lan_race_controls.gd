class_name LanRaceControls
extends Node
## Coordena o menu local sem pausar a árvore da corrida LAN.

signal leave_requested
signal use_item_requested

const DRIVING_ACTIONS: Array[StringName] = [&"accelerate", &"brake", &"steer_left", &"steer_right"]
const USE_ITEM_ACTION := &"use_item"

@onready var menu: RacePauseMenu = $RacePauseMenu
@onready var options_menu: OptionsMenu = $RacePauseMenu/Options
@onready var _settings = get_node("/root/GameState").settings

var _is_host := false
var _confirming := false
var _previous_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _held_actions: Array[StringName] = []


func _ready() -> void:
	menu.continue_requested.connect(_resume)
	menu.back_requested.connect(_back)
	menu.options_requested.connect(_open_options)
	menu.exit_requested.connect(_open_confirmation)
	menu.confirmed.connect(leave_requested.emit)
	options_menu.closed.connect(_close_options)


func configure(is_host: bool) -> void:
	_is_host = is_host
	menu.configure_lan(is_host)


func open() -> void:
	_previous_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	menu.open()


func blocks_driving() -> bool:
	return menu.is_open()


func driving_strength(action: StringName) -> float:
	var strength := Input.get_action_strength(action)
	if strength == 0.0:
		_held_actions.erase(action)
	if action in _held_actions or _settings.is_keyboard_action_suppressed(action):
		return 0.0
	return strength


func _input(event: InputEvent) -> void:
	if _held_actions.is_empty():
		return
	for action in _held_actions.duplicate():
		if event.is_action(action) and Input.get_action_strength(action) == 0.0:
			_held_actions.erase(action)


func _unhandled_input(event: InputEvent) -> void:
	# A interface recebe o evento antes da corrida, inclusive ao continuar.
	if menu.is_open() or not event.is_action_pressed(USE_ITEM_ACTION) \
			or not Input.is_action_just_pressed_by_event(USE_ITEM_ACTION, event) \
			or (event is InputEventKey and _settings.is_keyboard_action_suppressed(USE_ITEM_ACTION)):
		return
	get_viewport().set_input_as_handled()
	use_item_requested.emit()


func dismiss() -> void:
	if options_menu.visible:
		options_menu.hide()
		_settings.flush()
	_confirming = false
	if menu.is_open():
		_settings.suppress_held_gameplay_keys()
		Input.mouse_mode = _previous_mouse_mode
	menu.close(false)


func _resume() -> void:
	# Captura o estado atual inclusive de gatilhos e eixos analógicos.
	_held_actions.clear()
	for action in DRIVING_ACTIONS:
		if Input.get_action_strength(action) > 0.0:
			_held_actions.append(action)
	_settings.suppress_held_gameplay_keys()
	menu.close()
	Input.mouse_mode = _previous_mouse_mode


func _back() -> void:
	if _confirming:
		_confirming = false
		menu.cancel_confirmation()
	else:
		_resume()


func _open_options() -> void:
	menu.suspend_for_options()
	options_menu.show()


func _close_options() -> void:
	options_menu.hide()
	menu.return_from_options()


func _open_confirmation() -> void:
	_confirming = true
	if _is_host:
		menu.show_confirmation(false, "ENCERRAR A SALA?", "Encerrar a sala para todos os jogadores?")
	else:
		menu.show_confirmation(false, "SAIR DA PARTIDA?", "Deseja sair da partida atual?")

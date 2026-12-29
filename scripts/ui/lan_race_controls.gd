class_name LanRaceControls
extends CanvasLayer
## Controles locais da #53 enquanto a LAN usa a HUD desacoplada.

signal leave_requested

@onready var options_button: Button = $OptionsButton
@onready var options_menu: OptionsMenu = $OptionsMenu
@onready var exit_button: Button = $ExitButton
@onready var exit_confirm: Control = $ExitConfirm
@onready var _settings = get_node("/root/GameState").settings

var _previous_mouse_mode := Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	options_button.pressed.connect(_open_options)
	options_menu.closed.connect(_close_options)
	exit_button.pressed.connect(_open_exit_confirm)
	$ExitConfirm/YesButton.pressed.connect(leave_requested.emit)
	$ExitConfirm/NoButton.pressed.connect(_close_exit_confirm)


func blocks_driving() -> bool:
	return options_menu.visible or exit_confirm.visible


func hide_for_results() -> void:
	options_menu.hide()
	exit_confirm.hide()
	hide()


func _open_options() -> void:
	if not blocks_driving():
		_show_local_menu(options_menu)


func _close_options() -> void:
	_close_local_menu(options_menu)


func _open_exit_confirm() -> void:
	if not blocks_driving():
		_show_local_menu(exit_confirm)


func _close_exit_confirm() -> void:
	_close_local_menu(exit_confirm)


func _show_local_menu(menu: Control) -> void:
	_previous_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	menu.show()


func _close_local_menu(menu: Control) -> void:
	menu.hide()
	_settings.suppress_held_gameplay_keys()
	Input.mouse_mode = _previous_mouse_mode

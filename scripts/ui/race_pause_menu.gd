class_name RacePauseMenu
extends CanvasLayer

signal continue_requested
signal restart_requested
signal options_requested
signal exit_requested
signal confirmed
signal back_requested
signal menu_key_pressed(code: Key)

const SOUND_SELECT := preload("res://sound/sfx/menu/menu_select.wav")
const SOUND_BACK := preload("res://sound/sfx/menu/menu_back.wav")
const SOUND_RESTART := preload("res://sound/sfx/menu/menu_startGame.wav")

@onready var _overlay: ColorRect = $Overlay
@onready var _menu: PanelContainer = %Menu
@onready var _confirmation: PanelContainer = %Confirmation
@onready var _continue: Button = %Continue
@onready var _restart: Button = %Restart
@onready var _options: Button = %OptionsButton
@onready var _exit: Button = %Exit
@onready var _confirm: Button = %Confirm
@onready var _cancel: Button = %Cancel
@onready var _question: Label = %Question
@onready var _message: Label = %Message
@onready var _sound: AudioStreamPlayer = $InterfaceSound

var _return_focus: Button


func _ready() -> void:
	_overlay.color = Color(UIPalette.TEXT_DARK, 0.64)
	UIPalette.style_panel(_menu)
	UIPalette.style_panel(_confirmation)
	UIPalette.style_label(%Title, UIPalette.GOLD)
	UIPalette.style_label(_question, UIPalette.GOLD)
	UIPalette.style_label(_message)
	%Divider.color = UIPalette.CARD_BORDER

	_set_menu_focus([_continue, _restart, _options, _exit])
	UIPalette.sprite_button(_continue, "continuar")
	UIPalette.sprite_button(_restart, "reiniciar")
	UIPalette.sprite_button(_options, "opcoes")
	UIPalette.secondary_button(_exit)
	_confirm.icon = preload("res://assets/interface/icone_confirmar.png")
	_cancel.icon = preload("res://assets/interface/icone_cancelar.png")
	for button in [_confirm, _cancel]:
		var other: NodePath = button.get_path_to(_cancel if button == _confirm else _confirm)
		button.focus_neighbor_left = other
		button.focus_neighbor_right = other
		button.focus_previous = other
		button.focus_next = other
		_style_button(button, button == _cancel)

	_continue.pressed.connect(continue_requested.emit)
	_restart.pressed.connect(restart_requested.emit)
	_options.pressed.connect(options_requested.emit)
	_exit.pressed.connect(exit_requested.emit)
	_confirm.pressed.connect(confirmed.emit)
	_cancel.pressed.connect(back_requested.emit)


func configure_lan(is_host: bool) -> void:
	%Title.text = "MENU DA CORRIDA"
	_exit.text = "ENCERRAR SALA" if is_host else "SAIR DA PARTIDA"
	_restart.hide()
	_set_menu_focus([_continue, _options, _exit])


func _set_menu_focus(buttons: Array[Button]) -> void:
	for index in buttons.size():
		var button := buttons[index]
		var previous := button.get_path_to(buttons[posmod(index - 1, buttons.size())])
		var next := button.get_path_to(buttons[(index + 1) % buttons.size()])
		button.focus_neighbor_top = previous
		button.focus_neighbor_bottom = next
		button.focus_previous = previous
		button.focus_next = next


func _style_button(button: Button, primary: bool) -> void:
	if primary:
		UIPalette.primary_button(button)
	else:
		UIPalette.secondary_button(button)
	var focus := UIPalette.box(Color.TRANSPARENT, UIPalette.TEXT_LIGHT, 2)
	focus.set_expand_margin_all(2)
	button.add_theme_stylebox_override("focus", focus)


func is_open() -> bool:
	return _overlay.visible


func open() -> void:
	_overlay.show()
	_show_main(_continue)
	_play_sound(SOUND_SELECT)


func close(play_sound := true) -> void:
	_overlay.hide()
	if play_sound:
		_play_sound(SOUND_BACK)
	else:
		_sound.stop()


func show_confirmation(restart: bool, title := "", message := "O PROGRESSO DESTA CORRIDA\nSERÁ PERDIDO.") -> void:
	_return_focus = _restart if restart else _exit
	_question.text = "%s?" % _return_focus.text if title.is_empty() else title
	_message.text = message
	_menu.hide()
	_confirmation.show()
	set_confirmation_busy(false)
	_play_sound(SOUND_SELECT)


func cancel_confirmation() -> void:
	_show_main(_return_focus)
	_play_sound(SOUND_BACK)


func set_confirmation_busy(busy: bool) -> void:
	_confirm.disabled = busy
	_cancel.disabled = busy
	if not busy:
		_cancel.grab_focus()


func show_navigation_error() -> void:
	_message.text = "FALHA AO TROCAR DE CENA.\nTENTE NOVAMENTE OU CANCELE."
	set_confirmation_busy(false)


func suspend_for_options() -> void:
	_menu.hide()
	_play_sound(SOUND_SELECT)


func return_from_options() -> void:
	_show_main(_options)


func play_navigation_sound(restart: bool) -> void:
	_play_sound(SOUND_RESTART if restart else SOUND_BACK)
	await _sound.finished


func _show_main(focus: Button) -> void:
	_confirmation.hide()
	_menu.show()
	focus.grab_focus()


func _play_sound(stream: AudioStream) -> void:
	_sound.stream = stream
	_sound.play()


func _input(event: InputEvent) -> void:
	if (_menu.is_visible_in_tree() or _confirmation.is_visible_in_tree()) \
			and event is InputEventKey and event.pressed and event.keycode != KEY_NONE:
		menu_key_pressed.emit(event.keycode)


func _unhandled_input(event: InputEvent) -> void:
	if not (_menu.is_visible_in_tree() or _confirmation.is_visible_in_tree()):
		return
	if event is InputEventJoypadButton:
		if event.button_index == JOY_BUTTON_B:
			get_viewport().set_input_as_handled()
			if not event.pressed:
				back_requested.emit()
		elif event.button_index == JOY_BUTTON_A and not event.pressed:
			# Mesmo fallback de aceitação do menu de opções.
			var button := get_viewport().gui_get_focus_owner() as Button
			if button != null and _overlay.is_ancestor_of(button) and not button.disabled:
				get_viewport().set_input_as_handled()
				button.pressed.emit()
	elif event.is_action_pressed(&"ui_cancel", true):
		get_viewport().set_input_as_handled()
		if not event.is_echo():
			back_requested.emit()

class_name OptionsMenu
extends Panel

signal closed

const SOUND_SELECT := preload("res://sound/sfx/menu/menu_select.wav")
const SOUND_BACK := preload("res://sound/sfx/menu/menu_back.wav")
const KeyboardBindings := preload("res://scripts/ui/race_keyboard_bindings.gd")

enum ControlsDialog { NONE, CAPTURE, RESTORE }

@onready var back_button: Button = $Exit
@onready var tabs: Array[Button] = [$Tabs/Audio, $Tabs/Video, $Tabs/Controls]
@onready var pages: Array[Control] = [$Pages/Audio, $Pages/Video, $Pages/Controls]
@onready var music: HSlider = $Pages/Audio/Music/Slider
@onready var effects: HSlider = $Pages/Audio/SFX/Slider
@onready var fullscreen: CheckButton = $Pages/Video/Row/Fullscreen
@onready var shake: CheckButton = $Pages/Video/ShakeRow/Shake
@onready var controls_grid: GridContainer = $Pages/Controls/Bindings
@onready var restore_button: Button = $Pages/Controls/Restore
@onready var controls_dialog: ColorRect = $ControlsDialog
@onready var dialog_title: Label = $ControlsDialog/Card/Content/Title
@onready var dialog_message: Label = $ControlsDialog/Card/Content/Message
@onready var dialog_confirm: Button = $ControlsDialog/Card/Content/Buttons/Confirm
@onready var dialog_cancel: Button = $ControlsDialog/Card/Content/Buttons/Cancel
@onready var interface_sound: AudioStreamPlayer = $InterfaceSound
@onready var _settings = get_node("/root/GameState").settings

var _active_tab := 0
var _appearance: Tween
var _binding_buttons: Dictionary[StringName, Button] = {}
var _dialog := ControlsDialog.NONE
var _capture_action: StringName
var _return_focus: Control


func _ready() -> void:
	UIPalette.style_panel(self)
	UIPalette.style_label($Title, UIPalette.GOLD)
	$Divider.color = UIPalette.CARD_BORDER
	UIPalette.sprite_button(back_button, "voltar")
	_style_toggle(fullscreen)
	_style_toggle(shake)
	shake.set_pressed_no_signal(_settings.camera_shake)
	shake.text = "LIGADO" if shake.button_pressed else "DESLIGADO"
	shake.toggled.connect(func(enabled: bool):
		_settings.set_camera_shake(enabled)
		shake.text = "LIGADO" if enabled else "DESLIGADO"
		_play_sound(SOUND_SELECT)
	)
	fullscreen.toggled.connect(func(_enabled: bool): _play_sound(SOUND_SELECT))
	tabs[0].icon = preload("res://assets/interface/icone_audio.png")
	tabs[1].icon = preload("res://assets/interface/icone_video.png")
	tabs[2].icon = preload("res://assets/interface/icone_controles.png")
	dialog_confirm.icon = preload("res://assets/interface/icone_confirmar.png")
	dialog_cancel.icon = preload("res://assets/interface/icone_cancelar.png")
	for index in tabs.size():
		tabs[index].pressed.connect(_select_tab.bind(index))
		tabs[index].focus_neighbor_left = tabs[index].get_path_to(tabs[posmod(index - 1, tabs.size())])
		tabs[index].focus_neighbor_right = tabs[index].get_path_to(tabs[(index + 1) % tabs.size()])
	_add_binding_rows()
	_style_button(restore_button, false)
	restore_button.pressed.connect(_confirm_restore)
	controls_dialog.color = Color(UIPalette.TEXT_DARK, 0.8)
	UIPalette.style_panel($ControlsDialog/Card)
	UIPalette.style_label(dialog_title, UIPalette.GOLD)
	UIPalette.style_label(dialog_message)
	_style_button(dialog_confirm, true)
	_style_button(dialog_cancel, false)
	dialog_confirm.pressed.connect(_restore_defaults)
	dialog_cancel.pressed.connect(_end_dialog.bind(SOUND_BACK))
	back_button.pressed.connect(_on_back_pressed)
	visibility_changed.connect(_on_visibility_changed)
	_show_tab(0)
	_on_visibility_changed()


func _on_visibility_changed() -> void:
	if _appearance:
		_appearance.kill()
	if not is_visible_in_tree():
		controls_dialog.hide()
		_dialog = ControlsDialog.NONE
		_capture_action = &""
		_return_focus = null
		return
	_refresh_binding_buttons()
	_show_tab(0)
	tabs[0].grab_focus()
	modulate.a = 0.0
	_appearance = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_appearance.tween_property(self, "modulate:a", 1.0, 0.14)


func _select_tab(index: int) -> void:
	if index != _active_tab:
		_play_sound(SOUND_SELECT)
		_show_tab(index)


func _show_tab(index: int) -> void:
	_active_tab = index
	for i in tabs.size():
		pages[i].visible = i == index
		tabs[i].set_pressed_no_signal(i == index)
		_style_button(tabs[i], i == index)

	var first := back_button as Control
	var last := first
	match index:
		0:
			first = music
			last = effects
			music.focus_neighbor_bottom = music.get_path_to(effects)
			effects.focus_neighbor_top = effects.get_path_to(music)
		1:
			first = fullscreen
			last = shake
			fullscreen.focus_neighbor_bottom = fullscreen.get_path_to(shake)
			shake.focus_neighbor_top = shake.get_path_to(fullscreen)
		2:
			first = _binding_buttons.values()[0]
			last = restore_button
	for tab in tabs:
		tab.focus_neighbor_bottom = tab.get_path_to(first)
		tab.focus_neighbor_top = tab.get_path_to(back_button)
	first.focus_neighbor_top = first.get_path_to(tabs[index])
	last.focus_neighbor_bottom = last.get_path_to(back_button)
	back_button.focus_neighbor_top = back_button.get_path_to(last if last != back_button else tabs[index])
	back_button.focus_neighbor_bottom = back_button.get_path_to(tabs[index])


func _style_button(button: Button, selected: bool) -> void:
	if selected:
		UIPalette.primary_button(button)
	else:
		UIPalette.secondary_button(button)
	var focus := UIPalette.box(Color.TRANSPARENT, UIPalette.TEXT_LIGHT, 2)
	focus.set_expand_margin_all(2)
	button.add_theme_stylebox_override("focus", focus)


func _style_toggle(toggle: CheckButton) -> void:
	var idle := UIPalette.box(Color.TRANSPARENT, Color.TRANSPARENT, 0)
	var hover := UIPalette.box(Color.TRANSPARENT, Color(UIPalette.TEXT_MUTED, 0.45), 0, 1)
	var focus := UIPalette.box(Color.TRANSPARENT, UIPalette.TEXT_MUTED, 0, 2)
	for state in ["normal", "pressed", "disabled"]:
		toggle.add_theme_stylebox_override(state, idle)
	toggle.add_theme_stylebox_override("hover", hover)
	toggle.add_theme_stylebox_override("hover_pressed", hover)
	toggle.add_theme_stylebox_override("focus", focus)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		toggle.add_theme_color_override(state, UIPalette.TEXT_LIGHT)


func _add_binding_rows() -> void:
	_add_binding_cell("AÇÃO", 185, true)
	_add_binding_cell("TECLADO", 148, true)
	_add_binding_cell("GAMEPAD", 0, true)
	var previous: Button
	for action: StringName in KeyboardBindings.ACTIONS:
		var alternatives := PackedStringArray()
		var pad := PackedStringArray()
		for event in InputMap.action_get_events(action):
			if event is InputEventKey:
				if event.keycode != _settings.keyboard.current[action]:
					alternatives.append(_settings.keyboard.key_name(event.keycode))
			elif event is InputEventJoypadButton:
				pad.append("A" if event.button_index == JOY_BUTTON_A else "BOTÃO %d" % event.button_index)
			elif event is InputEventJoypadMotion:
				pad.append(_axis_label(event))
		_add_binding_cell(KeyboardBindings.ACTIONS[action])
		var keyboard_cell := HBoxContainer.new()
		keyboard_cell.add_theme_constant_override("separation", 8)
		controls_grid.add_child(keyboard_cell)
		var button := Button.new()
		button.name = action
		button.custom_minimum_size = Vector2(93, 22)
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", 13)
		_style_button(button, false)
		for state in ["normal", "hover", "pressed", "disabled"]:
			var style := button.get_theme_stylebox(state)
			style.content_margin_left = 5
			style.content_margin_right = 5
			style.content_margin_top = 2
			style.content_margin_bottom = 2
		keyboard_cell.add_child(button)
		_binding_buttons[action] = button
		button.pressed.connect(_begin_capture.bind(action))
		if previous != null:
			_link_focus(previous, button)
		previous = button
		var alternatives_label := Label.new()
		alternatives_label.text = " / ".join(alternatives)
		alternatives_label.add_theme_font_size_override("font_size", 13)
		UIPalette.style_label(alternatives_label, UIPalette.TEXT_MUTED)
		keyboard_cell.add_child(alternatives_label)
		_add_binding_cell(" / ".join(pad))
	_link_focus(previous, restore_button)


func _link_focus(upper: Control, lower: Control) -> void:
	upper.focus_neighbor_bottom = upper.get_path_to(lower)
	lower.focus_neighbor_top = lower.get_path_to(upper)


func _refresh_binding_buttons() -> void:
	for action in _binding_buttons:
		var button := _binding_buttons[action]
		button.text = _settings.keyboard.key_name(_settings.keyboard.current[action])
		button.tooltip_text = button.text


func _axis_label(event: InputEventJoypadMotion) -> String:
	match event.axis:
		JOY_AXIS_TRIGGER_LEFT:
			return "GATILHO ESQ."
		JOY_AXIS_TRIGGER_RIGHT:
			return "GATILHO DIR."
		JOY_AXIS_LEFT_X:
			return "ANALÓG. ESQ. %s" % ("<" if event.axis_value < 0.0 else ">")
		_:
			return "EIXO %d %s" % [event.axis, "-" if event.axis_value < 0.0 else "+"]


func _add_binding_cell(caption: String, min_width := 0.0, heading := false) -> void:
	var label := Label.new()
	label.text = caption
	label.custom_minimum_size = Vector2(min_width, 17 if heading else 22)
	label.add_theme_font_size_override("font_size", 14)
	UIPalette.style_label(label, UIPalette.TEXT_MUTED if heading else UIPalette.TEXT_LIGHT)
	controls_grid.add_child(label)


func _begin_capture(action: StringName) -> void:
	_capture_action = action
	dialog_title.text = "ALTERAR CONTROLE"
	dialog_message.text = "%s\n\nPRESSIONE A NOVA TECLA" % KeyboardBindings.ACTIONS[action]
	_open_dialog(ControlsDialog.CAPTURE, _binding_buttons[action])


func _confirm_restore() -> void:
	dialog_title.text = "RESTAURAR PADRÕES"
	dialog_message.text = "RESTAURAR OS CONTROLES PADRÃO?"
	_open_dialog(ControlsDialog.RESTORE, restore_button)


func _open_dialog(dialog: ControlsDialog, source: Control) -> void:
	_dialog = dialog
	_return_focus = source
	var restoring := dialog == ControlsDialog.RESTORE
	dialog_confirm.visible = restoring
	dialog_cancel.text = "NÃO" if restoring else "CANCELAR  (ESC)"
	controls_dialog.show()
	dialog_cancel.grab_focus()
	_play_sound(SOUND_SELECT)


func _end_dialog(sound: AudioStream) -> void:
	_dialog = ControlsDialog.NONE
	controls_dialog.hide()
	_return_focus.grab_focus()
	_play_sound(sound)


func _restore_defaults() -> void:
	_settings.restore_primary_keys()
	_refresh_binding_buttons()
	_end_dialog(SOUND_SELECT)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if get_tree().paused and event is InputEventKey and event.pressed and event.keycode != KEY_NONE:
		_settings.suppress_gameplay_key(event.keycode)
	if _dialog == ControlsDialog.NONE:
		return
	if event is InputEventJoypadButton and event.button_index == JOY_BUTTON_B:
		get_viewport().set_input_as_handled()
		if not event.pressed:
			_end_dialog(SOUND_BACK)
	elif event is InputEventKey and event.is_action_pressed(&"ui_cancel", true):
		get_viewport().set_input_as_handled()
		if not event.echo:
			_end_dialog(SOUND_BACK)
	elif _dialog == ControlsDialog.CAPTURE and (event is InputEventKey or event is InputEventJoypadButton or event is InputEventJoypadMotion):
		get_viewport().set_input_as_handled()
		if event is InputEventKey and event.pressed and not event.echo:
			_capture_key(event)


func _capture_key(event: InputEventKey) -> void:
	var code := event.keycode
	if code == KEY_NONE or code in KeyboardBindings.MODIFIERS or event.get_modifiers_mask() != 0:
		return
	if code != _settings.keyboard.current[_capture_action]:
		var conflict: String = _settings.keyboard.conflict(_capture_action, code)
		if not conflict.is_empty():
			dialog_title.text = "TECLA EM USO"
			dialog_message.text = "%s / %s\n\nESCOLHA OUTRA TECLA OU CANCELE" % [
				_settings.keyboard.key_name(code), conflict,
			]
			_play_sound(SOUND_BACK)
			return
		_settings.set_primary_key(_capture_action, code)
		_refresh_binding_buttons()
	_end_dialog(SOUND_SELECT)


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if _dialog == ControlsDialog.RESTORE:
		if event is InputEventJoypadButton and event.button_index == JOY_BUTTON_A and not event.pressed:
			_accept_gamepad_focus()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadButton:
		if event.button_index == JOY_BUTTON_B:
			get_viewport().set_input_as_handled()
			if not event.pressed:
				_on_back_pressed()
		elif event.button_index == JOY_BUTTON_A and not event.pressed:
			_accept_gamepad_focus()
	elif event.is_action_pressed(&"ui_cancel", true):
		get_viewport().set_input_as_handled()
		if not event.is_echo():
			_on_back_pressed()


func _accept_gamepad_focus() -> void:
	var focused := get_viewport().gui_get_focus_owner()
	if _dialog == ControlsDialog.RESTORE:
		if focused == dialog_confirm:
			_restore_defaults()
		elif focused == dialog_cancel:
			_end_dialog(SOUND_BACK)
		return
	var tab := tabs.find(focused)
	if tab >= 0:
		_select_tab(tab)
	elif focused == fullscreen or focused == shake:
		focused.button_pressed = not focused.button_pressed
	elif focused == back_button:
		_on_back_pressed()
	elif focused == restore_button or focused in _binding_buttons.values():
		(focused as Button).pressed.emit()
	else:
		return
	get_viewport().set_input_as_handled()


func _play_sound(sound: AudioStream) -> void:
	interface_sound.stream = sound
	interface_sound.play()


func _on_back_pressed() -> void:
	if get_tree().paused:
		_settings.suppress_held_gameplay_keys()
	_settings.flush()
	_play_sound(SOUND_BACK)
	closed.emit()

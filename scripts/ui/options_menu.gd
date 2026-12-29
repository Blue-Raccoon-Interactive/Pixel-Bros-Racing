class_name OptionsMenu
extends Panel

signal closed

const SOUND_SELECT := preload("res://sound/sfx/menu/menu_select.wav")
const SOUND_BACK := preload("res://sound/sfx/menu/menu_back.wav")
const DRIVING_ACTIONS := {
	&"accelerate": "ACELERAR",
	&"brake": "FREAR / RÉ",
	&"steer_left": "VIRAR À ESQUERDA",
	&"steer_right": "VIRAR À DIREITA",
	&"use_item": "USAR ITEM",
}
const KEY_NAMES := {
	KEY_UP: "CIMA", KEY_DOWN: "BAIXO",
	KEY_LEFT: "ESQ.", KEY_RIGHT: "DIR.", KEY_SPACE: "ESPAÇO",
}

@onready var back_button: Button = $Exit
@onready var tabs: Array[Button] = [$Tabs/Audio, $Tabs/Video, $Tabs/Controls]
@onready var pages: Array[Control] = [$Pages/Audio, $Pages/Video, $Pages/Controls]
@onready var music: HSlider = $Pages/Audio/Music/Slider
@onready var effects: HSlider = $Pages/Audio/SFX/Slider
@onready var fullscreen: CheckButton = $Pages/Video/Row/Fullscreen
@onready var controls_grid: GridContainer = $Pages/Controls
@onready var interface_sound: AudioStreamPlayer = $InterfaceSound
@onready var _settings = get_node("/root/GameState").settings

var _active_tab := 0
var _appearance: Tween


func _ready() -> void:
	UIPalette.style_panel(self)
	UIPalette.style_label($Title, UIPalette.GOLD)
	$Divider.color = UIPalette.CARD_BORDER
	_style_button(back_button, false)
	_style_fullscreen()
	fullscreen.toggled.connect(func(_enabled: bool): _play_sound(SOUND_SELECT))
	for index in tabs.size():
		tabs[index].pressed.connect(_select_tab.bind(index))
		tabs[index].focus_neighbor_left = tabs[index].get_path_to(tabs[posmod(index - 1, tabs.size())])
		tabs[index].focus_neighbor_right = tabs[index].get_path_to(tabs[(index + 1) % tabs.size()])
	_add_binding_rows()
	back_button.pressed.connect(_on_back_pressed)
	visibility_changed.connect(_on_visibility_changed)
	_show_tab(0)
	_on_visibility_changed()


func _on_visibility_changed() -> void:
	if _appearance:
		_appearance.kill()
	if not is_visible_in_tree():
		return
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
			last = fullscreen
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


func _style_fullscreen() -> void:
	var idle := UIPalette.box(Color.TRANSPARENT, Color.TRANSPARENT, 0)
	var hover := UIPalette.box(Color.TRANSPARENT, Color(UIPalette.TEXT_MUTED, 0.45), 0, 1)
	var focus := UIPalette.box(Color.TRANSPARENT, UIPalette.TEXT_MUTED, 0, 2)
	for state in ["normal", "pressed", "disabled"]:
		fullscreen.add_theme_stylebox_override(state, idle)
	fullscreen.add_theme_stylebox_override("hover", hover)
	fullscreen.add_theme_stylebox_override("hover_pressed", hover)
	fullscreen.add_theme_stylebox_override("focus", focus)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		fullscreen.add_theme_color_override(state, UIPalette.TEXT_LIGHT)


func _add_binding_rows() -> void:
	_add_binding_cell("AÇÃO", 185, true)
	_add_binding_cell("TECLADO", 129, true)
	_add_binding_cell("GAMEPAD", 0, true)
	for action in DRIVING_ACTIONS:
		var keys := PackedStringArray()
		var pad := PackedStringArray()
		for event in InputMap.action_get_events(action):
			if event is InputEventKey:
				var code: Key = event.keycode if event.keycode != KEY_NONE else event.physical_keycode
				keys.append(KEY_NAMES.get(code, OS.get_keycode_string(code).to_upper()))
			elif event is InputEventJoypadButton:
				pad.append("A" if event.button_index == JOY_BUTTON_A else "BOTÃO %d" % event.button_index)
			elif event is InputEventJoypadMotion:
				pad.append(_axis_label(event))
		_add_binding_cell(DRIVING_ACTIONS[action])
		_add_binding_cell(" / ".join(keys))
		_add_binding_cell(" / ".join(pad))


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
	label.custom_minimum_size = Vector2(min_width, 24)
	label.add_theme_font_size_override("font_size", 14)
	UIPalette.style_label(label, UIPalette.TEXT_MUTED if heading else UIPalette.TEXT_LIGHT)
	controls_grid.add_child(label)


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_on_back_pressed()
	elif event is InputEventJoypadButton and not event.pressed:
		if event.button_index == JOY_BUTTON_B:
			get_viewport().set_input_as_handled()
			_on_back_pressed()
		elif event.button_index == JOY_BUTTON_A:
			_accept_gamepad_focus()


func _accept_gamepad_focus() -> void:
	var focused := get_viewport().gui_get_focus_owner()
	var tab := tabs.find(focused)
	if tab >= 0:
		_select_tab(tab)
	elif focused == fullscreen:
		fullscreen.button_pressed = not fullscreen.button_pressed
	elif focused == back_button:
		_on_back_pressed()
	else:
		return
	get_viewport().set_input_as_handled()


func _play_sound(sound: AudioStream) -> void:
	interface_sound.stream = sound
	interface_sound.play()


func _on_back_pressed() -> void:
	_settings.flush()
	_play_sound(SOUND_BACK)
	closed.emit()

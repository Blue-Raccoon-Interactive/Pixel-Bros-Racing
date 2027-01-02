extends Control

const BASE_SIZE := Vector2(1280, 720)
const FONT := preload("res://assets/fonts/upheavtt.ttf")
const INVITE_FONT := preload("res://assets/fonts/DejaVuSans.ttf")
const SOUND_SELECT := preload("res://sound/sfx/menu/menu_select.wav")
const SOUND_BACK := preload("res://sound/sfx/menu/menu_back.wav")
const SOUND_START := preload("res://sound/sfx/menu/menu_startGame.wav")
const MENU_SCENE := "res://scenes/ui/multiplayer_menu.tscn"
const MAIN_SCENE := "res://scenes/main/main_menu.tscn"
const LOBBY_SCENE := "res://scenes/ui/lobby.tscn"

var layout := Control.new()
var _sound := AudioStreamPlayer.new()


func setup_screen(background: Texture2D, tint: Color = Color.WHITE) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var scene_theme := Theme.new()
	scene_theme.default_font = FONT
	scene_theme.default_font_size = 20
	theme = scene_theme
	var backdrop := texture_rect(self, background, Rect2())
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	backdrop.modulate = tint
	add_child(layout)
	layout.size = BASE_SIZE
	resized.connect(_resize_layout)
	_resize_layout()
	add_child(_sound)
	var sfx_bus := AudioServer.get_bus_index("SFX")
	if sfx_bus >= 0:
		_sound.bus = &"SFX"
	MenuMusic.play_menu_music()


func _resize_layout() -> void:
	var factor := minf(size.x / BASE_SIZE.x, size.y / BASE_SIZE.y)
	layout.scale = Vector2.ONE * factor
	layout.position = (size - BASE_SIZE * factor) * 0.5


func place(parent: Control, child: Control, bounds: Rect2) -> void:
	parent.add_child(child)
	child.position = bounds.position
	child.size = bounds.size


func label(parent: Control, value: String, bounds: Rect2, points: int,
		color: Color = UIPalette.TEXT_LIGHT) -> Label:
	var control := Label.new()
	control.text = value
	control.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	control.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	control.add_theme_font_size_override("font_size", points)
	UIPalette.style_label(control, color)
	place(parent, control, bounds)
	return control


func texture_rect(parent: Control, image: Texture2D, bounds: Rect2) -> TextureRect:
	var control := TextureRect.new()
	control.texture = image
	control.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	control.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	place(parent, control, bounds)
	return control


func panel(parent: Control, bounds: Rect2) -> Panel:
	var control := Panel.new()
	UIPalette.style_panel(control)
	place(parent, control, bounds)
	return control


func button(parent: Control, title: String, bounds: Rect2, action: Callable,
		primary := false, points := 20) -> Button:
	var control := Button.new()
	control.text = title
	control.add_theme_font_size_override("font_size", points)
	if primary:
		UIPalette.primary_button(control)
	else:
		UIPalette.secondary_button(control)
	control.add_theme_stylebox_override("focus", focus_outline())
	place(parent, control, bounds)
	control.pressed.connect(action)
	return control


func focus_outline() -> StyleBoxFlat:
	var outline := UIPalette.box(Color.TRANSPARENT, UIPalette.TEXT_LIGHT, 2)
	outline.draw_center = false
	outline.set_expand_margin_all(3.0)
	return outline


func play_sound(stream: AudioStream) -> void:
	_sound.stream = stream
	_sound.play()


func style_field(field: LineEdit) -> void:
	field.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var style := UIPalette.frame(preload("res://assets/interface/campo_texto.png"), 10)
	style.content_margin_left = 10
	style.content_margin_right = 10
	field.add_theme_stylebox_override("normal", style)
	field.add_theme_stylebox_override("read_only", style)
	field.add_theme_stylebox_override("focus", focus_outline())


func _input(event: InputEvent) -> void:
	if not event is InputEventJoypadButton or event.button_index != JOY_BUTTON_A:
		return
	var focused := get_viewport().gui_get_focus_owner() as BaseButton
	if focused == null or not is_ancestor_of(focused) or focused.disabled:
		return
	get_viewport().set_input_as_handled()
	if not event.pressed:
		focused.pressed.emit()

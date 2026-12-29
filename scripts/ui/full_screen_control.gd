extends CheckButton

@onready var _settings = get_node("/root/GameState").settings


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_theme_icon_override("unchecked", _make_switch_icon(false, false))
	add_theme_icon_override("checked", _make_switch_icon(true, false))
	add_theme_icon_override("unchecked_mirrored", _make_switch_icon(false, true))
	add_theme_icon_override("checked_mirrored", _make_switch_icon(true, true))
	_settings.fullscreen_changed.connect(_show_state)
	_show_state(_settings.is_fullscreen())
	toggled.connect(_on_toggled)


func _on_toggled(enabled: bool) -> void:
	_settings.request_fullscreen(enabled)
	_show_state(_settings.is_fullscreen())


func _show_state(enabled: bool) -> void:
	set_pressed_no_signal(enabled)
	text = "LIGADA" if enabled else "DESLIGADA"


func _make_switch_icon(enabled: bool, mirrored: bool) -> ImageTexture:
	var track := Image.create_empty(52, 24, false, Image.FORMAT_RGBA8)
	track.fill(UIPalette.GOLD_SHADOW if enabled else UIPalette.CARD_BORDER)
	track.fill_rect(Rect2i(2, 2, 48, 20), UIPalette.GOLD if enabled else UIPalette.CARD_BG)
	var thumb_x := 33 if enabled != mirrored else 5
	track.fill_rect(Rect2i(thumb_x, 5, 14, 14), UIPalette.TEXT_DARK if enabled else UIPalette.SILVER)
	return ImageTexture.create_from_image(track)

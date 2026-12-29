extends HSlider

@export var setting: StringName
@onready var value_label: Label = $"../Value"
@onready var _settings = get_node("/root/GameState").settings


func _ready() -> void:
	_style_slider()
	set_value_no_signal(_settings.get_volume(setting))
	_update_percent()
	value_changed.connect(_on_value_changed)
	focus_entered.connect(_style_slider)
	focus_exited.connect(_style_slider)


func _style_slider() -> void:
	var border := UIPalette.TEXT_LIGHT if has_focus() else UIPalette.CARD_BORDER
	var track := UIPalette.box(UIPalette.TEXT_DARK, border, 2)
	var fill := UIPalette.box(UIPalette.GOLD_SHADOW, Color.TRANSPARENT, 0)
	var highlighted_fill := UIPalette.box(UIPalette.GOLD, Color.TRANSPARENT, 0)
	for style in [track, fill, highlighted_fill]:
		style.set_content_margin_all(0)
		style.content_margin_top = 6
		style.content_margin_bottom = 6
	add_theme_stylebox_override("slider", track)
	add_theme_stylebox_override("grabber_area", fill)
	add_theme_stylebox_override("grabber_area_highlight", highlighted_fill)


func _on_value_changed(volume: float) -> void:
	_settings.set_volume(setting, volume)
	_update_percent()


func _update_percent() -> void:
	value_label.text = "%d%%" % roundi(value * 100.0)
	UIPalette.style_label(value_label, UIPalette.GOLD)

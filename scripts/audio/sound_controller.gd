extends HSlider

@export var setting: StringName
@onready var value_label: Label = $"../Value"
@onready var _settings = get_node("/root/GameState").settings


func _ready() -> void:
	_style_slider()
	set_value_no_signal(_settings.get_volume(setting))
	_update_percent()
	value_changed.connect(_on_value_changed)


func _style_slider() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var track := StyleBoxTexture.new()
	track.texture = preload("res://assets/interface/fundo_slider.png")
	track.content_margin_top = 10
	track.content_margin_bottom = 10
	var fill := track.duplicate() as StyleBoxTexture
	fill.texture = preload("res://assets/interface/barra_slider.png")
	var highlight := fill.duplicate() as StyleBoxTexture
	highlight.modulate_color = Color(1.2, 1.2, 1.2)
	add_theme_stylebox_override("slider", track)
	add_theme_stylebox_override("grabber_area", fill)
	add_theme_stylebox_override("grabber_area_highlight", highlight)
	add_theme_stylebox_override("focus", UIPalette.box(Color.TRANSPARENT, UIPalette.TEXT_LIGHT, 2))


func _on_value_changed(volume: float) -> void:
	_settings.set_volume(setting, volume)
	_update_percent()


func _update_percent() -> void:
	value_label.text = "%d%%" % roundi(value * 100.0)
	UIPalette.style_label(value_label, UIPalette.GOLD)

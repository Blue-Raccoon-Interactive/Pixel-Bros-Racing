class_name UIPalette

const BG_DARK := Color("#161a33f2")
const CARD_BG := Color("#2c3363")
const CARD_BORDER := Color("#48528c")
const GOLD := Color("#f7ce3e")
const SILVER := Color("#d0d7e6")
const BRONZE := Color("#d68947")
const GOLD_SHADOW := Color("#c49a1d")
const TEXT_DARK := Color("#14172b")
const TEXT_LIGHT := Color("#ffffff")
const TEXT_MUTED := Color("#b8c0e0")


static func box(bg: Color, border: Color, border_w: int, bottom_w: int = -1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	if bottom_w >= 0:
		sb.border_width_bottom = bottom_w
	sb.set_content_margin_all(10)
	return sb


static func style_panel(c: Control) -> void:
	c.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var panel := frame(preload("res://assets/interface/painel_menu.png"), 16)
	panel.set_content_margin_all(12)
	c.add_theme_stylebox_override("panel", panel)


static func frame(texture: Texture2D, inset: int) -> StyleBoxTexture:
	var style := StyleBoxTexture.new()
	style.texture = texture
	style.set_texture_margin_all(inset)
	style.set_content_margin_all(0)
	return style


static func style_label(l: Label, color: Color = TEXT_LIGHT, outline: bool = false) -> void:
	l.add_theme_color_override("font_color", color)
	if outline:
		l.add_theme_color_override("font_outline_color", TEXT_DARK)
		l.add_theme_constant_override("outline_size", 6)


static func _action_button(btn: Button, primary: bool) -> void:
	btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var action := "acao_destaque" if primary else "acao_normal"
	var states := {
		"normal": "res://assets/interface/%s.png",
		"hover": "res://assets/interface/estados/%s_foco.png",
		"pressed": "res://assets/interface/estados/%s_pressionado.png",
		"disabled": "res://assets/interface/estados/%s_desativado.png",
	}
	for state in states:
		var style := StyleBoxTexture.new()
		style.texture = load(states[state] % action)
		# As pontas mantêm os detalhes, só o centro cresce na horizontal.
		style.texture_margin_left = 16
		style.texture_margin_right = 16
		style.content_margin_left = 12
		style.content_margin_right = 12
		style.content_margin_top = 2 if state == "pressed" else 0
		style.content_margin_bottom = 0 if state == "pressed" else 4
		btn.add_theme_stylebox_override(state, style)
	btn.add_theme_stylebox_override("hover_pressed", btn.get_theme_stylebox("pressed"))
	var text := TEXT_DARK if primary else TEXT_LIGHT
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var color := text
		if state == "hover":
			color = TEXT_DARK
		elif state == "disabled":
			color = TEXT_MUTED
		var font_key := "font_color" if state == "normal" else "font_%s_color" % state
		btn.add_theme_color_override(font_key, color)
		btn.add_theme_color_override("icon_%s_color" % state, color)
	var focus := box(Color.TRANSPARENT, TEXT_LIGHT, 2)
	focus.set_expand_margin_all(1)
	btn.add_theme_stylebox_override("focus", focus)


static func primary_button(btn: Button) -> void:
	_action_button(btn, true)


static func secondary_button(btn: Button) -> void:
	_action_button(btn, false)

static func place_color(place: int) -> Color:
	match place:
		1: return GOLD
		2: return SILVER
		3: return BRONZE
		_: return TEXT_MUTED


static func sprite_button(button: Button, action: String) -> void:
	# A legenda já faz parte do sprite. Mantenha o texto para leitores de tela.
	button.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var paths := {
		"normal": "res://assets/interface/botao_%s.png",
		"hover": "res://assets/interface/estados/botao_%s_foco.png",
		"pressed": "res://assets/interface/estados/botao_%s_pressionado.png",
		"disabled": "res://assets/interface/estados/botao_%s_desativado.png",
	}
	for state in paths:
		var style := StyleBoxTexture.new()
		style.texture = load(paths[state] % action)
		button.add_theme_stylebox_override(state, style)
	button.add_theme_stylebox_override("hover_pressed", button.get_theme_stylebox("pressed"))
	if action == "base":
		button.add_theme_color_override("font_color", TEXT_LIGHT)
		button.add_theme_color_override("font_hover_color", TEXT_DARK)
		button.add_theme_color_override("font_pressed_color", TEXT_LIGHT)
		button.add_theme_color_override("font_hover_pressed_color", TEXT_LIGHT)
		button.add_theme_color_override("font_focus_color", TEXT_LIGHT)
		button.add_theme_color_override("font_disabled_color", TEXT_MUTED)
	else:
		for color in ["font_color", "font_hover_color", "font_pressed_color",
				"font_disabled_color", "font_focus_color", "font_hover_pressed_color"]:
			button.add_theme_color_override(color, Color.TRANSPARENT)
	var focus := box(Color.TRANSPARENT, TEXT_LIGHT, 2)
	focus.set_expand_margin_all(1)
	button.add_theme_stylebox_override("focus", focus)

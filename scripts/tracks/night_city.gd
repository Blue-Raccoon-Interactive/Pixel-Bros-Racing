@tool
extends Node2D

const ART := "res://assets/sprites/tracks/cidade_noturna/"
const GLOW := preload(ART + "reflexo.png")
const LAMP := preload(ART + "poste.png")
const SIGN := preload(ART + "setas.png")
const RAIL := preload(ART + "barreira.png")
const PIXEL := preload(ART + "painel_pixel.png")
const PIT := preload(ART + "painel_pit.png")
const TURBO := preload(ART + "painel_turbo.png")
const TOWERS := [
	preload(ART + "predio_1.png"), preload(ART + "predio_2.png"), preload(ART + "predio_3.png")
]
const BLUE := Color(0.08, 0.78, 1.0, 0.62)
const PINK := Color(1.0, 0.15, 0.52, 0.53)
const AMBER := Color(1.0, 0.61, 0.16, 0.48)

const FRAMES := {"3": 1, "2": 2, "1": 3, "VAI!": 4}


func _draw() -> void:
	# Largada e reta dos boxes.
	for x in range(-14, 19):
		var y := roundi(x * 0.3)
		draw_texture(RAIL, Vector2(64 * x, 1003 + y))
		draw_texture(RAIL, Vector2(64 * x, 1273 + y), Color(1, 0.45, 0.79))
	for x in range(-820, 1200, 256):
		_lamp(Vector2(x, 990 + roundi(x * 0.005)), 0)
		_lamp(Vector2(x, 1295 + roundi(x * 0.005)), PI)
	_panel(PIXEL, Vector2(-445, 994), PINK)
	_panel(PIT, Vector2(60, 987), BLUE)
	_panel(TURBO, Vector2(820, 991), AMBER)
	for x in [-1800, -1600, -1400, -1200, -1000]:
		_block(Vector2(x, 1407), 1)
	for x in [1260, 1390, 1520]:
		_arrow(Vector2(x, 952 - (x - 1260) * 0.24), -0.45)

	# Curva leste e subida diagonal.
	_block(Vector2(2015, 900), 0)
	_block(Vector2(2015, 610), 0)
	_panel(PIXEL, Vector2(1970, 750), PINK)
	_lamp(Vector2(1948, 930), PI / 2)
	_lamp(Vector2(1550, 810), -PI / 2)
	_arrow(Vector2(1520, 770), -PI / 2)
	_arrow(Vector2(1280, 844), PI)
	_arrow(Vector2(970, 548), PI)
	_lamp(Vector2(780, 550), 0)
	_panel(TURBO, Vector2(491, 882), AMBER)
	for i in range(4):
		_block(Vector2(1080 + 190 * i, 365 - 190 * i), 2)
		_lamp(Vector2(1050 + 190 * i, 255 - 190 * i), PI / 4)
	_arrow(Vector2(1450, -635), -0.8)
	_arrow(Vector2(1760, -1190), PI)
	_lamp(Vector2(1490, -1180), 0)
	_lamp(Vector2(1940, -720), PI / 2)

	# Avenida norte, descida central e retorno oeste.
	for x in [630, 830, 1030, 1230]:
		_block(Vector2(x, -560), 1)
		_lamp(Vector2(x, -664), PI)
	_panel(PIT, Vector2(850, -978), BLUE)
	_arrow(Vector2(540, -645), -2.6)
	_arrow(Vector2(275, -741), 2.25)
	for i in range(4):
		_block(Vector2(-245 - 155 * i, -910 + 190 * i), 0)
		_lamp(Vector2(-190 - 155 * i, -732 + 190 * i), -0.7)
	_arrow(Vector2(-920, 710), -1.9)
	_panel(PIXEL, Vector2(-963, 785), PINK)
	_lamp(Vector2(-1410, -368), -PI / 2)
	_lamp(Vector2(-1270, 120), -PI / 2)
	_lamp(Vector2(-1130, 645), -PI / 2)
	_lamp(Vector2(-1450, -1350), 0)
	_arrow(Vector2(-1160, -655), -1.85)
	_arrow(Vector2(-1620, -1405), PI)
	for y in range(-850, 960, 190):
		_block(Vector2(-1980, y), 2)
		_lamp(Vector2(-1876, y), -PI / 2)
	_panel(TURBO, Vector2(-1940, 0), AMBER)
	for y in [-440, 440, 860]:
		_arrow(Vector2(-1552, y), PI / 2)
	_arrow(Vector2(-1500, 960), 0)


func _block(pos: Vector2, sector: int) -> void:
	var tint: Color = [PINK, BLUE, AMBER][sector]
	draw_texture_rect(GLOW, Rect2(pos - Vector2(160, 160), Vector2(320, 320)), false, tint)
	draw_texture_rect(TOWERS[sector], Rect2(pos - Vector2(84, 84), Vector2(168, 168)), false)


func _lamp(pos: Vector2, angle: float) -> void:
	draw_set_transform(pos, angle)
	draw_texture_rect(GLOW, Rect2(-96, -95, 192, 276), false, BLUE)
	draw_texture(LAMP, Vector2(-11, -13))
	draw_set_transform(Vector2.ZERO)


func _panel(texture: Texture2D, pos: Vector2, tint: Color) -> void:
	draw_texture_rect(GLOW, Rect2(pos - Vector2(144, 120), Vector2(288, 240)), false, tint)
	draw_texture_rect(texture, Rect2(pos - Vector2(54, 18), Vector2(108, 36)), false)


func _arrow(pos: Vector2, angle: float) -> void:
	draw_set_transform(pos, angle)
	draw_texture_rect(GLOW, Rect2(-85, -65, 170, 130), false, AMBER)
	draw_texture_rect(SIGN, Rect2(-36, -15, 72, 30), false)
	draw_set_transform(Vector2.ZERO)


func show_step(step: String) -> void:
	# O passo vazio remove a contagem da HUD, mas mantém a luz verde.
	if step.is_empty():
		return
	for light: Sprite2D in [$North, $South]:
		light.frame = FRAMES.get(step, 0)

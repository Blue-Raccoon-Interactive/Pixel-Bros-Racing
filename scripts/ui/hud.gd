class_name Hud
extends CanvasLayer

## Texturas dos itens (arraste os sprites fornecidos na pasta assets/sprites/items/).
@export_group("Itens")
@export var item_box_texture: Texture2D
@export var item_powerup_texture: Texture2D
@export var item_case_texture: Texture2D
@export var item_crate_texture: Texture2D
## Sprite do slot vazio, exibido permanentemente no canto superior direito.
@export var item_slot_empty_texture: Texture2D
## Quadros por segundo das animações de item (as sprites são tiras verticais).
@export_range(1.0, 30.0, 1.0) var item_animation_fps: float = 8.0

@onready var progress_panel: PanelContainer = %ProgressPanel
@onready var lap_label: Label = %LapLabel
@onready var countdown_label: Label = %CountdownLabel
@onready var position_label: Label = %PositionLabel
@onready var track_radar: TrackRadarMinimap = %TrackRadar
@onready var item_slot: TextureRect = %ItemSlot
@onready var item_icon: TextureRect = %ItemIcon
@onready var raccoon_overlay: RaccoonHudOverlay = _find_raccoon_overlay()

## Índice do quadro atual das animações de item.
var _item_frame: int = 0
## Acumulador de tempo para trocar de quadro.
var _item_frame_time: float = 0.0
## Textura do item equipado (tira completa); o quadro atual é aplicado em _process.
var _equipped_item_texture: Texture2D = null
var _local_kart: Kart
var _race_finished := false

func _ready() -> void:
	_setup_item_slot()
	_style_progress_panel()
	UIPalette.style_label(countdown_label, UIPalette.TEXT_LIGHT, true)


func _style_progress_panel() -> void:
	progress_panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var panel_style := UIPalette.frame(preload("res://assets/interface/painel_hud.png"), 16)
	panel_style.set_content_margin_all(12)
	panel_style.modulate_color.a = 0.92
	progress_panel.add_theme_stylebox_override("panel", panel_style)

	UIPalette.style_label(%PositionCaption, UIPalette.SILVER)
	UIPalette.style_label(%LapCaption, UIPalette.SILVER)
	UIPalette.style_label(position_label, UIPalette.GOLD)
	UIPalette.style_label(lap_label, UIPalette.TEXT_LIGHT)

	for label: Label in [%PositionCaption, %LapCaption, position_label, lap_label]:
		label.add_theme_color_override("font_outline_color", UIPalette.TEXT_DARK)
		label.add_theme_constant_override("outline_size", 2)


func _find_raccoon_overlay() -> RaccoonHudOverlay:
	var direct := get_node_or_null("RaccoonHudOverlay") as RaccoonHudOverlay
	if direct != null:
		return direct
	return find_child("RaccoonHudOverlay", true, false) as RaccoonHudOverlay


func _setup_item_slot() -> void:
	item_slot.texture = _frame_texture(item_slot_empty_texture, 0)


func set_local_kart(local_kart: Kart) -> void:
	_local_kart = local_kart
	if raccoon_overlay != null and is_instance_valid(local_kart):
		raccoon_overlay.bind_kart(local_kart)


func _process(delta: float) -> void:
	if not item_slot.visible:
		return

	_item_frame_time += delta
	var interval: float = 1.0 / maxf(item_animation_fps, 1.0)
	if _item_frame_time < interval:
		return
	_item_frame_time = fmod(_item_frame_time, interval)
	_item_frame += 1

	if item_slot != null and item_slot_empty_texture != null:
		item_slot.texture = _frame_texture(item_slot_empty_texture, _item_frame)
	if item_icon != null and _equipped_item_texture != null:
		item_icon.texture = _frame_texture(_equipped_item_texture, _item_frame)


func set_minimap(points: PackedVector2Array, racers: Array[Kart]) -> void:
	track_radar.setup(points, _local_kart, racers)


func set_minimap_racers(racers: Array[Kart]) -> void:
	track_radar.set_racers(racers)


func set_countdown(text: String) -> void:
	countdown_label.text = text
	countdown_label.visible = text != ""


func set_lap(current_lap: int, total_laps: int) -> void:
	lap_label.text = "%d/%d" % [current_lap, total_laps]
	_update_progress_visibility()


func set_position(rank: int) -> void:
	position_label.text = "%dº" % rank if rank > 0 else "-"
	_update_progress_visibility()


func _update_progress_visibility() -> void:
	progress_panel.visible = not _race_finished and not lap_label.text.is_empty() and not position_label.text.is_empty()


## Aceita ItemData ou String (compatibilidade legada). Null representa o slot vazio.
func set_equipped_item(item_data: Variant) -> void:
	item_slot.show()

	if item_data == null:
		_hide_equipped_item_display()
		return

	var item_id: String = ""
	var texture: Texture2D = null

	if item_data is ItemData:
		var res := item_data as ItemData
		item_id = String(res.id)
		texture = res.icon
	else:
		item_id = str(item_data)
		if item_id == "":
			_hide_equipped_item_display()
			return

	# Fallback de textura caso o recurso ainda não tenha ícone atribuído.
	if texture == null:
		match item_id:
			"melzition_and_chupeticion", "nitro":
				texture = item_case_texture if item_case_texture != null else item_powerup_texture
				if texture == null:
					texture = item_box_texture
			_:
				texture = item_box_texture

	_equipped_item_texture = texture
	_item_frame = 0
	_item_frame_time = 0.0
	item_icon.texture = _frame_texture(texture, 0)
	item_icon.visible = true
	item_icon.modulate = Color(1, 1, 1, 1)


## Suporta tiras verticais (ex.: 32x256) e horizontais (ex.: 256x32).
func _frame_texture(texture: Texture2D, frame: int) -> Texture2D:
	if texture == null:
		return null
	var size: Vector2 = texture.get_size()
	if size.x <= 0.0 or size.y <= 0.0:
		return texture

	var frames: int = 1
	var region := Rect2()

	if size.y > size.x:
		# Tira vertical: quadros empilhados no eixo Y
		frames = int(size.y / size.x)
		if frames <= 1:
			return texture
		var f: int = posmod(frame, frames)
		region = Rect2(0.0, float(f) * size.x, size.x, size.x)
	elif size.x > size.y:
		# Tira horizontal: quadros lado a lado no eixo X
		frames = int(size.x / size.y)
		if frames <= 1:
			return texture
		var f: int = posmod(frame, frames)
		region = Rect2(float(f) * size.y, 0.0, size.y, size.y)
	else:
		return texture

	var atlas := AtlasTexture.new()
	atlas.atlas = texture
	atlas.region = region
	atlas.filter_clip = true
	return atlas


func finish_race() -> void:
	_race_finished = true
	progress_panel.hide()
	track_radar.hide()
	set_countdown("")
	if raccoon_overlay != null:
		raccoon_overlay.reset_overlay()
	_hide_equipped_item_display()
	# O slot vazio continua visível mesmo ao terminar a corrida.


## Oculta o ícone do item equipado, mantendo apenas o slot vazio visível.
func _hide_equipped_item_display() -> void:
	_equipped_item_texture = null
	if item_icon != null:
		item_icon.visible = false
		item_icon.texture = null

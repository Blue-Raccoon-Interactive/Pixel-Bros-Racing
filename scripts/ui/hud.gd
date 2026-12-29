class_name Hud
extends CanvasLayer

## Em LAN, a saída precisa encerrar a sessão pelo LobbyManager; não troca de cena diretamente.
signal leave_requested
var lan_mode := false

## Gerenciador da corrida que este HUD acompanha.
@export var race_manager: RaceManager

## Waypoints da pista para desenhar o radar do traçado (opcional se chamado via código).
@export var track_waypoints: TrackWaypoints

## Caminho da cena do menu principal ao clicar em "Voltar".
@export_file("*.tscn") var main_menu_scene: String = ""

## Fonte pixelada do projeto (arraste o mesmo arquivo .ttf/.otf da tela de seleção).
@export var pixel_font: Font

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

@export_group("Audio")
## Som tocado ao clicar em "Jogar de Novo".
@export var retry_sound: AudioStream
## Som tocado ao clicar em "Voltar".
@export var back_sound: AudioStream
## Volume em dB dos sons de interface.
@export var ui_sound_volume_db: float = 0.0

# Paleta extraída da tela "Escolha seu Carro"
const COLOR_BG_DARK := Color("#161a33f2")
const COLOR_CARD_BG := Color("#2c3363")
const COLOR_CARD_BORDER := Color("#48528c")
const COLOR_GOLD := Color("#f7ce3e")
const COLOR_SILVER := Color("#d0d7e6")
const COLOR_BRONZE := Color("#d68947")
const COLOR_GOLD_SHADOW := Color("#c49a1d")
const COLOR_TEXT_DARK := Color("#14172b")
const COLOR_TEXT_LIGHT := Color("#ffffff")
const COLOR_TEXT_MUTED := Color("#b8c0e0")

@onready var lap_label: Label = $LapLabel
@onready var countdown_label: Label = $CountdownLabel
@onready var position_label: Label = $PositionLabel
@onready var track_radar: TrackRadarMinimap = get_node_or_null("TrackRadar") as TrackRadarMinimap
@onready var results_panel: PanelContainer = $ResultsPanel
@onready var title_label: Label = $ResultsPanel/MarginContainer/MainVBox/TitleLabel
@onready var standings_list: VBoxContainer = $ResultsPanel/MarginContainer/MainVBox/StandingsList
@onready var retry_button: Button = $ResultsPanel/MarginContainer/MainVBox/ButtonsRow/RetrayButton
@onready var menu_button: Button = $ResultsPanel/MarginContainer/MainVBox/ButtonsRow/MenuButtom
@onready var ui_click_audio: AudioStreamPlayer = $UiClickAudio

@onready var item_slot: TextureRect = get_node_or_null("ItemSlot")
@onready var item_icon: TextureRect = $ItemIcon
@onready var raccoon_overlay: RaccoonHudOverlay = _find_raccoon_overlay()

## Índice do quadro atual das animações de item.
var _item_frame: int = 0
## Acumulador de tempo para trocar de quadro.
var _item_frame_time: float = 0.0
## Textura do item equipado (tira completa); o quadro atual é aplicado em _process.
var _equipped_item_texture: Texture2D = null
## Último kart local vinculado ao RaccoonHudOverlay.
var _bound_kart: Kart = null

@onready var options_button: Button = $OptionsButton
@onready var options_menu: OptionsMenu = $OptionsMenu
@onready var exit_button: Button = $ExitButton
@onready var exit_confirm: Control = $ExitConfirm
@onready var yes_button: Button = $ExitConfirm/YesButton
@onready var no_button: Button = $ExitConfirm/NoButton

var _previous_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	_apply_pixel_design()
	_setup_options() # antes do return de baixo, senão não roda sem race_manager
	_setup_item_slot()

	if ui_click_audio != null:
		ui_click_audio.bus = "SFX"
		ui_click_audio.volume_db = ui_sound_volume_db

	if results_panel != null:
		results_panel.visible = false

	if retry_button != null:
		retry_button.pressed.connect(_on_retry_pressed)
		if lan_mode:
			retry_button.hide()
	if lan_mode:
		menu_button.text = "ENCERRAR SALA" if multiplayer.is_server() else "SAIR DA SALA"

	if menu_button != null:
		menu_button.pressed.connect(_on_menu_pressed)

	if track_radar != null:
		track_radar.setup(race_manager, track_waypoints)
		track_radar.visible = track_waypoints != null

	if race_manager == null:
		push_error("Hud: race_manager não foi configurado!")
		return

	race_manager.countdown_changed.connect(_on_countdown_changed)
	race_manager.lap_changed.connect(_on_lap_changed)
	race_manager.placement_changed.connect(_on_placement_changed)
	race_manager.race_finished.connect(_on_race_finished)
	race_manager.finish_results_opened.connect(_on_finish_results_opened)
	race_manager.finish_results_updated.connect(_on_finish_results_updated)
	race_manager.item_state_changed.connect(_on_item_state_changed)

	# Vínculo inicial seguro caso o kart já exista no RaceManager.
	if race_manager.kart != null:
		setup_for_kart(race_manager.kart)
	else:
		call_deferred("_deferred_bind_race_kart")


func _deferred_bind_race_kart() -> void:
	if race_manager != null and race_manager.kart != null:
		setup_for_kart(race_manager.kart)


func _find_raccoon_overlay() -> RaccoonHudOverlay:
	var direct := get_node_or_null("RaccoonHudOverlay") as RaccoonHudOverlay
	if direct != null:
		return direct
	return find_child("RaccoonHudOverlay", true, false) as RaccoonHudOverlay


func _is_font_valid(font: Font) -> bool:
	if font == null:
		return false
	if font is FontFile:
		var ff := font as FontFile
		return ff.get_cache_count() > 0
	if font is FontVariation:
		var fv := font as FontVariation
		return fv.base_font != null and _is_font_valid(fv.base_font)
	return not font.get_rids().is_empty()


## Exibe o slot vazio (animado) permanentemente no canto superior direito.
## O ícone do item equipado fica por cima dele quando há item.
func _setup_item_slot() -> void:
	if item_slot != null:
		item_slot.visible = true
		item_slot.texture = _frame_texture(item_slot_empty_texture, 0)
	if item_icon != null:
		item_icon.visible = false
		item_icon.texture = null


func setup_for_kart(local_kart: Kart) -> void:
	if local_kart == null or not is_instance_valid(local_kart):
		return
	if raccoon_overlay == null:
		raccoon_overlay = _find_raccoon_overlay()
	_bound_kart = local_kart
	if raccoon_overlay != null:
		raccoon_overlay.bind_kart(local_kart)


func _process(delta: float) -> void:
	# Re-sincroniza se o kart do jogador for spawnado ou substituído após o _ready().
	if race_manager != null and race_manager.kart != null and race_manager.kart != _bound_kart:
		setup_for_kart(race_manager.kart)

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


func set_track_waypoints(waypoints: TrackWaypoints) -> void:
	track_waypoints = waypoints
	if track_radar != null:
		track_radar.set_track_from_waypoints(waypoints)
		track_radar.visible = waypoints != null


## Define publicamente o item equipado do jogador na HUD.
## Aceita ItemData (novo fluxo) ou String (compatibilidade legada).
func set_equipped_item(item: Variant) -> void:
	_on_item_state_changed(race_manager.kart if race_manager != null else null, item)


func _setup_options() -> void:
	# Precisam continuar funcionando com a árvore pausada.
	options_button.process_mode = Node.PROCESS_MODE_ALWAYS
	options_menu.process_mode = Node.PROCESS_MODE_ALWAYS
	exit_button.process_mode = Node.PROCESS_MODE_ALWAYS
	exit_confirm.process_mode = Node.PROCESS_MODE_ALWAYS

	_style_action_button(options_button, false)
	options_button.custom_minimum_size = Vector2(48, 44)
	options_button.size_flags_horizontal = Control.SIZE_SHRINK_END

	# Estilo do botão X
	_style_action_button(exit_button, false)
	exit_button.custom_minimum_size = Vector2(48, 44)
	exit_button.size_flags_horizontal = Control.SIZE_SHRINK_END

	options_menu.hide()
	options_button.pressed.connect(_open_options)
	options_menu.closed.connect(_close_options)

	exit_button.process_mode = Node.PROCESS_MODE_ALWAYS
	exit_confirm.process_mode = Node.PROCESS_MODE_ALWAYS
	exit_confirm.hide()
	exit_button.pressed.connect(_open_exit_confirm)
	yes_button.pressed.connect(_on_exit_yes)
	no_button.pressed.connect(_close_exit_confirm)


func _open_options() -> void:
	if results_panel != null and results_panel.visible:
		return
	if options_menu.visible or exit_confirm.visible:
		return
	_previous_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	options_menu.show()
	if not lan_mode:
		get_tree().paused = true


func _close_options() -> void:
	options_menu.hide()
	get_tree().paused = false
	Input.mouse_mode = _previous_mouse_mode


func _play_ui_sound(sound: AudioStream) -> void:
	if sound == null:
		return

	if ui_click_audio != null:
		ui_click_audio.stream = sound
		ui_click_audio.volume_db = ui_sound_volume_db
		ui_click_audio.play()
		await ui_click_audio.finished
	else:
		var temp_player := AudioStreamPlayer.new()
		temp_player.stream = sound
		temp_player.volume_db = ui_sound_volume_db
		temp_player.bus = "SFX"
		add_child(temp_player)
		temp_player.play()
		await temp_player.finished
		temp_player.queue_free()


func _set_buttons_disabled(disabled: bool) -> void:
	if retry_button != null:
		retry_button.disabled = disabled
	if menu_button != null:
		menu_button.disabled = disabled


func _apply_pixel_design() -> void:
	if standings_list != null:
		standings_list.size_flags_vertical = Control.SIZE_EXPAND_FILL

	if results_panel != null:
		var panel_style := StyleBoxFlat.new()
		panel_style.bg_color = COLOR_BG_DARK
		panel_style.set_border_width_all(2)
		panel_style.border_color = COLOR_CARD_BORDER
		panel_style.set_corner_radius_all(0)
		results_panel.add_theme_stylebox_override("panel", panel_style)

	if title_label != null:
		title_label.text = "CLASSIFICACAO"
		title_label.add_theme_color_override("font_color", COLOR_GOLD)
		title_label.add_theme_font_size_override("font_size", 24)
		if _is_font_valid(pixel_font):
			title_label.add_theme_font_override("font", pixel_font)

	if retry_button != null:
		retry_button.text = "JOGAR DE NOVO"
		_style_action_button(retry_button, true)

	if menu_button != null:
		menu_button.text = "VOLTAR"
		_style_action_button(menu_button, false)


func _style_action_button(btn: Button, is_primary: bool) -> void:
	btn.custom_minimum_size.y = 44
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.add_theme_font_size_override("font_size", 16)
	if _is_font_valid(pixel_font):
		btn.add_theme_font_override("font", pixel_font)

	var normal := StyleBoxFlat.new()
	normal.set_corner_radius_all(0)
	normal.content_margin_left = 14
	normal.content_margin_right = 14
	normal.content_margin_top = 8
	normal.content_margin_bottom = 10

	if is_primary:
		normal.bg_color = COLOR_GOLD
		normal.border_width_bottom = 4
		normal.border_color = COLOR_GOLD_SHADOW
		btn.add_theme_color_override("font_color", COLOR_TEXT_DARK)
		btn.add_theme_color_override("font_hover_color", COLOR_TEXT_DARK)
		btn.add_theme_color_override("font_pressed_color", COLOR_TEXT_DARK)
		btn.add_theme_color_override("font_focus_color", COLOR_TEXT_DARK)
	else:
		normal.bg_color = COLOR_CARD_BG
		normal.set_border_width_all(2)
		normal.border_color = COLOR_CARD_BORDER
		btn.add_theme_color_override("font_color", COLOR_TEXT_LIGHT)
		btn.add_theme_color_override("font_hover_color", COLOR_GOLD)
		btn.add_theme_color_override("font_pressed_color", COLOR_GOLD)
		btn.add_theme_color_override("font_focus_color", COLOR_GOLD)

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = normal.bg_color.lightened(0.1)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = normal.bg_color.darkened(0.1)
	pressed.content_margin_top = 10
	pressed.content_margin_bottom = 8
	if is_primary:
		pressed.border_width_bottom = 2

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", hover)


func _on_countdown_changed(text: String) -> void:
	countdown_label.text = text
	countdown_label.visible = text != ""


func _on_lap_changed(current_lap: int, total_laps: int) -> void:
	lap_label.text = "%d/%d" % [current_lap, total_laps]


func _on_placement_changed(rank: int, total_racers: int) -> void:
	position_label.text = "%d th" % [rank]


func _on_item_state_changed(kart: Node2D, item_data: Variant) -> void:
	# Exibe o ícone apenas para o kart do jogador.
	if race_manager == null or kart != race_manager.kart:
		return

	if item_icon == null:
		return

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


func _on_race_finished() -> void:
	if lap_label != null:
		lap_label.visible = false
	if position_label != null:
		position_label.visible = false
	if track_radar != null:
		track_radar.visible = false
	if countdown_label != null:
		countdown_label.text = ""
		countdown_label.visible = false
	if raccoon_overlay != null:
		raccoon_overlay.reset_overlay()
	_hide_equipped_item_display()
	# O slot vazio continua visível mesmo ao terminar a corrida.
	_hide_options_ui()


## Oculta o ícone do item equipado, mantendo apenas o slot vazio visível.
func _hide_equipped_item_display() -> void:
	_equipped_item_texture = null
	if item_icon != null:
		item_icon.visible = false
		item_icon.texture = null


func _on_finish_results_opened(finished_karts: Array[Kart]) -> void:
	if lap_label != null:
		lap_label.visible = false
	if position_label != null:
		position_label.visible = false
	if track_radar != null:
		track_radar.visible = false
	if raccoon_overlay != null:
		raccoon_overlay.reset_overlay()
	_hide_equipped_item_display()
	_hide_options_ui()

	_set_buttons_disabled(false)
	_render_finished_list(finished_karts)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	if results_panel != null:
		results_panel.visible = true
		results_panel.modulate.a = 0.0
		var tween := create_tween()
		tween.tween_property(results_panel, "modulate:a", 1.0, 0.2)


## Esconde o botão de opções (e fecha o menu, se estiver aberto) quando a corrida acaba.
func _hide_options_ui() -> void:
	if options_menu.visible or exit_confirm.visible:
		options_menu.hide()
		exit_confirm.hide()
		get_tree().paused = false
	options_button.hide()
	exit_button.hide()


func _on_finish_results_updated(finished_karts: Array[Kart]) -> void:
	_render_finished_list(finished_karts)


func _on_retry_pressed() -> void:
	if lan_mode:
		return
	_set_buttons_disabled(true)
	await _play_ui_sound(retry_sound)
	get_tree().paused = false
	var err := get_tree().reload_current_scene()
	if err != OK:
		_set_buttons_disabled(false)
		push_error("Hud: falha ao recarregar a cena. Código de erro: %s" % err)


func _on_menu_pressed() -> void:
	if lan_mode:
		leave_requested.emit()
		return
	if main_menu_scene.is_empty():
		push_warning("Hud: main_menu_scene não foi definido no Inspector.")
		return

	_set_buttons_disabled(true)
	await _play_ui_sound(back_sound)
	get_tree().paused = false
	var err := get_tree().change_scene_to_file(main_menu_scene)
	if err != OK:
		_set_buttons_disabled(false)
		push_error("Hud: falha ao carregar '%s'. Código de erro: %s" % [main_menu_scene, err])


func _open_exit_confirm() -> void:
	if exit_confirm.visible or options_menu.visible:
		return
	if results_panel != null and results_panel.visible:
		return
	_previous_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	exit_confirm.show()
	if not lan_mode:
		get_tree().paused = true


func _close_exit_confirm() -> void:
	exit_confirm.hide()
	get_tree().paused = false
	Input.mouse_mode = _previous_mouse_mode


func _on_exit_yes() -> void:
	if lan_mode:
		leave_requested.emit()
		return
	var target := main_menu_scene
	if target.is_empty():
		target = "res://scenes/main/main_menu.tscn"
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().change_scene_to_file(target)


func _render_finished_list(finished_karts: Array[Kart]) -> void:
	if standings_list == null:
		return

	_update_result_title(finished_karts)

	for child in standings_list.get_children():
		standings_list.remove_child(child)
		child.queue_free()

	for i in finished_karts.size():
		var racer: Kart = finished_karts[i]
		var rank: int = i + 1
		var is_player: bool = (racer == race_manager.kart)

		var row := _create_standing_row(rank, _get_kart_display_name(racer), is_player)
		standings_list.add_child(row)


func _create_standing_row(rank: int, kart_display_name: String, is_player: bool) -> PanelContainer:
	var row_panel := PanelContainer.new()
	var row_style := StyleBoxFlat.new()
	row_style.set_corner_radius_all(0)
	row_style.bg_color = COLOR_CARD_BG
	row_style.content_margin_left = 14
	row_style.content_margin_right = 14
	row_style.content_margin_top = 10
	row_style.content_margin_bottom = 10

	if is_player:
		row_style.set_border_width_all(2)
		row_style.border_color = COLOR_GOLD
	else:
		row_style.border_width_top = 3
		row_style.border_color = COLOR_CARD_BORDER

	row_panel.add_theme_stylebox_override("panel", row_style)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 14)
	row_panel.add_child(hbox)

	var rank_label := Label.new()
	rank_label.text = "%d th" % rank
	rank_label.custom_minimum_size.x = 64
	rank_label.add_theme_font_size_override("font_size", 16)
	rank_label.add_theme_color_override("font_color", _get_podium_rank_color(rank))
	if _is_font_valid(pixel_font):
		rank_label.add_theme_font_override("font", pixel_font)
	hbox.add_child(rank_label)

	var name_label := Label.new()
	name_label.text = kart_display_name.to_upper()
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_font_size_override("font_size", 16)
	name_label.add_theme_color_override("font_color", COLOR_TEXT_LIGHT)
	if _is_font_valid(pixel_font):
		name_label.add_theme_font_override("font", pixel_font)
	hbox.add_child(name_label)

	return row_panel


func _get_podium_rank_color(rank: int) -> Color:
	match rank:
		1:
			return COLOR_GOLD
		2:
			return COLOR_SILVER
		3:
			return COLOR_BRONZE
		_:
			return COLOR_TEXT_MUTED


func _get_kart_display_name(racer: Kart) -> String:
	if racer == null:
		return "Kart"

	var raw_name: Variant = racer.get("kart_name")
	var custom_name: String = str(raw_name).strip_edges() if raw_name != null else ""

	if not custom_name.is_empty():
		return "%s (VOCE)" % custom_name if racer == race_manager.kart else custom_name

	return "VOCE" if racer == race_manager.kart else racer.name


func _update_result_title(finished_karts: Array[Kart]) -> void:
	if title_label == null or race_manager == null:
		return

	var player_index := finished_karts.find(race_manager.kart)
	if player_index == -1:
		title_label.text = "CLASSIFICACAO"
		return

	var player_rank := player_index + 1
	if lan_mode and finished_karts.size() < race_manager.get_standings().size():
		title_label.text = "AGUARDANDO PILOTOS"
		title_label.add_theme_color_override("font_color", COLOR_GOLD)
		return
	if player_rank <= 3:
		title_label.text = "VITORIA!"
		title_label.add_theme_color_override("font_color", COLOR_GOLD)
	else:
		title_label.text = "TENTE DE NOVO"
		title_label.add_theme_color_override("font_color", COLOR_TEXT_MUTED)


## Mantém a simulação e a rede rodando durante menus locais da partida LAN.
func lan_controls_blocked() -> bool:
	return options_menu.visible or exit_confirm.visible or results_panel.visible

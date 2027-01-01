extends Control

@onready var kart_left: TextureRect = $Podium/LeftKart
@onready var kart_center: TextureRect = $Podium/CenterKart
@onready var kart_right: TextureRect = $Podium/RightKart
@onready var name_label: Label = $Podium/KartName
@onready var bar_speed: TextureProgressBar = $Podium/BarVel
@onready var bar_accel: TextureProgressBar = $Podium/BarAce
@onready var bar_handling: TextureProgressBar = $Podium/BarCtr
@onready var start_button: TextureButton = %StartButton
@onready var ui_sfx: AudioStreamPlayer = $AudioStreamPlayer

@onready var btn_left: TextureButton = $Left
@onready var btn_right: TextureButton = $Right
@onready var _track_card := $TrackPainel/MarginContainer/VBoxContainer/CardSelect

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const SOUND_SELECT := preload("res://sound/sfx/menu/menu_select.wav")
const SOUND_BACK := preload("res://sound/sfx/menu/menu_back.wav")
const SOUND_RACE := preload("res://sound/sfx/menu/menu_startGame.wav")
const MAIN_MENU_SCENE := "res://scenes/main/main_menu.tscn"
const RACE_SCENE := "res://scenes/race/race_test.tscn"

var _karts: Array[Dictionary] = []
var _kart_index: int = 0
var _max: Dictionary = {"speed": 1.0, "accel": 1.0, "handling": 1.0}
var _is_transitioning: bool = false


func _ready() -> void:
	if MenuMusic != null and MenuMusic.has_method("play_menu_music"):
		MenuMusic.play_menu_music()

	_read_kart_data()
	if _karts.is_empty():
		push_warning("Seleção de kart: GameState.KART_SCENES está vazio.")
		return

	_kart_index = wrapi(GameState.selected_kart, 0, _karts.size())
	_refresh()
	_move_track(0)

	btn_left.pressed.connect(_move_kart.bind(-1))
	btn_right.pressed.connect(_move_kart.bind(1))


func play_ui_sound(sound: AudioStream) -> void:
	if ui_sfx == null or sound == null:
		return
	ui_sfx.stream = sound
	ui_sfx.play()


func _read_kart_data() -> void:
	_karts.assign(Catalog.kart_details().values())
	for key in ["speed", "accel", "handling"]:
		var max_val: float = 0.0
		for d in _karts:
			max_val = maxf(max_val, float(d[key]))
		_max[key] = maxf(max_val, 0.0001) # evita divisão por zero


func _unhandled_input(event: InputEvent) -> void:
	if _is_transitioning or _karts.is_empty():
		return

	if event.is_action_pressed("steer_left"):
		_move_kart(-1)
		accept_event()
	elif event.is_action_pressed("steer_right"):
		_move_kart(1)
		accept_event()
	elif event.is_action_pressed("accelerate"):
		_move_track(-1)
		accept_event()
	elif event.is_action_pressed("brake"):
		_move_track(1)
		accept_event()
	elif event.is_action_pressed("ui_accept"):
		_confirm()
		accept_event()
	elif event.is_action_pressed("ui_cancel"):
		_cancel_to_menu()
		accept_event()


func _move_kart(dir: int) -> void:
	if _is_transitioning or _karts.is_empty():
		return
	play_ui_sound(SOUND_SELECT)
	_kart_index = wrapi(_kart_index + dir, 0, _karts.size())
	_refresh()


func _move_track(dir: int) -> void:
	if _is_transitioning or GameState.TRACKS.is_empty():
		return
	GameState.selected_track = wrapi(
		GameState.selected_track + dir, 0, GameState.TRACKS.size()
	)
	var track: Dictionary = GameState.TRACKS[GameState.selected_track]
	%Preview.texture = track.preview
	_track_card.get_node("Mapa").texture = track.thumbnail
	_track_card.get_node("Info").text = track.name.to_upper() + "\nSELECIONADA"
	if dir != 0 and GameState.TRACKS.size() > 1:
		play_ui_sound(SOUND_SELECT)


func _set_controls_enabled(enabled: bool) -> void:
	btn_left.disabled = not enabled
	btn_right.disabled = not enabled
	start_button.disabled = not enabled


func _cancel_to_menu() -> void:
	_is_transitioning = true
	_set_controls_enabled(false)
	play_ui_sound(SOUND_BACK)
	await get_tree().create_timer(0.38).timeout
	get_tree().change_scene_to_file(MAIN_MENU_SCENE)


func _confirm() -> void:
	if _is_transitioning or _karts.is_empty():
		return

	_is_transitioning = true
	_set_controls_enabled(false)
	start_button.modulate = Color(0.7, 0.7, 0.7)

	GameState.selected_kart = _kart_index
	GameState.has_selection = true

	play_ui_sound(SOUND_RACE)
	await get_tree().create_timer(0.38).timeout
	get_tree().change_scene_to_file(RACE_SCENE)


func _refresh() -> void:
	var n: int = _karts.size()
	if n == 0:
		return

	kart_left.texture = _karts[wrapi(_kart_index - 1, 0, n)].texture
	kart_center.texture = _karts[_kart_index].texture
	kart_right.texture = _karts[wrapi(_kart_index + 1, 0, n)].texture

	var d: Dictionary = _karts[_kart_index]
	name_label.text = String(d.name).to_upper()
	$Podium/Category.text = _category(d)
	bar_speed.value = (float(d.speed) / float(_max.speed)) * 100.0
	bar_accel.value = (float(d.accel) / float(_max.accel)) * 100.0
	bar_handling.value = (float(d.handling) / float(_max.handling)) * 100.0


# Compara cada atributo com o melhor valor disponível no mesmo catálogo.
func _category(kart: Dictionary) -> String:
	var speed: float = kart.speed / _max.speed
	var accel: float = kart.accel / _max.accel
	var control: float = kart.handling / _max.handling
	var best := maxf(speed, maxf(accel, control))
	if best - minf(speed, minf(accel, control)) < 0.12:
		return "EQUILIBRADO"
	if best == speed:
		return "VELOCISTA"
	if best == accel:
		return "ARRANCADA"
	return "ESPECIALISTA EM CURVAS"


func _on_start_button_pressed() -> void:
	_confirm()

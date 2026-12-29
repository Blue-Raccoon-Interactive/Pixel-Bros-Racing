class_name Race
extends Node2D
## Cena de corrida. Carrega a pista escolhida e a entrega ao RaceManager,
## que cuida de checkpoints, voltas e largada.
##
## Estrutura esperada: Kart, RaceManager e Hud como filhos desta cena.

enum PauseAction { NONE, RESTART, EXIT }

@export_file("*.tscn") var main_menu_scene := "res://scenes/main/main_menu.tscn"

## Pista da corrida (uma cena herdada de track_base).
@export var track_scene: PackedScene
## Quantidade de karts de IA, sorteados entre os karts do jogo. 0 = sem IA.
@export var ai_count: int = 3
## Opcional (para testes): se preenchido, usa estes karts em vez de sortear.
@export var ai_kart_scenes: Array[PackedScene] = []

@onready var _race_manager: RaceManager = $RaceManager
@onready var _hud: Hud = get_node_or_null("Hud") as Hud
@onready var _results: RaceResultsPanel = get_node_or_null("RaceResultsPanel") as RaceResultsPanel
@onready var _pause_menu: RacePauseMenu = get_node_or_null("RacePauseMenu") as RacePauseMenu
@onready var _pause_options: OptionsMenu = get_node_or_null("RacePauseMenu/Options") as OptionsMenu

## Pista instanciada (disponível depois do _ready).
var track: RaceTrack
var _pause_action := PauseAction.NONE
var _changing_scene := false
var _previous_mouse_mode := Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	if track_scene == null:
		push_error("Race: nenhuma pista escolhida! Defina 'Track Scene' no inspetor.")
		return
		
	if GameState.has_selection:
		track_scene = load(GameState.TRACKS[GameState.selected_track].path)
		_spawn_selected_kart()

	var node: Node = track_scene.instantiate()
	if node == null:
		push_error("Race: 'Track Scene' está vazio ou inválido. Escolha um arquivo .tscn de pista.")
		return

	var new_track := node as RaceTrack
	if new_track == null:
		node.queue_free()
		push_error("Race: a cena escolhida não tem o script RaceTrack na raiz. Use uma cena herdada de track_base.")
		return

	track = new_track
	add_child(track)
	# Primeira posição na árvore = desenhada atrás do kart.
	move_child(track, 0)

	_place_items_on_track()

	_race_manager.track = track
	_spawn_ai_karts()
	_connect_hud()
	_connect_results()
	_connect_pause_menu()


func _connect_pause_menu() -> void:
	if _pause_menu == null:
		return
	_pause_menu.continue_requested.connect(_resume_race)
	_pause_menu.restart_requested.connect(_request_pause_action.bind(PauseAction.RESTART))
	_pause_menu.exit_requested.connect(_request_pause_action.bind(PauseAction.EXIT))
	_pause_menu.options_requested.connect(_open_pause_options)
	_pause_menu.confirmed.connect(_confirm_pause_action)
	_pause_menu.back_requested.connect(_back_from_pause)
	_pause_menu.menu_key_pressed.connect(GameState.settings.suppress_gameplay_key)
	_pause_options.closed.connect(_close_pause_options)


func _unhandled_input(event: InputEvent) -> void:
	if _pause_menu == null or _race_manager.is_finished or get_tree().paused:
		return
	if event is InputEventKey and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_previous_mouse_mode = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_tree().paused = true
		_pause_menu.open()


func _resume_race() -> void:
	var tree := get_tree()
	_pause_menu.close()
	Input.mouse_mode = _previous_mouse_mode
	if Input.is_action_just_pressed(&"use_item"):
		# O botão A também usa o item. Deixa o quadro de física consumir a
		# pressão da interface enquanto o controle do kart ainda está pausado.
		await tree.create_timer(0.0, true, true).timeout
	GameState.settings.suppress_held_gameplay_keys()
	tree.paused = false


func _request_pause_action(action: PauseAction) -> void:
	_pause_action = action
	_pause_menu.show_confirmation(action == PauseAction.RESTART)


func _back_from_pause() -> void:
	if _changing_scene:
		return
	if _pause_action == PauseAction.NONE:
		_resume_race()
	else:
		_pause_action = PauseAction.NONE
		_pause_menu.cancel_confirmation()


func _open_pause_options() -> void:
	_pause_menu.suspend_for_options()
	_pause_options.show()


func _close_pause_options() -> void:
	_pause_options.hide()
	_pause_menu.return_from_options()


func _confirm_pause_action() -> void:
	if _changing_scene or _pause_action == PauseAction.NONE:
		return
	_changing_scene = true
	_pause_menu.set_confirmation_busy(true)
	var restart := _pause_action == PauseAction.RESTART
	await _pause_menu.play_navigation_sound(restart)
	var error := _change_race_scene(restart)
	if error != OK:
		get_tree().paused = true
		_pause_menu.show_navigation_error()


func _change_race_scene(restart: bool) -> Error:
	var tree := get_tree()
	GameState.settings.suppress_held_gameplay_keys()
	tree.paused = false
	var error: Error
	if restart:
		error = tree.reload_current_scene()
	else:
		error = tree.change_scene_to_file(main_menu_scene)
	if error != OK:
		_changing_scene = false
		push_error("Race: falha na troca de cena (%s)." % error_string(error))
	return error


func _connect_results() -> void:
	if _results == null:
		return
	_race_manager.finish_results_opened.connect(_open_results)
	_race_manager.finish_results_updated.connect(_results.update_standings)
	_results.navigation_requested.connect(_navigate_from_results)


func _open_results(finished_karts: Array[Kart]) -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_results.open(finished_karts, _race_manager.kart, _race_manager.get_racers().size())


func _navigate_from_results(restart: bool) -> void:
	if _changing_scene:
		return
	_changing_scene = true
	await _results.play_navigation_sound(restart)
	if _change_race_scene(restart) != OK:
		_results.show_navigation_error()


func _connect_hud() -> void:
	if _hud == null:
		return

	_hud.set_local_kart(_race_manager.kart)
	_hud.set_equipped_item(_race_manager.get_kart_item(_race_manager.kart))
	_race_manager.countdown_changed.connect(_hud.set_countdown)
	_race_manager.lap_changed.connect(_hud.set_lap)
	_race_manager.placement_changed.connect(_hud.set_position.unbind(1))
	_race_manager.track_waypoints_ready.connect(_on_track_waypoints_ready)
	_race_manager.item_state_changed.connect(_on_item_state_changed)
	_race_manager.race_finished.connect(_hud.finish_race)


func _on_track_waypoints_ready(waypoints: TrackWaypoints) -> void:
	_hud.set_minimap(waypoints.get_waypoint_positions(), _race_manager.get_racers())


func _on_item_state_changed(kart: Node2D, item: ItemData) -> void:
	if kart == _race_manager.kart:
		_hud.set_equipped_item(item)


## Encaixa os itens já presentes na cena no traçado da pista carregada.
## As posições salvas no .tscn servem só de referência: assim os itens
## aparecem na pista certa, mesmo que ela seja trocada depois.
func _place_items_on_track() -> void:
	var waypoints: Array[Marker2D] = track.get_waypoints()
	if waypoints.size() < 2:
		return

	var points: Array[Vector2] = []
	for waypoint in waypoints:
		points.append(waypoint.global_position)

	var items: Array[ItemBox] = []
	for child in get_children():
		if child is ItemBox:
			items.append(child as ItemBox)
	if items.is_empty():
		return

	for i in items.size():
		# Distribui os itens ao longo da volta, começando depois da largada.
		var path_t: float = (float(i) + 0.5) / float(items.size())
		var target: Vector2 = _point_on_track_path(points, path_t)
		items[i].set_base_position(to_local(target))
		items[i].reset()


## Ponto no traçado (polilinha fechada dos waypoints) para um t em [0, 1).
func _point_on_track_path(points: Array[Vector2], t: float) -> Vector2:
	var count: int = points.size()
	if count == 1:
		return points[0]

	var scaled: float = fposmod(t, 1.0) * float(count)
	var index: int = int(floor(scaled))
	var fraction: float = scaled - float(index)
	var a: Vector2 = points[index % count]
	var b: Vector2 = points[(index + 1) % count]
	return a.lerp(b, fraction)


func _spawn_ai_karts() -> void:
	var scenes: Array[PackedScene] = _choose_ai_scenes()
	if scenes.is_empty():
		return

	var waypoints: Array[Marker2D] = track.get_waypoints()
	if waypoints.size() < 3:
		push_warning("Race: a pista tem %d waypoints (mínimo 3); karts de IA não criados." % waypoints.size())
		return

	for scene in scenes:
		if scene == null:
			continue

		var ai_kart := scene.instantiate() as Kart
		if ai_kart == null:
			push_error("Race: uma cena de IA não tem o script Kart na raiz.")
			continue

		# O kart_base traz PlayerController e câmera; a IA não usa nenhum dos dois.
		for node_name in ["PlayerController", "Camera2D"]:
			var unwanted: Node = ai_kart.get_node_or_null(node_name)
			if unwanted:
				unwanted.free()

		var ai := AiController.new()
		ai.kart = ai_kart
		ai.waypoints = waypoints
		ai_kart.add_child(ai)

		add_child(ai_kart)
		_race_manager.register_kart(ai_kart)
		# Na largada, cada IA escolhe o primeiro waypoint à sua frente.
		_race_manager.race_started.connect(ai.pick_start_target)


# Sorteia karts diferentes entre si e diferentes do kart do jogador.
func _choose_ai_scenes() -> Array[PackedScene]:
	if not ai_kart_scenes.is_empty():
		return ai_kart_scenes

	var player_path: String = ""
	if _race_manager.kart:
		player_path = _race_manager.kart.scene_file_path

	var pool: Array[PackedScene] = []
	for scene in GameState.KART_SCENES:
		if scene.resource_path != player_path:
			pool.append(scene)

	pool.shuffle()

	var result: Array[PackedScene] = []
	for i in mini(ai_count, pool.size()):
		result.append(pool[i])
	return result


func _spawn_selected_kart() -> void:
	var old: Kart = $Kart
	var new_kart: Kart = GameState.KART_SCENES[GameState.selected_kart].instantiate()
	remove_child(old)
	old.queue_free()
	new_kart.name = "Kart"
	add_child(new_kart)
	_race_manager.kart = new_kart

extends SceneTree
## Instância real do jogo, comandada pelo executor através de arquivos temporários.

const MAIN := "res://scenes/main/main_menu.tscn"
const MENU := "res://scenes/ui/multiplayer_menu.tscn"
const LOBBY := "res://scenes/ui/lobby.tscn"
const SINGLE_RACE := "res://scenes/race/race_test.tscn"
const KART_CATALOG := preload("res://scripts/network/lobby_catalog.gd")
const LanItems := preload("res://scripts/network/lan_item_manager.gd")


class UseProbe extends ItemData:
	var succeeds := true
	var attempts: Dictionary[int, int] = {}
	var activations: Dictionary[int, int] = {}

	func _init() -> void:
		id = &"test_use_probe"
		display_name = "Sonda de uso LAN"
		icon = LanItems.ITEMS["nitro"].icon

	func activate(kart: Kart) -> bool:
		var peer := kart.race_id
		attempts[peer] = attempts.get(peer, 0) + 1
		if not succeeds:
			return false
		var used_again := kart.use_item()
		assert(not used_again, "A mesma concessão não pode ser usada durante activate().")
		activations[peer] = activations.get(peer, 0) + 1
		return true

var _lobby: Node
var _network: Node
var _directory: String
var _peer_label: String
var _sequence := 0
var _delay_phase := -1
var _failure := ""
var _ending := ""
var _report_queued := false
var _menu_attempt: Dictionary = {}
var _watch_race := false
var _next_race_report := 0
var _motion_probe: Dictionary = {}
var _motion_ms := -1.0
var _frame_probe: Dictionary = {}
var _contacts: Dictionary = {}
var _held_snapshot: Array = []
var _checkpoint_done := 0
var _grid_ack_delay_ms := 0
var _watch_menu := false
var _capture_png := ""
var _copied_invite := ""
var _watch_items := false
var _item_pose_done := 0
var _item_teardown: Dictionary = {}
var _item_probe: UseProbe
var _item_command_receipts: Dictionary[int, int] = {}
var _item_hud_changes := 0
var _pickup_playbacks: Dictionary[int, int] = {}
var _pickup_audio: Array[Dictionary] = []
var _resource_probe: Dictionary = {}
var _single_item_used: Dictionary[String, String] = {}
var _watch_effects := false
var _effect_events: Dictionary = {}
var _held_effect: Array = []
var _hazard_result := false
var _watch_hazards := false
var _splash_history: Array[Dictionary] = []
var _oil_history: Dictionary = {}
var _saved_hazard_scene: PackedScene


func _initialize() -> void:
	_setup.call_deferred()


func _setup() -> void:
	var arguments := OS.get_cmdline_user_args()
	_directory = arguments[0]
	_peer_label = arguments[1]
	_lobby = root.get_node("LobbyManager")
	_network = root.get_node("NetworkManager")
	_lobby.snapshot_changed.connect(_on_snapshot_changed)
	_lobby.admission_started.connect(_queue_report)
	_lobby.request_failed.connect(_on_failure)
	_lobby.session_ended.connect(_on_ending)
	_network.connection_state_changed.connect(func(_state: int): _queue_report())
	(get_multiplayer() as SceneMultiplayer).peer_packet.connect(_on_item_command_receipt)
	scene_changed.connect(_queue_report)
	process_frame.connect(_poll_command)
	process_frame.connect(_observe_race)
	if DisplayServer.get_name() != "headless":
		RenderingServer.frame_post_draw.connect(_after_draw)
	_report()


func _poll_command() -> void:
	var filename := _directory.path_join("%s-%d.json" % [_peer_label, _sequence + 1])
	if not FileAccess.file_exists(filename):
		return
	var content := FileAccess.get_file_as_string(filename)
	if content.is_empty():
		return # O arquivo publicado pelo Python pode ainda estar indisponível para leitura.
	var command: Dictionary = JSON.parse_string(content)
	_sequence += 1
	match command.action:
		"host", "join":
			_failure = ""
			_ending = ""
			_network.connection_timeout_seconds = float(command.get("connection_timeout", 10))
			_lobby.admission_timeout_seconds = float(command.get("admission_timeout", 5))
			_lobby.preparation_timeout_seconds = float(command.get("preparation_timeout", 8))
			_lobby.authorization_timeout_seconds = float(command.get("authorization_timeout", 5))
			_lobby.scene_timeout_seconds = float(command.get("scene_timeout", 8))
			if command.get("online", false):
				if command.action == "host":
					_lobby.create_online_room(command.name, command.password)
				else:
					_lobby.join_online_room(command.name, str(command.port), command.password)
			elif command.action == "host":
				_lobby.create_room(command.name, int(command.port))
			else:
				_lobby.join_room(command.name, "127.0.0.1", int(command.port))
		"raw_host":
			if command.get("online", false):
				_network.host_online()
			else:
				_network.host_game(int(command.port))
		"raw_join":
			if command.get("online", false):
				_network.join_online(str(command.port))
			else:
				_network.join_game("127.0.0.1", int(command.port))
		"raw_admission":
			var version: Variant = command.version
			if version is float:
				version = int(version)
			if command.get("online", false) and not command.get("lan_rpc", false):
				_network._online_admission.rpc_id(1, version, int(command.request_id), command.name, command.password)
			else:
				_lobby._request_admission.rpc_id(1, version, int(command.request_id), command.name)
		"ready":
			_lobby.set_ready(command.value)
		"kart":
			_lobby.choose_kart(KART_CATALOG.kart_ids()[int(command.index)])
		"invalid_requests":
			var snapshot: Dictionary = _lobby.get_snapshot()
			var peer: Dictionary = _lobby.get_local_player()
			var other_kart: String = KART_CATALOG.kart_ids()[1]
			_lobby._request_kart.rpc_id(1, snapshot.room_id + 1, other_kart)
			_lobby._request_kart.rpc_id(1, snapshot.room_id, 99)
			_lobby._request_kart.rpc_id(1, snapshot.room_id, "kart_inexistente")
			_lobby._request_ready.rpc_id(1, snapshot.room_id, "true", snapshot.config_revision, peer.kart_id)
			_lobby._request_ready.rpc_id(1, snapshot.room_id, true, snapshot.config_revision + 1, peer.kart_id)
			_lobby._request_ready.rpc_id(1, snapshot.room_id, true, snapshot.config_revision, other_kart)
			_lobby._receive_start_ack.rpc_id(1, snapshot.room_id, 1, _lobby.Phase.LOADING, true)
		"pending_request":
			_lobby._request_kart.rpc_id(1, int(command.room_id), KART_CATALOG.kart_ids()[1])
		"track":
			_lobby.choose_track(command.track)
		"start":
			_lobby.start_game()
		"watch_race":
			_watch_race = command.get("value", true)
		"watch_items":
			_watch_items = true
			_watch_race = true
			_pickup_playbacks.clear()
			_pickup_audio.clear()
		"item_pose":
			var sequence := _sequence
			await _visit_box(command)
			_item_pose_done = sequence
		"replay_item_state":
			var race := current_scene as LanRace
			var items := race._item_manager
			var peer := int(command.peer)
			var boxes := PackedByteArray()
			for box in items._boxes:
				boxes.append(int(box.is_available()))
			items._receive_state.rpc_id(peer, items._room_id, items._start_id, items._sequence,
				boxes, items._item_id(race._karts[peer]), race._karts[peer].inventory.get_grant_revision())
		"leave_on_pickup":
			var race := current_scene as LanRace
			var items := race._item_manager
			items.local_item_changed.connect(func(item: ItemData):
				if item != null:
					race._request_leave(), CONNECT_ONE_SHOT)
		"sample_resources":
			_resource_probe = {
				"nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
				"orphans": Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT),
				"objects": Performance.get_monitor(Performance.OBJECT_COUNT),
				"static_bytes": Performance.get_monitor(Performance.MEMORY_STATIC),
				"process_ms": 1000.0 * Performance.get_monitor(Performance.TIME_PROCESS),
				"physics_ms": 1000.0 * Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS),
			}
		"invalid_item_states":
			_send_invalid_item_states(int(command.peer))
		"install_use_probe":
			var race := current_scene as LanRace
			_item_probe = UseProbe.new()
			race._item_manager._catalog[String(_item_probe.id)] = _item_probe
			race._item_manager._enabled_item_ids.append(String(_item_probe.id))
			_item_hud_changes = 0
			race._item_manager.local_item_changed.connect(func(_item: ItemData): _item_hud_changes += 1)
			_item_command_receipts.clear()
		"allow_unadmitted_enet":
			# Exercita a validação do RPC mesmo com o bloqueio de transporte suspenso no teste.
			assert(get_multiplayer().is_server())
			get_multiplayer().multiplayer_peer.refuse_new_connections = not command.value
		"probe_succeeds":
			_item_probe.succeeds = command.value
		"item_grant":
			_grant_item(command)
		"watch_effects":
			_watch_effects = true
			_effect_events.clear()
		"watch_hazards":
			_watch_hazards = true
			_splash_history.clear()
			_oil_history.clear()
			if command.get("audio", false):
				var bag: RaccoonBagItemData = LanItems.ITEMS["raccoon_bag"]
				bag.trigger_audio = RaceManager.GO_BEEP
				bag.cling_audio = KartPresentation.SFX_COLISAO_BARREIRA
		"send_hazard_event":
			_send_hazard_event(command)
		"toggle_hazard_scene":
			var data: DeployableItemData = LanItems.ITEMS[String(command.id)]
			var before := data.hazard_scene
			data.hazard_scene = _saved_hazard_scene
			_saved_hazard_scene = before
		"hazard_pose":
			var race := current_scene as LanRace
			var hazard: Area2D = race._item_manager._hazards._hazards[int(command.entity)]
			var poses := {}
			for id: String in command.offsets:
				var offset: Array = command.offsets[id]
				var point := hazard.global_position + Vector2(offset[0], offset[1])
				poses[id] = [point.x, point.y, offset[2], offset[3], offset[4]]
			_arrange_karts(poses, false)
		"hazard_container_transform":
			var entities: Node2D = current_scene._item_manager._hazards._entities
			entities.transform = Transform2D(0.37, Vector2(1.4, 1.4), 0.0, Vector2(100, -160))
		"shield_hazard":
			var race := current_scene as LanRace
			assert(race._local_peer == 1)
			_hazard_result = race._karts[int(command.peer)].try_absorb_hazard()
		"hold_effect":
			_hold_effect(int(command.peer), int(command.event))
		"send_effect":
			_send_effect(int(command.peer), command.get("overrides", {}))
		"raw_item_use":
			_send_raw_item_use(command.requests)
		"replica_respawn_immediately":
			var race := current_scene as LanRace
			assert(race._local_peer != 1)
			race._item_manager._boxes[int(command.box)].respawn_time = 0.0
		"ai_use_immediately":
			var race := current_scene as LanRace
			var kart: Kart = race._karts[int(command.peer)] if race != null else _single_player_ai()
			assert(race == null or race._local_peer == 1)
			for child in kart.get_children():
				if child is AiController:
					child.item_use_interval = 0.0
		"use_item":
			if current_scene is LanRace:
				for pressed in [true, false]:
					_race_menu_input({"kind": "key", "code": "Space", "pressed": pressed})
			else:
				Input.action_press(&"use_item")
				await physics_frame
				await physics_frame
				Input.action_release(&"use_item")
		"fill_ai":
			_lobby.set_fill_with_ai(command.value)
		"show_lobby_ui":
			change_scene_to_file("res://scenes/ui/lobby.tscn")
		"toggle_ai_ui":
			current_scene._ai_button.pressed.emit()
		"checkpoint":
			await _visit_checkpoint(command)
			_checkpoint_done = _sequence
		"delay_grid_ack":
			_grid_ack_delay_ms = int(command.get("milliseconds", 1300))
		"local_fake_checkpoint":
			var race := current_scene as LanRace
			var manager := race._race_manager
			manager._on_checkpoint_passed(manager.checkpoints[0], manager.kart)
		"race_options":
			var race := current_scene as LanRace
			if command.value:
				_tap_key(KEY_ESCAPE)
				_press_menu_button(race._local_controls.menu.get_node("%OptionsButton"), "keyboard")
			else:
				_tap_key(KEY_ESCAPE)
				_tap_key(KEY_ESCAPE)
		"race_leave":
			var race := current_scene as LanRace
			var menu := race._local_controls.menu
			if not menu.is_open():
				_tap_key(KEY_ESCAPE)
			_press_menu_button(menu.get_node("%Exit"), "keyboard")
			_press_menu_button(menu.get_node("%Confirm"), "keyboard")
		"race_exit":
			var race := current_scene as LanRace
			race._results._back.pressed.emit()
		"watch_menu":
			_watch_menu = true
		"race_menu_input":
			_race_menu_input(command)
		"race_menu_button":
			var race := current_scene as LanRace
			var controls := race._local_controls
			var button := controls.menu.get_node_or_null(command.path) as Button
			if command.has("binding"):
				button = controls.options_menu._binding_buttons[StringName(command.binding)]
			_press_menu_button(button, command.get("method", "mouse"))
		"race_menu_audio":
			var options: OptionsMenu = current_scene._local_controls.options_menu
			options.music.value = command.music
			options.effects.value = command.effects
		"mouse_hidden":
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
		"capture_png":
			_capture_png = command.name
		"drive":
			_drive(command)
		"silence_inputs":
			current_scene._send_input_in = 3600.0 if command.value else 0.0
		"raw_inputs":
			_send_raw_inputs(command)
		"arrange_karts":
			_arrange_karts(command.poses, command.get("clear_effects", true))
		"hold_snapshot":
			_hold_snapshot()
		"raw_snapshot":
			_send_raw_snapshot(command)
		"frame_probe":
			_frame_probe = {"pending": true}
		"esc":
			_tap_key(KEY_ESCAPE)
		"delay_phase":
			_delay_phase = int(command.phase)
		"shorten_enet_timeout":
			var enet_peer: ENetMultiplayerPeer = get_multiplayer().multiplayer_peer
			enet_peer.get_peer(1).set_timeout(4, 1000, 2500)
		"leave":
			_drive({})
			_lobby.leave_room()
			_network.leave_game()
		"main_menu":
			change_scene_to_file(MAIN)
		"menu_sequence":
			_press_menu_sequence(command)
		"fail_menu_scene":
			await _fail_menu_scene()
		"cancel_menu_navigation":
			await _cancel_menu_navigation()
		"multiplayer_button":
			current_scene.get_node("MainButtons/MultiplayerButton").pressed.emit()
		"ui_status":
			pass
		"ui_button":
			var target := current_scene.find_child(command.node, true, false) as Button
			_press_menu_button(target, command.input)
		"copy_invite":
			var previous := DisplayServer.clipboard_get()
			var copy := current_scene.find_child("CopyInvite", true, false) as Button
			_press_menu_button(copy, "keyboard")
			_copied_invite = DisplayServer.clipboard_get()
			DisplayServer.clipboard_set(previous)
		"online_form":
			_failure = ""
			current_scene.find_child("OnlineMode", true, false).pressed.emit()
			if current_scene._form.is_empty():
				current_scene.call("_show_form", command.has("code"))
			var online: Dictionary = current_scene._form
			online.name_field.text = command.name
			online.password.text = command.password
			if command.has("code"):
				online.address.text = command.code
			if command.get("submit", true):
				online.submit.pressed.emit()
		"open_join_form":
			current_scene.call("_show_form", true)
		"fill_join_form":
			var form: Dictionary = current_scene._join_form
			if command.has("name"):
				form.name_field.text = command.name
			if command.has("port"):
				form.port.text = command.port
			# Simula a inserção nativa sem alterar a área de transferência do sistema.
			var paste: String = command.get("paste", "")
			if paste == "shortcut":
				var event := InputEventAction.new()
				event.action = &"ui_paste"
				event.pressed = true
				form.address.gui_input.emit(event)
			if command.has("address"):
				form.address.text = command.address
			if paste == "menu":
				form.address.get_menu().id_pressed.emit(LineEdit.MENU_PASTE)
		"submit_join_form":
			current_scene._join_form.submit.pressed.emit()
		"back_to_main":
			current_scene.call("_go_back")
		"options":
			current_scene.get_node("MainButtons/Options").pressed.emit()
		"close_options":
			current_scene.get_node("Options/Exit").pressed.emit()
		"single_player":
			current_scene.get_node("MainButtons/StartButton").pressed.emit()
		"start_single_player":
			current_scene.get_node("%StartButton").pressed.emit()
		"retry_single_player":
			current_scene.get_node("RaceResultsPanel")._retry.pressed.emit()
		"quit":
			quit()
	_queue_report()


func _race_menu_input(command: Dictionary) -> void:
	var event: InputEvent
	match command.kind:
		"key":
			var key := InputEventKey.new()
			key.keycode = OS.find_keycode_from_string(command.code)
			key.pressed = command.pressed
			key.echo = command.get("echo", false)
			event = key
		"button":
			var button := InputEventJoypadButton.new()
			button.button_index = JOY_BUTTON_A if command.code == "A" else JOY_BUTTON_B
			button.pressed = command.pressed
			event = button
		"axis":
			var motion := InputEventJoypadMotion.new()
			motion.axis = int(command.axis) as JoyAxis
			motion.axis_value = command.value
			event = motion
	Input.parse_input_event(event)
	Input.flush_buffered_events()


## Teleporta exclusivamente no processo de teste autoridade e aguarda sinais
## reais de body_entered do checkpoint. Não injeta progresso na produção.
func _visit_checkpoint(command: Dictionary) -> void:
	var race := current_scene as LanRace
	var racer: Kart
	var manager: RaceManager
	if race != null:
		assert(race._local_peer == 1)
		manager = race._race_manager
		racer = race._karts[int(command.peer)]
	else:
		assert(current_scene.scene_file_path == SINGLE_RACE)
		manager = current_scene.get_node("RaceManager") as RaceManager
		racer = manager.kart
	var checkpoint: Area2D = manager.checkpoints[int(command.index)]
	var was_active := racer.is_physics_processing()
	racer.set_physics_process(false)
	racer.velocity = Vector2.ZERO
	racer.set_controls(0.0, 0.0)
	# Sai de todas as áreas antes de atravessar novamente um checkpoint.
	racer.global_position = Vector2(100000, 100000)
	for i in 3:
		await physics_frame
	racer.global_position = checkpoint.global_position
	for i in 4:
		await physics_frame
	if not manager.uses_network_ids or not manager.is_racer_finished(racer):
		racer.set_physics_process(was_active)


func _drive(command: Dictionary) -> void:
	if command.get("measure", false):
		var race := current_scene as LanRace
		var kart: Kart = race._karts[race._local_peer]
		_motion_ms = -1.0
		_motion_probe = {"kart": kart, "position": kart.global_position, "started": Time.get_ticks_usec()}
	for action in [&"accelerate", &"brake", &"steer_left", &"steer_right"]:
		if action in command.get("pressed", []):
			Input.action_press(action)
		else:
			Input.action_release(action)


## Posiciona todos os pilotos do comando no mesmo tick de física.
func _visit_box(command: Dictionary) -> void:
	var race := current_scene as LanRace
	var box_index := int(command.box)
	var box: ItemBox
	var racers: Dictionary = {}
	if race != null:
		assert(race._local_peer == 1)
		box = race._item_manager._boxes[box_index]
		racers = race._karts
	else:
		assert(current_scene.scene_file_path == SINGLE_RACE)
		box = current_scene.get_node("Item%d" % (box_index + 1))
		racers[0] = current_scene._race_manager.kart
	var was_active := {}
	for id: String in command.offsets:
		var kart: Kart = racers[int(id)]
		var offset: Array = command.offsets[id]
		var target := box
		if offset.size() == 3:
			target = race._item_manager._boxes[int(offset[2])]
		was_active[id] = kart.is_physics_processing()
		kart.set_physics_process(false)
		kart.velocity = Vector2.ZERO
		kart.global_position = target.global_position + Vector2(offset[0], offset[1])
	for step in 4:
		await physics_frame
	for id: String in was_active:
		racers[int(id)].set_physics_process(was_active[id])


func _send_invalid_item_states(peer: int) -> void:
	var race := current_scene as LanRace
	assert(race._local_peer == 1)
	var items := race._item_manager
	var boxes := PackedByteArray()
	boxes.resize(items._boxes.size())
	var future := items._sequence + 100
	items._receive_state.rpc_id(peer, race._room_id, race._start_id, items._sequence, boxes, "nitro", 1)
	items._receive_state.rpc_id(peer, race._room_id + 1, race._start_id, future, boxes, "nitro", 1)
	items._receive_state.rpc_id(peer, race._room_id, race._start_id + 1, future, boxes, "nitro", 1)
	items._receive_state.rpc_id(peer, race._room_id, race._start_id, future, boxes, "item_inexistente", 1)
	items._receive_state.rpc_id(peer, race._room_id, race._start_id, future, PackedByteArray([1]), "", 0)
	boxes[0] = 2
	items._receive_state.rpc_id(peer, race._room_id, race._start_id, future, boxes, "", 0)
	boxes[0] = 0
	items._receive_state.rpc_id(peer, race._room_id, race._start_id, future, boxes, "", 1)
	items._receive_state.rpc_id(peer, race._room_id, race._start_id, future, boxes, "nitro", 0)
	# Marca o fim da sequência no mesmo canal confiável.
	items.publish_state()


func _single_player_ai() -> Kart:
	return current_scene._race_manager.get_racers()[1]


func _grant_item(command: Dictionary) -> void:
	var race := current_scene as LanRace
	var item_id: String = command.id
	if race == null:
		assert(current_scene.scene_file_path == SINGLE_RACE)
		var pilot: String = command.get("pilot", "local")
		var kart: Kart = _single_player_ai() if pilot == "ai" else current_scene._race_manager.kart
		_single_item_used.erase(pilot)
		kart.item_used.connect(func(item: ItemData) -> void:
			_single_item_used[pilot] = String(item.id), CONNECT_ONE_SHOT)
		kart.inventory.clear_slot()
		var equipped := kart.equip_item_data(LanItems.ITEMS[item_id])
		assert(equipped)
		return
	assert(race._local_peer == 1)
	var items := race._item_manager
	var item: ItemData = items._catalog.get(item_id)
	if item != null and (command.has("duration") or command.get("shield_sounds", false)):
		item = item.duplicate()
		if command.get("shield_sounds", false):
			var shield := item as ShieldItemData
			shield.activate_audio = RaceManager.GO_BEEP
			shield.block_audio = KartPresentation.SFX_COLISAO_BARREIRA
			shield.expire_audio = RaceManager.COUNTDOWN_BEEP
	if command.has("box"):
		var box := items._boxes[int(command.box)]
		box.item_pool.assign([item])
		if command.has("duration"):
			box.effect_duration_override = float(command.duration)
		return
	var racer := race._karts[int(command.peer)]
	racer.inventory.clear_slot()
	if item != null:
		if command.has("duration"):
			(item as TimedItemData).duration = float(command.duration)
		var equipped := racer.equip_item_data(item)
		assert(equipped)
	if command.get("publish", true):
		items.publish_state()


func _hold_effect(id: int, event: int) -> void:
	var race := current_scene as LanRace
	var kart := race._karts[id]
	_held_effect = [race._room_id, race._start_id, id, race._item_manager._effect_revisions[id],
		kart.effects.is_boost_active(), kart.get_shield_charges(), event, ""]


func _send_effect(peer: int, overrides: Dictionary) -> void:
	var race := current_scene as LanRace
	var args := _held_effect.duplicate()
	for index: String in overrides:
		var value: Variant = overrides[index]
		args[int(index)] = int(value) if value is float else value
	race._item_manager._receive_effect.rpc_id(peer, args[0], args[1], args[2], args[3],
		args[4], args[5], args[6], args[7])


func _send_hazard_event(command: Dictionary) -> void:
	var race := current_scene as LanRace
	var payload: Array = command.payload
	for i in payload.size():
		if payload[i] is float and i != payload.size() - 1:
			payload[i] = int(payload[i])
		elif payload[i] is String and payload[i] == "nan":
			payload[i] = Vector2(NAN, 0.0)
		elif payload[i] is Array:
			payload[i] = Vector2(payload[i][0], payload[i][1])
	race._item_manager._hazards._receive_event.rpc_id(int(command.peer), int(command.room),
		int(command.start), int(command.revision), int(command.event), payload)


func _send_raw_item_use(requests: Array) -> void:
	var race := current_scene as LanRace
	var items: LanItems
	if race != null:
		items = race._item_manager
	else:
		# O peer conectado ao ENet, sem admissão, precisa do caminho do RPC.
		var rpc_root := Node2D.new()
		rpc_root.name = "LanRace"
		root.add_child(rpc_root)
		items = LanItems.new()
		items.name = "LanItemManager"
		rpc_root.add_child(items)
		rpc_root.queue_free()
	for request: Array in requests:
		for index in request.size():
			if request[index] is float:
				request[index] = int(request[index])
		if get_multiplayer().is_server():
			items._try_use_item(1, request[0], request[1], request[2], request[3])
		else:
			var sent := items.rpc_id(1, &"_request_use_item", request[0], request[1], request[2], request[3])
			assert(sent == OK, error_string(sent))
	if not get_multiplayer().is_server():
		# Confirma no host que os RPCs anteriores chegaram pelo canal confiável.
		(get_multiplayer() as SceneMultiplayer).send_bytes(str(_sequence).to_utf8_buffer(), 1,
			MultiplayerPeer.TRANSFER_MODE_RELIABLE)


func _on_item_command_receipt(peer: int, packet: PackedByteArray) -> void:
	_item_command_receipts[peer] = packet.get_string_from_utf8().to_int()


func _send_raw_inputs(command: Dictionary) -> void:
	var race := current_scene as LanRace
	for message: Array in command.messages:
		var sequence: Variant = int(message[0]) if message[0] is float else message[0]
		var steering: Variant = NAN if message[1] is String and message[1] == "nan" else message[1]
		race._receive_input.rpc_id(1, race._room_id + int(message[3]), race._start_id, sequence, steering, message[2])


func _arrange_karts(poses: Dictionary, clear_effects: bool = true) -> void:
	var race := current_scene as LanRace
	assert(race._local_peer == 1)
	_contacts.clear()
	for key: String in poses:
		var kart: Kart = race._karts.get(int(key))
		if kart == null:
			for record in race._race_manager._known_karts():
				if record.race_id == int(key):
					kart = record
					break
		assert(is_instance_valid(kart))
		var pose: Array = poses[key]
		kart.global_position = Vector2(pose[0], pose[1])
		kart.global_rotation = pose[2]
		kart.velocity = Vector2(pose[3], pose[4])
		if clear_effects:
			kart.effects.clear_effects()
		kart._was_colliding = false


func _hold_snapshot() -> void:
	var race := current_scene as LanRace
	var states := {}
	for peer: int in race._karts:
		var kart: Kart = race._karts[peer]
		states[peer] = PackedFloat32Array([
			kart.global_position.x, kart.global_position.y, kart.global_rotation,
			kart.velocity.x, kart.velocity.y, kart.steer_input, kart.throttle_input,
			float(kart.get_surface_name() == &"grass"), kart.effects.trails.impact_id, kart.effects.trails.impact_angle,
		])
	_held_snapshot = [race._room_id, race._start_id, race._roster_revision, Time.get_ticks_usec(), states]


func _send_raw_snapshot(command: Dictionary) -> void:
	var race := current_scene as LanRace
	var packet := _held_snapshot.duplicate(true)
	if command.kind == "invalid" or command.kind == "unknown_peer":
		packet[3] = 1 << 50
		if command.kind == "invalid":
			packet[4][1] = PackedFloat32Array([NAN, 0, 0, 0, 0, 0, 0, 0, 0, 0])
		else:
			packet[4].erase(1)
			packet[4][0] = PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	elif command.kind == "old_roster":
		packet[3] = 1 << 50
	race._receive_snapshot.rpc_id(int(command.peer), packet[0], packet[1], packet[2], packet[3], packet[4])


func _observe_race() -> void:
	var race := current_scene as LanRace
	if race != null and DisplayServer.get_name() == "headless":
		_measure_motion()
	if not _watch_race or (race == null and (current_scene == null or current_scene.scene_file_path != SINGLE_RACE)):
		return
	if _watch_items:
		if race == null:
			_observe_pickup_player((current_scene.get_node("Item1") as ItemBox).audio_coleta, true)
		elif is_instance_valid(race._item_manager):
			var items := race._item_manager
			_observe_pickup_player(items._collection_audio, false)
			for box in items._boxes:
				_observe_pickup_player(box.audio_coleta, true)
	if race != null:
		for peer: int in race._karts:
			var kart: Kart = race._karts[peer]
			for index in kart.get_slide_collision_count():
				var body := kart.get_slide_collision(index).get_collider() as Node
				if body != null:
					var kind := "wall" if body.is_in_group("colisao_barreira") else str(body.name)
					var contacts: Dictionary = _contacts.get_or_add(peer, {})
					contacts[kind] = int(contacts.get(kind, 0)) + 1
	if Time.get_ticks_msec() >= _next_race_report:
		_next_race_report = Time.get_ticks_msec() + 75
		_queue_report()


func _observe_pickup_player(player: Node, spatial: bool) -> void:
	if not is_instance_valid(player) or not player.playing:
		return
	var playback: AudioStreamPlayback = player.get_stream_playback()
	if playback == null:
		return
	var player_id := player.get_instance_id()
	var playback_id := playback.get_instance_id()
	if _pickup_playbacks.get(player_id) == playback_id:
		return
	_pickup_playbacks[player_id] = playback_id
	_pickup_audio.append({
		"spatial": spatial, "bus": String(player.bus), "stream": player.stream.resource_path.get_file(),
		"volume_db": player.volume_db,
	})


func _measure_motion() -> void:
	if _motion_probe.is_empty() or not is_instance_valid(_motion_probe.kart):
		return
	var kart: Kart = _motion_probe.kart
	if kart.global_position.distance_to(_motion_probe.position) >= 0.1:
		_motion_ms = (Time.get_ticks_usec() - int(_motion_probe.started)) / 1000.0
		_motion_probe.clear()
		_queue_report()


func _after_draw() -> void:
	_measure_motion()
	if not _capture_png.is_empty():
		var image := root.get_texture().get_image()
		var path := _directory.path_join(_capture_png + ".png")
		assert(image.save_png(path) == OK)
		_capture_png = ""
		_queue_report()
	if _frame_probe.get("pending", false):
		var image := root.get_texture().get_image()
		var center := image.get_size() / 2
		var color := image.get_pixelv(center)
		var varied := false
		for offset in [Vector2i(30, 0), Vector2i(-30, 0), Vector2i(0, 30), Vector2i(0, -30)]:
			if not color.is_equal_approx(image.get_pixelv(center + offset)):
				varied = true
		_frame_probe = {"size": [image.get_width(), image.get_height()], "varied": varied}
		_queue_report()


func _race_state(race: LanRace) -> Dictionary:
	var karts := {}
	for peer: int in race._karts:
		var kart: Kart = race._karts[peer]
		var camera := kart.get_node_or_null("Camera2D")
		var input: Variant = race._remote_inputs.get(peer)
		var replica: Variant = race._replicas.get(peer)
		karts[peer] = {
			"position": [kart.global_position.x, kart.global_position.y], "rotation": kart.global_rotation,
			"velocity": [kart.velocity.x, kart.velocity.y], "steer": kart.steer_input, "throttle": kart.throttle_input,
			"id": kart.scene_file_path.get_file().get_basename(), "node": str(kart.name),
			"physics": kart.is_physics_processing(), "layer": kart.collision_layer, "mask": kart.collision_mask,
			"shapes": kart.find_children("*", "CollisionShape2D").filter(func(shape: Node) -> bool: return not shape.disabled).size(),
			"camera": camera != null and camera == root.get_camera_2d(), "controller": kart.has_node("PlayerController"),
			"sprite": kart.animated_sprite.sprite_frames != null, "engine": kart.engine_audio.playing,
			"sequence": 0 if input == null else input.sequence,
			"samples": 0 if replica == null else replica._samples.size(),
			"contacts": _contacts.get(peer, {}),
			"impulse": kart.effects.external_velocity.length(),
			"impact": kart.effects.trails.impact_id,
			"shake_started": kart.effects.trails._camera != null,
			"offset": camera.offset.length() if camera != null else 0.0,
			"race_id": kart.race_id,
			"ai": kart.find_children("*", "Node", false, false).any(func(child: Node) -> bool: return child is AiController),
		}
	var rules := {}
	if is_instance_valid(race._race_manager) and race._room_id != 0:
		var manager := race._race_manager
		var hud := race._hud
		var results := race._results
		var rows: Array[String] = []
		for row in results._rows.get_children():
			rows.append(row.get_child(0).get_child(1).text)
		rules = {
			"state": manager.get_network_state(),
			"lap": manager.get_current_lap(manager.kart),
			"rank": manager.get_kart_placement(manager.kart),
			"finished": manager.is_finished,
			"countdown": hud.countdown_label.text,
			"results": results._overlay.visible,
			"rows": rows,
			"hud_lap": hud.lap_label.text,
			"hud_rank": hud.position_label.text,
			"retry": results._retry.visible,
			"paused": paused,
			"options": race._local_controls.options_menu.visible,
			"grid_acks": race._grid_acks.size(),
			"checkpoint_done": _checkpoint_done,
			"checkpoint_monitoring": manager.checkpoints[0].monitoring,
			"checkpoints": manager.checkpoints.size(),
			"total_laps": manager.total_laps,
			"mirror": manager.is_mirror,
		}
		if _watch_menu:
			rules["menu"] = _menu_state(race)
		if _watch_items and is_instance_valid(race._item_manager):
			rules["items"] = _lan_item_state(race)
	return {
		"rules": rules,
		"active": race._active, "local": str(race._local_peer), "karts": karts,
		"revision": race._roster_revision, "snapshot_time": race._last_snapshot_at,
		"motion_ms": _motion_ms, "frame": _frame_probe, "display": DisplayServer.get_name(),
		"track": race.get_child(0).scene_file_path if not karts.is_empty() else "",
	}


func _lan_item_state(race: LanRace) -> Dictionary:
	var items := race._item_manager
	var inventories := {}
	var grants := {}
	var effects := {}
	for kart in race._race_manager._known_karts():
		var item := kart.get_equipped_item()
		inventories[kart.race_id] = "" if item == null else String(item.id)
		grants[kart.race_id] = kart.inventory.get_grant_revision()
		if _watch_effects:
			var record_effect := _record_effect.bind(kart)
			if not kart.item_effect_presented.is_connected(record_effect):
				kart.item_effect_presented.connect(record_effect)
			effects[kart.race_id] = _effect_state(race, kart)
	var use_sequences := {}
	for peer: int in items._use_inputs:
		use_sequences[peer] = items._use_inputs[peer].sequence
	var boxes := {}
	for index in items._boxes.size():
		boxes[index] = _box_state(items._boxes[index])
	var record := _record_item_teardown.bind(race)
	if not race.tree_exiting.is_connected(record):
		race.tree_exiting.connect(record)
	var hazards := _hazard_state(race) if _watch_hazards else {}
	return {
		"boxes": boxes, "inventories": inventories, "respawns": items._respawns.size(),
		"sequence": items._sequence, "closed": items._closed, "pose_done": _item_pose_done,
		"local_item": items._local_item_id, "hud": _item_hud_state(race._hud),
		"grants": grants, "local_grant": items._local_grant_revision, "sent_use": items._local_use_sequence,
		"use_sequences": use_sequences, "receipts": _item_command_receipts, "hud_changes": _item_hud_changes,
		"attempts": {} if _item_probe == null else _item_probe.attempts,
		"activations": {} if _item_probe == null else _item_probe.activations,
		"effects": effects, "hazard": _hazard_result, "hazards": hazards,
		"pickup_audio": _pickup_audio,
		"legacy_overlay_rpc": race._race_manager.kart.has_method("_rpc_trigger_raccoon_overlay"),
	}


func _hazard_state(race: LanRace) -> Dictionary:
	var manager := race._item_manager._hazards
	var entities := {}
	var fx_count := 0
	if is_instance_valid(manager._entities):
		var container := manager._entities
		if not container.child_entered_tree.is_connected(_observe_hazard_child):
			container.child_entered_tree.connect(_observe_hazard_child)
		for child in container.get_children():
			if child is GPUParticles2D or child is AudioStreamPlayer2D:
				fx_count += 1
	for id: int in manager._hazards:
		var hazard: Area2D = manager._hazards[id]
		var sprite: AnimatedSprite2D = hazard.anim_sprite
		entities[id] = {"item": String(hazard.item_data.id), "owner": hazard.owner_race_id,
			"position": [hazard.global_position.x, hazard.global_position.y],
			"expected_position": hazard.get_meta(&"test_drop_pose", []),
			"rotation": hazard.global_rotation, "monitoring": hazard.monitoring,
			"processing": hazard.is_processing(), "animation": String(sprite.animation),
			"visible": hazard.is_visible_in_tree(), "age": hazard._age}
	var oil := {}
	for id: int in race._karts:
		var kart: Kart = race._karts[id]
		var callback := _record_oil_state.bind(id)
		if not kart.effects.oil_slick_state_changed.is_connected(callback):
			kart.effects.oil_slick_state_changed.connect(callback)
		oil[id] = {"active": kart.effects.is_oil_slick_active(), "left": kart.effects._oil_timer,
			"events": _oil_history.get(id, [])}
	var overlay := race._hud.raccoon_overlay
	return {"sequence": manager._sequence, "closed": manager._closed, "entities": entities,
		"splashes": _splash_history, "pending_fx": fx_count, "oil": oil,
		"overlay": {"visible": overlay.visible, "blur": overlay.blur_layer.visible,
			"animation": String(overlay.sprite.animation),
			"audio": overlay.overlay_audio != null and overlay.overlay_audio.playing,
			"stream": overlay.overlay_audio.stream.resource_path.get_file() \
				if overlay.overlay_audio != null and overlay.overlay_audio.stream != null else "",
			"hold": overlay._remaining_hold, "scale": overlay.pivot.scale.x,
			"tween": overlay._tween != null and overlay._tween.is_valid()}}


func _observe_hazard_child(child: Node) -> void:
	if child is GPUParticles2D:
		_record_splash.call_deferred(child)
	elif child is OilSlick or child is RaccoonBag:
		var race := current_scene as LanRace
		if race._local_peer == 1:
			var launcher: Kart = race._karts[child.owner_race_id]
			var distance: float = child.item_data.drop_distance
			var point := launcher.global_transform * Vector2(0, distance)
			child.set_meta(&"test_drop_pose", [point.x, point.y])


func _record_splash(particles: GPUParticles2D) -> void:
	if is_instance_valid(particles):
		var point := particles.global_position
		_splash_history.append({"position": [point.x, point.y], "angle": particles.global_rotation,
			"emitting": particles.emitting})


func _record_oil_state(active: bool, _spin_speed: float, id: int) -> void:
	var events: Array = _oil_history.get_or_add(id, [])
	events.append(active)


func _record_effect(event: Kart.ItemEffectEvent, sound: AudioStream, kart: Kart) -> void:
	var events: Array = _effect_events.get_or_add(kart.race_id, [])
	var audio := ""
	if event == Kart.ItemEffectEvent.NITRO_STARTED and kart.turbo_audio.playing:
		audio = kart.turbo_audio.stream.resource_path.get_file()
	elif sound != null and kart.shield_audio.playing and kart.shield_audio.stream == sound:
		audio = sound.resource_path.get_file()
	events.append({"event": event, "audio": audio, "time": Time.get_ticks_msec()})


func _effect_state(race: LanRace, kart: Kart) -> Dictionary:
	var items := race._item_manager
	var mirror: Dictionary = items._effect_states.get(kart.race_id, {})
	return {
		"revision": items._effect_revisions.get(kart.race_id, 0),
		"nitro": mirror.get("nitro", kart.effects.is_boost_active()),
		"charges": mirror.get("charges", kart.get_shield_charges()),
		"sim_nitro": kart.effects.is_boost_active(), "sim_charges": kart.get_shield_charges(),
		"multiplier": kart.effects.get_speed_multiplier(), "nitro_left": kart.effects._speed_timer,
		"shield_left": kart._shield_time_left, "shield_duration": kart._shield_duration,
		"speed": kart.velocity.length(), "base_speed": kart.max_speed * kart.surface_multiplier,
		"flames": kart.presentation._flame_instances.size(),
		"visible_flames": kart.presentation._flame_instances.filter(func(flame: Node2D) -> bool: return flame.visible).size(),
		"shield_visible": kart.shield_visual.visible, "shield_animation": kart.shield_visual.animation,
		"turbo_playing": kart.turbo_audio.playing,
		"shield_playing": kart.shield_audio != null and kart.shield_audio.playing,
		"events": _effect_events.get(kart.race_id, []),
	}


func _box_state(box: ItemBox) -> Dictionary:
	var overlapping: Array[int] = []
	if box.monitoring:
		for body in box.get_overlapping_bodies():
			if body is Kart:
				overlapping.append(body.race_id)
	return {
		"position": [box._base_position.x, box._base_position.y],
		"available": box.is_available(), "visible": box.visible, "monitoring": box.monitoring,
		"overlapping": overlapping,
	}


func _item_hud_state(hud: Hud) -> Dictionary:
	var texture := hud.item_icon.texture
	if texture is AtlasTexture:
		texture = texture.atlas
	return {
		"slot": hud.item_slot.visible, "icon_visible": hud.item_icon.visible,
		"texture": "" if texture == null else texture.resource_path,
	}


func _record_item_teardown(race: LanRace) -> void:
	var items := race._item_manager
	_item_teardown = {
		"room": items._room_id, "start": items._start_id, "boxes": items._boxes.size(),
		"respawns": items._respawns.size(), "local_item": items._local_item_id,
		"sequence": items._sequence, "use_inputs": items._use_inputs.size(),
		"local_grant": items._local_grant_revision, "sent_use": items._local_use_sequence,
		"pickup_audio_clean": not items._collection_audio.playing and items._latest_local_grant == 0,
		"pickup_audio_count": _pickup_audio.size(),
		"grants_clean": race._race_manager._known_karts().all(
			func(kart: Kart): return kart.inventory._grant_revision == 0),
	}
	if _watch_effects:
		var clean := items._effect_revisions.is_empty() and items._effect_states.is_empty()
		for kart in race._race_manager._known_karts():
			var state := _effect_state(race, kart)
			clean = clean and state.nitro_left == 0 and state.shield_left == 0 \
				and state.visible_flames == 0 and not state.shield_visible \
				and not state.turbo_playing and not state.shield_playing
		_item_teardown["effects_clean"] = clean
	if _watch_hazards:
		var hazards := items._hazards
		var overlay := race._hud.raccoon_overlay
		_item_teardown["hazards_clean"] = hazards._sequence == 0 and hazards._hazards.is_empty() \
			and hazards._participants.is_empty() \
			and (not is_instance_valid(hazards._entities) or hazards._entities.is_queued_for_deletion()) \
			and not overlay.visible and (overlay.overlay_audio == null or not overlay.overlay_audio.playing) \
			and (overlay._tween == null or not overlay._tween.is_valid())


func _menu_state(race: LanRace) -> Dictionary:
	var menu := race._local_controls.menu
	var options := race._local_controls.options_menu
	var radar := race._hud.track_radar
	var focus := root.gui_get_focus_owner()
	var received := {}
	for peer: int in race._remote_inputs:
		var input = race._remote_inputs[peer]
		received[str(peer)] = [input._controls.x, input._controls.y]
	var markers := {}
	for kart in radar._racers:
		if is_instance_valid(kart) and kart.is_visible_in_tree():
			var point := radar._world_to_radar(kart.global_position)
			markers[str(kart.race_id)] = [point.x, point.y]
	var local_rows := 0
	for row in race._results._rows.get_children():
		var columns := row.get_child(0)
		if columns.get_child_count() == 3 and columns.get_child(2).text == "VOCÊ":
			local_rows += 1
	var content := menu._menu.get_node("Padding/Content")
	return {
		"open": menu.is_open(),
		"main": menu._menu.is_visible_in_tree(),
		"title": menu.get_node("%Title").text,
		"content": content.get_children().map(func(child: Node) -> String: return String(child.name)),
		"exit": menu._exit.text,
		"restart": menu._restart.is_visible_in_tree(),
		"confirmation": menu._confirmation.is_visible_in_tree(),
		"question": menu._question.text,
		"message": menu._message.text,
		"focus": "" if focus == null else str(focus.name),
		"cursor": Input.mouse_mode,
		"options_tab": options._active_tab,
		"dialog": options._dialog,
		"dialog_title": options.dialog_title.text,
		"music": options.music.value,
		"effects": options.effects.value,
		"fullscreen": options.fullscreen.button_pressed,
		"shake": options._settings.camera_shake,
		"accelerate": options._settings.keyboard.current[&"accelerate"],
		"item_slot": race._hud.item_slot.is_visible_in_tree(),
		"results_leave": race._results._back.text,
		"local_rows": local_rows,
		"markers": markers,
		"received": received,
	}


func _press_menu_sequence(command: Dictionary) -> void:
	var first := current_scene.get_node("MainButtons/" + command.first) as Button
	var second := current_scene.get_node("MainButtons/" + command.second) as Button
	_press_menu_button(first, command.get("first_input", "mouse"))
	var timer: Timer = current_scene._navigation_timer
	var remaining := timer.time_left
	var sound: AudioStream = current_scene.ui_sfx.stream
	_press_menu_button(second, command.get("second_input", "keyboard"))
	# Exercita também o bloqueio central se um sinal já chegou ao manipulador.
	second.pressed.emit()
	_menu_attempt = {
		"timer_preserved": remaining > 0.0 and timer.time_left == remaining,
		"sound_preserved": sound == current_scene.ui_sfx.stream,
	}


func _press_menu_button(button: Button, input: String) -> void:
	if input == "controller":
		button.grab_focus()
		for pressed in [true, false]:
			var event := InputEventJoypadButton.new()
			event.button_index = JOY_BUTTON_A
			event.pressed = pressed
			Input.parse_input_event(event)
			Input.flush_buffered_events()
		return
	if input == "keyboard":
		button.grab_focus()
		_tap_key(KEY_ENTER)
		return
	var position := button.get_global_transform_with_canvas() * (button.size / 2.0)
	var motion := InputEventMouseMotion.new()
	motion.position = position
	motion.global_position = position
	root.push_input(motion, true)
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		click.position = position
		click.global_position = position
		click.pressed = pressed
		root.push_input(click, true)


func _tap_key(code: Key) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = pressed
		root.push_input(key, true)


func _fail_menu_scene() -> void:
	const SELECTION := "res://scenes/ui/selection.tscn"
	var selection := load(SELECTION) as PackedScene
	var empty_scene := PackedScene.new()
	empty_scene.take_over_path(SELECTION)
	var timer: Timer = current_scene._navigation_timer
	_press_menu_button(current_scene.get_node("MainButtons/StartButton"), "keyboard")
	_queue_report()
	await timer.timeout
	selection.take_over_path(SELECTION)


func _cancel_menu_navigation() -> void:
	var menu := current_scene as Control
	var timer: Timer = current_scene._navigation_timer
	_press_menu_button(menu.get_node("MainButtons/MultiplayerButton"), "keyboard")
	menu.hide()
	_queue_report()
	await timer.timeout
	menu.show()


func _on_snapshot_changed() -> void:
	if _lobby.phase == _delay_phase:
		_delay_phase = -1
		# Suspende apenas esta instância antes do ACK para simular um participante sem resposta.
		OS.delay_msec(1500)
	if _grid_ack_delay_ms > 0 and _lobby.phase == _lobby.Phase.RACING:
		var delay := _grid_ack_delay_ms
		_grid_ack_delay_ms = 0
		OS.delay_msec(delay)
	_queue_report()


func _on_failure(reason: String) -> void:
	_failure = reason
	_queue_report()


func _on_ending(reason: String) -> void:
	_ending = reason
	_drive({})
	_contacts.clear()
	_held_snapshot.clear()
	_motion_probe.clear()
	_motion_ms = -1.0
	_frame_probe.clear()
	_queue_report()


func _queue_report() -> void:
	if not _report_queued:
		_report_queued = true
		_report.call_deferred()


func _report() -> void:
	_report_queued = false
	var scene_path := "" if current_scene == null else current_scene.scene_file_path
	var in_main := scene_path == MAIN
	var state := {
		"sequence": _sequence,
		"phase": _lobby.phase,
		"snapshot": _lobby.get_snapshot(),
		"local": _lobby.get_local_player(),
		"failure": _failure,
		"ending": _ending,
		"network": _network.get_connection_state(),
		"started_allowed": _lobby.can_start(),
		"endpoints": Array(_lobby.get_host_endpoints()),
		"invite": _network.get_invite_code(),
		"peer_id": get_multiplayer().get_unique_id(),
		"peer_class": get_multiplayer().multiplayer_peer.get_class(),
		"scene": scene_path,
		"options": in_main and current_scene.get_node("Options").visible,
		"palette": in_main and current_scene.get_node("MainButtons/MultiplayerButton").has_theme_stylebox_override("normal"),
	}
	if not _resource_probe.is_empty():
		state["resources"] = _resource_probe
	if in_main:
		var disabled: Array[String] = []
		for button: Button in current_scene.get_node("MainButtons").get_children():
			if button.disabled:
				disabled.append(button.name)
		var focus := root.gui_get_focus_owner()
		state["menu_controls"] = {
			"disabled": disabled,
			"focused": "" if focus == null else str(focus.name),
			"timer_active": not current_scene._navigation_timer.is_stopped(),
		}
		state["menu_attempt"] = _menu_attempt
	if scene_path == MENU:
		state["transport_online"] = current_scene._online_button.button_pressed
		state["transport_message"] = current_scene._transport_note.text
	if scene_path == MENU and not current_scene._form.is_empty() and current_scene._form.password != null:
		var online: Dictionary = current_scene._form
		state["online_form"] = {"status": online.status.text, "cancel": current_scene._pending,
			"secret": online.password.secret, "password_empty": online.password.text.is_empty()}
	var invite: String = _network.get_invite_code()
	if not invite.is_empty() and current_scene != null and current_scene.scene_file_path == LOBBY:
		var field := current_scene.find_child("HostEndpoint", true, false) as LineEdit
		if field != null:
			state["copied_invite"] = _copied_invite
			var latency := current_scene.find_child("OnlineLatency", true, false) as Label
			state["latency_ui"] = "" if latency == null else latency.text
			state["invite_ui"] = {"code": field.text, "read_only": not field.editable,
				"copy": current_scene.find_child("CopyInvite", true, false) != null}
	if scene_path == MENU and current_scene._join_form.panel.visible:
		var form: Dictionary = current_scene._join_form
		state["join_form"] = {"address": form.address.text, "port": form.port.text, "status": form.status.text}
	if scene_path == "res://scenes/ui/lobby.tscn" and not _lobby.get_snapshot().is_empty():
		var scene := current_scene
		var ai_button: Button = scene._ai_button
		var ai_status: Label = scene._ai_status
		var preview_count := 0
		for row: Dictionary in scene._slots:
			if row.role.text == "IA prevista":
				preview_count += 1
		state["lobby_ai_ui"] = {
			"host_control": ai_button != null,
			"text": ai_button.text if ai_button != null else ai_status.text,
			"disabled": ai_button.disabled if ai_button != null else true,
			"preview_count": preview_count,
			"start_disabled": scene._start_button.disabled if scene._start_button != null else true,
			"fits": ai_button == null or ai_button.get_rect().end.y <= scene._status.get_rect().position.y + 0.1,
		}
	if current_scene is LanRace:
		state["race"] = _race_state(current_scene)
	if not _item_teardown.is_empty():
		state["item_teardown"] = _item_teardown
	if scene_path == SINGLE_RACE:
		var manager := current_scene.get_node("RaceManager") as RaceManager
		var results := current_scene.get_node("RaceResultsPanel") as RaceResultsPanel
		var kart := manager.kart
		state["single_race"] = {
			"confetti": manager._feedback._confetti.size(),
			"particles": kart.effects.trails._bits.size() if kart.effects.trails != null else 0,
			"offset": kart.get_node("Camera2D").offset.length(),
			"pass_audio": manager._feedback._sound.playing,
			"checkpoint_done": _checkpoint_done,
			"active": manager.has_started,
			"checkpoints": manager.checkpoints.size(),
			"progress": manager._progress_by_kart.get(kart.get_instance_id(), 0),
			"lap": manager.get_current_lap(kart),
			"finished": manager.is_finished,
			"results": results._overlay.visible,
			"retry": results._retry.visible,
			"local_id": kart.race_id,
			"x": kart.global_position.x, "speed": kart.velocity.length(),
			"controller": kart.has_node("PlayerController"),
			"camera": root.get_camera_2d() == kart.get_node("Camera2D"),
		}
		if _watch_items:
			var box := current_scene.get_node("Item1") as ItemBox
			var item := kart.get_equipped_item()
			state["single_race"]["items"] = {
				"box": _box_state(box), "equipped": "" if item == null else String(item.id),
				"hud": _item_hud_state(current_scene._hud), "pose_done": _item_pose_done,
				"used": _single_item_used,
				"pickup_audio": _pickup_audio,
			}
	print("LOBBY_STATE " + JSON.stringify(state))

extends Node2D
## Caixas, inventários e autorização de uso em uma corrida LAN.

signal local_item_changed(item: ItemData)

const BOX_SCENE := preload("res://scenes/itens/item_box.tscn")
const RaceInput := preload("res://scripts/network/lan_race_input.gd")
const HOST_ID := MultiplayerPeer.TARGET_PEER_SERVER
const BOX_COUNT := 10 # Mesma quantidade da cena single-player.
const USE_MESSAGES_PER_SECOND := 6.0
const USE_BURST := 4
const ITEMS := {
	"nitro": preload("res://data/items/nitro.tres"),
	"oil_slick": preload("res://data/items/oil_slick.tres"),
	"raccoon_bag": preload("res://data/items/raccoon_bag.tres"),
	"shiled": preload("res://data/items/shield.tres"), # ID legado do recurso.
}

var _catalog := ITEMS.duplicate()
# Adicionar o ID quando o efeito correspondente estiver integrado à LAN.
var _enabled_item_ids: Array[String] = []
var _rules: RaceManager
var _racers: Dictionary[int, Kart]
var _room_id := 0
var _start_id := 0
var _synchronizing := false
var _closed := false
var _sequence := 0
var _local_item_id := ""
var _local_grant_revision := 0
var _local_use_sequence := 0
var _use_inputs: Dictionary[int, RaceInput] = {}
var _boxes: Array[ItemBox] = []
var _respawns: Dictionary[int, float] = {}


func configure(rules: RaceManager, racers: Dictionary[int, Kart], room_id: int, start_id: int) -> bool:
	if rules.track.get_waypoints().size() < 2:
		push_warning("LanItemManager: a pista precisa de pelo menos dois waypoints.")
		return false
	_rules = rules
	_racers = racers
	_room_id = room_id
	_start_id = start_id
	set_process(false)

	for id in BOX_COUNT:
		var box := BOX_SCENE.instantiate() as ItemBox
		box.name = "Box_%d" % id
		box.externally_managed = true
		add_child(box)
		_boxes.append(box)
		if not _rules.is_mirror:
			box.body_entered.connect(_on_box_entered.bind(id))
	_rules.track.place_item_boxes(_boxes)

	if not _rules.is_mirror:
		_rules.race_started.connect(_enable_collection)
		_rules.racer_finished.connect(remove_racer)
	_rules.race_finished.connect(_clear_local_use)
	return true


func begin_sync() -> void:
	_synchronizing = true


func publish_state() -> void:
	if not _synchronizing or _rules.is_mirror or not is_multiplayer_authority():
		return
	_sequence += 1
	var boxes := PackedByteArray()
	for box in _boxes:
		boxes.append(int(box.is_available()))
	for peer in multiplayer.get_peers():
		if _racers.has(peer):
			var kart: Kart = _racers[peer]
			_receive_state.rpc_id(peer, _room_id, _start_id, _sequence, boxes,
				_item_id(kart), kart.inventory.get_grant_revision())
	var local := _rules.kart
	_show_local_item(_item_id(local), local.inventory.get_grant_revision())


func request_local_use() -> void:
	if not _synchronizing or _closed or not _rules.has_started or _rules.is_finished \
			or _local_grant_revision == 0 or _local_use_sequence >= RaceInput.MAX_SEQUENCE:
		return
	_local_use_sequence += 1
	if _rules.is_mirror:
		_request_use_item.rpc_id(HOST_ID, _room_id, _start_id, _local_use_sequence, _local_grant_revision)
	else:
		_try_use_item(multiplayer.get_unique_id(), _room_id, _start_id, _local_use_sequence, _local_grant_revision)


@rpc("any_peer", "call_remote", "reliable")
func _request_use_item(room_id: Variant, start_id: Variant, sequence: Variant, grant_revision: Variant) -> void:
	_try_use_item(multiplayer.get_remote_sender_id(), room_id, start_id, sequence, grant_revision)


func _try_use_item(peer: int, room_id: Variant, start_id: Variant, sequence: Variant, grant_revision: Variant) -> void:
	if not _synchronizing or _closed or _rules.is_mirror or not is_multiplayer_authority() \
			or not multiplayer.is_server() or not _rules.has_started \
			or not room_id is int or room_id != _room_id or not start_id is int or start_id != _start_id:
		return
	var kart: Kart = _racers.get(peer)
	if peer <= 0 or not is_instance_valid(kart) or not kart.is_inside_tree() \
			or (peer != HOST_ID and peer not in multiplayer.get_peers()) or _rules.is_racer_finished(kart):
		return
	var now := Time.get_ticks_msec()
	if not _use_inputs.has(peer):
		_use_inputs[peer] = RaceInput.new(now, USE_BURST)
	var input := _use_inputs[peer]
	var allowed := input.allow_message(now, USE_MESSAGES_PER_SECOND, USE_BURST)
	# Uma sequência recebida não pode ser reaproveitada após o limite ser reposto.
	if not input.accept_sequence(sequence) or not allowed:
		return
	if not grant_revision is int or grant_revision <= 0 or grant_revision != kart.inventory.get_grant_revision():
		return
	var id := _item_id(kart)
	if _catalog.has(id) and id in _enabled_item_ids and kart.use_item():
		publish_state()


func _enable_collection() -> void:
	for box in _boxes:
		box.apply_external_state(true, true)


func _on_box_entered(body: Node2D, id: int) -> void:
	if not _synchronizing or _closed or not _rules.has_started or not is_multiplayer_authority():
		return
	var box := _boxes[id]
	var kart := body as Kart
	if not box.is_available() or kart == null or _racers.get(kart.race_id) != kart \
			or _rules.is_racer_finished(kart) or kart.has_item():
		return
	var item := box.pick_item_data()
	if item == null or not _catalog.has(String(item.id)) or not kart.equip_item_data(item):
		return

	# A disponibilidade muda no mesmo callback; desativar o Area2D exige defer.
	box.apply_external_state(false, false)
	box.audio_coleta.play()
	_respawns[id] = box.respawn_time
	set_process(true)
	publish_state()


func _process(delta: float) -> void:
	var changed := false
	for id in _respawns.keys():
		_respawns[id] -= delta
		if _respawns[id] <= 0.0:
			_respawns.erase(id)
			_boxes[id].apply_external_state(true, true)
			changed = true
	if _respawns.is_empty():
		set_process(false)
	if changed:
		publish_state()


## Chamado na chegada de um kart ou após sua remoção do roster.
func remove_racer(kart: Kart) -> void:
	_use_inputs.erase(kart.race_id)
	if kart == _rules.kart:
		_clear_local_use()
	if not _synchronizing or _closed or _rules.is_mirror:
		return
	kart.inventory.clear_slot()
	for racer in _racers.values():
		if not _rules.is_racer_finished(racer):
			publish_state()
			return

	# Os demais pilotos continuam coletando até o último terminar ou sair.
	_closed = true
	_respawns.clear()
	set_process(false)
	for box in _boxes:
		box.apply_external_state(false, false)
	publish_state()


func stop() -> void:
	_synchronizing = false
	_closed = true
	_use_inputs.clear()
	_respawns.clear()
	set_process(false)
	for kart in _racers.values():
		kart.inventory.clear_slot()
	for box in _boxes:
		box.apply_external_state(false, false)
		box.queue_free()
	_boxes.clear()
	_clear_local_use()
	_sequence = 0
	_room_id = 0
	_start_id = 0


func _item_id(kart: Kart) -> String:
	var item := kart.get_equipped_item()
	return String(item.id) if item != null else ""


func _clear_local_use() -> void:
	_local_use_sequence = 0
	_show_local_item("", 0)


func _show_local_item(id: String, grant_revision: int) -> void:
	_local_grant_revision = grant_revision
	if id != _local_item_id:
		_local_item_id = id
		local_item_changed.emit(_catalog.get(id))


@rpc("authority", "call_remote", "reliable")
func _receive_state(room_id: Variant, start_id: Variant, sequence: Variant, boxes: Variant,
		item_id: Variant, grant_revision: Variant) -> void:
	if not _synchronizing or not _rules.is_mirror \
			or not room_id is int or room_id != _room_id or not start_id is int or start_id != _start_id \
			or not sequence is int or sequence <= _sequence \
			or not boxes is PackedByteArray or boxes.size() != _boxes.size() \
			or not item_id is String or (item_id != "" and not _catalog.has(item_id)) \
			or not grant_revision is int or grant_revision < 0 or ((item_id == "") != (grant_revision == 0)):
		return
	for available: int in boxes:
		if available > 1:
			return
	_sequence = sequence
	for id in _boxes.size():
		if _boxes[id].is_available() != bool(boxes[id]):
			_boxes[id].apply_external_state(bool(boxes[id]), false)
	if not _rules.is_finished:
		_show_local_item(item_id, grant_revision)

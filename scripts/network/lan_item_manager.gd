extends Node2D
## Caixas e inventários autoritativos de uma corrida LAN.

signal local_item_changed(item: ItemData)

const BOX_SCENE := preload("res://scenes/itens/item_box.tscn")
const BOX_COUNT := 10 # Mesma quantidade da cena single-player.
const ITEMS := {
	"nitro": preload("res://data/items/nitro.tres"),
	"oil_slick": preload("res://data/items/oil_slick.tres"),
	"raccoon_bag": preload("res://data/items/raccoon_bag.tres"),
	"shiled": preload("res://data/items/shield.tres"), # ID legado do recurso.
}

var _rules: RaceManager
var _racers: Dictionary[int, Kart]
var _room_id := 0
var _start_id := 0
var _synchronizing := false
var _closed := false
var _sequence := 0
var _local_item_id := ""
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
	_rules.race_finished.connect(_show_local_item.bind(""))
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
			_receive_state.rpc_id(peer, _room_id, _start_id, _sequence, boxes, _item_id(_racers[peer]))
	_show_local_item(_item_id(_rules.kart))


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
	if item == null or not ITEMS.has(String(item.id)) or not kart.equip_item_data(item):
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
	_respawns.clear()
	set_process(false)
	for kart in _racers.values():
		kart.inventory.clear_slot()
	for box in _boxes:
		box.apply_external_state(false, false)
		box.queue_free()
	_boxes.clear()
	_show_local_item("")
	_sequence = 0
	_room_id = 0
	_start_id = 0


func _item_id(kart: Kart) -> String:
	var item := kart.get_equipped_item()
	return String(item.id) if item != null else ""


func _show_local_item(id: String) -> void:
	if id != _local_item_id:
		_local_item_id = id
		local_item_changed.emit(ITEMS.get(id))


@rpc("authority", "call_remote", "reliable")
func _receive_state(room_id: Variant, start_id: Variant, sequence: Variant, boxes: Variant, item_id: Variant) -> void:
	if not _synchronizing or not _rules.is_mirror \
			or not room_id is int or room_id != _room_id or not start_id is int or start_id != _start_id \
			or not sequence is int or sequence <= _sequence \
			or not boxes is PackedByteArray or boxes.size() != _boxes.size() \
			or not item_id is String or (item_id != "" and not ITEMS.has(item_id)):
		return
	for available: int in boxes:
		if available > 1:
			return
	_sequence = sequence
	for id in _boxes.size():
		if _boxes[id].is_available() != bool(boxes[id]):
			_boxes[id].apply_external_state(bool(boxes[id]), false)
	_show_local_item("" if _rules.is_finished else item_id)

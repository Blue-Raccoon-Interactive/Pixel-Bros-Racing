extends Node2D
## Caixas, inventários e autorização de uso em uma corrida LAN.

signal local_item_changed(item: ItemData)

const BOX_SCENE := preload("res://scenes/itens/item_box.tscn")
const RaceInput := preload("res://scripts/network/lan_race_input.gd")
const Hazards := preload("res://scripts/network/lan_hazard_manager.gd")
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
var _enabled_item_ids: Array[String] = ["nitro", "shiled", "oil_slick", "raccoon_bag"]
var _hazards: Hazards
var _rules: RaceManager
var _racers: Dictionary[int, Kart]
var _room_id := 0
var _start_id := 0
var _synchronizing := false
var _closed := false
var _sequence := 0
var _local_item_id := ""
var _local_grant_revision := 0
var _latest_local_grant := 0
var _local_use_sequence := 0
var _collection_audio: AudioStreamPlayer
var _use_inputs: Dictionary[int, RaceInput] = {}
var _boxes: Array[ItemBox] = []
var _respawns: Dictionary[int, float] = {}
var _effect_revisions: Dictionary[int, int] = {}
# Estado de apresentação no cliente. As cargas oficiais permanecem no Kart do host.
var _effect_states: Dictionary[int, Dictionary] = {}


func configure(rules: RaceManager, racers: Dictionary[int, Kart], room_id: int, start_id: int,
		overlay: RaccoonHudOverlay) -> bool:
	if rules.track.get_waypoints().size() < 2:
		push_warning("LanItemManager: a pista precisa de pelo menos dois waypoints.")
		return false
	_rules = rules
	_racers = racers
	_room_id = room_id
	_start_id = start_id
	set_process(false)
	_hazards = Hazards.new()
	_hazards.name = "LanHazardManager"
	add_child(_hazards)
	_hazards.configure(rules, racers, _catalog, overlay, room_id, start_id)

	for id in BOX_COUNT:
		var box := BOX_SCENE.instantiate() as ItemBox
		box.name = "Box_%d" % id
		box.externally_managed = true
		add_child(box)
		_boxes.append(box)
		if not _rules.is_mirror:
			box.body_entered.connect(_on_box_entered.bind(id))
	_rules.track.place_item_boxes(_boxes)

	var box_audio := _boxes[0].audio_coleta
	_collection_audio = AudioStreamPlayer.new()
	_collection_audio.name = "CollectionAudio"
	_collection_audio.stream = box_audio.stream
	_collection_audio.bus = box_audio.bus
	_collection_audio.volume_db = box_audio.volume_db
	_collection_audio.pitch_scale = box_audio.pitch_scale
	add_child(_collection_audio)

	if not _rules.is_mirror:
		_rules.race_started.connect(_enable_collection)
		_rules.racer_finished.connect(remove_racer)
	_rules.race_finished.connect(_clear_local_use)
	return true


func begin_sync() -> void:
	_synchronizing = true
	_hazards.begin_sync()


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
	if not _synchronizing or _closed or not _rules.has_started or not _local_racer_active() \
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
	if not _can_simulate_use() \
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
	_use_equipped_item(kart)


func request_ai_use(kart: Kart) -> void:
	if _can_simulate_use() and kart.race_id < 0 and _racers.get(kart.race_id) == kart \
			and not _rules.is_racer_finished(kart):
		_use_equipped_item(kart)


func _can_simulate_use() -> bool:
	return _synchronizing and not _closed and not _rules.is_mirror and is_multiplayer_authority() \
		and multiplayer.is_server() and _rules.has_started


func _use_equipped_item(kart: Kart) -> void:
	var id := _item_id(kart)
	if _catalog.has(id) and id in _enabled_item_ids and kart.use_item():
		publish_state()


func _enable_collection() -> void:
	if not _can_simulate_use():
		return
	for box in _boxes:
		box.apply_external_state(true, true)


func _on_box_entered(body: Node2D, id: int) -> void:
	if not _can_simulate_use() or id < 0 or id >= _boxes.size():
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
	_respawns[id] = box.respawn_time
	set_process(true)
	publish_state()
	if kart == _rules.kart:
		_play_collection.call_deferred()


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
	_hazards.remove_racer(kart)
	_use_inputs.erase(kart.race_id)
	kart.inventory.reset_race_inventory()
	if _rules.is_mirror:
		kart.present_item_effect(Kart.ItemEffectEvent.CLEANUP)
		_effect_states.erase(kart.race_id)
		_effect_revisions.erase(kart.race_id)
	else:
		_disconnect_effects(kart)
		kart.clear_race_effects()
		if _synchronizing and not _closed and _racers.has(kart.race_id):
			_publish_effect(kart, Kart.ItemEffectEvent.CLEANUP)
		else:
			_effect_revisions.erase(kart.race_id)
	if kart == _rules.kart:
		_clear_local_use()
	if not _synchronizing or _closed or _rules.is_mirror:
		return
	for racer in _racers.values():
		if not _rules.is_racer_finished(racer):
			publish_state()
			return

	# Os demais pilotos continuam coletando até o último terminar ou sair.
	_closed = true
	_hazards.close()
	_respawns.clear()
	set_process(false)
	for box in _boxes:
		box.apply_external_state(false, false)
	publish_state()


func stop() -> void:
	if is_instance_valid(_hazards):
		_hazards.stop()
	_synchronizing = false
	_closed = true
	_use_inputs.clear()
	_respawns.clear()
	set_process(false)
	for kart in _racers.values():
		kart.inventory.reset_race_inventory()
		if _rules.is_mirror:
			kart.present_item_effect(Kart.ItemEffectEvent.CLEANUP)
		else:
			_disconnect_effects(kart)
			kart.clear_race_effects()
	_effect_revisions.clear()
	_effect_states.clear()
	for box in _boxes:
		box.apply_external_state(false, false)
		box.queue_free()
	_boxes.clear()
	_clear_local_use()
	_latest_local_grant = 0
	_sequence = 0
	_room_id = 0
	_start_id = 0


func _item_id(kart: Kart) -> String:
	var item := kart.get_equipped_item()
	return String(item.id) if item != null else ""


func _clear_local_use() -> void:
	_local_use_sequence = 0
	if is_instance_valid(_collection_audio):
		_collection_audio.stop()
	_show_local_item("", 0)


func _local_racer_active() -> bool:
	var kart := _rules.kart
	return _racers.get(kart.race_id) == kart and not _rules.is_racer_finished(kart) \
		and _effect_states.get(kart.race_id, {}).get("event") != Kart.ItemEffectEvent.CLEANUP


func _play_collection() -> void:
	if _synchronizing and not _closed and _rules.has_started and _local_racer_active() \
			and is_inside_tree() and multiplayer.has_multiplayer_peer() \
			and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_collection_audio.play()


func _show_local_item(id: String, grant_revision: int) -> void:
	_local_grant_revision = grant_revision
	if id != _local_item_id:
		_local_item_id = id
		local_item_changed.emit(_catalog.get(id))


@rpc("authority", "call_remote", "reliable")
func _receive_state(room_id: Variant, start_id: Variant, sequence: Variant, boxes: Variant,
		item_id: Variant, grant_revision: Variant) -> void:
	if not _synchronizing or _closed or not _rules.is_mirror \
			or not room_id is int or room_id != _room_id or not start_id is int or start_id != _start_id \
			or not sequence is int or sequence <= _sequence \
			or not boxes is PackedByteArray or boxes.size() != _boxes.size() \
			or not item_id is String or (item_id != "" and not _catalog.has(item_id)) \
			or not grant_revision is int or grant_revision < 0 or ((item_id == "") != (grant_revision == 0)):
		return
	for available: int in boxes:
		if available > 1:
			return
	var had_baseline := _sequence != 0
	var unavailable := 0
	var available_again := 0
	for id in _boxes.size():
		if _boxes[id].is_available() != bool(boxes[id]):
			if boxes[id] == 0:
				unavailable += 1
			else:
				available_again += 1
			_boxes[id].apply_external_state(bool(boxes[id]), false)
	_sequence = sequence
	# No v8, cada coleta publica a concessão e a baixa de uma única caixa
	# juntas. O estado inicial, o respawn e os demais updates não têm essa transição.
	if had_baseline and _rules.has_started and _local_racer_active() \
			and _local_grant_revision == 0 and grant_revision > _latest_local_grant \
			and unavailable == 1 and available_again == 0:
		_play_collection.call_deferred()
	_latest_local_grant = maxi(_latest_local_grant, grant_revision)
	if _local_racer_active():
		_show_local_item(item_id, grant_revision)
	# O CLOSE das armadilhas precede o estado final das caixas no canal confiável.
	_closed = _hazards.is_closed()


## A grade completa já foi confirmada por todos. Antes da largada, os efeitos estão inativos.
func publish_initial_effects() -> void:
	_hazards.publish_initial()
	for kart in _racers.values():
		kart.item_effect_presented.connect(_on_item_effect_presented.bind(kart))
		_publish_effect(kart, Kart.ItemEffectEvent.INITIAL)


func _disconnect_effects(kart: Kart) -> void:
	var callback := _on_item_effect_presented.bind(kart)
	if kart.item_effect_presented.is_connected(callback):
		kart.item_effect_presented.disconnect(callback)


func _on_item_effect_presented(event: Kart.ItemEffectEvent, sound: AudioStream, kart: Kart) -> void:
	if _can_simulate_use() and _racers.get(kart.race_id) == kart and not _rules.is_racer_finished(kart):
		_publish_effect(kart, event, sound)


func _publish_effect(kart: Kart, event: Kart.ItemEffectEvent, sound: AudioStream = null) -> void:
	var id := kart.race_id
	var revision: int = _effect_revisions.get(id, 0) + 1
	_effect_revisions[id] = revision
	var nitro := kart.effects.is_boost_active()
	var charges := kart.get_shield_charges()
	var sound_path := sound.resource_path if sound != null else ""
	if not sound_path.begins_with("res://"):
		sound_path = ""
	for peer in multiplayer.get_peers():
		if _racers.has(peer):
			_receive_effect.rpc_id(peer, _room_id, _start_id, id, revision, nitro, charges, event, sound_path)


@rpc("authority", "call_remote", "reliable")
func _receive_effect(room_id: Variant, start_id: Variant, id: Variant, revision: Variant,
		nitro: Variant, charges: Variant, event: Variant, sound_path: Variant) -> void:
	if not _synchronizing or _closed or not _rules.is_mirror or room_id != _room_id or start_id != _start_id \
			or not room_id is int or not start_id is int or not id is int or not _racers.has(id) \
			or not revision is int or revision <= _effect_revisions.get(id, 0) \
			or not nitro is bool or not charges is int or charges < 0 \
			or not event is int or not Kart.ItemEffectEvent.values().has(event) \
			or not sound_path is String or (not sound_path.is_empty() and not sound_path.begins_with("res://")):
		return
	var previous: Dictionary = _effect_states.get(id, {})
	if previous.get("event") == Kart.ItemEffectEvent.CLEANUP \
			or not _valid_effect_event(event, nitro, charges, previous):
		return
	_effect_revisions[id] = revision
	_effect_states[id] = {"nitro": nitro, "charges": charges, "event": event}
	if event == Kart.ItemEffectEvent.CLEANUP and id == _rules.kart.race_id:
		_clear_local_use()
	if event != Kart.ItemEffectEvent.INITIAL:
		var sound: AudioStream
		if not sound_path.is_empty():
			if ResourceLoader.has_cached(sound_path):
				sound = ResourceLoader.get_cached_ref(sound_path) as AudioStream
			elif ResourceLoader.exists(sound_path, "AudioStream"):
				sound = load(sound_path) as AudioStream
		_racers[id].present_item_effect(event, sound)


func _valid_effect_event(event: int, nitro: bool, charges: int, previous: Dictionary) -> bool:
	if previous.is_empty():
		return event == Kart.ItemEffectEvent.INITIAL and not nitro and charges == 0
	var previous_nitro: bool = previous["nitro"]
	var previous_charges: int = previous["charges"]
	match event:
		Kart.ItemEffectEvent.CLEANUP:
			return not nitro and charges == 0
		Kart.ItemEffectEvent.NITRO_STARTED, Kart.ItemEffectEvent.NITRO_ENDED:
			return nitro == (event == Kart.ItemEffectEvent.NITRO_STARTED) \
				and nitro != previous_nitro and charges == previous_charges
		Kart.ItemEffectEvent.SHIELD_ACTIVATED:
			return charges > 0 and nitro == previous_nitro
		Kart.ItemEffectEvent.SHIELD_BLOCKED:
			return charges > 0 and charges in [previous_charges, previous_charges - 1] and nitro == previous_nitro
		Kart.ItemEffectEvent.SHIELD_BROKEN:
			return charges == 0 and previous_charges == 1 and nitro == previous_nitro
		Kart.ItemEffectEvent.SHIELD_EXPIRED, Kart.ItemEffectEvent.SHIELD_CLEARED:
			return charges == 0 and previous_charges > 0 and nitro == previous_nitro
	return false

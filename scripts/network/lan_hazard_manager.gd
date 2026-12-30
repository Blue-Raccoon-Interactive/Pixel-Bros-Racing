extends Node2D
## Entidades da pista e sua apresentação. A corrida fornece a grade e o catálogo.

const RaceInput := preload("res://scripts/network/lan_race_input.gd")
const WORLD_LIMIT := 1000000.0

enum Event { INITIAL, SPAWN, IMPACT, CLOSE }

var _rules: RaceManager
var _racers: Dictionary[int, Kart]
var _catalog: Dictionary
var _overlay: RaccoonHudOverlay
var _room_id: int
var _start_id: int
var _sequence := 0
var _syncing := false
var _closed := false
var _participants: Dictionary[int, bool] = {}
var _hazards: Dictionary[int, Area2D] = {}
var _entities := Node2D.new()


func configure(rules: RaceManager, racers: Dictionary[int, Kart], catalog: Dictionary,
		overlay: RaccoonHudOverlay, room_id: int, start_id: int) -> void:
	_rules = rules
	_racers = racers
	_catalog = catalog
	_overlay = overlay
	_room_id = room_id
	_start_id = start_id
	_entities.name = "TrackEntities"
	add_child(_entities)


func begin_sync() -> void:
	_syncing = true


func publish_initial() -> void:
	# O lobby fecha a grade antes dos ACKs. A corrida começa com a pista vazia.
	_bind_participants()
	_publish(Event.INITIAL, [])


func _bind_participants() -> void:
	for id in _racers:
		_participants[id] = true
		_racers[id].deploy_race_hazard = _spawn


func _is_active_host() -> bool:
	return _syncing and not _closed and _rules.has_started and not _rules.is_mirror \
		and is_multiplayer_authority() and multiplayer.is_server()


func _active_racer(kart: Kart) -> bool:
	return is_instance_valid(kart) and not kart.is_queued_for_deletion() and kart.is_inside_tree() \
		and _racers.get(kart.race_id) == kart and not _rules.is_racer_finished(kart) \
		and (kart.race_id < 0 or kart.race_id == MultiplayerPeer.TARGET_PEER_SERVER \
			or kart.race_id in multiplayer.get_peers())


func _spawn(item: DeployableItemData, position: Vector2, angle: float, owner: Kart) -> bool:
	if not _is_active_host() or not _active_racer(owner) or _sequence >= RaceInput.MAX_SEQUENCE \
			or not _valid_pose(position, angle):
		return false
	var item_id := String(item.id)
	var data := _hazard_data(item_id)
	if data == null or data != item:
		return false
	# A sequência da criação é também o ID único da entidade nesta corrida.
	var id := _sequence + 1
	var hazard := data.create_hazard(_entities, position, angle, owner, _can_hit.bind(id))
	if hazard == null:
		return false
	_hazards[id] = hazard
	hazard.connect(&"impacted", _on_impact.bind(id))
	_publish(Event.SPAWN, [item_id, owner.race_id, hazard.global_position, hazard.global_rotation])
	return true


func _can_hit(hazard: Area2D, kart: Kart, id: int) -> bool:
	return _is_active_host() and _hazards.get(id) == hazard and _active_racer(kart)


func _on_impact(kart: Kart, result: Kart.HazardImpact, position: Vector2, angle: float, id: int) -> void:
	# OilSlick/RaccoonBag travam o consumo antes de aplicar o efeito. O RPC de
	# bloqueio/quebra do escudo já foi publicado no mesmo canal confiável.
	_present_impact(id, kart.race_id, result, position, angle)
	_publish(Event.IMPACT, [id, kart.race_id, result, position, angle])


func _present_impact(id: int, victim: int, result: int, position: Vector2, angle: float) -> void:
	var hazard: Area2D = _hazards[id]
	_hazards.erase(id)
	hazard.hide()
	if hazard is OilSlick:
		hazard.play_splash(_entities, position, angle)
	elif hazard is RaccoonBag and result == Kart.HazardImpact.APPLIED:
		hazard.play_trigger_audio(_entities, position)
		if is_instance_valid(_overlay) and victim == _rules.kart.race_id and not _rules.is_finished:
			_overlay.try_trigger_for_kart(_rules.kart, hazard.item_data, position)
	hazard.queue_free()


func _publish(event: Event, payload: Array) -> void:
	_sequence += 1
	for peer in multiplayer.get_peers():
		if _racers.has(peer):
			_receive_event.rpc_id(peer, _room_id, _start_id, _sequence, event, payload)


@rpc("authority", "call_remote", "reliable")
func _receive_event(room_id: Variant, start_id: Variant, sequence: Variant, event: Variant, payload: Variant) -> void:
	if not _syncing or _closed or not _rules.is_mirror \
			or not room_id is int or room_id != _room_id or not start_id is int or start_id != _start_id \
			or not sequence is int or sequence != _sequence + 1 or sequence > RaceInput.MAX_SEQUENCE \
			or not event is int or not payload is Array:
		return
	if event == Event.INITIAL:
		if _sequence != 0 or not payload.is_empty() or _rules.has_started:
			return
		_bind_participants()
	elif _sequence == 0 or not _rules.has_started:
		return
	else:
		match event:
			Event.SPAWN:
				if not _receive_spawn(sequence, payload):
					return
			Event.IMPACT:
				if not _receive_impact(payload):
					return
			Event.CLOSE:
				if not payload.is_empty():
					return
				_clear()
			_:
				return
	_sequence = sequence


func _receive_spawn(id: int, payload: Array) -> bool:
	if payload.size() != 4 or not payload[0] is String or not payload[1] is int \
			or not _participants.has(payload[1]) or not _valid_pose(payload[2], payload[3]):
		return false
	var data := _hazard_data(payload[0])
	if data == null:
		return false
	var hazard := data.create_hazard(_entities, payload[2], payload[3], null, Callable(), true)
	if hazard == null:
		return false
	hazard.set("owner_race_id", payload[1])
	_hazards[id] = hazard
	return true


func _receive_impact(payload: Array) -> bool:
	if payload.size() != 5 or not payload[0] is int or not _hazards.has(payload[0]) \
			or not payload[1] is int or not _participants.has(payload[1]) \
			or not payload[2] is int or payload[2] not in [Kart.HazardImpact.APPLIED, Kart.HazardImpact.BLOCKED] \
			or not _valid_pose(payload[3], payload[4]):
		return false
	_present_impact(payload[0], payload[1], payload[2], payload[3], payload[4])
	return true


func _hazard_data(id: String) -> DeployableItemData:
	if id in ["oil_slick", "raccoon_bag"]:
		return _catalog.get(id) as DeployableItemData
	return null


func _valid_pose(position: Variant, angle: Variant) -> bool:
	return position is Vector2 and position.is_finite() and absf(position.x) <= WORLD_LIMIT \
		and absf(position.y) <= WORLD_LIMIT and angle is float and is_finite(angle) and absf(angle) <= PI + 0.001


func remove_racer(kart: Kart) -> void:
	kart.deploy_race_hazard = Callable()
	# A identidade permanece válida em eventos de entidades já lançadas.
	if is_instance_valid(_overlay) and kart == _rules.kart:
		_overlay.dismiss_for_kart(kart)


func close() -> void:
	if _is_active_host():
		_publish(Event.CLOSE, [])
	_clear()


func is_closed() -> bool:
	return _closed


func stop() -> void:
	_clear()
	_syncing = false
	_sequence = 0
	_room_id = 0
	_start_id = 0


func _clear() -> void:
	if _closed:
		return
	_closed = true
	for kart in _racers.values():
		remove_racer(kart)
	_hazards.clear()
	_participants.clear()
	_entities.hide()
	_entities.process_mode = Node.PROCESS_MODE_DISABLED
	_entities.queue_free()

class_name RaceManager
extends Node

const COUNTDOWN_BEEP: AudioStream = preload("res://sound/sfx/race/largada_beep_contagem.wav")
const GO_BEEP: AudioStream = preload("res://sound/sfx/race/largada_go.wav")

var _start_audio: AudioStreamPlayer
var _feedback := preload("res://scripts/race/race_feedback.gd").new()

## Contagem regressiva mudou. Texto vazio = esconder.
signal countdown_changed(text: String)
## Largada liberada (kart pode andar).
signal race_started
## Volta atual do kart do jogador mudou.
signal lap_changed(current_lap: int, total_laps: int)
## Qualquer kart fechou uma volta.
signal lap_completed(kart: Node2D, lap: int)
## Colocação atual do jogador mudou (1 = 1º lugar).
signal placement_changed(rank: int, total_racers: int)
## O kart do jogador terminou a corrida.
signal race_finished
## Um kart terminou na simulação autoritativa.
signal racer_finished(racer: Kart)
## Abre a tela de classificação final assim que o jogador cruza a linha na última volta.
signal finish_results_opened(finished_karts: Array[Kart])
## Atualiza a tela de classificação conforme outros karts vão cruzando a linha final.
signal finish_results_updated(finished_karts: Array[Kart])
## Waypoints da pista localizados na inicialização da corrida.
signal track_waypoints_ready(waypoints: TrackWaypoints)
## Estado do item de um kart mudou (equipou = ItemData, usou/limpou = null).
signal item_state_changed(kart: Node2D, item: ItemData)

## Voltas da corrida. Se houver uma pista, o valor vem dela.
@export var total_laps: int = 3

@export_group("Referências")
## Kart do jogador.
@export var kart: Kart
## Pista da corrida. Se definida, checkpoints, largada e voltas vêm dela.
@export var track: RaceTrack
## Usado só quando NÃO há pista: checkpoints na ordem da corrida.
@export var checkpoints: Array[Area2D] = []

## LAN usa IDs de rede e início explícito; os valores padrão preservam o single-player.
var is_mirror := false
var auto_begin := true
var place_karts_at_start := true
var uses_network_ids := false

var is_finished: bool = false
var has_started := false
var _initialized := false
var _countdown_running := false
var _stopped := false
var _last_player_total := -1
var _last_player_lap := -1
var _withdrawn_ids: Dictionary = {}
var _mirror_order: Array[int] = []

# Quantos checkpoints cada kart já passou, na ordem correta.
# Chave: ID estável de rede na LAN; ID da instância apenas no single-player.
# O checkpoint 1 é a linha de largada: passar por ele de novo fecha uma volta.
var _progress_by_kart: Dictionary = {}

# Karts extras (IA), registrados pela cena da corrida.
var _extra_karts: Array[Kart] = []

var _last_player_rank: int = -1

# Ordem de chegada dos karts que já completaram todas as voltas.
var _finished_karts: Array[Kart] = []


## Registra um kart extra (IA): ele larga junto e conta checkpoints e voltas.
func register_kart(extra: Kart) -> void:
	if extra == null or _extra_karts.has(extra):
		return
	_extra_karts.append(extra)
	_connect_item_signals(extra)
	# Na LAN a IA completa a grade depois da inicialização dos pilotos humanos.
	if _initialized:
		extra.effects.start_visuals(extra, is_mirror)


## Conecta os sinais de item de um kart ao RaceManager (para repassar ao HUD).
## Atenção: Callable.bind() acrescenta o kart como ÚLTIMO argumento, por isso
## os handlers recebem (item_type, kart) e não (kart, item_type).
func _connect_item_signals(kart: Kart) -> void:
	if kart == null:
		return
	var equipped_cb := Callable(self, "_on_kart_item_equipped").bind(kart)
	var used_cb := Callable(self, "_on_kart_item_used").bind(kart)
	if not kart.is_connected("item_equipped", equipped_cb):
		kart.connect("item_equipped", equipped_cb)
	if not kart.is_connected("item_used", used_cb):
		kart.connect("item_used", used_cb)


## Retorna o tipo de item equipado por um kart (vazio se nenhum).
func get_kart_item(kart: Kart) -> ItemData:
	if kart == null:
		return null
	return kart.get_equipped_item()


func _on_kart_item_equipped(item: ItemData, kart: Kart) -> void:
	item_state_changed.emit(kart, item)


func _on_kart_item_used(_item: ItemData, kart: Kart) -> void:
	item_state_changed.emit(kart, null)


# Inclui os registros de chegada de pilotos desconectados até o fim da sessão.
func _known_karts() -> Array[Kart]:
	var result: Array[Kart] = []
	if is_instance_valid(kart):
		result.append(kart)
	for extra in _extra_karts:
		if is_instance_valid(extra):
			result.append(extra)
	return result


func _all_karts() -> Array[Kart]:
	var result: Array[Kart] = []
	for racer in _known_karts():
		if not _withdrawn_ids.has(_racer_id(racer)) or _finished_karts.has(racer):
			result.append(racer)
	return result


## Participantes da corrida, incluindo chegadas preservadas após desconexão.
func get_racers() -> Array[Kart]:
	return _all_karts()


func _racer_id(racer: Kart) -> int:
	return racer.race_id if uses_network_ids else racer.get_instance_id()


func get_finished_karts() -> Array[Kart]:
	return _finished_karts.duplicate()


func is_racer_finished(racer: Kart) -> bool:
	return _finished_karts.has(racer)


func get_current_lap(racer: Kart) -> int:
	if checkpoints.is_empty() or racer == null:
		return 1
	var progress: int = _progress_by_kart.get(_racer_id(racer), 0)
	return mini(1 + floori(float(maxi(progress - 1, 0)) / checkpoints.size()), total_laps)


## Pilotos que saíram sem terminar deixam a classificação. Quem já terminou
## conserva sua posição; o LanRace guarda o nó oculto como registro até sair da cena.
func remove_racer(id: int) -> void:
	if _withdrawn_ids.has(id):
		return
	_withdrawn_ids[id] = true
	if not is_mirror:
		for racer in _finished_karts:
			if _racer_id(racer) == id:
				return
		_progress_by_kart.erase(id)
		_update_local_placement()
		if is_finished:
			finish_results_updated.emit(get_finished_karts())


func _ready() -> void:
	add_child(_feedback)
	race_started.connect(_feedback.start)
	placement_changed.connect(_feedback.placement)
	race_finished.connect(_feedback.stop)
	_start_audio = AudioStreamPlayer.new()
	_start_audio.bus = "SFX"
	add_child(_start_audio)

	# No single-player, aguarda Race configurar pista, karts e HUD.
	if auto_begin:
		_initialize_and_begin.call_deferred()


func _initialize_and_begin() -> void:
	if initialize_race():
		begin_race()


## Na LAN, chamado sincronicamente antes do ACK de carregamento.
func initialize_race() -> bool:
	if _initialized:
		return true
	_setup_from_track()
	if checkpoints.is_empty() or total_laps < 1:
		push_error("RaceManager: pista sem checkpoints ou voltas válidas.")
		return false
	for checkpoint in checkpoints:
		if checkpoint == null or not checkpoint.has_signal("checkpoint_passed"):
			push_error("RaceManager: checkpoint inválido.")
			return false
	if not is_mirror:
		_connect_checkpoints()
	else:
		for checkpoint in checkpoints:
			checkpoint.monitoring = false
	if kart != null:
		_connect_item_signals(kart)
	_initialized = true
	for racer in _all_karts():
		racer.effects.start_visuals(racer, is_mirror)
	_set_kart_active(false)
	_update_local_lap()
	if not is_mirror:
		_update_local_placement()
	return true


func _process(_delta: float) -> void:
	if not _initialized or _stopped or is_mirror:
		return
	_update_local_placement()


func _update_local_placement() -> void:
	if kart == null or checkpoints.is_empty():
		return
	var racers := get_standings()
	var rank := racers.find(kart) + 1
	if rank > 0 and (rank != _last_player_rank or racers.size() != _last_player_total):
		_last_player_rank = rank
		_last_player_total = racers.size()
		placement_changed.emit(rank, racers.size())


func _update_local_lap() -> void:
	var lap := get_current_lap(kart)
	if lap != _last_player_lap:
		_last_player_lap = lap
		lap_changed.emit(lap, total_laps)


## Retorna a colocação de um kart (1 = 1º, 2 = 2º...).
func get_kart_placement(target: Kart, racers: Array[Kart] = []) -> int:
	if target == null:
		return 1
	var standings := get_standings(racers)
	var idx := standings.find(target)
	return idx + 1 if idx != -1 else standings.size()


## Retorna a lista de karts ordenada do 1º para o último lugar.
func get_standings(racers: Array[Kart] = []) -> Array[Kart]:
	if is_mirror and not _mirror_order.is_empty():
		# Mantém a última classificação autoritativa até a nova revisão chegar.
		# A saída de um peer não apaga sua chegada que ainda pode estar em trânsito.
		var known := racers if not racers.is_empty() else _known_karts()
		var ordered: Array[Kart] = []
		for id in _mirror_order:
			for racer in known:
				if _racer_id(racer) == id:
					ordered.append(racer)
					break
		return ordered
	var base: Array[Kart] = racers if not racers.is_empty() else _all_karts()
	var sorted: Array[Kart] = base.duplicate()
	if not is_mirror:
		sorted.sort_custom(_compare_racers)
	return sorted


func _compare_racers(a: Kart, b: Kart) -> bool:
	var fin_a: int = _finished_karts.find(a)
	var fin_b: int = _finished_karts.find(b)

	# Quem já terminou a corrida vem sempre antes de quem ainda está correndo,
	# respeitando a ordem exata de chegada.
	if fin_a != -1 or fin_b != -1:
		if fin_a == -1:
			return false
		if fin_b == -1:
			return true
		return fin_a < fin_b

	var prog_a: int = _progress_by_kart.get(_racer_id(a), 0)
	var prog_b: int = _progress_by_kart.get(_racer_id(b), 0)

	if prog_a != prog_b:
		return prog_a > prog_b

	var next_cp_a: Area2D = checkpoints[prog_a % checkpoints.size()]
	var next_cp_b: Area2D = checkpoints[prog_b % checkpoints.size()]

	if next_cp_a == null or next_cp_b == null:
		return false

	var dist_a: float = a.global_position.distance_to(next_cp_a.global_position)
	var dist_b: float = b.global_position.distance_to(next_cp_b.global_position)

	if uses_network_ids and dist_a == dist_b:
		return _racer_id(a) < _racer_id(b)
	return dist_a < dist_b


func _setup_from_track() -> void:
	if track == null:
		return

	total_laps = track.laps
	countdown_changed.connect(track.countdown_changed.emit)
	checkpoints = track.get_checkpoints()

	var waypoints := _find_track_waypoints(track)
	if waypoints != null:
		track_waypoints_ready.emit(waypoints)

	if place_karts_at_start:
		_place_karts_at_start()


func _find_track_waypoints(root: Node) -> TrackWaypoints:
	if root == null:
		return null
	if root is TrackWaypoints:
		return root as TrackWaypoints

	for child in root.get_children():
		var found := _find_track_waypoints(child)
		if found != null:
			return found

	return null


# Cada kart vai para um marcador de largada, na ordem. Se houver mais karts
# do que marcadores, os que sobram ficam em fila atrás do último marcador.
func _place_karts_at_start() -> void:
	var starts: Array[Marker2D] = track.get_start_positions()
	var karts: Array[Kart] = _all_karts()
	if karts.is_empty() or starts.is_empty():
		push_warning("RaceManager: a pista não tem posição de largada ou faltam karts.")
		return

	for i in karts.size():
		var marker: Marker2D = starts[mini(i, starts.size() - 1)]
		var rows_behind: int = maxi(0, i - (starts.size() - 1))
		var behind: Vector2 = Vector2.DOWN.rotated(marker.global_rotation) * 160.0 * rows_behind
		karts[i].global_position = marker.global_position + behind
		karts[i].global_rotation = marker.global_rotation
		karts[i].velocity = Vector2.ZERO


## Somente a autoridade inicia a contagem; os clientes reproduzem os passos.
func begin_race() -> void:
	if is_mirror or not _initialized or _countdown_running or has_started or _stopped:
		return
	_countdown_running = true
	_set_kart_active(false)
	for step: String in ["3", "2", "1", "VAI!", ""]:
		if _stopped or not is_inside_tree():
			return
		_apply_countdown(step)
		if not step.is_empty():
			await get_tree().create_timer(1.0, false).timeout
	_countdown_running = false


func mirror_countdown(step: String) -> void:
	if is_mirror and _initialized and not _stopped:
		_apply_countdown(step)


func _apply_countdown(step: String) -> void:
	countdown_changed.emit(step)
	if step == "VAI!":
		_play_start_sound(GO_BEEP)
		has_started = true
		_set_kart_active(true)
		race_started.emit()
	elif not step.is_empty():
		_play_start_sound(COUNTDOWN_BEEP)


func stop_race() -> void:
	_feedback.stop()
	_stopped = true
	for racer in _known_karts():
		if racer.effects.trails != null:
			racer.effects.trails.reset()
			racer.effects.trails.set_process(false)
	_set_kart_active(false)
	set_process(false)
	if is_instance_valid(_start_audio):
		_start_audio.stop()


func _play_start_sound(sound: AudioStream) -> void:
	_start_audio.stream = sound
	_start_audio.play()


func _set_kart_active(active: bool) -> void:
	if is_mirror:
		return
	for racer in _all_karts():
		racer.set_physics_process(active and not _finished_karts.has(racer))


func _connect_checkpoints() -> void:
	if checkpoints.is_empty():
		push_error("RaceManager: nenhum checkpoint foi configurado!")
		return

	# A ordem da corrida é a ordem da lista (na pista: a ordem na árvore).
	for checkpoint in checkpoints:
		if checkpoint == null:
			push_error("RaceManager: existe uma referência de checkpoint vazia!")
			return

		if not checkpoint.has_signal("checkpoint_passed"):
			push_error("RaceManager: um checkpoint não possui o sinal checkpoint_passed!")
			return

	# Conecta só depois de validar todos.
	for checkpoint in checkpoints:
		if not checkpoint.is_connected("checkpoint_passed", _on_checkpoint_passed):
			checkpoint.connect("checkpoint_passed", _on_checkpoint_passed)

	print("RaceManager: %d checkpoints conectados!" % checkpoints.size())


func _on_checkpoint_passed(checkpoint: Area2D, passed_kart: Node2D) -> void:
	if _stopped or is_mirror or not _initialized or checkpoints.is_empty() or not passed_kart is Kart:
		return
	if uses_network_ids and not has_started:
		return

	var racer: Kart = passed_kart as Kart
	if not _all_karts().has(racer) or _finished_karts.has(racer) or _withdrawn_ids.has(_racer_id(racer)):
		return

	# Ordem do checkpoint = posição dele na lista, começando em 1.
	var checkpoint_order: int = checkpoints.find(checkpoint) + 1
	if checkpoint_order == 0:
		return

	var kart_id: int = _racer_id(racer)
	var progress: int = _progress_by_kart.get(kart_id, 0)
	var expected: int = progress % checkpoints.size() + 1

	# Ignora checkpoints atravessados fora da sequência.
	if checkpoint_order != expected:
		return

	progress += 1
	_progress_by_kart[kart_id] = progress

	# Voltas fechadas = quantas vezes a sequência completa já foi cruzada
	# e a linha de largada (checkpoint 1) foi atravessada de novo.
	var laps_done: int = floori(float(progress - 1) / checkpoints.size())

	if checkpoint_order == 1 and laps_done > 0:
		lap_completed.emit(racer, laps_done)

	var completed_race: bool = checkpoint_order == 1 and laps_done >= total_laps
	if completed_race:
		_finished_karts.append(racer)
		# Na LAN, quem terminou não pode bloquear os que ainda estão correndo.
		if uses_network_ids:
			racer.set_controls(0.0, 0.0)
			racer.velocity = Vector2.ZERO
			racer.set_physics_process(false)
			racer.engine_audio.stop()
			racer.brake_audio.stop()
			racer.set_deferred("collision_layer", 0)
			racer.set_deferred("collision_mask", 0)
		racer_finished.emit(racer)
		_update_local_lap()
		_update_local_placement()
		_publish_local_finish(true)
		return

	if racer == kart and not is_finished:
		_update_local_lap()


func _publish_local_finish(results_changed: bool) -> void:
	if kart == null:
		return
	if not is_finished and _finished_karts.has(kart):
		is_finished = true
		race_finished.emit()
		if _finished_karts.front() == kart:
			_feedback.celebrate()
		finish_results_opened.emit(get_finished_karts())
	elif is_finished and results_changed:
		finish_results_updated.emit(get_finished_karts())


## Estado autoritativo. Nenhuma referência a Node ou instance_id é serializada.
func get_network_state() -> Dictionary:
	var standing: Array[int] = []
	var progress := {}
	var finished: Array[int] = []
	for racer in get_standings():
		var id := _racer_id(racer)
		standing.append(id)
		progress[id] = _progress_by_kart.get(id, 0)
	for racer in _finished_karts:
		finished.append(_racer_id(racer))
	return {"standing": standing, "progress": progress, "finished": finished}


## Valida o snapshot inteiro antes de aplicá-lo. Reordenação jamais vem do cliente.
func apply_network_state(state: Dictionary) -> bool:
	if not is_mirror or not _initialized or _stopped:
		return false
	var standing: Variant = state.get("standing")
	var progress: Variant = state.get("progress")
	var finished: Variant = state.get("finished")
	if not standing is Array or not progress is Dictionary or not finished is Array:
		return false
	var known := {}
	for racer in _known_karts():
		known[_racer_id(racer)] = racer
	if standing.size() > known.size() or finished.size() > standing.size() or progress.size() != standing.size():
		return false
	var seen := {}
	var finish_progress := total_laps * checkpoints.size() + 1
	for i in standing.size():
		var id: Variant = standing[i]
		if not id is int or not known.has(id) or seen.has(id):
			return false
		seen[id] = true
		var value: Variant = progress.get(id)
		if not value is int or value < 0 or value > finish_progress:
			return false
		if i < finished.size():
			if finished[i] != id or value != finish_progress:
				return false
		elif value == finish_progress or _withdrawn_ids.has(id):
			return false
	# Todos os pilotos ainda conectados devem fazer parte da classificação.
	for id in known:
		if not _withdrawn_ids.has(id) and not seen.has(id):
			return false

	var new_finished: Array[Kart] = []
	for id in finished:
		new_finished.append(known[id])
	if not _finished_karts.is_empty() and new_finished.slice(0, _finished_karts.size()) != _finished_karts:
		return false
	var changed: bool = _mirror_order != standing or _finished_karts != new_finished
	_mirror_order.assign(standing)
	_progress_by_kart = progress.duplicate()
	_finished_karts = new_finished
	for racer in _finished_karts:
		racer.engine_audio.stop()
		racer.brake_audio.stop()
	_update_local_lap()
	_update_local_placement()
	_publish_local_finish(changed)
	return true

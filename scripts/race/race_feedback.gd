extends CanvasLayer
## Apenas sinais de classificação do RaceManager (inclusive no espelho LAN).
const PASS_SOUND := preload("res://sound/sfx/menu/menu_select.wav")
const CONFIRM_TIME := 0.40
const PASS_INTERVAL := 1.2
var _sound := AudioStreamPlayer.new()
var _rank := 0
var _total := 0
var _candidate := 0
var _remaining := 0.0
var _cooldown := 0.0
var _running := false


func _ready() -> void:
	layer = 9
	_sound.stream = PASS_SOUND
	_sound.bus = &"SFX"
	_sound.pitch_scale = 1.45
	_sound.volume_db = -5
	add_child(_sound)
	set_process(false)


func start() -> void:
	_running = true
	set_process(true)


func placement(rank: int, total: int) -> void:
	if not _running or total != _total or _rank == 0:
		_rank = rank
		_total = total
		_candidate = 0
		return
	_candidate = rank if rank != _rank else 0
	_remaining = CONFIRM_TIME


func _process(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	if _candidate == 0:
		return
	_remaining -= delta
	if _remaining > 0.0:
		return
	# Confirma também as perdas para não premiar oscilações na mesma posição.
	if _candidate < _rank and _cooldown <= 0.0:
		_sound.play()
		_cooldown = PASS_INTERVAL
	_rank = _candidate
	_candidate = 0


func stop() -> void:
	_running = false
	set_process(false)
	_sound.stop()
	_candidate = 0
	_cooldown = 0.0

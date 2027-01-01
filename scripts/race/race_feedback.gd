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
var _confetti: Array[CPUParticles2D] = []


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
	for burst in _confetti:
		burst.queue_free()
	_confetti.clear()
	_running = false
	set_process(false)
	_sound.stop()
	_candidate = 0
	_cooldown = 0.0


func celebrate() -> void:
	if not _confetti.is_empty():
		return
	var size := get_viewport().get_visible_rect().size
	var colors := Gradient.new()
	colors.colors = PackedColorArray([Color("ffce38"), Color("ff5364"), Color("40f3cb"), Color.WHITE])
	colors.offsets = PackedFloat32Array([0.0, 0.25, 0.5, 0.75])
	colors.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	for side in [-1, 1]:
		var burst := CPUParticles2D.new()
		burst.emitting = false
		burst.one_shot = true
		burst.amount = 48
		burst.lifetime = 2.0
		burst.explosiveness = 0.88
		burst.position = Vector2(0 if side == 1 else size.x, size.y * 0.85)
		burst.direction = Vector2(side * 0.48, -1)
		burst.spread = 24
		burst.initial_velocity_min = size.y * 1.25
		burst.initial_velocity_max = size.y * 1.78
		burst.gravity = Vector2(0, size.y * 1.55)
		burst.angular_velocity_min = -540
		burst.angular_velocity_max = 540
		burst.scale_amount_min = 4
		burst.scale_amount_max = 8
		burst.color_initial_ramp = colors
		add_child(burst)
		_confetti.append(burst)
		burst.emitting = true

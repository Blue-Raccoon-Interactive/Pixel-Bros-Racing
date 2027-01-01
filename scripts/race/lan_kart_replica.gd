extends RefCounted
## Reproduz estados do host em ordem, atrasados pelo buffer de apresentação.

const MAX_SAMPLES := 32
const STATE_SIZE := 10
var _last_impact := 0

var _kart: Kart
var _buffer_usec: int
var _samples: Array[Dictionary] = []
var _render_time := 0


func _init(kart: Kart, buffer_ms: int) -> void:
	_kart = kart
	_buffer_usec = buffer_ms * 1000


func push(host_time: int, arrival_time: int, state: PackedFloat32Array) -> void:
	_samples.append({"time": host_time, "offset": arrival_time - host_time, "state": state})
	if _samples.size() > MAX_SAMPLES:
		_samples.pop_front()


func render(now: int, delta: float) -> void:
	if _samples.is_empty():
		return
	# A menor diferença recente entre os relógios reduz o efeito de pacotes atrasados.
	var offset: int = _samples[0].offset
	for sample: Dictionary in _samples:
		offset = mini(offset, sample.offset)
	var latest: int = _samples.back().time
	_render_time = clampi(now - offset - _buffer_usec, _render_time, latest)
	if _render_time < _samples[0].time:
		return
	while _samples.size() >= 2 and _samples[1].time <= _render_time:
		_samples.pop_front()
	var a: PackedFloat32Array = _samples[0].state
	var b := a
	var weight := 0.0
	if _samples.size() >= 2:
		b = _samples[1].state
		weight = inverse_lerp(_samples[0].time, _samples[1].time, _render_time)
	_kart.global_position = Vector2(a[0], a[1]).lerp(Vector2(b[0], b[1]), weight)
	_kart.global_rotation = lerp_angle(a[2], b[2], weight)
	_kart.velocity = Vector2(a[3], a[4]).lerp(Vector2(b[3], b[4]), weight)
	_kart.set_controls(a[5], a[6])
	var trails := _kart.effects.trails
	trails.grass = a[7] == 1.0
	# Só o ID muda em uma nova batida. A interpolação não repete o evento.
	if int(a[8]) != _last_impact:
		_last_impact = int(a[8])
		var normal := Vector2.from_angle(a[9])
		trails.impact(_kart.global_position - normal * 15.0, normal)
	var forward := Vector2.UP.rotated(_kart.rotation)
	_kart.presentation.update_all(_kart, delta, forward, Vector2.RIGHT.rotated(_kart.rotation))


static func valid_state(value: Variant) -> bool:
	if not value is PackedFloat32Array or value.size() != STATE_SIZE:
		return false
	for number: float in value:
		if not is_finite(number) or absf(number) > 1000000.0:
			return false
	return absf(value[2]) <= PI + 0.001 and absf(value[5]) <= 1.0 and absf(value[6]) <= 1.0 \
		and value[7] in [0.0, 1.0] and value[8] == floorf(value[8]) \
		and value[8] >= 0 and value[8] < 65536 and absf(value[9]) <= PI + 0.001

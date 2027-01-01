extends Node2D
## Coordenadas de mundo para que a trilha não gire junto com o kart.

enum Kind { DUST, LEAF, STREAK, SPARK }
const LIMIT := 32

class Speck:
	var point: Vector2
	var motion: Vector2
	var life: float
	var duration: float
	var kind: Kind
	var color: Color

var _kart: Kart
var _bits: Array[Speck] = []
var _rng := RandomNumberGenerator.new()
var _interval := 0.0
var _stopped := true
var turbo := false
var replica := false
var grass := false
var impact_id := 0
var impact_angle := 0.0
var _camera: Camera2D
var _shake := 0.0
var _base_offset := Vector2.ZERO
const SHAKE_DURATION := 0.16


func _init(kart: Kart) -> void:
	_kart = kart
	top_level = true
	z_index = 4


func _emit(kind: Kind, origin: Vector2, direction: Vector2, duration: float, color: Color) -> void:
	if _bits.size() >= LIMIT:
		return
	var bit := Speck.new()
	bit.kind = kind
	bit.point = origin
	bit.motion = direction
	bit.life = duration
	bit.duration = duration
	bit.color = color
	_bits.append(bit)


func impact(point: Vector2, normal: Vector2) -> void:
	impact_id = (impact_id + 1) % 65536
	impact_angle = normal.angle()
	for i in 10:
		var velocity := normal.rotated(_rng.randf_range(-1.45, 1.45)) * _rng.randf_range(48, 115)
		_emit(Kind.SPARK, point, velocity, _rng.randf_range(0.12, 0.26), Color("ffb132"))
	var camera := _kart.get_node_or_null("Camera2D") as Camera2D
	if camera != null and camera.is_current() and get_node("/root/GameState").settings.camera_shake:
		_camera = camera
		_base_offset = camera.offset
		_shake = SHAKE_DURATION


func _step_shake(delta: float) -> void:
	if _shake <= 0.0 or not is_instance_valid(_camera):
		return
	_shake = maxf(0.0, _shake - delta)
	if not get_node("/root/GameState").settings.camera_shake or not _camera.is_current():
		_shake = 0.0
	var t := _shake / SHAKE_DURATION
	_camera.offset = _base_offset + Vector2(sin(t * 23), cos(t * 17)) * (2.8 * t * t)


func reset() -> void:
	_step_shake(SHAKE_DURATION)
	_bits.clear()
	_stopped = true
	_interval = 0.0
	turbo = false
	queue_redraw()


func _process(delta: float) -> void:
	_step_shake(delta)
	var dirty := not _bits.is_empty()
	for i in range(_bits.size() - 1, -1, -1):
		var bit := _bits[i]
		bit.life -= delta
		if bit.life <= 0.0:
			_bits.remove_at(i)
		else:
			bit.point += bit.motion * delta
	_interval = maxf(0.0, _interval - delta)
	var speed := _kart.velocity.length()
	if speed < 8.0:
		_stopped = true
	elif speed > 38.0:
		var launch := _stopped and _kart.throttle_input > 0.0
		_stopped = false
		if launch or _interval <= 0.0:
			var on_grass := grass if replica else _kart.get_surface_name() == &"grass"
			if launch or on_grass or turbo:
				_trail(launch, on_grass)
				_interval = 0.05 if turbo else 0.08
	if dirty or not _bits.is_empty():
		queue_redraw()


func _trail(launch: bool, on_grass: bool) -> void:
	var back := _kart.global_transform.y.normalized()
	var right := _kart.global_transform.x.normalized()
	for side: float in [-1.0, 1.0]:
		var wheel := _kart.drift_marks.rear_wheel_position(side > 0)
		if launch:
			for i in 5:
				var drift := back.rotated(_rng.randf_range(-1.1, 1.1)) * _rng.randf_range(18, 65)
				_emit(Kind.DUST, wheel, drift, _rng.randf_range(0.24, 0.42), Color("e7c69a"))
		if on_grass:
			var scatter := back.rotated(side * _rng.randf_range(-1.0, 0.1)) * 60.0
			_emit(Kind.LEAF, wheel, scatter, 0.38, Color("ceef54") if _rng.randf() > 0.5 else Color("6ace45"))
		if turbo:
			var start := wheel + right * (side * _rng.randf_range(6, 12))
			_emit(Kind.STREAK, start, back * 115.0, 0.16, Color("81faff"))


func _draw() -> void:
	for bit in _bits:
		var left := bit.life / bit.duration
		var p := bit.point.round()
		var tint := bit.color
		tint.a = minf(1.0, left * 2.0)
		match bit.kind:
			Kind.DUST:
				var radius := roundf(2.0 + 4.0 * (1.0 - left))
				tint.a *= left * 0.8
				draw_rect(Rect2(p - Vector2(radius, radius - 1), Vector2(radius * 2, radius * 2 - 2)), tint)
				draw_rect(Rect2(p - Vector2(radius - 1, radius), Vector2(radius * 2 - 2, 1)), tint.lightened(0.25))
			Kind.LEAF:
				var axis := Vector2.RIGHT.rotated(left * 9.0)
				draw_line(p - axis * 3, p + axis * 3, tint.darkened(0.35), 3.0)
				draw_line(p - axis * 2, p + axis, tint, 2.0)
			Kind.STREAK, Kind.SPARK:
				var tip := p + bit.motion * (left * 0.10)
				draw_line(p, tip, tint, 2.0)
				draw_line(p, p.lerp(tip, 0.45), Color(1, 1, 1, tint.a), 1.0)

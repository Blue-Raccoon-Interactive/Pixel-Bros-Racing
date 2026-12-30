extends RefCounted
## Sequência e limite de frequência de uma fonte de comandos, mantidos no host.

const MAX_SEQUENCE := 0x7fffffff

var sequence := 0
var _controls := Vector2.ZERO
var _received_at := 0
var _tokens: float
var _refilled_at: int


func _init(now: int, burst: int) -> void:
	_tokens = float(burst)
	_refilled_at = now


func allow_message(now: int, messages_per_second: float, burst: int) -> bool:
	_tokens = minf(burst, _tokens + (now - _refilled_at) * messages_per_second / 1000.0)
	_refilled_at = now
	if _tokens < 1.0:
		return false
	_tokens -= 1.0
	return true


func accept(next_sequence: Variant, steering: Variant, throttle: Variant, now: int) -> void:
	if not valid_axis(steering) or not valid_axis(throttle) or not accept_sequence(next_sequence):
		return
	_controls = Vector2(steering, throttle)
	_received_at = now


func accept_sequence(next_sequence: Variant) -> bool:
	if not next_sequence is int or next_sequence <= sequence or next_sequence > MAX_SEQUENCE:
		return false
	sequence = next_sequence
	return true


func controls(now: int, expiry_ms: int) -> Vector2:
	return _controls if now - _received_at < expiry_ms else Vector2.ZERO


static func valid_axis(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value)) and absf(float(value)) <= 1.0

class_name KartDriftMarks
extends Node

const DEFAULT_WHEEL_ANCHORS_PATH := "res://assets/effects/drift/kart_wheel_anchors.tres"
const DEFAULT_DRIFT_MARKS_SCENE_PATH := "res://scenes/effects/drift_marks.tscn"

@export var drift_detector: DriftDetector
@export var wheel_anchors: KartWheelAnchors
@export var rear_wheel_left: Vector2 = Vector2(-11.0, 11.0)
@export var rear_wheel_right: Vector2 = Vector2(11.0, 11.0)
@export_range(1.0, 64.0, 0.5) var drift_mark_spacing: float = 8.0
@export var default_surface: StringName = &"asphalt"
@export var drift_marks_scene: PackedScene

var _drift_marks: DriftMarks
var _drift_detector: DriftDetector
var _rear_wheels: Array[Marker2D] = []
var _last_positions: Dictionary = {}


func setup(kart: Kart) -> void:
	_drift_detector = drift_detector if drift_detector != null else DriftDetector.new()
	_rear_wheels = _resolve_rear_wheels(kart)
	_create_marks_container.call_deferred(kart)


func update_marks(kart: Kart, forward: Vector2, right: Vector2) -> void:
	if _drift_marks == null or _drift_detector == null or kart == null:
		return

	var state: DriftDetector.State = _drift_detector.evaluate(
		kart.velocity, forward, right, kart.steer_input
	)
	if not state.drifting:
		_last_positions.clear()
		return

	var surface: StringName = kart.get_surface_name()
	for wheel in _rear_wheels:
		_place_mark(wheel, surface, state.intensity)


func rear_wheel_position(right: bool) -> Vector2:
	return _rear_wheels[1 if right else 0].global_position


func _resolve_rear_wheels(kart: Kart) -> Array[Marker2D]:
	var markers: Array[Marker2D] = []
	for child in kart.get_children():
		if child is Marker2D and (child.name == "RearWheelLeft" or child.name == "RearWheelRight"):
			markers.append(child)
	if markers.size() >= 2:
		markers.sort_custom(func(a: Marker2D, b: Marker2D) -> bool: return a.name < b.name)
		return markers

	var anchors: KartWheelAnchors = wheel_anchors
	if anchors == null:
		anchors = load(DEFAULT_WHEEL_ANCHORS_PATH) as KartWheelAnchors
	var table: Array[Vector2] = [] if anchors == null else anchors.get_anchors(StringName(kart.kart_name))
	var left: Vector2 = table[0] if table.size() == 2 else rear_wheel_left
	var right: Vector2 = table[1] if table.size() == 2 else rear_wheel_right

	return [
		_make_wheel_marker(kart, "RearWheelLeft", left),
		_make_wheel_marker(kart, "RearWheelRight", right),
	]


func _make_wheel_marker(kart: Kart, marker_name: String, marker_position: Vector2) -> Marker2D:
	var marker := Marker2D.new()
	marker.name = marker_name
	marker.position = marker_position
	kart.add_child(marker)
	return marker


func _create_marks_container(kart: Kart) -> void:
	if kart == null or not kart.is_inside_tree():
		return
	var parent: Node = kart.get_parent()
	if parent == null:
		return

	for child in parent.get_children():
		if child is DriftMarks:
			_drift_marks = child
			return

	var scene: PackedScene = drift_marks_scene if drift_marks_scene != null else load(DEFAULT_DRIFT_MARKS_SCENE_PATH) as PackedScene
	if scene == null:
		return

	var marks := scene.instantiate() as DriftMarks
	if marks == null:
		push_warning("Kart: a cena de rastros de pneu não tem o script DriftMarks.")
		return

	parent.add_child(marks)
	parent.move_child(marks, kart.get_index())
	_drift_marks = marks


func _place_mark(wheel: Marker2D, surface: StringName, intensity: float) -> void:
	var key: int = wheel.get_instance_id()
	var current: Vector2 = wheel.global_position
	if not _last_positions.has(key):
		_last_positions[key] = current
		return

	var last: Vector2 = _last_positions[key]
	var offset: Vector2 = current - last
	var distance: float = offset.length()
	if distance < drift_mark_spacing:
		return

	var direction: Vector2 = offset / distance
	var mark_position: Vector2 = last + direction * drift_mark_spacing
	_drift_marks.place_mark(mark_position, wheel.global_rotation, surface, intensity, direction)
	_last_positions[key] = mark_position

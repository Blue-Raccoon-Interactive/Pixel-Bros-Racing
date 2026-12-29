class_name TrackRadarMinimap
extends Control

@export var closed_loop: bool = true

@export_group("Aparência do Traçado")
@export var padding: float = 12.0
@export var track_outline_color: Color = UIPalette.TEXT_DARK
@export var track_line_color: Color = UIPalette.CARD_BORDER.lightened(0.24)
@export var track_line_width: float = 4.0
@export var track_outline_width: float = 8.0

@export_group("Marcadores dos Karts")
@export var show_rivals: bool = true
@export var player_color: Color = UIPalette.GOLD
@export var player_border_color: Color = UIPalette.TEXT_DARK
@export var player_radius: float = 5.5
@export var rival_color: Color = UIPalette.TEXT_MUTED
@export var rival_border_color: Color = UIPalette.TEXT_DARK
@export var rival_radius: float = 3.5

var _local_kart: Kart
var _racers: Array[Kart] = []
var _world_points: PackedVector2Array = PackedVector2Array()
var _bounds_min: Vector2 = Vector2.ZERO
var _bounds_max: Vector2 = Vector2.ONE


func setup(world_points: PackedVector2Array, local_kart: Kart, racers: Array[Kart]) -> void:
	_world_points = world_points
	_local_kart = local_kart
	set_racers(racers)
	visible = _world_points.size() >= 2
	if not visible:
		return

	var min_pt: Vector2 = _world_points[0]
	var max_pt: Vector2 = _world_points[0]

	for pt in _world_points:
		min_pt.x = minf(min_pt.x, pt.x)
		min_pt.y = minf(min_pt.y, pt.y)
		max_pt.x = maxf(max_pt.x, pt.x)
		max_pt.y = maxf(max_pt.y, pt.y)

	_bounds_min = min_pt
	_bounds_max = max_pt
	queue_redraw()


func set_racers(racers: Array[Kart]) -> void:
	_racers = racers.duplicate()
	queue_redraw()


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	if _world_points.size() < 2:
		return

	var mapped_pts := PackedVector2Array()
	mapped_pts.resize(_world_points.size())
	for i in _world_points.size():
		mapped_pts[i] = _world_to_radar(_world_points[i])

	if closed_loop:
		mapped_pts.append(mapped_pts[0])

	if track_outline_width > track_line_width:
		draw_polyline(mapped_pts, track_outline_color, track_outline_width, true)
	draw_polyline(mapped_pts, track_line_color, track_line_width, true)

	if show_rivals:
		for rival in _racers:
			if not is_instance_valid(rival) or rival == _local_kart or not rival.is_visible_in_tree():
				continue
			var rival_pos: Vector2 = _world_to_radar(rival.global_position)
			draw_circle(rival_pos, rival_radius + 1.0, rival_border_color)
			draw_circle(rival_pos, rival_radius, rival_color)

	if is_instance_valid(_local_kart) and _local_kart.is_visible_in_tree():
		var player_pos: Vector2 = _world_to_radar(_local_kart.global_position)
		draw_circle(player_pos, player_radius + 1.5, player_border_color)
		draw_circle(player_pos, player_radius, player_color)


func _world_to_radar(world_pos: Vector2) -> Vector2:
	var world_span: Vector2 = _bounds_max - _bounds_min
	var safe_w: float = maxf(world_span.x, 1.0)
	var safe_h: float = maxf(world_span.y, 1.0)

	var avail_w: float = maxf(size.x - padding * 2.0, 1.0)
	var avail_h: float = maxf(size.y - padding * 2.0, 1.0)

	var uniform_scale: float = minf(avail_w / safe_w, avail_h / safe_h)
	var drawn_w: float = safe_w * uniform_scale
	var drawn_h: float = safe_h * uniform_scale

	var offset_x: float = (size.x - drawn_w) * 0.5
	var offset_y: float = (size.y - drawn_h) * 0.5

	return Vector2(
		offset_x + (world_pos.x - _bounds_min.x) * uniform_scale,
		offset_y + (world_pos.y - _bounds_min.y) * uniform_scale
	)

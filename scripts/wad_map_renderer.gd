class_name WadMapRenderer
extends Node2D

## Desenha a geometria clássica do mapa WAD em uma visualização 2D.

@export var background_color := Color(0.035, 0.045, 0.055)
@export var wall_color := Color(0.82, 0.84, 0.78)
@export var two_sided_wall_color := Color(0.25, 0.72, 0.62)
@export var thing_color := Color(1.0, 0.72, 0.22)
@export_range(0.0, 128.0, 1.0) var margin := 32.0
@export var show_things := true
@export var line_width := 1.5

var map_data: Dictionary = {}


func set_map_data(data: Dictionary) -> void:
	map_data = data
	queue_redraw()


func clear_map() -> void:
	map_data.clear()
	queue_redraw()


func _draw() -> void:
	var view_size := get_viewport_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return

	draw_rect(Rect2(Vector2.ZERO, view_size), background_color, true)

	if map_data.is_empty():
		_draw_message("Nenhum mapa carregado")
		return

	var vertices: PackedVector2Array = map_data.get("vertices", PackedVector2Array())
	if vertices.is_empty():
		_draw_message("O mapa não possui vértices")
		return

	var bounds := _get_bounds(vertices)
	var available := Vector2(
		maxf(1.0, view_size.x - margin * 2.0),
		maxf(1.0, view_size.y - margin * 2.0)
	)
	var map_size := Vector2(maxf(bounds.size.x, 1.0), maxf(bounds.size.y, 1.0))
	var zoom := minf(available.x / map_size.x, available.y / map_size.y)
	var map_center := bounds.get_center()
	var screen_center := view_size * 0.5

	for linedef in map_data.get("linedefs", []):
		var start_index: int = linedef.get("start", -1)
		var end_index: int = linedef.get("end", -1)
		if start_index < 0 or end_index < 0:
			continue
		if start_index >= vertices.size() or end_index >= vertices.size():
			continue

		var start_point := _to_screen(vertices[start_index], map_center, screen_center, zoom)
		var end_point := _to_screen(vertices[end_index], map_center, screen_center, zoom)
		var back_side: int = linedef.get("back_sidedef", 65535)
		var color := two_sided_wall_color if back_side != 65535 else wall_color
		draw_line(start_point, end_point, color, line_width, true)

	if show_things:
		for thing in map_data.get("things", []):
			var world_pos: Vector2 = thing.get("pos", Vector2.ZERO)
			var screen_pos := _to_screen(world_pos, map_center, screen_center, zoom)
			draw_circle(screen_pos, 3.5, thing_color)

	_draw_map_label(str(map_data.get("name", "MAP")))


func _get_bounds(vertices: PackedVector2Array) -> Rect2:
	var min_point := vertices[0]
	var max_point := vertices[0]
	for point in vertices:
		min_point.x = minf(min_point.x, point.x)
		min_point.y = minf(min_point.y, point.y)
		max_point.x = maxf(max_point.x, point.x)
		max_point.y = maxf(max_point.y, point.y)
	return Rect2(min_point, max_point - min_point)


func _to_screen(
	world_point: Vector2,
	map_center: Vector2,
	screen_center: Vector2,
	zoom: float
) -> Vector2:
	return screen_center + (world_point - map_center) * zoom


func _draw_message(message: String) -> void:
	var font := ThemeDB.fallback_font
	var font_size := 18
	var text_size := font.get_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	draw_string(
		font,
		(get_viewport_rect().size - text_size) * 0.5,
		message,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size,
		Color.WHITE
	)


func _draw_map_label(map_name: String) -> void:
	draw_string(
		ThemeDB.fallback_font,
		Vector2(16.0, 28.0),
		"Mapa: " + map_name,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		16,
		Color(0.9, 0.92, 0.88)
	)

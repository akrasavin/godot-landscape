extends "res://tests/landscape/assert.gd"

const HEIGHT: float = 4.0


## A ridge from north to south with flat ground on both sides.
func _landscape(spacing: float = 1.0, steep: float = 9.0) -> Landscape:
	var landscape: Landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(2, 2), spacing)
	for z: int in 63:
		for x: int in 63:
			data.set_height(x, z, 14.0 * exp(-pow((x - 31) / steep, 2.0)))
	landscape.data = data
	root.add_child(landscape)
	return landscape


func _tunnel(landscape: Landscape, places: PackedVector3Array) -> LandscapeTunnel:
	var tunnel: LandscapeTunnel = LandscapeTunnel.new()
	landscape.add_child(tunnel)
	for place: Vector3 in places:
		tunnel.add_point(place)
	tunnel.widths = [5.0, 5.0]
	tunnel.falloffs = [2.0, 2.0]
	tunnel.height = HEIGHT
	return tunnel


func _count_holes(data: LandscapeData) -> int:
	var out: int = 0
	for z: int in 62:
		for x: int in 62:
			out += 1 if data.is_hole(x, z) else 0
	return out


## Ground that would stand in the way inside the tunnel.
func _find_blocked(landscape: Landscape, tunnel: LandscapeTunnel) -> String:
	var shape: Dictionary = tunnel.get_shape(landscape, 0.25)
	var points: PackedVector3Array = shape["points"]
	for i: int in range(1, points.size() - 1):
		var along: Vector3 = (points[i + 1] - points[i - 1]).normalized()
		var across: Vector3 = Vector3(-along.z, 0.0, along.x)
		for side: float in [-2.3, -1.0, 0.0, 1.0, 2.3]:
			var at: Vector3 = points[i] + across * side
			var ground: float = landscape.data.sample_height(Vector2(at.x, at.z))
			if not is_nan(ground) and ground > at.y + 0.1 and ground < at.y + HEIGHT * 0.6:
				return "%s blocked by ground at %.2f" % [at, ground]
	return ""


func test_a_tunnel_goes_through_a_hill() -> void:
	for spacing: float in [1.0, 2.0]:
		for steep: float in [4.0, 9.0]:
			for lean: float in [0.0, 9.0]:
				var landscape: Landscape = _landscape(spacing, steep)
				var before: PackedFloat32Array = landscape.data.heights
				var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0.2, 31 - lean) * spacing, Vector3(58, 0.2, 31 + lean) * spacing])
				tunnel.apply_to_landscape()
				tunnel.update_surface()
				var what: String = "spacing %s, hill %s, turned %s" % [spacing, steep, lean]
				assert_eq(tunnel.parts.size(), 1, what)
				assert_eq(landscape.data.get_height(31, 31), before[31 * 63 + 31], "the hill stays, " + what)
				assert_true(_count_holes(landscape.data) > 4, "both ends are open, " + what)
				assert_eq(_find_blocked(landscape, tunnel), "", what)
				landscape.free()


## The ground as it is drawn: two flat triangles for each cell.
func _drawn_height(data: LandscapeData, at: Vector2) -> float:
	var cell: Vector2i = Vector2i((at / data.vertex_spacing).floor())
	var part: Vector2 = at / data.vertex_spacing - Vector2(cell)
	var beside: float = data.get_height(cell.x + 1, cell.y) if part.x >= part.y else data.get_height(cell.x, cell.y + 1)
	var low: float = data.get_height(cell.x, cell.y)
	return low + (beside - low) * maxf(part.x, part.y) + (data.get_height(cell.x + 1, cell.y + 1) - beside) * minf(part.x, part.y)


## Open ground must be redrawn by the tunnel, except where its opening is.
func _find_gap(landscape: Landscape, tunnel: LandscapeTunnel) -> String:
	var faces: PackedVector3Array = tunnel.get_collision_faces()
	var spacing: float = landscape.data.vertex_spacing
	for cell: Vector2i in landscape.data.get_cut_cells():
		for part: Vector2 in [Vector2(0.5, 0.5), Vector2(0.13, 0.31), Vector2(0.77, 0.9), Vector2(0.9, 0.2)]:
			var at: Vector2 = (Vector2(cell) + part) * spacing
			var place: Vector3 = Vector3(at.x, _drawn_height(landscape.data, at), at.y)
			if tunnel.is_covered(place):
				continue
			var found: bool = false
			for k: int in range(0, faces.size(), 3):
				found = found or Geometry3D.segment_intersects_triangle(place + Vector3.UP * 0.05, place + Vector3.DOWN * 0.05, faces[k], faces[k + 1], faces[k + 2]) != null
			if not found:
				return "gap at %s" % place
	return ""


func test_the_open_ground_is_covered_without_a_gap() -> void:
	for spacing: float in [1.0, 2.0]:
		for steep: float in [4.0, 9.0]:
			for lean: float in [0.0, 9.0]:
				var landscape: Landscape = _landscape(spacing, steep)
				var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31 - lean) * spacing, Vector3(58, 0, 31 + lean) * spacing])
				tunnel.apply_to_landscape()
				tunnel.update_surface()
				assert_eq(_find_gap(landscape, tunnel), "", "spacing %s, hill %s, turned %s" % [spacing, steep, lean])
				landscape.free()


func test_a_portal_is_no_taller_than_the_tunnel_needs() -> void:
	for steep: float in [2.0, 4.0, 9.0]:
		for lean: float in [0.0, 14.0]:
			var landscape: Landscape = _landscape(1.0, steep)
			var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31 - lean), Vector3(58, 0, 31 + lean)])
			tunnel.apply_to_landscape()
			tunnel.update_surface()
			var highest: float = 0.0
			for corner: Vector3 in tunnel.get_collision_faces():
				var ground: float = _drawn_height(landscape.data, Vector2(corner.x, corner.z))
				highest = maxf(highest, corner.y - maxf(ground, HEIGHT))
			assert_true(highest < 0.6, "stands %.1f m above the ground, hill %s, turned %s" % [highest, steep, lean])
			landscape.free()


func test_a_dip_on_the_way_does_not_split_the_tunnel() -> void:
	var landscape: Landscape = _landscape(1.0, 14.0)
	for z: int in 63:
		for x: int in range(28, 35):
			landscape.data.set_height(x, z, 3.0)
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	assert_eq(tunnel.parts.size(), 1)
	assert_eq(_find_blocked(landscape, tunnel), "")
	assert_eq(_find_gap(landscape, tunnel), "")
	landscape.free()


func test_forgotten_openings_are_closed() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	landscape.data.set_cut(Rect2i(30, 5, 3, 2), true)
	landscape.data.set_hole(50, 50, true)
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	assert_true(not landscape.data.is_hole(31, 5), "nothing needs it")
	assert_true(landscape.data.is_hole(50, 50), "cut by hand")
	landscape.free()


func test_deleting_a_tunnel_gives_the_ground_back() -> void:
	var landscape: Landscape = _landscape()
	var before: PackedFloat32Array = landscape.data.heights
	var tool: LandscapeTunnelTool = LandscapeTunnelTool.new()
	var history: UndoRedo = UndoRedo.new()
	tool.setup(landscape, history)
	for place: Vector3 in [Vector3(4, 0, 31), Vector3(58, 0, 31)]:
		tool.press(place, 1.0)
		tool.release()
	var built: PackedFloat32Array = landscape.data.heights
	assert_true(built != before)
	tool.delete_path()
	assert_true(landscape.data.heights == before, "the ground is not back")
	assert_eq(_count_holes(landscape.data), 0)
	history.undo()
	assert_true(landscape.data.heights == built, "undo")
	history.redo()
	assert_true(landscape.data.heights == before, "redo")
	history.free()
	landscape.free()


func test_while_a_point_is_dragged_the_tunnel_stays() -> void:
	var landscape: Landscape = _landscape()
	var tool: LandscapeTunnelTool = LandscapeTunnelTool.new()
	var history: UndoRedo = UndoRedo.new()
	tool.setup(landscape, history)
	for place: Vector3 in [Vector3(4, 0, 31), Vector3(58, 0, 31)]:
		tool.press(place, 1.0)
		tool.release()
	var tunnel: LandscapeTunnel = tool.get_path_node() as LandscapeTunnel
	tunnel.update_surface()
	var faces: PackedVector3Array = tunnel.get_collision_faces()
	tool.press(Vector3(31, 14, 31), 1.0)
	tool.move(Vector3(31, 14, 44))
	tunnel.update_surface()
	assert_true(tunnel.get_collision_faces() == faces, "half built")
	tool.release()
	tunnel.update_surface()
	assert_true(tunnel.get_collision_faces() != faces)
	assert_eq(_find_blocked(landscape, tunnel), "")
	assert_eq(_find_gap(landscape, tunnel), "")
	history.free()
	landscape.free()


func test_undo_hiding_and_deleting_close_the_ground() -> void:
	var landscape: Landscape = _landscape()
	var before: PackedFloat32Array = landscape.data.heights
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	var history: UndoRedo = UndoRedo.new()
	tunnel.apply_to_landscape(history)
	tunnel.update_surface()
	assert_true(_count_holes(landscape.data) > 0)
	history.undo()
	tunnel.update_surface()
	assert_true(landscape.data.heights == before, "undo is not exact")
	assert_eq(_count_holes(landscape.data), 0)
	history.redo()
	tunnel.update_surface()
	assert_true(_count_holes(landscape.data) > 0)
	tunnel.visible = false
	tunnel.update_surface()
	assert_eq(_count_holes(landscape.data), 0, "hidden")
	tunnel.visible = true
	tunnel.update_surface()
	assert_true(_count_holes(landscape.data) > 0)
	tunnel.free()
	assert_eq(_count_holes(landscape.data), 0, "deleted")
	history.free()
	landscape.free()


func test_building_again_gives_the_same_tunnel() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	tunnel.apply_to_landscape()
	var parts: PackedVector2Array = tunnel.parts
	var heights: PackedFloat32Array = landscape.data.heights
	tunnel.apply_to_landscape()
	assert_true(tunnel.parts == parts)
	assert_true(landscape.data.heights == heights)
	landscape.free()


func test_without_a_hill_it_is_an_open_path() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 1, 5), Vector3(4, 1, 55)])
	tunnel.auto_depth = false
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	assert_eq(tunnel.parts.size(), 0)
	assert_eq(tunnel.get_surface().get_surface_count(), 0)
	assert_near(landscape.data.get_height(4, 30), 1.0, 0.001)
	landscape.free()


func test_a_tunnel_may_end_inside_the_hill() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(31, 0, 31)])
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	assert_eq(tunnel.parts.size(), 1)
	for z: int in 62:
		for x: int in range(26, 62):
			assert_true(not landscape.data.is_hole(x, z), "hole at %d %d" % [x, z])
	landscape.free()


func test_collision_and_loading() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	tunnel.apply_to_landscape()
	tunnel.owner = landscape
	var scene: PackedScene = PackedScene.new()
	scene.pack(landscape)
	assert_eq(scene.get_state().get_node_count(), 2)
	landscape.free()
	var copy: Landscape = scene.instantiate()
	root.add_child(copy)
	var again: LandscapeTunnel = copy.get_child(0)
	assert_eq(again.parts.size(), 1)
	assert_true(again.get_surface().get_surface_count() > 0)
	assert_true(again.get_collision_faces().size() > 100)
	assert_true(_count_holes(copy.data) > 0, "open as soon as the scene is loaded")
	copy.free()


func test_a_road_over_the_hill_is_left_alone() -> void:
	var landscape: Landscape = _landscape()
	var road: LandscapeSpline = LandscapeSpline.new()
	landscape.add_child(road)
	road.add_point(Vector3(31, 15, 5))
	road.add_point(Vector3(31, 15, 57))
	road.apply_to_landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	tunnel.apply_to_landscape()
	assert_near(landscape.data.get_height(31, 31), 15.0, 0.001)
	assert_eq(tunnel.parts.size(), 1)
	landscape.free()


func test_moving_layers_updates_the_walls() -> void:
	var landscape: Landscape = _landscape()
	landscape.material = LandscapeMaterial.new()
	var layers: Array[LandscapeLayer] = [LandscapeLayer.new(), LandscapeLayer.new()]
	landscape.material.layers = layers
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	tunnel.wall_layer = 1
	LandscapeLayerEdit.move(landscape, 1, 0, null)
	assert_eq(tunnel.wall_layer, 0)
	landscape.free()


func test_a_mesh_piece_on_the_hill_does_not_block_the_tunnel() -> void:
	var land: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(land, [Vector3(4, 0.2, 31), Vector3(58, 0.2, 31)])
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	var points: PackedVector3Array = tunnel.get_shape(land, 1.0)["points"]
	var middle: Vector3 = points[points.size() / 2]
	var piece: LandscapeMeshPiece = LandscapeMeshPiece.new()
	piece.data = LandscapeMeshData.new()
	piece.data.create(Vector2i(8, 8), 1.0, 2, 3.0, 8.0)
	piece.position = Vector3(roundf(middle.x) - 4.0, 0, roundf(middle.z) - 4.0)
	land.add_child(piece)
	piece.refresh()
	for i: int in range(1, points.size()):
		var from: Vector3 = points[i - 1] + Vector3.UP
		var step: Vector3 = points[i] + Vector3.UP - from
		assert_eq(piece.raycast_piece(land.to_global(from), step.normalized(), step.length())["hit"], false, "blocked at %s" % from)
	assert_eq(piece.raycast_piece(land.to_global(middle + Vector3.UP * 50.0), Vector3.DOWN, 200.0)["hit"], true)
	land.free()


func test_a_tunnel_may_pass_below_its_own_road() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0.2, 31), Vector3(58, 0.2, 31)])
	for place: Vector3 in [Vector3(58, 8, 8), Vector3(31, 14, 8), Vector3(31, 14, 55)]:
		tunnel.add_point(place)
	tunnel.auto_depth = false
	tunnel.round_corners = false
	var points: PackedVector3Array = tunnel.get_shape(landscape, 1.0)["points"]
	assert_near(points[27].y, 0.2, 0.01, "the lower part stays below")
	landscape.free()


func _is_walkable(landscape: Landscape, tunnel: LandscapeTunnel) -> float:
	var points: PackedVector3Array = tunnel.get_shape(landscape, 1.0)["points"]
	var steepest: float = 0.0
	for i: int in range(1, points.size()):
		steepest = maxf(steepest, absf(points[i].y - points[i - 1].y) / Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z).length())
	return steepest


func test_on_flat_ground_it_dives_by_itself() -> void:
	for spacing: float in [1.0, 2.0]:
		var landscape: Landscape = _landscape(spacing, 0.1)
		var before: PackedFloat32Array = landscape.data.heights
		var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 8) * spacing, Vector3(4, 0, 58) * spacing])
		tunnel.apply_to_landscape()
		tunnel.update_surface()
		assert_eq(tunnel.parts.size(), 1)
		assert_true(tunnel.parts[0].y - tunnel.parts[0].x > 10.0, "long enough: %s" % tunnel.parts)
		assert_true(_is_walkable(landscape, tunnel) < 0.4, "slope %.2f" % _is_walkable(landscape, tunnel))
		assert_eq(_find_blocked(landscape, tunnel), "", "spacing %s" % spacing)
		assert_eq(landscape.data.get_height(4, 33), before[33 * 63 + 4], "the ground above stays")
		var heights: PackedFloat32Array = tunnel.floor_heights
		tunnel.apply_to_landscape()
		assert_true(tunnel.floor_heights == heights, "building again gives the same floor")
		landscape.free()


func test_a_point_on_top_of_the_hill_does_not_lift_it() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(31, 14, 34), Vector3(58, 0, 31)])
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	assert_eq(tunnel.parts.size(), 1)
	assert_near(tunnel.get_shape(landscape, 1.0)["points"][27].y, 0.0, 0.001)
	assert_eq(landscape.data.get_height(31, 34) > 13.9, true, "the hill stays")
	tunnel.take_over_depth(landscape)
	assert_near(tunnel.curve.get_point_position(1).y, 0.0, 0.01)
	tunnel.apply_to_landscape()
	assert_eq(tunnel.parts.size(), 1, "the same without automatic depth")
	landscape.free()


func test_a_wide_winding_tunnel_over_small_hills() -> void:
	var landscape: Landscape = Landscape.new()
	landscape.data = LandscapeData.new()
	landscape.data.create(31, Vector2i(5, 5), 1.0)
	for z: int in 156:
		for x: int in 156:
			landscape.data.set_height(x, z, 3.0 * sin(x * 0.09) * cos(z * 0.07) + 0.03 * x)
	root.add_child(landscape)
	var tunnel: LandscapeTunnel = LandscapeTunnel.new()
	landscape.add_child(tunnel)
	for at: Vector2 in [Vector2(20, 30), Vector2(75, 25), Vector2(125, 50), Vector2(110, 95), Vector2(45, 125)]:
		tunnel.add_point(Vector3(at.x, landscape.data.sample_height(at), at.y))
	tunnel.widths = [19.7, 19.7, 19.7, 19.7, 19.7]
	tunnel.falloffs = [6.5, 6.5, 6.5, 6.5, 6.5]
	tunnel.height = 8.8
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	assert_eq(tunnel.parts.size(), 1)
	assert_true(_is_walkable(landscape, tunnel) < 0.4, "slope %.2f" % _is_walkable(landscape, tunnel))
	assert_true(tunnel.get_surface().get_surface_count() > 0)
	assert_eq(_count_holes(landscape.data) > 0, true)
	landscape.free()


func test_a_wide_tunnel_stays_open_in_a_tight_bend() -> void:
	var landscape: Landscape = _landscape(1.0, 30.0)
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(8, -8, 12), Vector3(36, -8, 14), Vector3(38, -5, 44)])
	tunnel.auto_depth = false
	tunnel.widths = [16.0, 16.0, 16.0]
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	var points: PackedVector3Array = tunnel.get_shape(landscape, 1.0)["points"]
	var faces: PackedVector3Array = tunnel.get_collision_faces()
	for k: int in range(0, faces.size(), 3):
		var normal: Vector3 = (faces[k + 2] - faces[k]).cross(faces[k + 1] - faces[k]).normalized()
		var middle: Vector3 = (faces[k] + faces[k + 1] + faces[k + 2]) / 3.0
		for i: int in range(5, points.size() - 5):
			if Vector2(middle.x - points[i].x, middle.z - points[i].z).length() < 1.2 and absf(middle.y - points[i].y) < 0.5:
				assert_true(absf(normal.y) > 0.8, "too steep at %s: %s" % [middle, normal])
	for i: int in range(3, points.size() - 3):
		var from: Vector3 = points[i] + Vector3.UP * 1.0
		var to: Vector3 = points[i + 1] + Vector3.UP * 1.0
		for k: int in range(0, faces.size(), 3):
			assert_true(Geometry3D.segment_intersects_triangle(from, to, faces[k], faces[k + 1], faces[k + 2]) == null, "blocked at %s" % from)
		var ups: PackedFloat32Array = []
		for k: int in range(0, faces.size(), 3):
			var hit: Variant = Geometry3D.segment_intersects_triangle(from, from + Vector3.DOWN * 3.0, faces[k], faces[k + 1], faces[k + 2])
			if hit != null:
				ups.append((hit as Vector3).y)
		for up: float in ups:
			assert_near(up, points[i].y, 0.1, "the floor lies once below %s" % from)
	landscape.free()


func test_the_ceiling_can_change_from_point_to_point() -> void:
	var landscape: Landscape = _landscape(1.0, 30.0)
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(31, 0, 31), Vector3(58, 0, 31)])
	tunnel.height = 3.0
	tunnel.set_height(1, 9.0)
	tunnel.apply_to_landscape()
	tunnel.update_surface()
	assert_eq(tunnel.parts.size(), 1)
	assert_eq(_find_blocked(landscape, tunnel), "")
	var faces: PackedVector3Array = tunnel.get_collision_faces()
	for place: Vector2 in [Vector2(31, 9.0), Vector2(22, 7.0), Vector2(40, 7.0)]:
		var from: Vector3 = Vector3(place.x, 1.0, 31.01)
		var lowest: float = INF
		for k: int in range(0, faces.size(), 3):
			var hit: Variant = Geometry3D.segment_intersects_triangle(from, from + Vector3.UP * 20.0, faces[k], faces[k + 1], faces[k + 2])
			if hit != null:
				lowest = minf(lowest, (hit as Vector3).y)
		assert_near(lowest, place.y, 0.4, "ceiling at %s" % place.x)
	landscape.free()


func test_heights_of_points_follow_edits_and_undo() -> void:
	var landscape: Landscape = _landscape()
	var tunnel: LandscapeTunnel = _tunnel(landscape, [Vector3(4, 0, 31), Vector3(58, 0, 31)])
	tunnel.height = 3.0
	tunnel.add_point(Vector3(20, 0, 31), 1)
	assert_eq(tunnel.heights.size(), 0, "still the same everywhere")
	tunnel.set_height(1, 7.0)
	assert_true(tunnel.heights == PackedFloat32Array([3.0, 7.0, 3.0]))
	var before: Dictionary = tunnel.state
	tunnel.add_point(Vector3(30, 0, 31), 2)
	assert_true(tunnel.heights == PackedFloat32Array([3.0, 7.0, 5.0, 3.0]), str(tunnel.heights))
	tunnel.remove_point(1)
	assert_true(tunnel.heights == PackedFloat32Array([3.0, 5.0, 3.0]), str(tunnel.heights))
	tunnel.state = before
	assert_true(tunnel.heights == PackedFloat32Array([3.0, 7.0, 3.0]))
	tunnel.owner = landscape
	var scene: PackedScene = PackedScene.new()
	scene.pack(landscape)
	var copy: Landscape = scene.instantiate()
	assert_near(copy.get_child(0).get_height(1), 7.0, 0.001, "saved")
	assert_near(copy.get_child(0).get_height(0), 3.0, 0.001)
	copy.free()
	tunnel.height = 4.0
	assert_near(tunnel.get_height(1), 4.0, 0.001, "one value for all again")
	landscape.free()

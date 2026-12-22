extends "res://tests/landscape/assert.gd"

const FULL: PackedByteArray = [255, 0, 0, 0, 0, 0, 0, 0]


func _make(components: Vector2i = Vector2i(2, 2)) -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, components, 1.0)
	return data


func _bumpy() -> LandscapeData:
	var data: LandscapeData = _make()
	for z: int in 63:
		for x: int in 63:
			data.set_height(x, z, sin(x * 0.4) * 2.0 + cos(z * 0.3) * 2.0)
	return data


func _fill(value: float, count: int) -> PackedFloat32Array:
	var out: PackedFloat32Array = []
	out.resize(count)
	out.fill(value)
	return out


func _apply(data: LandscapeData, points: PackedVector3Array, width: float = 6.0, falloff: float = 2.0, up: bool = true, down: bool = true, layer: int = -1, strength: float = 1.0) -> Rect2i:
	return LandscapeOps.apply_spline(data, points, _fill(width, points.size()), _fill(falloff, points.size()), up, down, layer, strength)


func test_spline_flattens_under_path() -> void:
	var data: LandscapeData = _bumpy()
	var before: PackedFloat32Array = data.heights
	_apply(data, [Vector3(10, 5, 30), Vector3(30, 9, 30), Vector3(50, 5, 30)])
	assert_near(data.get_height(10, 30), 5.0, 0.001)
	assert_near(data.get_height(20, 32), 7.0, 0.001)
	assert_near(data.get_height(30, 28), 9.0, 0.001)
	assert_near(data.get_height(40, 33), 7.0, 0.001)
	assert_eq(data.get_height(30, 40), before[40 * 63 + 30])
	var edge: float = before[34 * 63 + 20]
	assert_near(data.get_height(20, 34), (edge + 7.0) * 0.5, 0.001, "half way down the side")


func test_spline_width_changes_along_the_path() -> void:
	var data: LandscapeData = _make()
	LandscapeOps.apply_spline(data, [Vector3(5, 4, 30), Vector3(55, 4, 30)], [2.0, 12.0], [0.0, 0.0], true, true, -1, 1.0)
	assert_near(data.get_height(10, 33), 0.0)
	assert_near(data.get_height(50, 35), 4.0)


func test_spline_raise_only() -> void:
	var data: LandscapeData = _bumpy()
	var before: PackedFloat32Array = data.heights
	_apply(data, [Vector3(5, 0, 30), Vector3(55, 0, 30)], 6.0, 0.0, true, false)
	for x: int in range(5, 56):
		assert_near(data.get_height(x, 30), maxf(before[30 * 63 + x], 0.0), 0.001)


func test_spline_paints_layer() -> void:
	var data: LandscapeData = _make()
	_apply(data, [Vector3(5, 0, 30), Vector3(55, 0, 30)], 6.0, 2.0, true, true, 2)
	assert_eq(data.get_weight(30, 30, 2), 255)
	assert_eq(data.get_weight(30, 40, 2), 0)
	var side: int = data.get_weight(30, 34, 2)
	assert_true(side > 100 and side < 155, "side %d" % side)
	for z: int in range(24, 37):
		var sum: int = 0
		for layer: int in 8:
			sum += data.get_weight(30, z, layer)
		assert_eq(sum, 255)


func test_spline_can_only_paint() -> void:
	var data: LandscapeData = _bumpy()
	var before: PackedFloat32Array = data.heights
	_apply(data, [Vector3(5, 9, 30), Vector3(55, 9, 30)], 6.0, 2.0, false, false, 1, 0.5)
	assert_true(data.heights == before)
	assert_true(absi(data.get_weight(30, 30, 1) - 128) <= 1)


func test_spline_over_inactive_component_skipped() -> void:
	var data: LandscapeData = _bumpy()
	data.set_component_active(Vector2i(1, 0), false)
	var before: PackedFloat32Array = data.heights
	var points: PackedVector3Array = [Vector3(5, 9, 15), Vector3(60, 9, 15)]
	_apply(data, points)
	assert_near(data.get_height(20, 15), 9.0, 0.001)
	assert_eq(data.get_height(45, 15), before[15 * 63 + 45])


func test_spline_outside_the_terrain() -> void:
	var data: LandscapeData = _bumpy()
	var before: PackedFloat32Array = data.heights
	assert_true(not _apply(data, [Vector3(-90, 0, -90), Vector3(-50, 0, -50)]).has_area())
	assert_true(not _apply(data, []).has_area())
	assert_true(not _apply(data, [Vector3(NAN, 0, 0), Vector3(20, 0, 20)]).has_area())
	assert_true(data.heights == before)
	_apply(data, [Vector3(-20, 3, 10), Vector3(90, 3, 10)])
	assert_near(data.get_height(0, 10), 3.0, 0.001)
	assert_near(data.get_height(62, 10), 3.0, 0.001)


## Only chunks near the path are listed, and all that change are.
func test_spline_components() -> void:
	var data: LandscapeData = _make(Vector2i(6, 6))
	var points: PackedVector3Array = []
	for i: int in range(3, 181):
		points.append(Vector3(i, 5, i))
	var listed: Array[Vector2i] = LandscapeOps.spline_components(data, points, _fill(6.0, points.size()), _fill(2.0, points.size()))
	assert_true(listed.size() < 20, "%d of 36 chunks" % listed.size())
	_apply(data, points)
	var stride: int = data.get_vertex_count().x
	for i: int in data.heights.size():
		if data.heights[i] != 0.0:
			for component: Vector2i in data.components_in_rect(Rect2i(i % stride, i / stride, 1, 1)):
				if not listed.has(component):
					assert_true(false, "chunk %s changed but is not listed" % component)
					return


func _path(landscape: Landscape, places: PackedVector3Array) -> LandscapeSpline:
	var spline: LandscapeSpline = LandscapeSpline.new()
	landscape.add_child(spline)
	for place: Vector3 in places:
		spline.add_point(place)
	return spline


func _landscape() -> Landscape:
	var landscape: Landscape = Landscape.new()
	landscape.data = _bumpy()
	root.add_child(landscape)
	return landscape


func test_node_applies_and_undoes_exactly() -> void:
	var landscape: Landscape = _landscape()
	var data: LandscapeData = landscape.data
	var before: PackedFloat32Array = data.heights
	var weights: PackedByteArray = data.weights
	var spline: LandscapeSpline = _path(landscape, [Vector3(5, 6, 5), Vector3(30, 8, 35), Vector3(58, 6, 58)])
	spline.paint_layer = 1
	var history: UndoRedo = UndoRedo.new()
	assert_true(spline.apply_to_landscape(history).has_area())
	assert_near(data.get_height(30, 35), 8.0, 0.05)
	assert_true(data.get_weight(30, 35, 1) > 250)
	history.undo()
	assert_true(data.heights == before and data.weights == weights, "undo is not exact")
	history.free()
	landscape.free()


func test_node_respects_its_own_place() -> void:
	var landscape: Landscape = _landscape()
	landscape.position = Vector3(100, 10, -40)
	var spline: LandscapeSpline = _path(landscape, [Vector3(0, 0, 0), Vector3(20, 0, 0)])
	spline.position = Vector3(15, 12, 20)
	spline.apply_to_landscape()
	assert_near(landscape.data.get_height(25, 20), 12.0, 0.001)
	landscape.free()


func test_points_keep_their_widths() -> void:
	var spline: LandscapeSpline = LandscapeSpline.new()
	spline.add_point(Vector3(0, 0, 0))
	spline.set_width(0, 3.0)
	spline.add_point(Vector3(10, 0, 0))
	assert_near(spline.get_width(1), 3.0, 0.001, "a new point continues the width")
	spline.set_width(1, 7.0)
	spline.add_point(Vector3(5, 0, 5), 1)
	assert_near(spline.get_width(0), 3.0)
	assert_near(spline.get_width(1), 5.0, 0.001, "a point in between takes the width in between")
	assert_near(spline.get_width(2), 7.0)
	spline.remove_point(0)
	assert_near(spline.get_width(0), 5.0)
	assert_eq(spline.curve.point_count, 2)
	spline.curve.add_point(Vector3(20, 0, 0)) # As with Godot's own path editor.
	assert_near(spline.get_width(2), 7.0)
	spline.free()


func test_state_restores_everything() -> void:
	var spline: LandscapeSpline = LandscapeSpline.new()
	for x: int in 4:
		spline.add_point(Vector3(x * 10, 0, x % 2 * 5))
	spline.paint_layer = 3
	var state: Dictionary = spline.state
	spline.remove_point(2)
	spline.set_width(0, 20.0)
	spline.paint_layer = -1
	assert_true(spline.state != state)
	spline.state = state
	assert_true(spline.state == state)
	assert_eq(spline.curve.point_count, 4)
	spline.free()


func test_corners_are_round_or_sharp() -> void:
	var spline: LandscapeSpline = LandscapeSpline.new()
	for place: Vector3 in [Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 0, 10)]:
		spline.add_point(place)
	assert_true(spline.curve.get_point_out(1).length() > 1.0)
	spline.round_corners = false
	assert_near(spline.curve.get_point_out(1).length(), 0.0)
	spline.free()


func test_moving_layers_updates_paths() -> void:
	var landscape: Landscape = _landscape()
	var material: LandscapeMaterial = LandscapeMaterial.new()
	material.layers = [LandscapeLayer.new(), LandscapeLayer.new(), LandscapeLayer.new()]
	landscape.material = material
	var spline: LandscapeSpline = _path(landscape, [Vector3(5, 6, 5), Vector3(30, 8, 35)])
	spline.paint_layer = 2
	var history: UndoRedo = UndoRedo.new()
	LandscapeLayerEdit.move(landscape, 2, 1, history)
	assert_eq(spline.paint_layer, 1)
	LandscapeLayerEdit.remove(landscape, 1, history)
	assert_eq(spline.paint_layer, -1)
	history.undo()
	assert_eq(spline.paint_layer, 1)
	history.undo()
	assert_eq(spline.paint_layer, 2)
	history.free()
	landscape.free()


func test_points_survive_saving_and_loading() -> void:
	var landscape: Landscape = _landscape()
	landscape.data = null
	var spline: LandscapeSpline = _path(landscape, [Vector3(5, 6, 5), Vector3(30, 8, 35), Vector3(58, 6, 58)])
	spline.owner = landscape
	spline.set_width(1, 9.0)
	var scene: PackedScene = PackedScene.new()
	scene.pack(landscape)
	for path: String in ["user://path_test.tscn", "user://path_test.scn"]:
		ResourceSaver.save(scene, path)
		var loaded: Node = (ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate()
		assert_true(LandscapeSpline.find_in(loaded as Landscape)[0].state == spline.state, path)
		loaded.free()
		DirAccess.remove_absolute(path)
	landscape.free()


## Exported games have no editor classes; a script that names one does not load there.
func test_paths_need_no_editor_classes() -> void:
	var files: Dictionary[String, String] = {}
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		files[entry["class"]] = entry["path"]
	var words: RegEx = RegEx.create_from_string("(?m)#.*$|\"[^\"\\n]*\"|\\b([A-Z][A-Za-z0-9]+)\\b")
	var open: Array[String] = ["LandscapeSpline"]
	var seen: Array[String] = []
	while not open.is_empty():
		var current: String = open.pop_back()
		seen.append(current)
		for found: RegExMatch in words.search_all(FileAccess.get_file_as_string(files[current])):
			var word: String = found.get_string(1)
			if files.has(word) and not seen.has(word) and not open.has(word):
				open.append(word)
			elif ClassDB.class_exists(word) and ClassDB.class_get_api_type(word) in [ClassDB.API_EDITOR, ClassDB.API_EDITOR_EXTENSION]:
				assert_true(false, "%s uses %s" % [current, word])
	assert_true(seen.has("LandscapeUndoStep"))


func test_state_changes_keep_the_curve_object() -> void:
	var spline: LandscapeSpline = LandscapeSpline.new()
	spline.add_point(Vector3.ZERO)
	spline.add_point(Vector3(10, 0, 0))
	spline.curve.set_point_tilt(1, 0.5)
	var curve: Curve3D = spline.curve
	spline.state = spline.state
	assert_true(spline.curve == curve, "Godot's own undo steps point at this curve")
	assert_near(spline.curve.get_point_tilt(1), 0.5)
	spline.free()


func test_old_road_is_taken_back_after_reload() -> void:
	var landscape: Landscape = _landscape()
	var before: PackedFloat32Array = landscape.data.heights
	var weights: PackedByteArray = landscape.data.weights
	var spline: LandscapeSpline = _path(landscape, [Vector3(5, 6, 10), Vector3(55, 6, 10)])
	spline.paint_layer = 2
	spline.owner = landscape
	spline.apply_to_landscape()
	var scene: PackedScene = PackedScene.new()
	scene.pack(landscape)
	landscape.free()
	var again: Landscape = scene.instantiate() as Landscape
	root.add_child(again)
	var data: LandscapeData = again.data
	data.set_height(30, 40, 9.0) # Sculpted elsewhere in a chunk of the road.
	data.set_height(20, 10, 11.0) # And on the road itself.
	spline = LandscapeSpline.find_in(again)[0]
	spline.move_point(0, Vector3(5, 6, 50))
	spline.move_point(1, Vector3(55, 6, 50))
	spline.apply_to_landscape()
	assert_eq(data.get_height(35, 10), before[10 * 63 + 35], "the old road is still there")
	assert_eq(data.get_weight(35, 10, 2), weights[(10 * 63 + 35) * 8 + 2])
	assert_near(data.get_height(35, 50), 6.0, 0.001)
	assert_near(data.get_height(30, 40), 9.0)
	assert_near(data.get_height(20, 10), 11.0, 0.0, "later work on the road stays")
	assert_true(spline.kept_old_ground, "and that is reported")
	again.free()


func test_a_copied_path_leaves_the_first_road_alone() -> void:
	var landscape: Landscape = _landscape()
	var spline: LandscapeSpline = _path(landscape, [Vector3(5, 6, 10), Vector3(55, 6, 10)])
	spline.name = "Road"
	spline.apply_to_landscape()
	var copy: LandscapeSpline = spline.duplicate() as LandscapeSpline
	landscape.add_child(copy, true)
	copy.unshare_curve(landscape)
	copy.move_point(0, Vector3(5, 6, 50))
	copy.move_point(1, Vector3(55, 6, 50))
	assert_near(spline.curve.get_point_position(0).z, 10.0, 0.001, "the copy has its own points")
	copy.apply_to_landscape()
	assert_near(landscape.data.get_height(30, 10), 6.0, 0.001)
	assert_near(landscape.data.get_height(30, 50), 6.0, 0.001)
	landscape.free()


func test_old_road_stays_when_the_grid_has_changed() -> void:
	var landscape: Landscape = _landscape()
	var spline: LandscapeSpline = _path(landscape, [Vector3(5, 6, 10), Vector3(55, 6, 10)])
	spline.apply_to_landscape()
	landscape.data.resample(31, 2.0)
	var before: PackedFloat32Array = landscape.data.heights
	spline.move_point(0, Vector3(5, 6, 50))
	spline.move_point(1, Vector3(55, 6, 50))
	spline.apply_to_landscape()
	assert_true(spline.kept_old_ground)
	assert_eq(landscape.data.get_height(10, 5), before[5 * landscape.data.get_vertex_count().x + 10])
	landscape.free()


func test_the_road_with_the_higher_weight_is_on_top_at_a_crossing() -> void:
	var landscape: Landscape = _landscape()
	var data: LandscapeData = landscape.data
	var before: PackedFloat32Array = data.heights
	var weights: PackedByteArray = data.weights
	var a: LandscapeSpline = _path(landscape, [Vector3(5, 6, 30), Vector3(55, 6, 30)])
	var b: LandscapeSpline = _path(landscape, [Vector3(30, 12, 5), Vector3(30, 12, 55)])
	a.name = "A"
	b.name = "B"
	a.paint_layer = 1
	b.paint_layer = 2
	a.apply_to_landscape()
	b.apply_to_landscape()
	assert_near(data.get_height(30, 30), 12.0, 0.01, "equal weights: the later one")
	a.weight = 2.0
	var history: UndoRedo = UndoRedo.new()
	a.apply_to_landscape(history)
	assert_near(data.get_height(30, 30), 6.0, 0.01, "A is over B")
	assert_near(data.get_height(30, 12), 12.0, 0.01, "B goes on beside it")
	assert_true(data.get_weight(30, 30, 1) > 250)
	history.undo()
	assert_near(data.get_height(30, 30), 12.0, 0.01)
	assert_eq(a.build_weight, 1.0)
	history.redo()
	assert_near(data.get_height(30, 30), 6.0, 0.01)
	data.set_height(30, 50, 15.0) # Sculpted on B, which only is built again because of A.
	b.move_point(0, Vector3(30, 12, 6))
	a.move_point(0, Vector3(5, 6, 34))
	a.apply_to_landscape()
	assert_near(data.get_height(30, 50), 15.0, 0.0, "work on the other road stays")
	data.set_height(30, 50, before[50 * 63 + 30])
	b.weight = 3.0
	b.apply_to_landscape()
	assert_near(data.get_height(30, 32), 12.0, 0.01, "B is over A")
	data.set_height(30, 50, 12.0)
	# Taken back from the top, nothing is left of either.
	LandscapeOps.take_back(data, b.build_record)
	LandscapeOps.take_back(data, a.build_record)
	assert_true(data.heights == before, "ground is whole")
	assert_true(data.weights == weights, "paint is whole")
	history.free()
	landscape.free()


func test_a_narrow_path_has_no_gaps() -> void:
	# Narrower than the grid, so that no vertex may lie in its flat part.
	for turn: float in [0.0, 0.2, 0.5, PI / 4.0, 1.2, 2.2]:
		var data: LandscapeData = _bumpy()
		var along: Vector3 = Vector3(cos(turn), 0, sin(turn))
		var from: Vector3 = Vector3(31.5, 4, 31.5) - along * 16.0
		_apply(data, [from, from + along * 32.0], 0.5, 0.4, true, true, 2)
		for i: int in range(4, 57):
			var place: Vector3 = from + along * (i * 0.5)
			var here: Vector2 = Vector2(place.x, place.z)
			assert_near(data.sample_height(here, true), 4.0, 0.25, "height at %s, turned %s" % [here, turn])
			var corner: Vector2i = Vector2i(here.floor())
			var part: Vector2 = here - here.floor()
			var paint: float = lerpf(
				lerpf(data.get_weight(corner.x, corner.y, 2), data.get_weight(corner.x + 1, corner.y, 2), part.x),
				lerpf(data.get_weight(corner.x, corner.y + 1, 2), data.get_weight(corner.x + 1, corner.y + 1, 2), part.x), part.y)
			assert_true(paint > 150.0, "paint %d at %s, turned %s" % [paint, here, turn])


## The steepest step between neighbouring points on the road, away from its edges.
func _steepest_on(landscape: Landscape, path: LandscapeSpline) -> float:
	var shape: Dictionary = path.get_shape(landscape, 0.5)
	var points: PackedVector3Array = shape["points"]
	var worst: float = 0.0
	for side: float in [-1.8, 0.0, 1.8]:
		var last: float = NAN
		var last_at: Vector2 = Vector2.ZERO
		for i: int in range(1, points.size() - 1):
			var along: Vector3 = (points[i + 1] - points[i - 1]).normalized()
			var at: Vector2 = Vector2(points[i].x - along.z * side, points[i].z + along.x * side)
			var here: float = landscape.data.sample_height(at, true)
			if not is_nan(last):
				worst = maxf(worst, absf(here - last) / maxf(at.distance_to(last_at), 0.5))
			last = here
			last_at = at
	return worst


func _flat_landscape() -> Landscape:
	var landscape: Landscape = Landscape.new()
	landscape.data = LandscapeData.new()
	landscape.data.create(31, Vector2i(3, 3), 1.0)
	root.add_child(landscape)
	return landscape


func _looping_path(landscape: Landscape, places: PackedVector3Array) -> LandscapeSpline:
	var path: LandscapeSpline = LandscapeSpline.new()
	landscape.add_child(path)
	for place: Vector3 in places:
		path.add_point(place)
	for i: int in places.size():
		path.set_width(i, 5.0)
		path.set_falloff(i, 2.0)
	return path


func test_a_path_that_crosses_itself_meets_at_one_height() -> void:
	for rise: float in [1.4, 3.0]:
		for lean: float in [0.0, 14.0]:
			var landscape: Landscape = _flat_landscape()
			var path: LandscapeSpline = _looping_path(landscape, [Vector3(5, 0, 40), Vector3(45, 0, 40), Vector3(80, 0.5 * rise, 25), Vector3(60, rise, 8), Vector3(40 - lean, rise, 20), Vector3(40 + lean, rise, 60), Vector3(40 + lean, rise, 85)])
			path.apply_to_landscape()
			var steepest: float = _steepest_on(landscape, path)
			assert_true(steepest < 0.45, "rise %s, lean %s: slope %.2f" % [rise, lean, steepest])
			assert_near(landscape.data.get_height(8, 40), 0.0, 0.05, "far from the crossing nothing changes")
			landscape.free()


func test_a_path_that_ends_on_its_own_road_meets_it() -> void:
	var landscape: Landscape = _flat_landscape()
	var path: LandscapeSpline = _looping_path(landscape, [Vector3(5, 0, 60), Vector3(75, 0, 60), Vector3(80, 1, 20), Vector3(40, 2, 20), Vector3(40, 2, 59)])
	path.round_corners = false
	path.apply_to_landscape()
	assert_true(_steepest_on(landscape, path) < 0.45, "slope %.2f" % _steepest_on(landscape, path))
	landscape.free()


func test_a_path_without_a_crossing_keeps_its_heights() -> void:
	var landscape: Landscape = _flat_landscape()
	var path: LandscapeSpline = _looping_path(landscape, [Vector3(5, 0, 40), Vector3(45, 2, 40), Vector3(45, 5, 48), Vector3(5, 7, 50)])
	var points: PackedVector3Array = path.get_shape(landscape, 1.0)["points"]
	assert_near(points[0].y, 0.0, 0.001)
	assert_near(points[-1].y, 7.0, 0.001)
	var plain: PackedVector3Array = []
	for i: int in 3:
		for s: int in ceili(path.curve.get_point_position(i).distance_to(path.curve.get_point_position(i + 1))):
			plain.append(path.curve.sample(i, float(s) / ceili(path.curve.get_point_position(i).distance_to(path.curve.get_point_position(i + 1)))))
	for i: int in plain.size():
		assert_near(points[i].y, plain[i].y, 0.0001)
	landscape.free()


func test_a_road_that_rises_and_gets_narrower_has_no_step() -> void:
	var landscape: Landscape = _flat_landscape()
	var path: LandscapeSpline = LandscapeSpline.new()
	landscape.add_child(path)
	path.add_point(Vector3(5, 0, 30))
	path.add_point(Vector3(30, 5, 30))
	path.add_point(Vector3(33, 5.6, 30))
	path.add_point(Vector3(55, 10, 30))
	path.round_corners = false
	path.widths = [20.0, 20.0, 16.0, 16.0]
	path.apply_to_landscape()
	for z: int in range(24, 37):
		for x: int in range(8, 52):
			var rise: float = landscape.data.get_height(x + 1, z) - landscape.data.get_height(x, z)
			assert_true(absf(rise) < 0.3, "step %.2f at %d %d" % [rise, x, z])
	landscape.free()

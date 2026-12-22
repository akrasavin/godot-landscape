extends "res://tests/landscape/assert.gd"


func _make(quads: int = 31, components: Vector2i = Vector2i(2, 2)) -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(quads, components, 1.0)
	var heights: PackedFloat32Array = data.heights
	var count: Vector2i = data.get_vertex_count()
	for z: int in count.y:
		for x: int in count.x:
			heights[z * count.x + x] = sin(x * 0.15) * 3.0 + cos(z * 0.1) * 2.0
	data.heights = heights
	return data


func _node(data: LandscapeData) -> Landscape:
	var landscape: Landscape = Landscape.new()
	landscape.data = data
	root.add_child(landscape)
	return landscape


func test_resample_preserves_world_shape() -> void:
	for target: Array in [[63, 0.5], [31, 0.5], [63, 1.0], [31, 0.75]]:
		var data: LandscapeData = _make()
		var points: Array[Vector2] = [Vector2(3, 5), Vector2(20.5, 40.25), Vector2(61, 61), Vector2(0, 30), Vector2(33.3, 12.7)]
		var before: Array[float] = []
		for point: Vector2 in points:
			before.append(data.sample_height(point))
		data.resample(target[0], target[1])
		assert_true(data.is_valid())
		assert_near(data.vertex_spacing, target[1])
		var side: float = data.components.x * data.component_quads * data.vertex_spacing
		assert_true(side >= 62.0 - 0.01 and side < 62.0 + target[0] * target[1], "covers the old ground: %f" % side)
		for i: int in points.size():
			assert_near(data.sample_height(points[i]), before[i], 0.05, "%s at %s" % [target, points[i]])


func test_resample_keeps_paint_holes_and_missing_chunks() -> void:
	var data: LandscapeData = _make()
	for z: int in range(5, 12):
		for x: int in range(5, 12):
			data.set_weights(x, z, PackedByteArray([0, 255, 0, 0, 0, 0, 0, 0]))
	data.set_hole(20, 20, true)
	data.set_component_active(Vector2i(1, 1), false)
	data.resample(31, 0.5)
	assert_eq(data.components, Vector2i(4, 4))
	assert_eq(data.get_weight(16, 16, 1), 255)
	assert_true(data.is_hole(40, 40) and data.is_hole(41, 41) and not data.is_hole(42, 42))
	assert_eq(data.is_component_active(Vector2i(3, 3)), false)
	assert_eq(data.is_component_active(Vector2i(1, 3)), true)
	for i: int in data.weights.size() / 8:
		var sum: int = 0
		for layer: int in 8:
			sum += data.weights[i * 8 + layer]
		if sum != 255:
			assert_eq(sum, 255, "weights at %d" % i)
			break


func test_expand_negative_keeps_world_heights() -> void:
	var data: LandscapeData = _make()
	data.set_weights(4, 4, PackedByteArray([0, 255, 0, 0, 0, 0, 0, 0]))
	data.set_hole(6, 6, true)
	var before: float = data.sample_height(Vector2(10.5, 20.25))
	assert_eq(data.expand_to_include(Vector2i(-1, 2)), Vector2i(1, 0))
	assert_eq(data.components, Vector2i(3, 3))
	assert_near(data.sample_height(Vector2(41.5, 20.25)), before)
	assert_eq(data.get_weight(35, 4, 1), 255)
	assert_true(data.is_hole(37, 6))
	assert_true(data.is_component_active(Vector2i(0, 2)), "the new chunk")
	assert_eq(data.is_component_active(Vector2i(0, 0)), false, "only the asked chunk appears")
	assert_near(data.get_height(0, 5), data.get_height(31, 5), 0.001, "continues the edge")


func test_new_terrain_covers_the_image() -> void:
	var image: Image = Image.create_empty(64, 100, false, Image.FORMAT_RF)
	image.fill(Color(7.5, 0.0, 0.0))
	var data: LandscapeData = LandscapeData.new()
	data.create(63, LandscapeGridEdit.fit_components(image.get_size(), 63), 2.0)
	data.set_heights_image(image)
	assert_eq(data.components, Vector2i(1, 2))
	assert_near(data.get_height(50, 120), 7.5)
	image.set_pixel(63, 0, Color(3.0, 0.0, 0.0))
	image.crop(64, 64)
	data.create(63, LandscapeGridEdit.fit_components(image.get_size(), 63), 2.0)
	data.set_heights_image(image)
	assert_eq(data.components, Vector2i(1, 1))
	assert_near(data.get_height(63, 0), 3.0, 0.0001, "an exact fit is copied unchanged")


func test_heights_image_onto_existing_grid() -> void:
	var data: LandscapeData = _make()
	data.set_weights(4, 4, PackedByteArray([0, 255, 0, 0, 0, 0, 0, 0]))
	var image: Image = Image.create_empty(10, 10, false, Image.FORMAT_RF)
	image.fill(Color(4.0, 0.0, 0.0))
	data.set_heights_image(image)
	assert_near(data.get_height(62, 62), 4.0)
	assert_eq(data.get_weight(4, 4, 1), 255, "paint stays")


func test_state_roundtrip() -> void:
	var data: LandscapeData = _make()
	data.set_component_active(Vector2i(1, 0), false)
	var state: Dictionary = data.get_state()
	var heights: PackedFloat32Array = data.heights
	data.resample(63, 0.5)
	data.set_state(state)
	assert_eq(data.components, Vector2i(2, 2))
	assert_near(data.vertex_spacing, 1.0)
	assert_true(data.heights == heights)
	assert_eq(data.is_component_active(Vector2i(1, 0)), false)


func test_add_chunk_outside_keeps_the_world_still() -> void:
	var landscape: Landscape = _node(_make())
	landscape.position = Vector3(100.0, 5.0, -20.0)
	var history: UndoRedo = UndoRedo.new()
	var probe: Vector3 = Vector3(110.5, 0.0, 3.5)
	var before: float = landscape.get_height(probe)
	var edit: LandscapeChunkStroke = LandscapeChunkStroke.new()
	edit.begin(landscape, true, history)
	edit.touch(Vector2i(-1, 0))
	edit.end()
	assert_eq(landscape.position, Vector3(69.0, 5.0, -20.0))
	assert_near(landscape.get_height(probe), before)
	assert_eq(is_nan(landscape.get_height(Vector3(80.0, 0.0, 0.0))), false, "new ground")
	history.undo()
	assert_eq(landscape.position, Vector3(100.0, 5.0, -20.0))
	assert_eq(landscape.data.components, Vector2i(2, 2))
	assert_near(landscape.get_height(probe), before)
	history.redo()
	assert_eq(landscape.data.components, Vector2i(3, 2))
	history.free()
	landscape.free()


func test_remove_chunks_is_one_undo_step() -> void:
	var landscape: Landscape = _node(_make())
	var history: UndoRedo = UndoRedo.new()
	var edit: LandscapeChunkStroke = LandscapeChunkStroke.new()
	edit.begin(landscape, false, history)
	for component: Vector2i in [Vector2i(0, 0), Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(9, 9)]:
		edit.touch(component)
	edit.end()
	assert_eq(landscape.data.is_component_active(Vector2i(0, 0)), false)
	assert_eq(landscape.data.is_component_active(Vector2i(0, 1)), true, "the last chunk stays")
	history.undo()
	assert_eq(landscape.data.component_active, PackedByteArray([1, 1, 1, 1]))
	assert_eq(history.has_undo(), false, "one step")
	history.redo()
	assert_eq(landscape.data.component_active, PackedByteArray([0, 0, 1, 0]))
	history.free()
	landscape.free()


func test_far_chunks_cannot_be_added() -> void:
	var landscape: Landscape = _node(_make())
	var edit: LandscapeChunkStroke = LandscapeChunkStroke.new()
	assert_eq(LandscapeChunkStroke.can_change(landscape.data, Vector2i(5, 0), true), false)
	assert_eq(LandscapeChunkStroke.can_change(landscape.data, Vector2i(2, 0), true), true)
	assert_eq(LandscapeChunkStroke.can_change(landscape.data, Vector2i(2, 2), true), false, "corners do not touch")
	edit.begin(landscape, true, null)
	edit.touch(Vector2i(5, 0))
	edit.end()
	assert_eq(landscape.data.components, Vector2i(2, 2))
	landscape.free()


func test_grid_edits_undo() -> void:
	var landscape: Landscape = _node(_make())
	var history: UndoRedo = UndoRedo.new()
	var heights: PackedFloat32Array = landscape.data.heights
	LandscapeGridEdit.resample(landscape, 63, 0.5, history)
	assert_eq(landscape.data.component_quads, 63)
	var image: Image = Image.create_empty(8, 8, false, Image.FORMAT_RF)
	LandscapeGridEdit.set_heights(landscape, image, history)
	assert_near(landscape.data.get_height(30, 30), 0.0)
	history.undo()
	history.undo()
	assert_eq(landscape.data.component_quads, 31)
	assert_true(landscape.data.heights == heights)
	history.free()
	landscape.free()


func test_children_stay_when_the_grid_grows() -> void:
	var landscape: Landscape = _node(_make())
	var child: Node3D = Node3D.new()
	landscape.add_child(child)
	child.position = Vector3(5.0, 1.0, 6.0)
	var before: Vector3 = child.global_position
	var history: UndoRedo = UndoRedo.new()
	var edit: LandscapeChunkStroke = LandscapeChunkStroke.new()
	edit.begin(landscape, true, history)
	edit.touch(Vector2i(0, -1))
	edit.touch(Vector2i(-1, 0))
	edit.end()
	assert_eq(landscape.data.components, Vector2i(3, 3))
	assert_eq(child.global_position, before)
	history.undo()
	assert_eq(child.position, Vector3(5.0, 1.0, 6.0))
	assert_eq(child.global_position, before)
	history.redo()
	assert_eq(child.global_position, before)
	history.free()
	landscape.free()


func test_pick_finds_chunks_and_free_places() -> void:
	var data: LandscapeData = _make()
	data.set_component_active(Vector2i(1, 0), false)
	var landscape: Landscape = _node(data)
	landscape.position = Vector3(10.0, 2.0, 0.0)
	var down: Vector3 = Vector3(0.1, -1.0, 0.05).normalized()
	var above: Callable = func(x: float, z: float) -> Vector3: return Vector3(x + 10.0, 2.0, z) - down * 50.0
	assert_eq(LandscapeChunkTool.pick(landscape, above.call(15.0, 15.0), down, 500.0, false), Vector2i(0, 0))
	assert_eq(LandscapeChunkTool.pick(landscape, above.call(45.0, 15.0), down, 500.0, false), LandscapeChunkTool.NONE)
	assert_eq(LandscapeChunkTool.pick(landscape, above.call(45.0, 15.0), down, 500.0, true), Vector2i(1, 0))
	assert_eq(LandscapeChunkTool.pick(landscape, above.call(-15.0, 15.0), down, 500.0, true), Vector2i(-1, 0))
	assert_eq(LandscapeChunkTool.pick(landscape, above.call(15.0, 15.0), down, 500.0, true), Vector2i(0, 0))
	assert_eq(LandscapeChunkTool.pick(landscape, above.call(15.0, 15.0), Vector3.UP, 500.0, true), LandscapeChunkTool.NONE)
	landscape.free()


func test_size_problems_are_named() -> void:
	assert_eq(LandscapeData.get_size_problem(63, Vector2i(4, 4)), "")
	for bad: Array in [[64, Vector2i(1, 1)], [63, Vector2i(0, 1)], [31, Vector2i(64, 64)], [255, Vector2i(40, 40)]]:
		assert_true(LandscapeData.get_size_problem(bad[0], bad[1]) != "", str(bad))


func test_weight_import_undoes() -> void:
	DirAccess.make_dir_recursive_absolute("user://landscape_io")
	var landscape: Landscape = _node(_make())
	landscape.data.layer_count = 2
	var white: Image = Image.create_empty(4, 4, false, Image.FORMAT_L8)
	white.fill(Color.WHITE)
	white.save_png("user://landscape_io/white.png")
	var history: UndoRedo = UndoRedo.new()
	assert_eq(LandscapeGridEdit.import_weights(landscape, 1, "user://landscape_io/white.png", history), "")
	assert_eq(landscape.data.get_weight(30, 30, 1), 255)
	history.undo()
	assert_eq(landscape.data.get_weight(30, 30, 1), 0)
	assert_eq(landscape.data.get_weight(30, 30, 0), 255)
	history.free()
	landscape.free()

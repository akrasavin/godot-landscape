extends "res://tests/landscape/assert.gd"

const STEP: float = 1.0 / 60.0
const CENTER: Vector2 = Vector2(15.0, 15.0)


func _make() -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(2, 1), 1.0)
	return data


func _brush(radius: float, strength: float = 1.0, falloff: float = 0.5) -> LandscapeBrush:
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = radius
	brush.strength = strength
	brush.falloff = falloff
	return brush


func _bad_sums(data: LandscapeData) -> int:
	var bad: int = 0
	var weights: PackedByteArray = data.weights
	for vertex: int in weights.size() / 8:
		var sum: int = 0
		for layer: int in 8:
			sum += weights[vertex * 8 + layer]
		bad += int(sum != 255)
	return bad


func _paint(data: LandscapeData, layer: int, brush: LandscapeBrush, steps: int, center: Vector2 = CENTER) -> void:
	for i: int in steps:
		LandscapeOps.paint_weight(data, center, brush, STEP, layer)


func test_paint_weight_sum_255() -> void:
	var data: LandscapeData = _make()
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 7
	for i: int in 200:
		var layer: int = [7, 3, 7, 0][i % 4]
		var brush: LandscapeBrush = _brush(random.randf_range(2.0, 20.0), random.randf_range(0.01, 1.0))
		brush.invert = i % 5 == 0
		var center: Vector2 = Vector2(random.randf_range(0.0, 62.0), random.randf_range(0.0, 31.0))
		LandscapeOps.paint_weight(data, center, brush, 0.05, layer)
		LandscapeOps.smooth_weight(data, center, brush, 0.05, layer, 2)
		LandscapeOps.noise_weight(data, center, brush, 0.05, layer, 3, 8.0)
		LandscapeOps.paint_weight(data, center, brush, 0.05, layer, 0.4)
	assert_eq(_bad_sums(data), 0, "vertices whose weights do not add up")
	assert_true(data.get_weight(15, 15, 7) + data.get_weight(15, 15, 3) > 0, "something was painted")


func test_paint_full_strength_reaches_255() -> void:
	var data: LandscapeData = _make()
	_paint(data, 3, _brush(6.0), 30)
	assert_eq(data.get_weight(15, 15, 3), 255)
	assert_eq(data.get_weight(15, 15, 0), 0)
	assert_eq(data.get_weight(30, 15, 0), 255, "outside the brush")


func test_paint_stops_at_the_coverage_limit() -> void:
	var data: LandscapeData = _make()
	data.set_weights(16, 15, PackedByteArray([0, 255, 0, 0, 0, 0, 0, 0]))
	var brush: LandscapeBrush = _brush(6.0)
	for i: int in 60:
		LandscapeOps.paint_weight(data, CENTER, brush, STEP, 1, 0.4)
	assert_eq(data.get_weight(15, 15, 1), 102)
	assert_eq(data.get_weight(16, 15, 1), 255, "stronger paint is left alone")
	brush.invert = true
	for i: int in 60:
		LandscapeOps.paint_weight(data, CENTER, brush, STEP, 1, 0.4)
	assert_eq(data.get_weight(15, 15, 1), 0, "erasing ignores the limit")


func test_weak_paint_is_not_lost_to_rounding() -> void:
	var data: LandscapeData = _make()
	# 0.02 * 10 per second for 2 seconds is 40 %.
	_paint(data, 1, _brush(8.0, 0.02, 0.0), 120)
	assert_near(data.get_weight(15, 15, 1), 102.0, 14.0)


func test_invert_erases_to_the_base_layer() -> void:
	var data: LandscapeData = _make()
	var brush: LandscapeBrush = _brush(6.0)
	_paint(data, 2, brush, 30)
	brush.invert = true
	_paint(data, 2, brush, 30)
	assert_eq(data.get_weight(15, 15, 2), 0)
	assert_eq(data.get_weight(15, 15, 0), 255)
	_paint(data, 0, brush, 30)
	assert_eq(data.get_weight(15, 15, 0), 255, "the last layer cannot be erased")


func test_paint_keeps_ratio_of_other_layers() -> void:
	var data: LandscapeData = _make()
	data.set_weights(15, 15, PackedByteArray([0, 170, 85, 0, 0, 0, 0, 0]))
	for i: int in 30:
		LandscapeOps.paint_weight(data, CENTER, _brush(0.5, 1.0, 0.0), 0.05, 4, 0.4)
	assert_eq(data.get_weight(15, 15, 4), 102)
	assert_eq(data.get_weight(15, 15, 1), 102)
	assert_eq(data.get_weight(15, 15, 2), 51)


func test_smooth_weight_softens_an_edge() -> void:
	var data: LandscapeData = _make()
	for z: int in 32:
		for x: int in range(15, 63):
			data.set_weights(x, z, PackedByteArray([0, 255, 0, 0, 0, 0, 0, 0]))
	for i: int in 60:
		LandscapeOps.smooth_weight(data, CENTER, _brush(6.0), STEP, 1, 2)
	assert_true(data.get_weight(14, 15, 1) > 40, "left of the edge rises")
	assert_true(data.get_weight(15, 15, 1) < 215, "right of the edge falls")


func test_noise_weight_is_uneven_and_repeatable() -> void:
	var first: LandscapeData = _make()
	var second: LandscapeData = _make()
	for data: LandscapeData in [first, second]:
		for i: int in 20:
			LandscapeOps.noise_weight(data, CENTER, _brush(12.0), STEP, 1, 5, 6.0)
	var low: int = 255
	var high: int = 0
	for x: int in range(8, 23):
		low = mini(low, first.get_weight(x, 15, 1))
		high = maxi(high, first.get_weight(x, 15, 1))
		assert_near(first.get_weight(x, 15, 1), second.get_weight(x, 15, 1), 24.0, "same seed")
	assert_true(high - low > 60, "patchy: %d..%d" % [low, high])


func test_paint_rejects_bad_input() -> void:
	var data: LandscapeData = _make()
	assert_eq(LandscapeOps.paint_weight(data, CENTER, _brush(4.0), STEP, 8), Rect2i())
	assert_eq(LandscapeOps.paint_weight(data, CENTER, _brush(4.0), STEP, -1), Rect2i())
	assert_eq(LandscapeOps.paint_weight(data, Vector2(500.0, 0.0), _brush(4.0), STEP, 1), Rect2i())


func test_remap_layers_reorders_and_removes() -> void:
	var data: LandscapeData = _make()
	data.set_weights(3, 3, PackedByteArray([55, 100, 100, 0, 0, 0, 0, 0]))
	data.set_weights(4, 4, PackedByteArray([0, 255, 0, 0, 0, 0, 0, 0]))
	# Layer 1 is removed; layers 0 and 2 swap places.
	data.remap_layers(PackedInt32Array([2, 0]))
	assert_eq(_bad_sums(data), 0)
	assert_near(data.get_weight(3, 3, 0), 164.5, 1.0)
	assert_near(data.get_weight(3, 3, 1), 90.5, 1.0)
	assert_eq(data.get_weight(4, 4, 0), 255, "nothing left: the base layer fills in")
	assert_true(data.is_modified())


func test_paint_stroke_undo() -> void:
	var landscape: Landscape = Landscape.new()
	landscape.data = _make()
	root.add_child(landscape)
	var history: UndoRedo = UndoRedo.new()
	var before: PackedByteArray = landscape.data.weights
	var heights: PackedFloat32Array = landscape.data.heights
	var tool: LandscapePaintTool = LandscapePaintTool.new()
	tool.layer = 2
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, tool, _brush(6.0), Vector3(15.0, 0.0, 15.0), history)
	for i: int in 30:
		stroke.update(Vector2(15.0 + i, 15.0), STEP)
	stroke.end()
	var after: PackedByteArray = landscape.data.weights
	assert_true(after != before, "painted")
	assert_true(landscape.data.heights == heights, "heights untouched")
	history.undo()
	assert_true(landscape.data.weights == before, "undo")
	history.redo()
	assert_true(landscape.data.weights == after, "redo")
	history.free()
	landscape.free()

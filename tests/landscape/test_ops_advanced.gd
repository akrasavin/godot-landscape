extends "res://tests/landscape/assert.gd"

const STEP: float = 1.0 / 60.0


func _make(components: Vector2i = Vector2i(2, 2), spacing: float = 1.0) -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, components, spacing)
	return data


func _bumpy(components: Vector2i = Vector2i(2, 2)) -> LandscapeData:
	var data: LandscapeData = _make(components)
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.frequency = 0.05
	var size: Vector2i = data.get_vertex_count()
	for z: int in size.y:
		for x: int in size.x:
			data.set_height(x, z, noise.get_noise_2d(x, z) * 10.0)
	return data


func _brush(radius: float, strength: float = 1.0) -> LandscapeBrush:
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = radius
	brush.strength = strength
	return brush


func test_ramp_linear_along_axis() -> void:
	var data: LandscapeData = _bumpy()
	LandscapeOps.ramp(data, Vector3(10.0, 0.0, 30.0), Vector3(50.0, 20.0, 30.0), 8.0, 0.0)
	for x: int in range(10, 51, 5):
		for z: int in [27, 30, 33]:
			assert_near(data.get_height(x, z), (x - 10) * 0.5, 0.001, "at %d, %d" % [x, z])


func test_ramp_leaves_the_rest_alone() -> void:
	var data: LandscapeData = _bumpy()
	var before: PackedFloat32Array = data.heights
	var from: Vector3 = Vector3(12.0, 1.0, 12.0)
	var to: Vector3 = Vector3(40.0, 9.0, 33.0)
	var rect: Rect2i = LandscapeOps.ramp(data, from, to, 6.0, 3.0)
	assert_true(LandscapeOps.ramp_rect(data, from, to, 6.0, 3.0).encloses(rect), "undo area is too small")
	var size: Vector2i = data.get_vertex_count()
	for z: int in size.y:
		for x: int in size.x:
			if not rect.has_point(Vector2i(x, z)) and data.get_height(x, z) != before[z * size.x + x]:
				assert_true(false, "changed outside the rect at %d, %d" % [x, z])
				return
	assert_eq(data.get_height(5, 50), before[50 * size.x + 5])


func test_ramp_side_falloff_blends() -> void:
	var data: LandscapeData = _make()
	LandscapeOps.ramp(data, Vector3(10.0, 10.0, 30.0), Vector3(50.0, 10.0, 30.0), 8.0, 4.0)
	assert_near(data.get_height(30, 34), 10.0, 0.001)
	assert_near(data.get_height(30, 36), 5.0, 0.001)
	assert_near(data.get_height(30, 38), 0.0, 0.001)


func test_ramp_without_length_does_nothing() -> void:
	var data: LandscapeData = _bumpy()
	var before: PackedFloat32Array = data.heights
	assert_true(not LandscapeOps.ramp(data, Vector3(9.0, 5.0, 9.0), Vector3(9.0, 8.0, 9.0), 8.0, 4.0).has_area())
	assert_true(data.heights == before)


func test_noise_deterministic_seed() -> void:
	var a: LandscapeData = _make()
	var b: LandscapeData = _make()
	var c: LandscapeData = _make()
	LandscapeOps.noise(a, Vector2(30.0, 30.0), _brush(20.0), 0.5, 3, 8.0, 4.0)
	LandscapeOps.noise(b, Vector2(30.0, 30.0), _brush(20.0), 0.5, 3, 8.0, 4.0)
	LandscapeOps.noise(c, Vector2(30.0, 30.0), _brush(20.0), 0.5, 4, 8.0, 4.0)
	assert_true(a.heights == b.heights, "same seed, other result")
	assert_true(a.heights != c.heights, "the seed has no effect")
	var low: float = INF
	var high: float = -INF
	for h: float in a.heights:
		low = minf(low, h)
		high = maxf(high, h)
	assert_true(low < -0.1 and high > 0.1, "noise should go up and down: %f to %f" % [low, high])
	assert_true(low >= -2.0 and high <= 2.0, "more than amplitude times time")


func test_hole_brush_sets_and_fills() -> void:
	var data: LandscapeData = _make()
	var rect: Rect2i = LandscapeOps.paint_hole(data, Vector2(31.0, 31.0), _brush(3.0), true)
	assert_true(data.is_hole(31, 31) and data.is_hole(30, 30) and data.is_hole(28, 31))
	assert_true(not data.is_hole(27, 31))
	assert_true(not data.is_hole(34, 31))
	assert_true(LandscapeOps.hole_rect(data, Vector2(31.0, 31.0), _brush(3.0)).encloses(rect), "undo area is too small")
	LandscapeOps.paint_hole(data, Vector2(31.0, 31.0), _brush(4.0), false)
	assert_eq(data.holes.count(0), data.holes.size())


func test_hole_brush_at_the_edges() -> void:
	var data: LandscapeData = _make(Vector2i(1, 1))
	for corner: Vector2 in [Vector2.ZERO, Vector2(31.0, 31.0), Vector2(31.0, 0.0), Vector2(-20.0, 3.0)]:
		LandscapeOps.paint_hole(data, corner, _brush(3.0), true)
	assert_true(data.is_hole(0, 0) and data.is_hole(30, 30) and data.is_hole(30, 0))


func test_mirror_reflects() -> void:
	for axis: int in 4:
		var data: LandscapeData = _bumpy()
		data.set_hole(5, 7, true)
		data.set_hole(55, 50, true)
		var before: PackedFloat32Array = data.heights
		LandscapeOps.mirror(data, axis, false, 0.0)
		var last: int = data.get_vertex_count().x - 1
		var worst: float = 0.0
		var kept: bool = true
		for z: int in last + 1:
			for x: int in last + 1:
				var other: Vector2i = Vector2i(last - x, z) if axis < 2 else Vector2i(x, last - z)
				worst = maxf(worst, absf(data.get_height(x, z) - data.get_height(other.x, other.y)))
				var along: int = x if axis < 2 else z
				if (along < last / 2.0) == (axis % 2 == 0):
					kept = kept and data.get_height(x, z) == before[z * (last + 1) + x]
		assert_near(worst, 0.0, 0.0001, "axis %d" % axis)
		assert_true(kept, "axis %d changed the side it copies from" % axis)
		var source: Vector2i = Vector2i(5, 7) if axis % 2 == 0 else Vector2i(55, 50)
		var image: Vector2i = Vector2i(last - 1 - source.x, source.y) if axis < 2 else Vector2i(source.x, last - 1 - source.y)
		assert_true(data.is_hole(source.x, source.y) and data.is_hole(image.x, image.y), "holes, axis %d" % axis)
		assert_eq(data.holes.size() - data.holes.count(0), 2, "holes left over, axis %d" % axis)


func test_mirror_rotates_without_a_cliff() -> void:
	var data: LandscapeData = _bumpy()
	var natural: float = _steepest(data)
	LandscapeOps.mirror(data, LandscapeOps.MIRROR_X_LOW_TO_HIGH, true, 0.0)
	var cliff: float = _steepest(data)
	data = _bumpy()
	LandscapeOps.mirror(data, LandscapeOps.MIRROR_X_LOW_TO_HIGH, true, 10.0)
	var blended: float = _steepest(data)
	assert_true(cliff > natural * 2.0, "this ground needs no blending, so the test proves nothing")
	assert_true(blended < natural * 1.5, "step of %f m, ground alone %f, unblended %f" % [blended, natural, cliff])
	var last: int = data.get_vertex_count().x - 1
	for z: int in last + 1:
		for x: int in last + 1:
			if x % 9 == 0:
				assert_near(data.get_height(x, z), data.get_height(last - x, last - z), 0.001)


func test_mirror_takes_paint_along() -> void:
	var data: LandscapeData = _make()
	data.set_weights(4, 6, PackedByteArray([55, 200, 0, 0, 0, 0, 0, 0]))
	LandscapeOps.mirror(data, LandscapeOps.MIRROR_X_LOW_TO_HIGH, false, 0.0)
	assert_eq(data.get_weight(62 - 4, 6, 1), 200)
	assert_eq(data.get_weight(62 - 4, 6, 0), 55)


func test_paste_rotated_90() -> void:
	var data: LandscapeData = _make()
	data.set_height(3, 2, 5.0) # The far +X corner of the copied area.
	data.set_weights(3, 2, PackedByteArray([0, 255, 0, 0, 0, 0, 0, 0]))
	data.set_hole(2, 2, true)
	var region: LandscapeRegion = LandscapeOps.copy_region(data, Rect2i(0, 2, 4, 3))
	assert_eq(region.size, Vector2i(4, 3))
	LandscapeOps.paste_region(data, region, Vector2i(20, 20), 1, 1.5, 0.0)
	# A quarter turn takes +X to +Z, so 4 x 3 points become 3 x 4.
	assert_near(data.get_height(22, 23), 6.5)
	assert_near(data.get_height(20, 20), 1.5)
	assert_near(data.get_height(23, 20), 0.0)
	assert_eq(data.get_weight(22, 23, 1), 255)
	assert_true(data.is_hole(21, 22), "the hole did not turn along")


func test_paste_four_turns_change_nothing() -> void:
	var data: LandscapeData = _bumpy()
	var before: PackedFloat32Array = data.heights
	var region: LandscapeRegion = LandscapeOps.copy_region(data, Rect2i(5, 6, 9, 14))
	LandscapeOps.paste_region(data, region, Vector2i(5, 6), 4, 0.0, 0.0)
	assert_true(data.heights == before)


func test_paste_clips_at_edge() -> void:
	var data: LandscapeData = _bumpy()
	var region: LandscapeRegion = LandscapeOps.copy_region(data, Rect2i(10, 10, 12, 12))
	for at: Vector2i in [Vector2i(-6, -6), Vector2i(57, 57), Vector2i(200, 0)]:
		LandscapeOps.paste_region(data, region, at, 0, 0.0, 0.0)
	assert_near(data.get_height(0, 0), region.heights[6 * 12 + 6])
	assert_near(data.get_height(62, 62), region.heights[5 * 12 + 5])
	assert_eq(LandscapeOps.copy_region(data, Rect2i(-5, -5, 10, 10)).size, Vector2i(5, 5))


func test_paste_blends_at_its_border() -> void:
	var data: LandscapeData = _make()
	var hill: LandscapeData = _make()
	hill.heights = _filled(hill.heights.size(), 8.0)
	var region: LandscapeRegion = LandscapeOps.copy_region(hill, Rect2i(0, 0, 21, 21))
	LandscapeOps.paste_region(data, region, Vector2i(10, 10), 0, 0.0, 5.0)
	assert_near(data.get_height(20, 20), 8.0)
	assert_near(data.get_height(10, 20), 0.0)
	assert_true(data.get_height(12, 20) > 0.5 and data.get_height(12, 20) < 7.5)


func test_nothing_touches_removed_chunks() -> void:
	var data: LandscapeData = _bumpy()
	data.set_component_active(Vector2i(1, 1), false)
	var before: PackedFloat32Array = data.heights
	var region: LandscapeRegion = LandscapeOps.copy_region(data, Rect2i(0, 0, 20, 20))
	LandscapeOps.ramp(data, Vector3(0.0, 0.0, 0.0), Vector3(60.0, 30.0, 60.0), 10.0, 5.0)
	LandscapeOps.paste_region(data, region, Vector2i(40, 40), 0, 0.0, 0.0)
	LandscapeOps.noise(data, Vector2(45.0, 45.0), _brush(15.0), 0.5, 1, 5.0, 5.0)
	LandscapeOps.erode_thermal(data, Vector2(45.0, 45.0), _brush(15.0), 0.5, 5.0, 4)
	LandscapeOps.erode_hydraulic(data, Vector2(45.0, 45.0), _brush(15.0), 0.5, {})
	LandscapeOps.paint_hole(data, Vector2(45.0, 45.0), _brush(5.0), true)
	assert_eq(data.get_height(45, 45), before[45 * 63 + 45])
	assert_true(not data.is_hole(45, 45))


func _filled(size: int, value: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = []
	out.resize(size)
	out.fill(value)
	return out


func _steepest(data: LandscapeData) -> float:
	var out: float = 0.0
	var size: Vector2i = data.get_vertex_count()
	for z: int in size.y:
		for x: int in range(1, size.x):
			out = maxf(out, absf(data.get_height(x, z) - data.get_height(x - 1, z)))
	return out

extends "res://tests/landscape/assert.gd"

const STEP: float = 1.0 / 60.0


func _make(components: Vector2i = Vector2i(1, 1)) -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, components, 1.0)
	return data


func _brush(radius: float, strength: float = 1.0, falloff: float = 0.5) -> LandscapeBrush:
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = radius
	brush.strength = strength
	brush.falloff = falloff
	return brush


func test_falloff_shapes() -> void:
	var brush: LandscapeBrush = _brush(10.0)
	var middle: Dictionary[int, float] = {
		LandscapeBrush.FALLOFF_SMOOTH: 0.5,
		LandscapeBrush.FALLOFF_LINEAR: 0.5,
		LandscapeBrush.FALLOFF_SPHERICAL: 0.8660,
		LandscapeBrush.FALLOFF_TIP: 0.1340,
	}
	for shape: int in middle:
		brush.falloff_shape = shape
		assert_near(brush.weight_at(Vector2(4.0, 0.0)), 1.0, 0.001, "inside %d" % shape)
		assert_near(brush.weight_at(Vector2(0.0, 7.5)), middle[shape], 0.001, "middle %d" % shape)
		assert_near(brush.weight_at(Vector2(10.01, 0.0)), 0.0, 0.001, "outside %d" % shape)


func test_zero_falloff_is_hard_edged() -> void:
	var brush: LandscapeBrush = _brush(10.0, 1.0, 0.0)
	assert_near(brush.weight_at(Vector2(9.9, 0.0)), 1.0)
	assert_near(brush.weight_at(Vector2(10.1, 0.0)), 0.0)


func _half_white() -> Image:
	var image: Image = Image.create_empty(16, 16, false, Image.FORMAT_L8)
	image.fill_rect(Rect2i(8, 0, 8, 16), Color.WHITE)
	return image


func test_alpha_masks_and_rotates() -> void:
	var brush: LandscapeBrush = _brush(10.0, 1.0, 0.0)
	brush.alpha = _half_white()
	assert_near(brush.weight_at(Vector2(5.0, 0.0)), 1.0)
	assert_near(brush.weight_at(Vector2(-5.0, 0.0)), 0.0)
	brush.alpha_rotation = PI
	assert_near(brush.weight_at(Vector2(5.0, 0.0)), 0.0)
	assert_near(brush.weight_at(Vector2(-5.0, 0.0)), 1.0)


func test_tiled_alpha_stays_with_the_ground() -> void:
	var brush: LandscapeBrush = _brush(10.0, 1.0, 0.0)
	brush.alpha = _half_white()
	brush.alpha_tiled = true
	brush.alpha_tile_size = 4.0
	assert_near(brush.weight_at(Vector2.ZERO, Vector2(3.0, 1.0)), 1.0)
	assert_near(brush.weight_at(Vector2.ZERO, Vector2(1.0, 1.0)), 0.0)
	assert_near(brush.weight_at(Vector2.ZERO, Vector2(7.0, 1.0)), 1.0)


func test_sculpt_raises_center_most() -> void:
	var data: LandscapeData = _make()
	var rect: Rect2i = LandscapeOps.sculpt(data, Vector2(15.0, 15.0), _brush(5.0), STEP)
	assert_near(data.get_height(15, 15), 10.0 * STEP)
	assert_true(data.get_height(19, 15) > 0.0 and data.get_height(19, 15) < data.get_height(15, 15))
	assert_near(data.get_height(21, 15), 0.0)
	assert_true(rect.has_point(Vector2i(15, 15)) and not rect.has_point(Vector2i(21, 15)), str(rect))


func test_sculpt_invert_lowers() -> void:
	var data: LandscapeData = _make()
	var brush: LandscapeBrush = _brush(5.0)
	brush.invert = true
	LandscapeOps.sculpt(data, Vector2(15.0, 15.0), brush, STEP)
	assert_true(data.get_height(15, 15) < 0.0)


func test_sculpt_clips_at_corner() -> void:
	var data: LandscapeData = _make()
	var rect: Rect2i = LandscapeOps.sculpt(data, Vector2.ZERO, _brush(20.0), STEP)
	assert_eq(rect.position, Vector2i.ZERO)
	assert_true(data.get_height(0, 0) > 0.0)
	assert_eq(LandscapeOps.sculpt(data, Vector2(500.0, 500.0), _brush(20.0), STEP), Rect2i(), "off terrain")
	assert_eq(LandscapeOps.sculpt(null, Vector2.ZERO, _brush(20.0), STEP), Rect2i(), "no data")


func test_sculpt_respects_spacing() -> void:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(1, 1), 2.0)
	LandscapeOps.sculpt(data, Vector2(30.0, 30.0), _brush(5.0), STEP)
	assert_near(data.get_height(15, 15), 10.0 * STEP)
	assert_near(data.get_height(18, 15), 0.0)


func test_inactive_component_untouched() -> void:
	var data: LandscapeData = _make(Vector2i(2, 1))
	data.set_component_active(Vector2i(1, 0), false)
	LandscapeOps.sculpt(data, Vector2(31.0, 15.0), _brush(8.0), STEP)
	assert_true(data.get_height(30, 15) > 0.0)
	assert_true(data.get_height(31, 15) > 0.0, "border belongs to the active side too")
	assert_near(data.get_height(33, 15), 0.0)


func test_smooth_reduces_spike() -> void:
	var data: LandscapeData = _make()
	data.set_height(15, 15, 10.0)
	LandscapeOps.smooth(data, Vector2(15.0, 15.0), _brush(5.0), STEP, 1)
	assert_true(data.get_height(15, 15) < 10.0 and data.get_height(15, 15) > 0.0)
	assert_true(data.get_height(16, 15) > 0.0)
	assert_near(data.get_height(16, 15), data.get_height(14, 15), 0.00001, "symmetric")


func test_smooth_keeps_flat_ground_flat() -> void:
	var data: LandscapeData = _make()
	var heights: PackedFloat32Array = data.heights
	heights.fill(3.0)
	data.heights = heights
	LandscapeOps.smooth(data, Vector2(0.0, 0.0), _brush(12.0), STEP, 4)
	assert_near(data.get_height(0, 0), 3.0)
	assert_near(data.get_height(6, 6), 3.0)


func _bumps() -> LandscapeData:
	var data: LandscapeData = _make()
	data.set_height(13, 15, 5.0)
	data.set_height(17, 15, -5.0)
	return data


func test_flatten_modes() -> void:
	var anchor: Vector3 = Vector3(15.0, 0.0, 15.0)
	var lower: LandscapeData = _bumps()
	LandscapeOps.flatten(lower, Vector2(15.0, 15.0), _brush(6.0), STEP, anchor, LandscapeOps.FLATTEN_LOWER)
	assert_true(lower.get_height(13, 15) < 5.0)
	assert_near(lower.get_height(17, 15), -5.0)
	var higher: LandscapeData = _bumps()
	LandscapeOps.flatten(higher, Vector2(15.0, 15.0), _brush(6.0), STEP, anchor, LandscapeOps.FLATTEN_RAISE)
	assert_near(higher.get_height(13, 15), 5.0)
	assert_true(higher.get_height(17, 15) > -5.0)


func test_flatten_reaches_target_plane() -> void:
	var data: LandscapeData = _bumps()
	var normal: Vector3 = Vector3(-1.0, 1.0, 0.0).normalized()
	for i: int in 200:
		LandscapeOps.flatten(data, Vector2(15.0, 15.0), _brush(6.0), STEP, Vector3(15.0, 2.0, 15.0), LandscapeOps.FLATTEN_BOTH, normal)
	assert_near(data.get_height(15, 15), 2.0, 0.01)
	assert_near(data.get_height(17, 15), 4.0, 0.01)


func test_brush_rect_covers_every_change() -> void:
	var data: LandscapeData = _make(Vector2i(2, 2))
	var brush: LandscapeBrush = _brush(7.3)
	var rect: Rect2i = LandscapeOps.brush_rect(data, Vector2(30.2, 29.7), brush)
	assert_true(rect.encloses(LandscapeOps.sculpt(data, Vector2(30.2, 29.7), brush, STEP)))


func test_modified_flag() -> void:
	var data: LandscapeData = _make()
	DirAccess.make_dir_recursive_absolute("user://landscape_test")
	data.save_atomic("user://landscape_test/flag.res")
	assert_true(not data.is_modified(), "clean after saving")
	LandscapeOps.sculpt(data, Vector2(15.0, 15.0), _brush(5.0), STEP)
	assert_true(data.is_modified(), "sculpting marks it")
	var loaded: LandscapeData = ResourceLoader.load("user://landscape_test/flag.res", "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_true(not loaded.is_modified(), "clean after loading")

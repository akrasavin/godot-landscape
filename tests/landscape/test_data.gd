extends "res://tests/landscape/assert.gd"


func _make(quads: int, components: Vector2i, spacing: float = 1.0) -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(quads, components, spacing)
	return data


func test_create_dimensions() -> void:
	var data: LandscapeData = _make(63, Vector2i(2, 3))
	assert_eq(data.get_vertex_count(), Vector2i(127, 190))
	assert_eq(data.heights.size(), 127 * 190)
	assert_eq(data.get_weight(5, 5, 0), 255)
	assert_eq(data.get_weight(5, 5, 1), 0)


func test_invalid_quads_rejected() -> void:
	print("(expected error follows)")
	assert_eq(_make(50, Vector2i(1, 1)).components, Vector2i.ZERO)


func test_sample_bilinear() -> void:
	var data: LandscapeData = _make(31, Vector2i(1, 1))
	data.set_height(1, 0, 2.0)
	assert_near(data.sample_height(Vector2(0.5, 0.0)), 1.0)
	var wide: LandscapeData = _make(31, Vector2i(1, 1), 2.0)
	wide.set_height(1, 0, 2.0)
	assert_near(wide.sample_height(Vector2(1.0, 0.0)), 1.0)


func test_sample_far_edge_is_inside() -> void:
	assert_near(_make(31, Vector2i(1, 1)).sample_height(Vector2(31.0, 31.0)), 0.0)


func test_sample_outside_is_nan() -> void:
	var data: LandscapeData = _make(31, Vector2i(1, 1))
	assert_true(is_nan(data.sample_height(Vector2(-0.1, 5.0))))
	assert_true(is_nan(data.sample_height(Vector2(5.0, 31.1))))


func test_out_of_range_access_is_safe() -> void:
	var data: LandscapeData = _make(31, Vector2i(1, 1))
	data.set_height(-1, 0, 9.0)
	data.set_height(32, 0, 9.0)
	assert_near(data.get_height(-1, 0), 0.0)
	assert_near(data.get_height(0, 1), 0.0)


func test_hole_sample_is_nan() -> void:
	var data: LandscapeData = _make(31, Vector2i(1, 1))
	data.set_hole(5, 5, true)
	assert_true(is_nan(data.sample_height(Vector2(5.5, 5.5))))
	assert_near(data.sample_height(Vector2(4.5, 5.5)), 0.0)


func test_inactive_component_sample_is_nan() -> void:
	var data: LandscapeData = _make(31, Vector2i(2, 1))
	data.set_component_active(Vector2i(1, 0), false)
	assert_true(is_nan(data.sample_height(Vector2(40.0, 5.0))))
	assert_near(data.sample_height(Vector2(31.0, 5.0)), 0.0, 0.001, "shared border stays")


func test_sample_normal() -> void:
	var data: LandscapeData = _make(31, Vector2i(1, 1))
	for z: int in 32:
		for x: int in 32:
			data.set_height(x, z, float(x))
	var normal: Vector3 = data.sample_normal(Vector2(10.0, 10.0))
	assert_near(normal.x, -sqrt(0.5))
	assert_near(normal.y, sqrt(0.5))


func test_shared_edge_vertex_belongs_to_both_components() -> void:
	var data: LandscapeData = _make(63, Vector2i(2, 1))
	assert_eq(data.components_in_rect(Rect2i(63, 0, 1, 1)), [Vector2i(0, 0), Vector2i(1, 0)])
	assert_eq(data.components_in_rect(Rect2i(10, 0, 1, 1)), [Vector2i(0, 0)])


func test_region_changed_is_clipped() -> void:
	var data: LandscapeData = _make(31, Vector2i(1, 1))
	var seen: Array[Rect2i] = []
	data.region_changed.connect(func(rect: Rect2i, _channels: int) -> void: seen.append(rect))
	data.emit_changed_region(Rect2i(-5, 30, 10, 10), LandscapeData.CHANNEL_HEIGHT)
	assert_eq(seen, [Rect2i(0, 30, 5, 2)])

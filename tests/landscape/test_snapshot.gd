extends "res://tests/landscape/assert.gd"


func _random_data(quads: int, components: Vector2i) -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(quads, components, 1.0)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	var count: Vector2i = data.get_vertex_count()
	for z: int in count.y:
		for x: int in count.x:
			data.set_height(x, z, rng.randf_range(-50.0, 50.0))
			data.set_weights(x, z, PackedByteArray([rng.randi() % 100, 3, 0, 0, 0, 0, 0, 9]))
	data.set_hole(25, 25, true)
	return data


func _check_restore(data: LandscapeData, rect: Rect2i) -> void:
	var heights: PackedFloat32Array = data.heights
	var weights: PackedByteArray = data.weights
	var holes: PackedByteArray = data.holes
	var snap: PackedByteArray = data.snapshot(rect)
	for z: int in range(rect.position.y, rect.end.y):
		for x: int in range(rect.position.x, rect.end.x):
			data.set_height(x, z, 99.0)
			data.set_weights(x, z, PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8]))
			data.set_hole(x, z, false)
	assert_true(data.heights != heights, "scribble changed nothing")
	assert_eq(data.restore(snap), rect)
	assert_true(data.heights == heights, "heights differ")
	assert_true(data.weights == weights, "weights differ")
	assert_true(data.holes == holes, "holes differ")


func test_snapshot_roundtrip_exact() -> void:
	_check_restore(_random_data(63, Vector2i(1, 1)), Rect2i(5, 6, 40, 40))


func test_snapshot_spans_components_exact() -> void:
	_check_restore(_random_data(31, Vector2i(3, 3)), Rect2i(20, 20, 40, 40))


func test_snapshot_clips_rect() -> void:
	var data: LandscapeData = _random_data(31, Vector2i(1, 1))
	assert_eq(data.restore(data.snapshot(Rect2i(-10, 20, 20, 40))), Rect2i(0, 20, 10, 12))


func test_restore_rejects_garbage() -> void:
	var data: LandscapeData = _random_data(31, Vector2i(1, 1))
	var heights: PackedFloat32Array = data.heights
	print("(expected error follows)")
	assert_eq(data.restore(PackedByteArray([1, 2, 3])), Rect2i())
	assert_true(data.heights == heights)

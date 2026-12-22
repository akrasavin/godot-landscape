extends "res://tests/landscape/assert.gd"


func _make(quads: int, components: Vector2i, position: Vector3 = Vector3.ZERO) -> Landscape:
	var landscape: Landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(quads, components, 1.0)
	landscape.data = data
	root.add_child(landscape)
	landscape.position = position
	return landscape


func test_height_query_matches_data() -> void:
	var landscape: Landscape = _make(31, Vector2i(1, 1), Vector3(10.0, 1.0, 5.0))
	landscape.data.set_height(4, 4, 3.0)
	assert_near(landscape.get_height(Vector3(14.0, 0.0, 9.0)), 4.0)
	assert_true(is_nan(landscape.get_height(Vector3(0.0, 0.0, 0.0))))
	assert_near(landscape.get_normal(Vector3(30.0, 0.0, 20.0)).y, 1.0)
	landscape.free()


func test_no_data_is_safe() -> void:
	var landscape: Landscape = Landscape.new()
	root.add_child(landscape)
	await root.get_tree().process_frame
	assert_true(is_nan(landscape.get_height(Vector3.ZERO)))
	assert_eq(landscape.get_layer_weights(Vector3.ZERO).size(), 0)
	assert_eq(landscape.raycast_terrain(Vector3.UP, Vector3.DOWN, 10.0)["hit"], false)
	landscape.free()


func test_raycast_hits_flat() -> void:
	var landscape: Landscape = _make(31, Vector2i(1, 1), Vector3(0.0, 2.0, 0.0))
	var hit: Dictionary = landscape.raycast_terrain(Vector3(5.0, 10.0, 5.0), Vector3.DOWN, 100.0)
	assert_true(hit["hit"])
	assert_near((hit["position"] as Vector3).y, 2.0, 0.01)
	var slanted: Dictionary = landscape.raycast_terrain(Vector3(-20.0, 12.0, 5.0), Vector3(3.0, -1.0, 0.0), 100.0)
	assert_true((slanted["position"] as Vector3).distance_to(Vector3(10.0, 2.0, 5.0)) < 0.02, "slanted ray")
	assert_eq(landscape.raycast_terrain(Vector3(50.0, 10.0, 5.0), Vector3.DOWN, 100.0)["hit"], false)
	landscape.free()


func test_raycast_holes_only_when_asked() -> void:
	var landscape: Landscape = _make(31, Vector2i(1, 1))
	landscape.data.set_hole(5, 5, true)
	var from: Vector3 = Vector3(5.5, 10.0, 5.5)
	assert_eq(landscape.raycast_terrain(from, Vector3.DOWN, 100.0)["hit"], false)
	assert_eq(landscape.raycast_terrain(from, Vector3.DOWN, 100.0, true)["hit"], true)
	landscape.free()


func test_border_vertices_match_after_edit() -> void:
	var landscape: Landscape = _make(31, Vector2i(2, 1))
	await root.get_tree().process_frame
	landscape.data.set_height(31, 10, 7.0)
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	# Layers have a one-vertex apron, so vertex (31, 10) is pixel (32, 11) and (1, 11).
	var left: Color = landscape.debug_get_layer_pixel(LandscapeData.CHANNEL_HEIGHT, Vector2i(0, 0), Vector2i(32, 11))
	var right: Color = landscape.debug_get_layer_pixel(LandscapeData.CHANNEL_HEIGHT, Vector2i(1, 0), Vector2i(1, 11))
	assert_near(left.r, 7.0)
	assert_near(right.r, 7.0)
	landscape.free()


func test_apron_updates_neighbour() -> void:
	var landscape: Landscape = _make(31, Vector2i(2, 1))
	await root.get_tree().process_frame
	landscape.data.set_height(32, 10, 5.0)
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	assert_near(landscape.debug_get_layer_pixel(LandscapeData.CHANNEL_HEIGHT, Vector2i(0, 0), Vector2i(33, 11)).r, 5.0)
	landscape.free()


func test_replacing_data_and_recreating() -> void:
	var landscape: Landscape = _make(31, Vector2i(1, 1))
	await root.get_tree().process_frame
	landscape.data.create(63, Vector2i(2, 2), 1.0)
	landscape.data.set_height(100, 100, 4.0)
	await root.get_tree().process_frame
	await root.get_tree().process_frame
	assert_near(landscape.debug_get_layer_pixel(LandscapeData.CHANNEL_HEIGHT, Vector2i(1, 1), Vector2i(38, 38)).r, 4.0)
	landscape.data = null
	await root.get_tree().process_frame
	landscape.free()


func test_layer_weights() -> void:
	var landscape: Landscape = _make(31, Vector2i(1, 1))
	landscape.data.set_weights(3, 3, PackedByteArray([51, 204, 0, 0, 0, 0, 0, 0]))
	var weights: PackedFloat32Array = landscape.get_layer_weights(Vector3(3.0, 0.0, 3.0))
	assert_eq(weights.size(), 8)
	assert_near(weights[0], 0.2)
	assert_near(weights[1], 0.8)
	landscape.free()


func test_retro_skip_meta() -> void:
	var landscape: Landscape = _make(31, Vector2i(1, 1))
	assert_true(landscape.has_meta(&"ps_process_skip"))
	landscape.free()

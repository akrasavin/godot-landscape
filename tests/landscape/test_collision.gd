extends "res://tests/landscape/assert.gd"


func _make(components: Vector2i) -> Landscape:
	var landscape: Landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(31, components, 0.5)
	for z: int in data.get_vertex_count().y:
		for x: int in data.get_vertex_count().x:
			data.set_height(x, z, x * 0.2 - z * 0.1)
	landscape.data = data
	landscape.position = Vector3(3.0, 1.0, -2.0)
	return landscape


func _ray(landscape: Landscape, local: Vector2) -> Dictionary:
	var from: Vector3 = landscape.position + Vector3(local.x, 100.0, local.y)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 200.0)
	return landscape.get_world_3d().direct_space_state.intersect_ray(query)


func _settle() -> void:
	await root.get_tree().physics_frame
	await root.get_tree().physics_frame


func test_ray_hits_collision_at_render_height() -> void:
	var landscape: Landscape = _make(Vector2i(2, 2))
	root.add_child(landscape)
	await _settle()
	for local: Vector2 in [Vector2(1.3, 2.2), Vector2(15.4, 3.1), Vector2(15.6, 20.2), Vector2(30.9, 30.9), Vector2(0.1, 29.0)]:
		var hit: Dictionary = _ray(landscape, local)
		assert_true(not hit.is_empty(), "no hit at %s" % local)
		if not hit.is_empty():
			var point: Vector3 = hit["position"]
			assert_near(point.y, landscape.get_height(point), 0.01, str(local))
			assert_eq(hit["collider"], landscape, "collider")
	landscape.free()


func test_hole_has_no_collision() -> void:
	var landscape: Landscape = _make(Vector2i(1, 1))
	landscape.data.set_hole(10, 10, true)
	root.add_child(landscape)
	await _settle()
	assert_true(_ray(landscape, Vector2(5.25, 5.25)).is_empty(), "hit inside the hole")
	assert_true(not _ray(landscape, Vector2(4.75, 5.25)).is_empty(), "no hit beside the hole")
	landscape.free()


func test_inactive_component_no_collision() -> void:
	var landscape: Landscape = _make(Vector2i(2, 1))
	landscape.data.set_component_active(Vector2i(1, 0), false)
	root.add_child(landscape)
	await _settle()
	assert_true(_ray(landscape, Vector2(20.0, 5.0)).is_empty())
	assert_true(not _ray(landscape, Vector2(5.0, 5.0)).is_empty())
	landscape.free()


func test_rebuild_after_edit() -> void:
	var landscape: Landscape = _make(Vector2i(2, 1))
	root.add_child(landscape)
	await _settle()
	for z: int in range(4, 9):
		for x: int in range(4, 9):
			landscape.data.set_height(x, z, 20.0)
	landscape.rebuild_collision([Vector2i(0, 0)] as Array[Vector2i])
	await _settle()
	assert_near((_ray(landscape, Vector2(3.0, 3.0)).get("position", Vector3.ZERO) as Vector3).y, 21.0, 0.01)
	landscape.free()


func test_collision_follows_move_and_layer() -> void:
	var landscape: Landscape = _make(Vector2i(1, 1))
	root.add_child(landscape)
	landscape.position += Vector3(100.0, 0.0, 0.0)
	await _settle()
	assert_true(not _ray(landscape, Vector2(5.0, 5.0)).is_empty(), "moved")
	landscape.collision_layer = 0
	await _settle()
	assert_true(_ray(landscape, Vector2(5.0, 5.0)).is_empty(), "layer 0")
	landscape.free()


func test_navigation_bakes_landscape() -> void:
	var landscape: Landscape = _make(Vector2i(1, 1))
	root.add_child(landscape)
	var mesh: NavigationMesh = NavigationMesh.new()
	var source: NavigationMeshSourceGeometryData3D = NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(mesh, source, landscape)
	assert_eq(source.get_indices().size(), 31 * 31 * 6)
	landscape.free()

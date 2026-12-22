extends "res://tests/landscape/assert.gd"


func _landscape(slope: float = 0.0) -> Landscape:
	var landscape: Landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(2, 2), 1.0)
	for z: int in 63:
		for x: int in 63:
			data.set_height(x, z, 10.0 + x * slope)
	landscape.data = data
	root.add_child(landscape)
	return landscape


func _river(landscape: Landscape, places: PackedVector3Array) -> LandscapeRiver:
	var river: LandscapeRiver = LandscapeRiver.new()
	landscape.add_child(river)
	for place: Vector3 in places:
		river.add_point(place)
	river.widths = [6.0, 6.0]
	river.falloffs = [4.0, 4.0]
	river.depth = 2.0
	river.water_level = 0.5
	return river


func test_a_river_digs_its_bed_and_fills_it() -> void:
	var landscape: Landscape = _landscape()
	var before: PackedFloat32Array = landscape.data.heights
	var river: LandscapeRiver = _river(landscape, [Vector3(12, 10, 31), Vector3(50, 10, 31)])
	var history: UndoRedo = UndoRedo.new()
	assert_true(river.apply_to_landscape(history).has_area())
	assert_near(landscape.data.get_height(30, 31), 8.0, 0.001)
	assert_near(landscape.data.get_height(30, 40), 10.0, 0.001)
	river.update_surface()
	var box: AABB = river.get_surface().get_aabb()
	assert_near(box.position.y, 9.5, 0.01)
	assert_near(box.size.y, 0.0, 0.01, "still water is level")
	assert_true(box.size.z > 7.5 and box.size.z < 14.0, "the water reaches the banks: %s" % box)
	assert_true(box.position.x < 10.0 and box.position.x > 4.0, "and closes at its end: %s" % box)
	history.undo()
	assert_true(landscape.data.heights == before, "undo is not exact")
	history.free()
	landscape.free()


func test_water_never_runs_uphill() -> void:
	var landscape: Landscape = _landscape()
	var river: LandscapeRiver = _river(landscape, [Vector3(5, 12, 31), Vector3(20, 9, 31), Vector3(35, 14, 31), Vector3(55, 8, 31)])
	var points: PackedVector3Array = river.get_shape(landscape, 1.0)["points"]
	for i: int in points.size() - 1:
		assert_true(points[i + 1].y <= points[i].y + 0.0001, "rises at %s" % points[i])
	river.flow_downhill = false
	assert_near(river.get_shape(landscape, 100.0)["points"][2].y, 14.0)
	landscape.free()


func test_a_river_drawn_upstream_flows_the_other_way() -> void:
	var landscape: Landscape = _landscape(0.1)
	var river: LandscapeRiver = _river(landscape, [Vector3(5, 10.5, 31), Vector3(55, 15.5, 31)])
	var points: PackedVector3Array = river.get_shape(landscape, 1.0)["points"]
	assert_near(points[0].y, 10.5)
	assert_near(points[points.size() - 1].y, 15.5)
	river.apply_to_landscape()
	river.update_surface()
	var arrays: Array = river.get_surface().surface_get_arrays(0)
	var places: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	assert_true(places[0].x < places[places.size() - 1].x and uvs[0].y > uvs[uvs.size() - 1].y, "the pattern moves towards the low end")
	landscape.free()


func test_a_dry_river_has_no_water() -> void:
	var landscape: Landscape = _landscape()
	var river: LandscapeRiver = _river(landscape, [Vector3(12, 10, 31), Vector3(50, 10, 31)])
	river.water_level = 2.0
	river.update_surface()
	assert_eq(river.get_surface().get_surface_count(), 0)
	landscape.free()


func test_state_holds_the_river_settings() -> void:
	var landscape: Landscape = _landscape()
	var river: LandscapeRiver = _river(landscape, [Vector3(12, 10, 31), Vector3(50, 10, 31)])
	var state: Dictionary = river.state
	river.depth = 5.0
	river.flow_speed = 3.0
	river.water_color = Color.RED
	river.state = state
	assert_near(river.depth, 2.0)
	assert_near(river.flow_speed, 1.0)
	assert_true(river.water_color != Color.RED)
	assert_eq(river.curve.point_count, 2)
	landscape.free()


func test_the_water_is_not_saved() -> void:
	var landscape: Landscape = _landscape()
	var river: LandscapeRiver = _river(landscape, [Vector3(12, 10, 31), Vector3(50, 10, 31)])
	river.apply_to_landscape()
	river.owner = landscape
	var scene: PackedScene = PackedScene.new()
	scene.pack(landscape)
	assert_eq(scene.get_state().get_node_count(), 2)
	var copy: Landscape = scene.instantiate()
	root.add_child(copy)
	var again: LandscapeRiver = copy.get_child(0)
	assert_near(again.depth, 2.0)
	assert_true(again.get_surface().get_surface_count() == 1, "the water is there as soon as the scene is loaded")
	copy.free()
	landscape.free()


func test_a_river_cuts_through_a_rock_below_its_weight() -> void:
	var land: Landscape = _landscape()
	var piece: LandscapeMeshPiece = LandscapeMeshPiece.new()
	piece.data = LandscapeMeshData.new()
	piece.data.create(Vector2i(16, 16), 1.0, 2, 8.0, 8.0)
	piece.position = Vector3(22, 0, 22)
	land.add_child(piece)
	piece.data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, Vector3(8, 2, 8)), Vector3(10, 6, 10), false, 0.0, 0.0, 1)
	piece.refresh()
	var top: float = piece.raycast_piece(land.to_global(Vector3(30, 60, 30)), Vector3.DOWN, 200.0)["position"].y
	var river: LandscapeRiver = LandscapeRiver.new()
	land.add_child(river)
	var ground: float = land.data.sample_height(Vector2(10, 30), true)
	for x: float in [8.0, 30.0, 52.0]:
		river.add_point(Vector3(x, ground, 30))
	river.widths = [5.0, 5.0, 5.0]
	river.falloffs = [2.0, 2.0, 2.0]
	river.apply_to_landscape()
	piece.refresh()
	river.update_surface()
	var bed: float = piece.raycast_piece(land.to_global(Vector3(30, 60, 30)), Vector3.DOWN, 200.0)["position"].y
	assert_eq(top > ground + 2.0, true, "the rock stands up before: %s" % top)
	assert_eq(absf(bed - (ground - river.depth)) < 0.35, true, "bed in the rock at %s, ground %s" % [bed, ground])
	land.free()

extends "res://tests/landscape/assert.gd"
## Mesh pieces: blocks of ground with any shape below a landscape.

func _terrain() -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(2, 2), 1.0)
	var count: Vector2i = data.get_vertex_count()
	var heights: PackedFloat32Array = []
	heights.resize(count.x * count.y)
	for z: int in count.y:
		for x: int in count.x:
			heights[z * count.x + x] = sin(x * 0.3) * 3.0 + z * 0.4
	data.heights = heights
	return data


func _land() -> Landscape:
	var land: Landscape = Landscape.new()
	land.data = _terrain()
	root.add_child(land)
	return land


func _piece(land: Landscape, at: Vector2i) -> LandscapeMeshPiece:
	var piece: LandscapeMeshPiece = LandscapeMeshPiece.new()
	piece.data = LandscapeMeshData.new()
	piece.data.create(Vector2i(16, 16), 1.0, 2, 8.0, 8.0)
	piece.position = Vector3(at.x, 0.0, at.y)
	land.add_child(piece)
	return piece


## Edges used by only one triangle, or by two that disagree about their direction.
func _open_edges(faces: PackedVector3Array) -> Dictionary:
	var edges: Dictionary = {}
	for i: int in range(0, faces.size(), 3):
		for k: int in 3:
			var a: Vector3i = Vector3i((faces[i + k] * 4096.0).round())
			var b: Vector3i = Vector3i((faces[i + (k + 1) % 3] * 4096.0).round())
			if a == b:
				continue
			if edges.has([b, a]):
				edges[[b, a]] -= 1
				if edges[[b, a]] == 0:
					edges.erase([b, a])
			else:
				edges[[a, b]] = edges.get([a, b], 0) + 1
	return edges


func test_untouched_piece_is_the_terrain() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	var arrays: Array = piece.data.build_arrays()
	var faces: PackedVector3Array = LandscapeMeshData.get_faces(arrays)
	var worst: float = 0.0
	for p: Vector3 in faces:
		var ground: Vector3 = p + piece.get_block_origin()
		worst = maxf(worst, absf(ground.y - land.data.sample_height(Vector2(ground.x, ground.z), true)))
	assert_true(faces.size() > 1000, "has a surface")
	assert_true(worst < 0.001, "stands %f off the terrain" % worst)
	var normal: Vector3 = (faces[2] - faces[0]).cross(faces[1] - faces[0])
	assert_true(normal.y > 0.0, "front faces look up")
	land.free()


func test_hole_follows_the_piece() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	assert_true(land.data.is_hole(10, 12) and land.data.is_hole(25, 27))
	assert_true(not land.data.is_hole(9, 12) and not land.data.is_hole(26, 27))
	piece.position.x = 28.0
	piece.refresh()
	assert_true(not land.data.is_hole(10, 12) and land.data.is_hole(35, 27))
	land.remove_child(piece)
	assert_true(not land.data.holes.has(1) and not land.data.holes.has(255), "closed again")
	piece.free()
	land.free()


func test_carved_piece_is_closed_and_keeps_its_border() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	piece.data.add_tube([Vector3(8, 6, 8), Vector3(8, -4, 8), Vector3(12, -4, 12)], 2.5, 0.0, true, 0.5, 0.6, 1)
	piece.data.add_shape(LandscapeMeshData.SHAPE_ELLIPSOID, Transform3D(Basis.IDENTITY, Vector3(4, 5, 8)), Vector3(5, 3, 5), false, 0.5, 0.4, 1)
	piece.data.roughen(Vector3(0, 0, 8), 6.0, 0.5, 3.0, 2.0, 1)
	var faces: PackedVector3Array = LandscapeMeshData.get_faces(piece.data.build_arrays())
	var stray: int = 0
	for edge: Array in _open_edges(faces):
		var a: Vector3 = Vector3(edge[0]) / 4096.0
		var on_border: bool = is_zero_approx(a.x) or is_zero_approx(a.z) or is_equal_approx(a.x, 16.0) or is_equal_approx(a.z, 16.0)
		var ground: Vector3 = a + piece.get_block_origin()
		if not on_border or absf(ground.y - land.data.sample_height(Vector2(ground.x, ground.z), true)) > 0.01:
			stray += 1
	assert_eq(stray, 0)
	land.free()


func test_raycast_reaches_the_cave_floor() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	piece.data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, Vector3(8, 0, 8)), Vector3(4, 8, 4), true, 0.0, 0.0, -1)
	piece.refresh()
	var hit: Dictionary = piece.raycast_piece(piece.global_position + Vector3(0, 20, 0), Vector3.DOWN, 100.0)
	assert_true(hit["hit"])
	assert_true(absf(hit["local"].y + 4.0) < 0.3, "floor at %s" % hit.get("local"))
	assert_true(hit["normal"].y > 0.9)
	land.free()


func test_terrain_edit_moves_the_piece() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	for z: int in 63:
		for x: int in 63:
			land.data.set_height(x, z, 5.0)
	land.data.emit_changed_region(Rect2i(0, 0, 63, 63), LandscapeData.CHANNEL_HEIGHT)
	piece.refresh()
	var hit: Dictionary = piece.raycast_piece(Vector3(18, 50, 20), Vector3.DOWN, 100.0)
	assert_true(hit["hit"] and absf(hit["position"].y - 5.0) < 0.01)
	land.free()


func test_physics_finds_floor_under_a_roof() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	piece.data.add_shape(LandscapeMeshData.SHAPE_ELLIPSOID, Transform3D(Basis.IDENTITY, Vector3(8, -4, 8)), Vector3(8, 4, 8), true, 0.0, 0.0, -1)
	piece.refresh()
	await root.get_tree().physics_frame
	await root.get_tree().physics_frame
	var middle: Vector3 = piece.global_position + Vector3(0, -4, 0)
	var space: PhysicsDirectSpaceState3D = land.get_world_3d().direct_space_state
	var down: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(middle, middle + Vector3.DOWN * 5.0))
	var up: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(middle, middle + Vector3.UP * 3.0))
	assert_true(not down.is_empty() and down["normal"].y > 0.5)
	assert_true(not up.is_empty() and up["normal"].y < -0.5)
	land.free()


func test_saved_piece_comes_back() -> void:
	var data: LandscapeMeshData = LandscapeMeshData.new()
	data.create(Vector2i(8, 8), 1.0, 2, 4.0, 4.0)
	data.fit(_terrain(), Vector2i(3, 3))
	data.sculpt(Vector3(4, 0, 4), 3.0, 0.5, -1.5)
	data.paint_layer(Vector3(4, 0, 4), 3.0, 0.5, 1.0, 1)
	assert_eq(ResourceSaver.save(data, "user://piece_test.res", ResourceSaver.FLAG_COMPRESS), OK)
	var back: LandscapeMeshData = ResourceLoader.load("user://piece_test.res", "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_true(back.is_valid() and back.values == data.values and back.paint == data.paint and back.footprint == data.footprint)
	DirAccess.remove_absolute("user://piece_test.res")


func test_speed_of_a_large_piece() -> void:
	var data: LandscapeMeshData = LandscapeMeshData.new()
	data.create(Vector2i(32, 32), 1.0, 2, 12.0, 12.0)
	data.fit(_terrain(), Vector2i(3, 3))
	var start: int = Time.get_ticks_usec()
	for i: int in 10:
		data.sculpt(Vector3(16, -i * 0.5, 16), 5.0, 0.5, -0.6)
	var sculpt: float = (Time.get_ticks_usec() - start) / 10000.0
	start = Time.get_ticks_usec()
	for i: int in 10:
		data.build_arrays()
	print("piece 32 m: sculpt %.2f ms, build %.2f ms" % [sculpt, (Time.get_ticks_usec() - start) / 10000.0])


func test_every_starting_shape_gives_a_closed_piece() -> void:
	var land: Landscape = _land()
	var tool: LandscapeMeshPlaceTool = LandscapeMeshPlaceTool.new()
	var history: UndoRedo = UndoRedo.new()
	tool.setup(land, history)
	for kind: int in LandscapeMeshShapes.TITLES.size():
		tool.kind = kind
		tool.mesh = SphereMesh.new()
		var piece: LandscapeMeshPiece = tool.place(Rect2i(8, 8, 32, 32))
		var stray: int = 0
		for edge: Array in _open_edges(LandscapeMeshData.get_faces(piece.data.build_arrays())):
			var a: Vector3 = Vector3(edge[0]) / 4096.0
			if not (is_zero_approx(a.x) or is_zero_approx(a.z) or is_equal_approx(a.x, 32.0) or is_equal_approx(a.z, 32.0)):
				stray += 1
		assert_eq(stray, 0, LandscapeMeshShapes.TITLES[kind])
		if kind != LandscapeMeshShapes.Kind.PLAIN:
			assert_true(piece.data.build_arrays()[Mesh.ARRAY_VERTEX].size() > 4600, "%s changes the ground" % LandscapeMeshShapes.TITLES[kind])
		assert_true(land.data.is_hole(20, 20))
		history.undo()
		assert_true(not land.data.is_hole(20, 20), "undo closes the hole")
		history.redo()
		assert_true(land.data.is_hole(20, 20), "redo opens it")
		history.undo()
	history.free()
	land.free()


func test_overlap_is_refused() -> void:
	var land: Landscape = _land()
	var tool: LandscapeMeshPlaceTool = LandscapeMeshPlaceTool.new()
	tool.setup(land, null)
	assert_true(tool.place(Rect2i(8, 8, 16, 16)) != null)
	assert_true(tool.place(Rect2i(20, 20, 16, 16)) == null)
	assert_true(tool.place(Rect2i(24, 8, 16, 16)) != null, "neighbours may touch")
	land.free()


func test_stroke_is_one_undo_step() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	var history: UndoRedo = UndoRedo.new()
	var before: PackedFloat32Array = piece.data.values
	var tool: LandscapeMeshSculptTool = LandscapeMeshSculptTool.new()
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = 3.0
	brush.invert = true
	var from: Vector3 = piece.global_position + Vector3(0, 20, 0)
	tool.begin(piece, LandscapeMeshTool.pick(land, from, Vector3.DOWN, 100.0), brush, history)
	for i: int in 30:
		tool.update(LandscapeMeshTool.pick(land, from, Vector3.DOWN, 100.0), brush, 1.0 / 60.0)
	tool.end()
	piece.refresh()
	var hit: Dictionary = LandscapeMeshTool.pick(land, from, Vector3.DOWN, 100.0)
	assert_true(hit["local"].y < -0.5, "dug to %s" % hit.get("local"))
	assert_eq(history.get_history_count(), 1)
	history.undo()
	assert_true(piece.data.values == before)
	history.free()
	land.free()


func test_border_only_has_points_of_the_terrain() -> void:
	# Points in between would leave the seam when the PS look snaps vertices.
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	var stray: int = 0
	for p: Vector3 in LandscapeMeshData.get_faces(piece.data.build_arrays()):
		var on_x: bool = is_zero_approx(p.x) or is_equal_approx(p.x, 16.0)
		var on_z: bool = is_zero_approx(p.z) or is_equal_approx(p.z, 16.0)
		if (on_x and not is_equal_approx(p.z, roundf(p.z))) or (on_z and not is_equal_approx(p.x, roundf(p.x))):
			stray += 1
	assert_eq(stray, 0)
	land.free()


func test_sculpting_at_the_border_keeps_the_mesh_sound() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	for side: Vector3 in [Vector3(0, 0, 8), Vector3(16, 0, 8), Vector3(8, 0, 0), Vector3(8, 0, 16), Vector3(0, 0, 0), Vector3(16, 0, 16)]:
		for i: int in 30:
			piece.data.sculpt(side + Vector3(0, piece.data.raycast(side.clamp(Vector3(0.6, 0, 0.6), Vector3(15.4, 0, 15.4)) + Vector3.UP * 20.0, Vector3.DOWN, 40.0)["position"].y, 0), 2.5, 0.5, -0.2 if i < 15 else 0.3)
	var arrays: Array = piece.data.build_arrays()
	var broken: int = 0
	for channel: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL]:
		for v: Vector3 in arrays[channel]:
			if not v.is_finite() or (channel == Mesh.ARRAY_NORMAL and v.length() < 0.9):
				broken += 1
	assert_eq(broken, 0)
	var stray: int = 0
	for p: Vector3 in LandscapeMeshData.get_faces(arrays):
		if ((is_zero_approx(p.x) or is_equal_approx(p.x, 16.0)) and not is_equal_approx(p.z, roundf(p.z))) or ((is_zero_approx(p.z) or is_equal_approx(p.z, 16.0)) and not is_equal_approx(p.x, roundf(p.x))):
			stray += 1
	assert_eq(stray, 0)
	land.free()


func test_moving_a_copy_leaves_the_hole_of_the_original() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	var copy: LandscapeMeshPiece = piece.duplicate() as LandscapeMeshPiece
	land.add_child(copy)
	copy.position.x += 20.0
	copy.refresh()
	assert_eq(copy.get_origin(), Vector2i(30, 12))
	assert_eq(land.data.is_hole(12, 14), true)
	assert_eq(land.data.is_hole(32, 14), true)
	land.free()


func test_a_tilted_piece_stands_upright_again() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	var place: Transform3D = piece.transform
	piece.rotate_x(0.3)
	piece.refresh()
	assert_eq(piece.transform.is_equal_approx(place), true)
	land.free()


func test_loading_a_piece_does_not_mark_it_as_changed() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	var path: String = "user://test_piece_loading.res"
	ResourceSaver.save(piece.data, path)
	var other: LandscapeMeshPiece = LandscapeMeshPiece.new()
	other.data = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	other.position.x = 34.0
	land.add_child(other)
	assert_eq(other.data.is_modified(), false)
	other.data.values = piece.data.values.duplicate()
	assert_eq(other.data.is_modified(), true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	land.free()


func _custom(land: Landscape, mesh: Resource, fits: bool = false) -> LandscapeMeshPlaceTool:
	var tool: LandscapeMeshPlaceTool = LandscapeMeshPlaceTool.new()
	tool.setup(land, null)
	tool.kind = LandscapeMeshShapes.Kind.CUSTOM
	tool.mesh = mesh
	tool.mesh_size = 0 if fits else 1
	tool.sink = 0.0
	return tool


func _flat_land() -> Landscape:
	var land: Landscape = _land()
	var heights: PackedFloat32Array = land.data.heights
	heights.fill(2.0)
	land.data.heights = heights
	return land


## Height over the ground where a ray from the sky meets the piece, or NAN.
func _top(piece: LandscapeMeshPiece, x: float, z: float) -> float:
	var hit: Dictionary = piece.data.raycast(Vector3(x, 60, z), Vector3.DOWN, 200.0)
	return hit["position"].y if hit["hit"] else NAN


func test_custom_mesh_becomes_ground_at_its_own_size() -> void:
	var land: Landscape = _flat_land()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(8, 5, 6)
	var piece: LandscapeMeshPiece = _custom(land, box).place(Rect2i(8, 8, 24, 24))
	assert_true(absf(_top(piece, 12, 12) - 5.0) < 0.2, "top at %s" % _top(piece, 12, 12))
	assert_true(absf(_top(piece, 15, 12) - 5.0) < 0.2, "reaches its long side")
	assert_true(absf(_top(piece, 17.5, 12)) < 0.2, "ends there")
	assert_true(absf(_top(piece, 12, 16.5)) < 0.2, "ends at its short side")
	land.free()


func test_custom_mesh_fits_the_area_and_raises_the_piece() -> void:
	var land: Landscape = _flat_land()
	var tower: BoxMesh = BoxMesh.new()
	tower.size = Vector3(1, 2, 1)
	var tool: LandscapeMeshPlaceTool = _custom(land, tower, true)
	tool.height = 4.0
	var piece: LandscapeMeshPiece = tool.place(Rect2i(8, 8, 24, 24))
	var top: float = _top(piece, 12, 12)
	assert_true(top > 30.0 and top < 48.0, "taller than the height that was set: %s" % top)
	assert_true(absf(_top(piece, 0.5, 12)) < 0.1, "leaves the seam alone")
	land.free()


func test_custom_mesh_keeps_holes_and_accepts_open_and_mirrored_ones() -> void:
	var land: Landscape = _flat_land()
	var ring: TorusMesh = TorusMesh.new()
	ring.inner_radius = 3.0
	ring.outer_radius = 7.0
	var piece: LandscapeMeshPiece = _custom(land, ring).place(Rect2i(8, 8, 24, 24))
	assert_true(absf(_top(piece, 12, 12)) < 0.2, "open in the middle")
	assert_true(_top(piece, 17, 12) > 3.0, "solid around it")
	piece.free()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(8, 5, 6)
	for mirror: bool in [false, true]:
		var faces: PackedVector3Array = []
		var from: PackedVector3Array = box.get_faces()
		for i: int in range(0, from.size(), 3):
			if from[i].y + from[i + 1].y + from[i + 2].y > -7.0: # All but the bottom.
				for k: int in 3:
					faces.append(from[i + k] * (Vector3(-1, 1, 1) if mirror else Vector3.ONE))
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = faces
		var open: ArrayMesh = ArrayMesh.new()
		open.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		piece = _custom(land, open).place(Rect2i(8, 8, 24, 24))
		assert_true(absf(_top(piece, 12, 12) - 5.0) < 0.2, "open box, mirrored %s: %s" % [mirror, _top(piece, 12, 12)])
		assert_true(absf(_top(piece, 20, 12)) < 0.2, "nothing beside it")
		piece.free()
	land.free()


func test_custom_mesh_from_a_scene_and_turned() -> void:
	var land: Landscape = _flat_land()
	var top: Node3D = Node3D.new()
	var part: MeshInstance3D = MeshInstance3D.new()
	part.mesh = BoxMesh.new()
	part.scale = Vector3(12, 4, 3)
	top.add_child(part)
	part.owner = top
	var hidden: MeshInstance3D = part.duplicate()
	hidden.visible = false
	hidden.position.y = 9.0
	top.add_child(hidden)
	hidden.owner = top
	var scene: PackedScene = PackedScene.new()
	scene.pack(top)
	top.free()
	var tool: LandscapeMeshPlaceTool = _custom(land, scene)
	tool.turn = 90.0
	var piece: LandscapeMeshPiece = tool.place(Rect2i(8, 8, 24, 24))
	assert_true(absf(_top(piece, 12, 17) - 4.0) < 0.2, "long side turned: %s" % _top(piece, 12, 17))
	assert_true(absf(_top(piece, 17, 12)) < 0.2, "short side turned")
	land.free()


func test_custom_mesh_that_cannot_work_is_refused() -> void:
	var land: Landscape = _flat_land()
	var said: Array[String] = []
	var big: BoxMesh = BoxMesh.new()
	big.size = Vector3(40, 5, 6)
	for mesh: Resource in [null, PlaneMesh.new(), big, PackedScene.new()]:
		var tool: LandscapeMeshPlaceTool = _custom(land, mesh)
		tool.refused.connect(func(text: String) -> void: said.append(text))
		assert_true(tool.place(Rect2i(8, 8, 24, 24)) == null)
	assert_eq(said.size(), 4)
	assert_eq(land.get_child_count(), 0)
	assert_eq(land.data.is_hole(12, 12), false)
	land.free()


func test_custom_mesh_is_remembered_by_its_file() -> void:
	var tool: LandscapeMeshPlaceTool = LandscapeMeshPlaceTool.new()
	var path: String = "user://landscape_test_mesh.tres"
	assert_eq(ResourceSaver.save(SphereMesh.new(), path), OK)
	tool.mesh_path = path
	assert_true(tool.mesh is SphereMesh)
	assert_eq(tool.mesh_path, path)
	DirAccess.remove_absolute(path)
	tool.mesh = BoxMesh.new()
	assert_eq(tool.mesh_path, "")
	tool.mesh_path = "res://no_such_file.glb"
	assert_eq(tool.mesh, null)


## A piece with a wall along one side of its middle, so that its direction shows.
func _with_wall(land: Landscape, footprint: Vector2i) -> LandscapeMeshPiece:
	var piece: LandscapeMeshPiece = LandscapeMeshPiece.new()
	piece.data = LandscapeMeshData.new()
	piece.data.create(footprint, 1.0, 2, 8.0, 8.0)
	piece.is_centered = true
	piece.position = Vector3(30, 0, 30)
	land.add_child(piece)
	var at: Vector3 = Vector3(footprint.x * 0.5 + 4.0, 2.0, footprint.y * 0.5)
	piece.data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, at), Vector3(2, 6, 6), false, 0.0, 0.0, 1)
	piece.refresh()
	return piece


func _height_over(land: Landscape, piece: LandscapeMeshPiece, x: float, z: float) -> float:
	var hit: Dictionary = piece.raycast_piece(land.to_global(Vector3(x, 60, z)), Vector3.DOWN, 200.0)
	return land.to_local(hit["position"]).y - land.data.sample_height(Vector2(x, z), true) if hit["hit"] else NAN


func test_turning_a_piece_turns_its_shape_around_the_middle() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(20, 16))
	assert_true(_height_over(land, piece, 34, 30) > 4.0, "wall in the east")
	var made: PackedFloat32Array = piece.data.values
	for angle: float in [PI * 0.5, PI, -PI * 0.5, 0.6, 2.4]:
		piece.rotation = Vector3(0, angle, 0)
		piece.refresh()
		assert_true(absf(angle_difference(piece.rotation.y, angle)) < 0.001, "keeps the angle %s" % angle)
		assert_eq(Vector2(piece.position.x, piece.position.z), Vector2(30, 30))
		var wall: Vector3 = Vector3(30, 0, 30) + Basis(Vector3.UP, angle) * Vector3(4, 0, 0)
		var other: Vector3 = Vector3(30, 0, 30) - Basis(Vector3.UP, angle) * Vector3(4, 0, 0)
		assert_true(_height_over(land, piece, wall.x, wall.z) > 4.0, "wall follows %s" % angle)
		assert_true(absf(_height_over(land, piece, other.x, other.z)) < 0.1, "nothing on the other side at %s" % angle)
		var cells: Rect2i = piece.get_cells()
		assert_true(land.data.is_hole(cells.position.x, cells.position.y) and not land.data.is_hole(cells.position.x - 1, cells.position.y), "hole fits")
	piece.rotation = Vector3.ZERO
	piece.refresh()
	assert_eq(piece.data.values == made, true)
	assert_true(_height_over(land, piece, 34, 30) > 4.0, "back where it was")
	assert_eq(piece.get_cells(), Rect2i(20, 22, 20, 16))
	land.free()


func test_a_turned_piece_is_closed_and_meets_the_terrain() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(20, 16))
	for angle: float in [PI * 0.5, 0.35, 2.0]:
		piece.rotation = Vector3(0, angle, 0)
		piece.refresh()
		var size: Vector2 = Vector2(piece.get_cells().size)
		var bad: int = 0
		for edge: Array in _open_edges(LandscapeMeshData.get_faces(piece.data.build_arrays())):
			var a: Vector3 = Vector3(edge[0]) / 4096.0
			var ground: Vector3 = a + piece.get_block_origin()
			var on_border: bool = is_zero_approx(a.x) or is_zero_approx(a.z) or is_equal_approx(a.x, size.x) or is_equal_approx(a.z, size.y)
			if not on_border or absf(ground.y - land.data.sample_height(Vector2(ground.x, ground.z), true)) > 0.002:
				bad += 1
		assert_eq(bad, 0)
	land.free()


func test_brushes_hit_the_right_place_of_a_turned_piece() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(20, 16))
	piece.rotation = Vector3(0, 0.7, 0)
	piece.refresh()
	var place: Vector3 = Vector3(30, 60, 30) + Basis(Vector3.UP, 0.7) * Vector3(-4, 0, 2)
	for i: int in 20:
		var hit: Dictionary = piece.raycast_piece(land.to_global(place), Vector3.DOWN, 200.0)
		piece.data.sculpt(hit["local"], 2.0, 0.5, 0.2)
		piece.data.smooth(hit["local"], 2.0, 0.5, 0.1)
	assert_true(_height_over(land, piece, place.x, place.z) > 1.0, "raised: %s" % _height_over(land, piece, place.x, place.z))
	var beside: Vector3 = Vector3(30, 0, 30) + Basis(Vector3.UP, 0.7) * Vector3(-4, 0, -4)
	assert_true(absf(_height_over(land, piece, beside.x, beside.z)) < 0.1, "and nowhere else")
	land.free()


func test_a_piece_from_an_older_scene_stays_in_place() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 12))
	assert_eq(piece.get_cells(), Rect2i(10, 12, 16, 16))
	assert_eq(piece.is_centered, true)
	assert_eq(Vector2(piece.position.x, piece.position.z), Vector2(18, 20))
	var copy: LandscapeMeshPiece = piece.duplicate() as LandscapeMeshPiece
	land.add_child(copy)
	assert_eq(copy.get_cells(), piece.get_cells())
	land.free()


## The mesh must cover its hole exactly, whatever the rotate rings of the editor do.
func test_the_mesh_covers_the_hole_after_tilting_and_turning() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(20, 16))
	var start: Transform3D = piece.transform
	for axis: Vector3 in [Vector3.UP, Vector3.RIGHT, Vector3.BACK]:
		for step: int in 40:
			piece.transform = Transform3D(Basis(axis, step * 0.11) * start.basis, start.origin)
			piece._process(0.0)
			piece._process(0.0)
			_assert_covered(land, piece, "%s %d" % [axis, step])
	land.free()


func _assert_covered(land: Landscape, piece: LandscapeMeshPiece, what: String) -> void:
	var box: AABB = land.global_transform.affine_inverse() * piece._instance.global_transform * piece._mesh.get_aabb()
	var cells: Rect2i = piece.get_cells()
	var mesh_cells: Rect2 = Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
	assert_true(mesh_cells.position.distance_to(Vector2(cells.position)) < 0.01 and mesh_cells.end.distance_to(Vector2(cells.end)) < 0.01, "%s: mesh %s, cells %s" % [what, mesh_cells, cells])
	var holes: int = 0
	for z: int in 62:
		for x: int in 62:
			if land.data.is_hole(x, z):
				holes += 1
				assert_true(cells.has_point(Vector2i(x, z)), "%s: hole outside at %d %d" % [what, x, z])
	assert_eq(holes, cells.get_area())


func test_a_copy_finds_free_ground_beside_its_original() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(14, 12))
	assert_eq(piece.find_free_offset(), Vector2i.ZERO)
	var taken: Array[Rect2i] = [piece.get_cells()]
	for i: int in 4:
		var copy: LandscapeMeshPiece = piece.duplicate() as LandscapeMeshPiece
		land.add_child(copy)
		copy.refresh()
		var offset: Vector2i = copy.find_free_offset()
		assert_true(offset != Vector2i.ZERO, "copy %d has a place" % i)
		copy.position += Vector3(offset.x, 0, offset.y)
		copy.refresh()
		for other: Rect2i in taken:
			assert_true(not other.intersects(copy.get_cells()), "%s is free" % copy.get_cells())
		if i == 0:
			assert_eq(offset.length(), float(piece.get_cells().size.y + LandscapeMeshPiece.FREE_MARGIN))
		taken.append(copy.get_cells())
	land.free()


## The surface at one place, over sea level.
func _surface(land: Landscape, piece: LandscapeMeshPiece, x: float, z: float) -> float:
	var hit: Dictionary = piece.raycast_piece(land.to_global(Vector3(x, 90, z)), Vector3.DOWN, 200.0)
	return land.to_local(hit["position"]).y if hit["hit"] else NAN


func _bad_edges(land: Landscape, piece: LandscapeMeshPiece) -> int:
	var size: Vector2 = Vector2(piece.get_cells().size)
	var bad: int = 0
	for edge: Array in _open_edges(LandscapeMeshData.get_faces(piece.data.build_arrays())):
		var a: Vector3 = Vector3(edge[0]) / 4096.0
		var ground: Vector3 = a + piece.get_block_origin()
		var on_border: bool = is_zero_approx(a.x) or is_zero_approx(a.z) or is_equal_approx(a.x, size.x) or is_equal_approx(a.z, size.y)
		if not on_border or absf(ground.y - land.data.sample_height(Vector2(ground.x, ground.z), true)) > 0.002:
			bad += 1
	return bad


func test_a_piece_moves_up_and_down_and_the_ground_stays() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(24, 20))
	var level: float = land.data.get_height(30, 30)
	var made: PackedFloat32Array = piece.data.values
	var top: float = _surface(land, piece, 34, 30)
	for lift: float in [-2.0, -3.3, 1.5, 4.0]:
		piece.position.y = level + lift
		piece.refresh()
		assert_near(piece.lift, lift, 0.001)
		assert_near(piece.position.y, level + lift, 0.001)
		assert_near(_surface(land, piece, 34, 30), top + lift, 0.1, "top at %s" % lift)
		assert_near(_surface(land, piece, 26, 30), level, 0.02, "ground at %s" % lift)
		assert_eq(_bad_edges(land, piece), 0)
		var side: Dictionary = piece.raycast_piece(land.to_global(Vector3(45, level + 0.6, 30)), Vector3.LEFT, 30.0)
		assert_near(land.to_local(side["position"]).x if side["hit"] else 0.0, 35.0, 0.8, "stands on the ground at %s" % lift)
	piece.lift = 0.0
	piece.refresh()
	assert_near(_surface(land, piece, 34, 30), top, 0.001)
	assert_eq(piece.data.values == made, true, "nothing wears off")
	piece.lift = -30.0
	piece.refresh()
	assert_near(_surface(land, piece, 34, 30), level, 0.02, "completely below the ground")
	land.free()


func test_a_lowered_pit_stays_open() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(28, 20))
	var level: float = land.data.get_height(30, 30)
	piece.data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, Vector3(8, 0, 10)), Vector3(6, 6, 6), true, 0.0, 0.0, -1)
	piece.refresh()
	assert_near(_surface(land, piece, 24, 30), level - 3.0, 0.1)
	piece.lift = -2.0
	piece.refresh()
	assert_near(_surface(land, piece, 24, 30), level - 5.0, 0.15)
	assert_eq(_bad_edges(land, piece), 0)
	land.free()


func test_a_piece_can_be_scaled() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(16, 14))
	var level: float = land.data.get_height(30, 30)
	var made: PackedFloat32Array = piece.data.values
	for size: float in [2.0, 0.5, 1.5]:
		piece.scale = Vector3(size, piece.scale.y, piece.scale.z)
		piece.refresh()
		assert_true(piece.scale.is_equal_approx(Vector3.ONE * size), "one size: %s" % piece.scale)
		assert_near(_surface(land, piece, 30 + 4 * size, 30), level + 5.0 * size, 0.3, "height at %s" % size)
		assert_near(_surface(land, piece, 30 - 4 * size, 30), level, 0.02)
		assert_eq(_bad_edges(land, piece), 0)
	piece.rotation.y = 0.7
	piece.lift = -1.0
	piece.refresh()
	assert_near(piece.scale.x, 1.5, 0.001, "turning keeps the size")
	var wall: Vector3 = Vector3(30, 0, 30) + Basis(Vector3.UP, 0.7) * Vector3(6, 0, 0)
	assert_near(_surface(land, piece, wall.x, wall.z), level + 6.5, 0.4)
	assert_eq(_bad_edges(land, piece), 0)
	var said: Array[bool] = [false]
	piece.limited.connect(func() -> void: said[0] = true)
	piece.lift = 5000000.0
	piece.refresh()
	assert_true(said[0] and is_equal_approx(piece.lift, -1.0), "impossible heights are refused")
	assert_eq(piece.data.values == made, true)
	land.free()


func test_brushes_work_on_a_lowered_and_scaled_piece() -> void:
	for lift: float in [-1.5, 1.5]:
		var land: Landscape = _flat_land()
		var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(20, 16))
		var level: float = land.data.get_height(30, 30)
		piece.lift = lift
		piece.scale = Vector3.ONE * 1.4
		piece.refresh()
		for amount: float in [0.25, -0.25]:
			var before: float = _surface(land, piece, 24, 30)
			for i: int in 12:
				var hit: Dictionary = piece.raycast_piece(land.to_global(Vector3(24, 90, 30)), Vector3.DOWN, 200.0)
				piece.data.sculpt(hit["local"], 2.5, 0.5, amount)
				piece.data.smooth(hit["local"], 2.5, 0.5, 0.05)
			var change: float = _surface(land, piece, 24, 30) - before
			assert_true(change * signf(amount) > 0.8, "sculpt %s at %s moved it by %s" % [amount, lift, change])
			assert_near(_surface(land, piece, 24, 36), level, 0.1, "and nothing beside it")
		land.free()


func test_height_size_and_weight_are_saved() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(16, 14))
	piece.lift = -1.25
	piece.scale = Vector3.ONE * 1.5
	piece.weight = 2.0
	piece.refresh()
	piece.owner = land
	var top: float = _surface(land, piece, 36, 30)
	var scene: PackedScene = PackedScene.new()
	scene.pack(land)
	land.free()
	var again: Landscape = scene.instantiate() as Landscape
	root.add_child(again)
	var loaded: LandscapeMeshPiece = again.find_children("*", "LandscapeMeshPiece", true, false)[0]
	assert_near(loaded.lift, -1.25, 0.001)
	assert_near(loaded.scale.x, 1.5, 0.001)
	assert_near(loaded.weight, 2.0)
	assert_near(_surface(again, loaded, 36, 30), top, 0.01)
	var copy: LandscapeMeshPiece = loaded.duplicate() as LandscapeMeshPiece
	again.add_child(copy)
	assert_near(copy.lift, -1.25, 0.001, "copies too")
	again.free()


func test_own_material_leaves_the_ground_alone() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(20, 16))
	var all: int = piece._mesh.surface_get_array_index_len(0)
	var rock: StandardMaterial3D = StandardMaterial3D.new()
	piece.material = rock
	piece.refresh()
	assert_eq(piece._mesh.surface_get_array_index_len(0) + piece._own_mesh.surface_get_array_index_len(0), all)
	var box: AABB = LandscapeMeshData.get_box(piece._own_mesh.get_faces())
	assert_true(box.size.x < 4.0 and box.size.y > 4.0, "only the wall: %s" % box)
	assert_eq((piece._own_mesh.surface_get_material(0) as BaseMaterial3D).uv1_triplanar, true)
	assert_eq(rock.uv1_triplanar, false)
	piece.material = null
	piece.refresh()
	assert_eq(piece._own_mesh.get_surface_count(), 0)
	assert_eq(piece._mesh.surface_get_array_index_len(0), all)
	land.free()


func test_covering_a_piece_leaves_the_ground_alone() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(20, 16))
	piece.data.cover_with(3)
	var paint: PackedByteArray = piece.data.paint
	var painted: int = 0
	for i: int in paint.size() / 8:
		assert_eq(paint[i * 8 + 1], 0) if paint[i * 8 + 3] > 0 else null
		painted += 1 if paint[i * 8 + 3] == 255 else 0
	assert_true(painted > 500 and painted < paint.size() / 16, "painted %d points" % painted)
	piece.data.cover_with(-1)
	assert_eq(piece.data.paint.count(255), 0)
	land.free()


func _road(land: Landscape, height: float, weight: float) -> LandscapeSpline:
	var path: LandscapeSpline = LandscapeSpline.new()
	path.name = "Road"
	land.add_child(path)
	path.weight = weight
	path.paint_layer = 2
	path.add_point(Vector3(34, height, 4))
	path.add_point(Vector3(34, height, 58))
	path.apply_to_landscape()
	return path


func test_the_higher_weight_is_on_top() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(24, 20))
	var level: float = land.data.get_height(30, 30)
	var top: float = _surface(land, piece, 34, 30)
	for height: float in [level, level + 2.0, level - 2.0]:
		var path: LandscapeSpline = _road(land, height, 1.0)
		piece.refresh()
		assert_near(_surface(land, piece, 34, 30), height, 0.1, "road at %s is over the piece" % height)
		assert_eq(_bad_edges(land, piece), 0)
		piece.weight = 1.5
		piece.refresh()
		assert_near(_surface(land, piece, 34, 30), top, 0.1, "piece is over the road at %s" % height)
		assert_near(_surface(land, piece, 34, 35.5), height, 0.1, "and the road goes on beside it")
		assert_eq(_bad_edges(land, piece), 0)
		piece.weight = 0.5
		piece.refresh()
		assert_near(_surface(land, piece, 34, 30), height, 0.1)
		LandscapeOps.take_back(land.data, path.build_record)
		path.free()
		piece.refresh()
		assert_near(_surface(land, piece, 34, 30), top, 0.1, "whole again without the road")
	land.free()


func test_a_road_bridges_a_pit() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(24, 20))
	var level: float = land.data.get_height(30, 30)
	piece.data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, Vector3(16, 0, 10)), Vector3(10, 14, 10), true, 0.0, 0.0, -1)
	_road(land, level, 1.0)
	piece.refresh()
	assert_near(_surface(land, piece, 34, 30), level, 0.05, "deck")
	var from: Vector3 = land.to_global(Vector3(34, level - 4.0, 30))
	assert_true(piece.raycast_piece(from, Vector3.UP, 5.0)["hit"], "open below")
	land.free()


func test_a_loaded_scene_knows_its_roads_at_once() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(24, 20))
	var level: float = land.data.get_height(30, 30)
	var path: LandscapeSpline = _road(land, level + 1.0, 1.0)
	piece.owner = land
	path.owner = land
	var scene: PackedScene = PackedScene.new()
	scene.pack(land)
	land.free()
	var again: Landscape = scene.instantiate() as Landscape
	root.add_child(again)
	var loaded: LandscapeMeshPiece = again.find_children("*", "LandscapeMeshPiece", true, false)[0]
	assert_near(_surface(again, loaded, 34, 30), level + 1.0, 0.1)
	again.free()


func test_a_narrow_road_cuts_a_clean_gap() -> void:
	for turn: float in [0.0, 0.3]:
		var land: Landscape = _flat_land()
		var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(24, 20))
		piece.rotation.y = turn
		piece.refresh()
		var level: float = land.data.get_height(30, 30)
		var before: Dictionary[Vector2, float] = {}
		for z: float in [26.5, 27.0, 27.5, 33.2, 33.7]:
			for x: float in [32.0, 33.0, 34.0, 35.0, 36.0]:
				before[Vector2(x, z)] = _surface(land, piece, x, z)
		var path: LandscapeSpline = LandscapeSpline.new()
		path.name = "Path"
		land.add_child(path)
		path.add_point(Vector3(20, level, 30.3))
		path.add_point(Vector3(44, level, 30.3))
		path.widths = [0.5, 0.5]
		path.falloffs = [0.4, 0.4]
		path.apply_to_landscape()
		piece.refresh()
		for x: float in range(24, 41):
			for side: float in [-0.7, -0.35, 0.0, 0.35, 0.7]:
				assert_near(_surface(land, piece, x, 30.3 + side), level, 0.1, "free at %s, %s" % [x, side])
		for place: Vector2 in before:
			assert_near(_surface(land, piece, place.x, place.y), before[place], 0.1, "the wall keeps its shape at %s" % place)
		assert_eq(_bad_edges(land, piece), 0)
		land.free()


func test_a_lowered_piece_paints_only_its_shape() -> void:
	for lift: float in [-1.0, -2.0, -3.0, 2.0]:
		var land: Landscape = _flat_land()
		var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(24, 20))
		# Paint everywhere in the air, as an old layer leaves behind.
		var paint: PackedByteArray = piece.data.paint
		var size: Vector3i = Vector3i(piece.data.footprint.x, piece.data.below + piece.data.above, piece.data.footprint.y) * Vector3i(piece.data.subdivisions, 1, piece.data.subdivisions) + Vector3i.ONE
		for i: int in paint.size() / 8:
			for layer: int in 8:
				paint[i * 8 + layer] = 255 if layer == 3 and i % size.y != piece.data.below else 0
		piece.data.paint = paint
		piece.lift = lift
		piece.refresh()
		var level: float = land.data.get_height(30, 30) - piece.get_block_origin().y
		var arrays: Array = piece.data.build_arrays()
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var weights: PackedByteArray = arrays[Mesh.ARRAY_CUSTOM0]
		var wrong: int = 0
		var on_shape: int = 0
		for i: int in points.size():
			if absf(points[i].y - level) < 0.02 and normals[i].y > 0.99 and absf(points[i].x + piece.get_block_origin().x - 34.0) > 3.0:
				wrong += 1 if weights[i * 4 + 3] > 20 else 0
			elif points[i].y > level + 1.0:
				on_shape += 1 if weights[i * 4 + 3] > 200 else 0
		assert_eq(wrong, 0, "painted ground at %s" % lift)
		assert_true(on_shape > 50, "the shape keeps its paint at %s" % lift)
		land.free()


func test_covering_an_overhanging_shape_leaves_the_ground_below_it() -> void:
	var land: Landscape = _flat_land()
	var piece: LandscapeMeshPiece = _with_wall(land, Vector2i(24, 20))
	var level: float = land.data.get_height(30, 30)
	# A ball over the ground: the air below it belongs to neither.
	piece.data.add_shape(LandscapeMeshData.SHAPE_ELLIPSOID, Transform3D(Basis.IDENTITY, Vector3(7, 2.7, 10)), Vector3(5, 5, 5), false, 0.0, 0.0, 1)
	piece.data.cover_with(3)
	piece.refresh()
	var origin: Vector3 = piece.get_block_origin()
	var arrays: Array = piece.data.build_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var weights: PackedByteArray = arrays[Mesh.ARRAY_CUSTOM0]
	var on_ball: int = 0
	for i: int in points.size():
		var place: Vector3 = points[i] + origin
		if place.x > 31.0:
			continue
		# The ball comes within a cell of the ground only in its middle.
		if absf(place.y - level) < 0.02 and Vector2(place.x - 25.0, place.z - 30.0).length() < 2.0:
			continue
		if absf(place.y - level) < 0.02:
			assert_true(weights[i * 4 + 3] < 20, "ground at %s" % place) if weights[i * 4 + 3] >= 20 else null
		elif place.y > level + 0.8:
			on_ball += 1 if weights[i * 4 + 3] > 250 else 0
			assert_true(weights[i * 4 + 3] > 200, "ball at %s has %d" % [place, weights[i * 4 + 3]]) if weights[i * 4 + 3] <= 200 else null
	assert_true(on_ball > 100, "%d on the ball" % on_ball)
	land.free()

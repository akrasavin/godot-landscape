extends "res://tests/landscape/assert.gd"
## Mesh pieces together with the rest of the terrain: holes, resolution, copies, files.

func _land(bumpy: bool = true) -> Landscape:
	var land: Landscape = Landscape.new()
	land.data = LandscapeData.new()
	land.data.create(31, Vector2i(2, 2), 1.0)
	var count: Vector2i = land.data.get_vertex_count()
	var heights: PackedFloat32Array = []
	heights.resize(count.x * count.y)
	for i: int in heights.size():
		heights[i] = sin((i % count.x) * 0.3) * 3.0 + (i / count.x) * 0.2 if bumpy else 0.0
	land.data.heights = heights
	root.add_child(land)
	return land


func _piece(land: Landscape, at: Vector2i, size: int = 16) -> LandscapeMeshPiece:
	var piece: LandscapeMeshPiece = LandscapeMeshPiece.new()
	piece.is_centered = true
	piece.data = LandscapeMeshData.new()
	piece.data.create(Vector2i(size, size), 1.0, 2, 8.0, 8.0)
	piece.position = Vector3(at.x + size * 0.5, 0.0, at.y + size * 0.5)
	land.add_child(piece)
	return piece


func _open(land: Landscape) -> int:
	var sum: int = 0
	var count: Vector2i = land.data.get_vertex_count()
	for z: int in count.y:
		for x: int in count.x:
			sum += int(land.data.is_hole(x, z))
	return sum


## The largest step between the border of a piece and the terrain.
func _gap(land: Landscape, piece: LandscapeMeshPiece) -> float:
	var worst: float = 0.0
	var cells: Rect2i = piece.get_cells()
	var spacing: float = land.data.vertex_spacing
	var area: Rect2 = Rect2(Vector2(cells.position) * spacing, Vector2(cells.size) * spacing)
	var found: int = 0
	for p: Vector3 in piece.get_surface_faces():
		var at: Vector3 = p + piece.get_block_origin()
		var on_x: bool = is_equal_approx(at.x, area.position.x) or is_equal_approx(at.x, area.end.x)
		var on_z: bool = is_equal_approx(at.z, area.position.y) or is_equal_approx(at.z, area.end.y)
		if on_x or on_z:
			found += 1
			worst = maxf(worst, absf(at.y - land.data.sample_height(Vector2(at.x, at.z), true)))
	return worst if found > 0 else INF


func _brush(radius: float) -> LandscapeBrush:
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = radius
	return brush


func test_users_holes_survive_a_piece() -> void:
	var land: Landscape = _land()
	for i: int in 4:
		land.data.set_hole(14 + i, 14, true)
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 10))
	assert_eq(_open(land), 256)
	LandscapeOps.paint_hole(land.data, Vector2(20, 20), _brush(3.0), false)
	assert_eq(_open(land), 256, "closing holes leaves the piece open")
	land.remove_child(piece)
	assert_eq(_open(land), 4)
	piece.free()
	land.free()


func test_the_terrain_file_has_only_the_users_holes() -> void:
	var land: Landscape = _land()
	land.data.set_hole(2, 2, true)
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 10))
	assert_eq(land.data.save_atomic("user://cut_test.res"), OK)
	piece.position.x += 8.0
	piece.refresh()
	assert_true(not land.data.is_modified(), "moving a piece does not change the terrain file")
	var again: LandscapeData = ResourceLoader.load("user://cut_test.res", "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_eq(again.holes.count(1), 1)
	assert_true(not again.is_hole(20, 20))
	land.free()
	DirAccess.remove_absolute("user://cut_test.res")


## Terrain files from before had the holes of pieces mixed with the user's.
func test_holes_from_an_older_file_go_with_their_piece() -> void:
	var land: Landscape = _land()
	land.data.hole_version = 0
	for z: int in 16:
		for x: int in 16:
			land.data.set_hole(10 + x, 10 + z, true)
	var made: LandscapeMeshPiece = _piece(land, Vector2i(40, 40), 8)
	land.remove_child(made)
	ResourceSaver.save(made.data, "user://cut_piece.res")
	made.data = ResourceLoader.load("user://cut_piece.res")
	made.position = Vector3(14, 0, 14)
	land.add_child(made)
	made.refresh()
	assert_eq(_open(land), 256)
	land.remove_child(made)
	assert_eq(_open(land), 256 - 64)
	assert_true(land.data.is_modified())
	made.free()
	land.free()
	DirAccess.remove_absolute("user://cut_piece.res")


func test_mirror_and_copy_leave_the_hole_of_a_piece() -> void:
	var land: Landscape = _land()
	land.data.set_hole(2, 40, true)
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(6, 6))
	LandscapeOps.mirror(land.data, 0, false, 0.0)
	assert_eq(_open(land), 256 + 2)
	var region: LandscapeRegion = LandscapeOps.copy_region(land.data, Rect2i(4, 4, 22, 22))
	assert_eq(region.holes.count(0), region.holes.size())
	LandscapeOps.paste_region(land.data, region, Vector2i(34, 34), 0, 0.0, 0.0)
	LandscapeOps.paste_region(land.data, region, Vector2i(2, 2), 0, 0.0, 0.0)
	assert_eq(_open(land), 256 + 2)
	assert_true(piece.is_usable())
	land.free()


func test_terrain_undo_keeps_the_hole_where_the_piece_is() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(6, 6))
	var before: PackedByteArray = land.data.snapshot(Rect2i(0, 0, 63, 63))
	piece.position.x += 20.0
	piece.refresh()
	land.data.restore(before)
	piece.refresh()
	assert_eq(_open(land), 256)
	assert_true(not land.data.is_hole(8, 8) and land.data.is_hole(30, 8))
	land.free()


func test_changing_the_point_spacing_keeps_pieces() -> void:
	for spacing: float in [0.5, 2.0, 0.75]:
		var land: Landscape = _land()
		var piece: LandscapeMeshPiece = _piece(land, Vector2i(20, 24))
		piece.data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, Vector3(8, 2, 8)), Vector3(4, 8, 6), false, 0.0, 0.0, 2)
		piece.refresh()
		var values: PackedFloat32Array = piece.data.values
		var top: float = _top(piece)
		var undo: UndoRedo = UndoRedo.new()
		assert_eq(LandscapeGridEdit.resample(land, 31, spacing, undo), "")
		piece.refresh()
		var side: float = piece.get_cells().size.x * spacing
		assert_true(absf(side - 16.0) <= 2.0 * spacing, "%s m: piece is %s m" % [spacing, side])
		assert_eq(_open(land), piece.get_cells().get_area())
		assert_near(_gap(land, piece), 0.0, 0.001, "gap at %s" % spacing)
		assert_near(_top(piece), top, 0.6, "height at %s" % spacing)
		undo.undo()
		piece.refresh()
		assert_eq(piece.data.values, values)
		assert_eq(piece.position.x, 28.0)
		assert_eq(_open(land), 256)
		assert_near(_gap(land, piece), 0.0)
		undo.redo()
		piece.refresh()
		assert_near(_gap(land, piece), 0.0)
		assert_eq(_open(land), piece.get_cells().get_area())
		undo.free()
		land.free()


func _top(piece: LandscapeMeshPiece) -> float:
	var top: float = -INF
	for p: Vector3 in piece.get_surface_faces():
		top = maxf(top, p.y + piece.get_block_origin().y)
	return top


func test_a_spacing_that_pieces_cannot_have_is_refused() -> void:
	var land: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(6, 6), 40)
	assert_true(LandscapeGridEdit.resample(land, 31, 0.1, null) != "")
	assert_eq(land.data.vertex_spacing, 1.0)
	assert_eq(piece.data.spacing, 1.0)
	land.free()


func test_a_copy_made_by_the_game_has_its_own_shape() -> void:
	var land: Landscape = _land()
	var other: Landscape = _land()
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(4, 4))
	for target: Landscape in [land, other]:
		var copy: LandscapeMeshPiece = piece.duplicate() as LandscapeMeshPiece
		copy.position = Vector3(42, 0, 42)
		target.add_child(copy)
		assert_true(copy.data != piece.data)
		copy.refresh()
		piece.data.emit_changed()
		piece.refresh()
		assert_near(_gap(land, piece), 0.0)
		assert_near(_gap(target, copy), 0.0)
	land.free()
	other.free()


func test_hiding_a_piece_closes_the_ground() -> void:
	var land: Landscape = _land(false)
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 10))
	piece.data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, Vector3(8, 0, 8)), Vector3(4, 10, 4), false, 0.0, 0.0, -1)
	piece.refresh()
	piece.hide()
	piece.refresh()
	assert_eq(_open(land), 0)
	await root.get_tree().physics_frame
	await root.get_tree().physics_frame
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(Vector3(18, 30, 18), Vector3(18, -30, 18))
	assert_near(land.get_world_3d().direct_space_state.intersect_ray(ray).get("position", Vector3.INF).y, 0.0, 0.01, "hidden: ground")
	piece.show()
	piece.refresh()
	assert_eq(_open(land), 256)
	await root.get_tree().physics_frame
	await root.get_tree().physics_frame
	assert_near(land.get_world_3d().direct_space_state.intersect_ray(ray).get("position", Vector3.INF).y, 5.0, 0.1, "shown: block")
	land.free()


func test_pieces_say_what_is_wrong() -> void:
	var land: Landscape = _land()
	var empty: LandscapeMeshPiece = LandscapeMeshPiece.new()
	land.add_child(empty)
	land.material = LandscapeMaterial.new()
	land.material_changed.emit()
	assert_eq(empty._get_configuration_warnings().size(), 1)
	empty.data = LandscapeMeshData.new()
	assert_eq(empty._get_configuration_warnings().size(), 1)
	var a: LandscapeMeshPiece = _piece(land, Vector2i(10, 10))
	var b: LandscapeMeshPiece = _piece(land, Vector2i(40, 10))
	assert_eq(a._get_configuration_warnings().size(), 0)
	b.position.x -= 15.0
	b.refresh()
	assert_eq(a._get_configuration_warnings().size(), 1)
	assert_true(a._get_configuration_warnings()[0].contains(b.name))
	land.free()


func test_a_stroke_remembers_only_what_it_changed() -> void:
	var land: Landscape = _land(false)
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(4, 4), 40)
	var values: PackedFloat32Array = piece.data.values
	var paint: PackedByteArray = piece.data.paint
	piece.data.sculpt(Vector3(20, 0, 20), 3.0, 0.5, 1.0)
	piece.data.paint_layer(Vector3(22, 0, 20), 3.0, 0.5, 1.0, 2)
	var after: PackedFloat32Array = piece.data.values
	var after_paint: PackedByteArray = piece.data.paint
	var changes: Dictionary = piece.data.get_changes(values, paint)
	assert_true(var_to_bytes(changes).size() < values.size() * 4 / 10, "small: %d" % var_to_bytes(changes).size())
	piece.data.apply_changes(changes, false)
	assert_true(piece.data.values == values and piece.data.paint == paint, "undone")
	piece.data.apply_changes(changes, true)
	assert_true(piece.data.values == after and piece.data.paint == after_paint, "redone")
	assert_true(piece.data.get_changes(after, after_paint).is_empty())
	assert_true(not piece.data.sculpt(Vector3(20, 0, 20), 3.0, 0.5, 0.0), "nothing to do")
	land.free()


func test_distances_in_a_scaled_landscape() -> void:
	var land: Landscape = _land(false)
	var piece: LandscapeMeshPiece = _piece(land, Vector2i(10, 10))
	land.scale = Vector3.ONE * 2.0
	land.position = Vector3(5, 3, 1)
	var hit: Dictionary = piece.raycast_piece(land.to_global(Vector3(18, 10, 18)), Vector3.DOWN, 25.0)
	assert_true(hit["hit"])
	assert_near(hit["distance"], 20.0, 0.01)
	assert_true(not piece.raycast_piece(land.to_global(Vector3(18, 10, 18)), Vector3.DOWN, 15.0)["hit"], "out of reach")
	land.free()


func test_files_of_another_scene_are_recognised() -> void:
	DirAccess.make_dir_recursive_absolute("user://own")
	for scene: String in ["user://own/a.tscn", "user://own/b.tscn"]:
		FileAccess.open(scene, FileAccess.WRITE).store_string("x")
	var path: String = "user://own/a_landscape/piece_1.res"
	assert_true(not LandscapeMeshPiece.is_of_other_scene(path, "user://own/a.tscn"))
	assert_true(LandscapeMeshPiece.is_of_other_scene(path, "user://own/b.tscn"))
	assert_true(LandscapeMeshPiece.is_of_other_scene(path, ""))
	assert_true(not LandscapeMeshPiece.is_of_other_scene("user://own/gone_landscape/piece_1.res", "user://own/b.tscn"), "its scene was renamed")
	assert_true(not LandscapeMeshPiece.is_of_other_scene("user://shapes/arch.res", "user://own/b.tscn"), "shared on purpose")
	for scene: String in ["user://own/a.tscn", "user://own/b.tscn"]:
		DirAccess.remove_absolute(scene)

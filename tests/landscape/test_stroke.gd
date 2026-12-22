extends "res://tests/landscape/assert.gd"

const STEP: float = 1.0 / 60.0


func _make() -> Landscape:
	var landscape: Landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(3, 1), 1.0)
	landscape.data = data
	root.add_child(landscape)
	return landscape


func _brush() -> LandscapeBrush:
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = 6.0
	brush.strength = 0.7
	return brush


func test_stroke_undo_restores_exact() -> void:
	var landscape: Landscape = _make()
	LandscapeOps.sculpt(landscape.data, Vector2(30.0, 10.0), _brush(), 0.3)
	var before: PackedFloat32Array = landscape.data.heights
	var history: UndoRedo = UndoRedo.new()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(25.0, 0.0, 15.0), history)
	for i: int in 20:
		stroke.update(Vector2(25.0 + i * 2.0, 15.0), STEP)
	stroke.end()
	var after: PackedFloat32Array = landscape.data.heights
	assert_true(after != before, "the stroke changed nothing")
	history.undo()
	assert_true(landscape.data.heights == before, "undo is not exact")
	history.redo()
	assert_true(landscape.data.heights == after, "redo is not exact")
	history.free()
	landscape.free()


func test_one_undo_action_per_stroke() -> void:
	var landscape: Landscape = _make()
	var history: UndoRedo = UndoRedo.new()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(10.0, 0.0, 15.0), history)
	for i: int in 30:
		stroke.update(Vector2(10.0 + i, 15.0), STEP)
	stroke.end()
	assert_eq(history.get_history_count(), 1)
	assert_true(not stroke.is_active())
	history.free()
	landscape.free()


func test_stroke_off_terrain_leaves_no_undo() -> void:
	var landscape: Landscape = _make()
	var history: UndoRedo = UndoRedo.new()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(-90.0, 0.0, 15.0), history)
	stroke.update(Vector2(-90.0, 15.0), STEP)
	stroke.end()
	assert_eq(history.get_history_count(), 0)
	history.free()
	landscape.free()


func test_fixed_step_independent_of_frame_rate() -> void:
	var results: Array[float] = []
	for frame: float in [1.0 / 30.0, 1.0 / 60.0, 1.0 / 144.0]:
		var landscape: Landscape = _make()
		var stroke: LandscapeStroke = LandscapeStroke.new()
		stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(15.0, 0.0, 15.0), null)
		for i: int in roundi(0.5 / frame):
			stroke.update(Vector2(15.0, 15.0), frame)
		stroke.end()
		results.append(landscape.data.get_height(15, 15))
		landscape.free()
	assert_near(results[0], results[1], 0.12, "30 vs 60 fps")
	assert_near(results[2], results[1], 0.12, "144 vs 60 fps")


func test_a_quick_click_still_does_something() -> void:
	var landscape: Landscape = _make()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(15.0, 0.0, 15.0), null)
	stroke.end()
	assert_true(landscape.data.get_height(15, 15) > 0.0)
	landscape.free()


func test_fast_strokes_leave_no_gaps() -> void:
	var landscape: Landscape = _make()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(10.0, 0.0, 15.0), null)
	stroke.update(Vector2(80.0, 15.0), STEP)
	stroke.end()
	for x: int in range(10, 81):
		assert_true(landscape.data.get_height(x, 15) > 0.0, "gap at %d" % x)
	landscape.free()


func test_flatten_picks_height_under_first_click() -> void:
	var landscape: Landscape = _make()
	landscape.data.set_height(20, 15, 4.0)
	var stroke: LandscapeStroke = LandscapeStroke.new()
	var tool: LandscapeFlattenTool = LandscapeFlattenTool.new()
	stroke.begin(landscape, tool, _brush(), Vector3(20.0, 4.0, 15.0), null)
	for i: int in 200:
		stroke.update(Vector2(20.0, 15.0), STEP)
	stroke.end()
	assert_near(landscape.data.get_height(22, 15), 4.0, 0.05)
	tool.pick_on_click = false
	tool.target_height = -1.0
	stroke.begin(landscape, tool, _brush(), Vector3(20.0, 4.0, 15.0), null)
	for i: int in 200:
		stroke.update(Vector2(20.0, 15.0), STEP)
	stroke.end()
	assert_near(landscape.data.get_height(20, 15), -1.0, 0.05)
	landscape.free()


func test_collision_follows_stroke_and_undo() -> void:
	var landscape: Landscape = _make()
	await root.get_tree().physics_frame
	var history: UndoRedo = UndoRedo.new()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(15.0, 0.0, 15.0), history)
	for i: int in 60:
		stroke.update(Vector2(15.0, 15.0), STEP)
	stroke.end()
	for expected: float in [landscape.data.get_height(15, 15), 0.0]:
		await root.get_tree().physics_frame
		await root.get_tree().physics_frame
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(Vector3(15.0, 50.0, 15.0), Vector3(15.0, -50.0, 15.0))
		var hit: Dictionary = landscape.get_world_3d().direct_space_state.intersect_ray(query)
		assert_near((hit.get("position", Vector3.INF) as Vector3).y, expected, 0.02)
		history.undo()
	history.free()
	landscape.free()


func test_undo_after_landscape_is_gone() -> void:
	var landscape: Landscape = _make()
	var history: UndoRedo = UndoRedo.new()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(15.0, 0.0, 15.0), history)
	stroke.end()
	var data: LandscapeData = landscape.data
	landscape.free()
	history.undo()
	assert_near(data.get_height(15, 15), 0.0)
	history.free()


func test_lifted_stroke_does_not_bridge_the_gap() -> void:
	var landscape: Landscape = _make()
	var stroke: LandscapeStroke = LandscapeStroke.new()
	stroke.begin(landscape, LandscapeSculptTool.new(), _brush(), Vector3(10.0, 0.0, 15.0), null)
	stroke.lift()
	stroke.update(Vector2(80.0, 15.0), STEP)
	stroke.end()
	assert_near(landscape.data.get_height(45, 15), 0.0)
	assert_true(landscape.data.get_height(80, 15) > 0.0)
	landscape.free()

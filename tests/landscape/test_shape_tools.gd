extends "res://tests/landscape/assert.gd"
## The tools that are not painted on: ramp, mirror, copy and paste.

var _history: UndoRedo


func _make(components: Vector2i = Vector2i(2, 2)) -> Landscape:
	var landscape: Landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(31, components, 1.0)
	landscape.data = data
	root.add_child(landscape)
	_history = UndoRedo.new()
	return landscape


func _done(landscape: Landscape) -> void:
	_history.free()
	landscape.free()


func _raise(data: LandscapeData, rect: Rect2i, height: float) -> void:
	for z: int in range(rect.position.y, rect.end.y):
		for x: int in range(rect.position.x, rect.end.x):
			data.set_height(x, z, height)


func test_ramp_drag_then_apply() -> void:
	var landscape: Landscape = _make()
	_raise(landscape.data, Rect2i(40, 0, 23, 63), 10.0)
	var before: PackedFloat32Array = landscape.data.heights
	var tool: LandscapeRampTool = LandscapeRampTool.new()
	tool.width = 6.0
	tool.falloff = 2.0
	tool.setup(landscape, _history)
	assert_true(not tool.can_apply())
	tool.press(Vector3(20.0, 0.0, 30.0), 1.0)
	tool.move(Vector3(30.0, 0.0, 30.0))
	tool.move(Vector3(45.0, 10.0, 30.0))
	tool.release()
	assert_true(landscape.data.heights == before, "the ramp is only a preview until it is applied")
	assert_true(tool.can_apply())
	tool.apply_shape()
	assert_near(landscape.data.get_height(20, 30), 0.0, 0.001)
	assert_near(landscape.data.get_height(30, 30), 4.0, 0.001)
	assert_near(landscape.data.get_height(45, 30), 10.0, 0.001)
	assert_eq(_history.get_history_count(), 1)
	assert_true(not tool.can_apply(), "an applied ramp starts over")
	_history.undo()
	assert_true(landscape.data.heights == before, "undo is not exact")
	_done(landscape)


func test_ramp_ends_can_be_moved() -> void:
	var landscape: Landscape = _make()
	var tool: LandscapeRampTool = LandscapeRampTool.new()
	tool.setup(landscape, _history)
	tool.press(Vector3(10.0, 0.0, 30.0), 1.0)
	tool.move(Vector3(40.0, 0.0, 30.0))
	tool.release()
	tool.press(Vector3(40.5, 0.0, 30.0), 1.0) # On the second end.
	tool.move(Vector3(50.0, 0.0, 20.0))
	tool.release()
	assert_eq(tool.from, Vector3(10.0, 0.0, 30.0))
	assert_eq(tool.to, Vector3(50.0, 0.0, 20.0))
	tool.press(Vector3(5.0, 0.0, 5.0), 1.0) # Elsewhere: a new ramp.
	tool.move(Vector3(6.0, 0.0, 15.0))
	tool.release()
	assert_eq(tool.from, Vector3(5.0, 0.0, 5.0))
	assert_true(tool.cancel(), "Esc first drops the ramp")
	assert_true(not tool.can_apply())
	assert_true(not tool.cancel(), "then the tool")
	_done(landscape)


func test_mirror_is_one_undo_step() -> void:
	var landscape: Landscape = _make()
	_raise(landscape.data, Rect2i(5, 5, 6, 6), 7.0)
	var before: PackedFloat32Array = landscape.data.heights
	var tool: LandscapeMirrorTool = LandscapeMirrorTool.new()
	tool.setup(landscape, _history)
	assert_true(tool.can_apply())
	tool.apply_shape()
	assert_near(landscape.data.get_height(62 - 7, 7), 7.0)
	_history.undo()
	assert_true(landscape.data.heights == before, "undo is not exact")
	_done(landscape)


func test_copy_and_paste() -> void:
	var landscape: Landscape = _make()
	var data: LandscapeData = landscape.data
	_raise(data, Rect2i(8, 8, 5, 5), 4.0)
	_raise(data, Rect2i(35, 0, 28, 63), 20.0)
	var before: PackedFloat32Array = data.heights
	var tool: LandscapeRegionTool = LandscapeRegionTool.new()
	tool.blend = 0.0
	tool.setup(landscape, _history)
	tool.press(Vector3(5.0, 0.0, 5.0), 1.0)
	tool.move(Vector3(15.0, 0.0, 15.0))
	tool.release()
	assert_true(tool.is_pasting(), "releasing the button copies")
	assert_true(data.heights == before, "copying changed the terrain")
	tool.move(Vector3(50.0, 0.0, 40.0))
	tool.press(Vector3(50.0, 0.0, 40.0), 1.0)
	tool.release()
	assert_near(data.get_height(50, 40), 24.0, 0.01, "the hill stands on the higher ground")
	assert_near(data.get_height(45, 35), 20.0, 0.01)
	assert_true(tool.is_pasting(), "the copy can be pasted again")
	assert_eq(_history.get_history_count(), 1)
	_history.undo()
	assert_true(data.heights == before, "undo is not exact")
	assert_true(tool.cancel(), "Esc goes back to picking an area")
	assert_true(not tool.is_pasting())
	_done(landscape)


func test_paste_keeps_heights_when_asked() -> void:
	var landscape: Landscape = _make()
	_raise(landscape.data, Rect2i(8, 8, 5, 5), 4.0)
	_raise(landscape.data, Rect2i(35, 0, 28, 63), 20.0)
	var tool: LandscapeRegionTool = LandscapeRegionTool.new()
	tool.blend = 0.0
	tool.fit_to_ground = false
	tool.setup(landscape, _history)
	tool.press(Vector3(5.0, 0.0, 5.0), 1.0)
	tool.move(Vector3(15.0, 0.0, 15.0))
	tool.release()
	tool.press(Vector3(50.0, 0.0, 40.0), 1.0)
	assert_near(landscape.data.get_height(50, 40), 4.0, 0.01)
	_done(landscape)


func test_a_click_copies_nothing() -> void:
	var landscape: Landscape = _make()
	var tool: LandscapeRegionTool = LandscapeRegionTool.new()
	tool.setup(landscape, _history)
	tool.press(Vector3(5.0, 0.0, 5.0), 1.0)
	tool.release()
	assert_true(not tool.is_pasting())
	_done(landscape)


## Every brush tool must capture enough for its undo, also at corners and chunk seams.
func test_new_brushes_undo_exactly() -> void:
	var tools: Array[LandscapeTool] = [
		LandscapeNoiseTool.new(), LandscapeErosionTool.new(), LandscapeHydroTool.new(), LandscapeHoleTool.new(),
	]
	for tool: LandscapeTool in tools:
		var landscape: Landscape = _make()
		for x: int in 63:
			_raise(landscape.data, Rect2i(x, 0, 1, 63), absf(x % 20 - 10.0) * 2.0)
		var heights: PackedFloat32Array = landscape.data.heights
		var brush: LandscapeBrush = LandscapeBrush.new()
		brush.radius = 5.3
		brush.strength = 1.0
		var stroke: LandscapeStroke = LandscapeStroke.new()
		stroke.begin(landscape, tool, brush, Vector3(1.0, 0.0, 1.0), _history)
		for i: int in 40:
			stroke.update(Vector2(1.0 + i * 1.55, 1.0 + i * 0.92), 1.0 / 60.0)
		stroke.end()
		assert_eq(_history.get_history_count(), 1, "%s did nothing" % tool.get_title())
		_history.undo()
		assert_true(landscape.data.heights == heights, "%s: heights after undo" % tool.get_title())
		assert_eq(landscape.data.holes.count(0), landscape.data.holes.size(), "%s: holes after undo" % tool.get_title())
		_done(landscape)


func test_hole_tool_fills_when_inverted() -> void:
	var landscape: Landscape = _make()
	var tool: LandscapeHoleTool = LandscapeHoleTool.new()
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = 3.0
	tool.apply(landscape.data, Vector2(20.0, 20.0), brush, 0.1)
	assert_true(landscape.data.is_hole(20, 20))
	brush.invert = true
	tool.apply(landscape.data, Vector2(20.0, 20.0), brush, 0.1)
	assert_true(not landscape.data.is_hole(20, 20))
	_done(landscape)

extends "res://tests/landscape/assert.gd"

var _landscape: Landscape
var _history: UndoRedo
var _tool: LandscapePathTool


func _start() -> void:
	_landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(2, 2), 1.0)
	for z: int in 63:
		for x: int in 63:
			data.set_height(x, z, sin(x * 0.4) + cos(z * 0.3))
	_landscape.data = data
	root.add_child(_landscape)
	_history = UndoRedo.new()
	_tool = LandscapePathTool.new()
	_tool.live = false
	_tool.setup(_landscape, _history)


func _stop() -> void:
	_history.free()
	_landscape.free()


func _click(x: float, z: float, y: float = 3.0) -> void:
	_tool.press(Vector3(x, y, z), 1.0)
	_tool.release()


func _drag(from: Vector3, to: Vector3) -> void:
	_tool.press(from, 1.0)
	_tool.move(to)
	_tool.release()


func _paths() -> Array[LandscapeSpline]:
	return LandscapeSpline.find_in(_landscape)


func test_clicks_draw_a_path() -> void:
	_start()
	_click(5, 10)
	_click(30, 10)
	_click(55, 30)
	assert_eq(_paths().size(), 1)
	assert_eq(_paths()[0].curve.point_count, 3)
	assert_eq(_history.get_history_count(), 3)
	_history.undo()
	assert_eq(_paths()[0].curve.point_count, 2)
	_history.undo()
	_history.undo()
	assert_eq(_paths().size(), 0)
	_history.redo()
	_history.redo()
	assert_eq(_paths()[0].curve.point_count, 2)
	_stop()


func test_points_are_dragged_and_inserted() -> void:
	_start()
	_click(5, 10)
	_click(45, 10)
	_drag(Vector3(45, 3, 10), Vector3(45, 4, 30))
	var path: LandscapeSpline = _paths()[0]
	assert_eq(path.curve.get_point_position(1), Vector3(45, 4, 30))
	assert_eq(path.curve.point_count, 2)
	_click(25, 20, 3.5) # On the line between them.
	assert_eq(path.curve.point_count, 3)
	assert_near(path.curve.get_point_position(1).x, 25.0, 0.01)
	_history.undo()
	_history.undo()
	assert_eq(path.curve.get_point_position(1), Vector3(45, 3, 10))
	_stop()


func test_a_click_on_a_point_changes_nothing() -> void:
	_start()
	_click(5, 10)
	_click(45, 10)
	var steps: int = _history.get_history_count()
	_click(5.3, 10)
	assert_eq(_history.get_history_count(), steps)
	assert_eq(_tool.point, 0)
	_click(2, 30) # The first point is picked, so the path grows at its start.
	assert_eq(_paths()[0].curve.get_point_position(0), Vector3(2, 3, 30))
	_stop()


func test_delete_and_escape() -> void:
	_start()
	_click(5, 10)
	_click(45, 10)
	assert_true(_tool.remove_selected())
	assert_eq(_paths()[0].curve.point_count, 1)
	_history.undo()
	assert_eq(_paths()[0].curve.point_count, 2)
	assert_true(_tool.cancel(), "Esc finishes the path")
	_click(10, 50)
	assert_eq(_paths().size(), 2, "the next click starts another path")
	_tool.cancel()
	assert_true(not _tool.cancel())
	assert_true(_tool.remove_selected(), "Delete must never reach the Landscape node")
	assert_eq(_paths().size(), 2)
	_stop()


func test_build_is_one_undo_step() -> void:
	_start()
	var before: PackedFloat32Array = _landscape.data.heights
	assert_true(not _tool.can_apply())
	_click(5, 10, 6.0)
	assert_true(not _tool.can_apply(), "one point is no path")
	_click(50, 10, 6.0)
	assert_true(_landscape.data.heights == before)
	assert_true(_tool.can_apply())
	var steps: int = _history.get_history_count()
	_tool.apply_shape()
	assert_near(_landscape.data.get_height(30, 10), 6.0, 0.001)
	assert_eq(_history.get_history_count(), steps + 1)
	_history.undo()
	assert_true(_landscape.data.heights == before)
	_stop()


## Moving a built path takes its road along instead of leaving a second one.
func test_building_again_replaces_the_old_road() -> void:
	_start()
	var before: PackedFloat32Array = _landscape.data.heights
	_click(5, 10, 6.0)
	_click(50, 10, 6.0)
	_tool.apply_shape()
	var first: PackedFloat32Array = _landscape.data.heights
	_drag(Vector3(5, 6, 10), Vector3(5, 6, 45))
	_drag(Vector3(50, 6, 10), Vector3(50, 6, 45))
	_tool.apply_shape()
	assert_near(_landscape.data.get_height(30, 45), 6.0, 0.001)
	assert_near(_landscape.data.get_height(30, 10), before[10 * 63 + 30], 0.0, "the old road is still there")
	_history.undo()
	assert_true(_landscape.data.heights == first, "undo brings the old road back")
	_tool.apply_shape()
	assert_near(_landscape.data.get_height(30, 10), before[10 * 63 + 30], 0.0, "also after an undo")
	_stop()


func test_later_sculpting_is_kept() -> void:
	_start()
	_click(5, 10, 6.0)
	_click(50, 10, 6.0)
	_tool.apply_shape()
	_landscape.data.set_height(20, 25, 42.0)
	_drag(Vector3(50, 6, 10), Vector3(50, 6, 12))
	_tool.apply_shape()
	assert_near(_landscape.data.get_height(20, 25), 42.0)
	_stop()


func test_live_update_shares_the_undo_step() -> void:
	_start()
	var before: PackedFloat32Array = _landscape.data.heights
	_tool.live = true
	_click(5, 10, 6.0)
	_click(50, 10, 6.0)
	assert_near(_landscape.data.get_height(30, 10), 6.0, 0.001)
	assert_eq(_history.get_history_count(), 2)
	_history.undo()
	assert_true(_landscape.data.heights == before)
	assert_eq(_paths()[0].curve.point_count, 1)
	_stop()


func test_slider_changes_become_one_step() -> void:
	_start()
	_click(5, 10)
	_click(50, 10)
	var steps: int = _history.get_history_count()
	_tool.whole_path = true
	for value: float in [5.0, 7.0, 9.0]:
		_tool.width = value
	_tool.release()
	assert_eq(_history.get_history_count(), steps + 1)
	assert_near(_paths()[0].get_width(0), 9.0)
	assert_near(_paths()[0].get_width(1), 9.0)
	_tool.whole_path = false
	_tool.width = 3.0
	_tool.release()
	assert_near(_paths()[0].get_width(0), 9.0)
	assert_near(_paths()[0].get_width(1), 3.0)
	_history.undo()
	_history.undo()
	assert_near(_paths()[0].get_width(1), LandscapeSpline.DEFAULT_WIDTH)
	_stop()


func test_delete_path() -> void:
	_start()
	_click(5, 10)
	_click(50, 10)
	_tool.delete_path()
	assert_eq(_paths().size(), 0)
	assert_true(not _tool.can_apply())
	_history.undo()
	assert_eq(_paths().size(), 1)
	_stop()


func test_children_of_a_deleted_path_come_back_with_their_owner() -> void:
	_start()
	_click(5, 10)
	_click(50, 10)
	var child: Node3D = Node3D.new()
	_paths()[0].add_child(child)
	child.owner = _landscape
	_tool.delete_path()
	_history.undo()
	assert_true(child.owner == _landscape, "without an owner it would not be saved")
	_history.undo()
	_history.undo()
	_history.redo()
	assert_true(child.owner == _landscape, "also after the path itself was undone")
	_stop()


## With Editable Children the terrain belongs to another scene than the new path.
func test_path_belongs_to_the_edited_scene() -> void:
	_start()
	var scene: Node3D = Node3D.new()
	root.add_child(scene)
	_landscape.reparent(scene)
	var inner: Node3D = Node3D.new()
	scene.add_child(inner)
	_landscape.reparent(inner)
	inner.owner = scene
	_landscape.owner = inner
	root.get_tree().edited_scene_root = scene
	_click(5, 10)
	assert_true(_paths()[0].owner == scene)
	root.get_tree().edited_scene_root = null
	_landscape.reparent(root)
	scene.free()
	_stop()


## Godot's own handles and this tool can be mixed.
func test_undo_of_a_point_moved_with_godots_handles() -> void:
	_start()
	_click(5, 10)
	_click(50, 10)
	var curve: Curve3D = _paths()[0].curve
	_history.create_action("Set Curve Point Position")
	_history.add_do_method(curve.set_point_position.bind(1, Vector3(50, 3, 30)))
	_history.add_undo_method(curve.set_point_position.bind(1, Vector3(50, 3, 10)))
	_history.commit_action()
	_tool.width = 9.0
	_tool.release()
	_history.undo()
	_history.undo()
	assert_eq(_paths()[0].curve.get_point_position(1), Vector3(50, 3, 10))
	_stop()


func test_an_old_road_that_stays_is_announced() -> void:
	_start()
	var said: Array[String] = []
	_tool.notice.connect(func(text: String) -> void: said.append(text))
	_click(5, 10, 6.0)
	_click(50, 10, 6.0)
	_tool.apply_shape()
	_landscape.data.set_height(30, 10, 20.0)
	_drag(Vector3(50, 6, 10), Vector3(50, 6, 45))
	assert_eq(said.size(), 0)
	_tool.apply_shape()
	assert_eq(said.size(), 1)
	_tool.apply_shape()
	assert_eq(said.size(), 1, "only once")
	_stop()


func _two_paths() -> Array[LandscapeSpline]:
	_click(5, 10)
	_click(50, 10)
	_tool.cancel()
	_click(5, 40)
	_click(50, 40)
	return _paths()


func test_a_click_anywhere_on_a_road_selects_it() -> void:
	_start()
	var paths: Array[LandscapeSpline] = _two_paths()
	_tool.cancel()
	var steps: int = _history.get_history_count()
	_click(27, 12.5) # Between the points and off the middle, but on the 6 m road.
	assert_eq(_tool.get_path_node(), paths[0])
	_click(33, 38) # With a path selected, a click on another one changes over.
	assert_eq(_tool.get_path_node(), paths[1])
	assert_eq(_paths().size(), 2)
	assert_eq(paths[0].curve.point_count, 2)
	assert_eq(paths[1].curve.point_count, 2)
	assert_eq(_history.get_history_count(), steps, "selecting is no change")
	_stop()


func test_dragging_from_another_road_does_not_move_it() -> void:
	_start()
	var paths: Array[LandscapeSpline] = _two_paths()
	_drag(Vector3(27, 3, 10), Vector3(27, 3, 20))
	assert_eq(_tool.get_path_node(), paths[0])
	assert_eq(paths[0].curve.point_count, 2)
	_stop()


func test_ctrl_places_a_point_on_another_road() -> void:
	_start()
	var paths: Array[LandscapeSpline] = _two_paths()
	_tool.placing = true
	_click(27, 10)
	assert_eq(_tool.get_path_node(), paths[1])
	assert_eq(paths[1].curve.point_count, 3)
	_tool.cancel()
	_click(20, 12)
	assert_eq(_paths().size(), 3, "a new path can start on a road")
	_stop()


func test_the_road_under_the_pointer_is_found() -> void:
	_start()
	var paths: Array[LandscapeSpline] = _two_paths()
	_tool.hover(Vector3(27, 3, 11), 1.0)
	assert_eq(_tool.get_hovered(), paths[0])
	_tool.hover(Vector3(27, 3, 41), 1.0)
	assert_eq(_tool.get_hovered(), null, "the selected path is not offered")
	_tool.hover(Vector3(27, 3, 25), 1.0)
	assert_eq(_tool.get_hovered(), null)
	_stop()


func test_the_clickable_area_covers_the_road() -> void:
	_start()
	var paths: Array[LandscapeSpline] = _two_paths()
	var area: TriangleMesh = TriangleMesh.new()
	assert_true(area.create_from_faces(LandscapeSplineGizmo.make_area(paths[0], _landscape)))
	assert_true(not area.intersect_ray(Vector3(27, 50, 12.5), Vector3.DOWN).is_empty(), "on the road")
	assert_true(area.intersect_ray(Vector3(27, 50, 18), Vector3.DOWN).is_empty(), "beside it")
	_stop()


func test_from_far_away_the_road_below_the_pointer_wins() -> void:
	_start()
	var paths: Array[LandscapeSpline] = _two_paths()
	_tool.press(Vector3(27, 3, 11), 30.0)
	_tool.release()
	assert_eq(_tool.get_path_node(), paths[0])
	assert_eq(paths[1].curve.point_count, 2)
	_tool.press(Vector3(27, 3, 38), 30.0)
	_tool.release()
	assert_eq(_tool.get_path_node(), paths[1])
	_stop()


func test_each_kind_of_path_has_its_own_tool() -> void:
	_start()
	_click(5, 10)
	_click(55, 10)
	var road: LandscapeSpline = _paths()[0]
	for tool: LandscapePathTool in [LandscapeRiverTool.new(), LandscapeTunnelTool.new()]:
		tool.setup(_landscape, _history)
		tool.live = false
		tool.press(Vector3(5, 3, 40), 1.0)
		tool.release()
		tool.press(Vector3(55, 3, 40), 1.0)
		tool.release()
		var made: LandscapeSpline = tool.get_path_node()
		assert_true(tool.handles(made) and not _tool.handles(made))
		assert_eq(String(made.name), tool.get_title())
		assert_eq(made.curve.point_count, 2)
		var picked: Array[LandscapeSpline] = []
		tool.picked.connect(func(path: LandscapeSpline) -> void: picked.append(path))
		tool.press(Vector3(30, 3, 10), 1.0)
		tool.release()
		assert_eq(picked.size(), 1)
		assert_true(picked[0] == road and tool.get_path_node() == made, "a road is handed over to its own tool")
		tool.delete_path()
	_stop()


func test_river_and_tunnel_settings_can_be_undone() -> void:
	_start()
	var river: LandscapeRiverTool = LandscapeRiverTool.new()
	river.setup(_landscape, _history)
	river.press(Vector3(5, 3, 40), 1.0)
	river.release()
	river.depth = 4.0
	river.release()
	assert_near((river.get_path_node() as LandscapeRiver).depth, 4.0)
	_history.undo()
	assert_near((river.get_path_node() as LandscapeRiver).depth, 1.5)
	var tunnel: LandscapeTunnelTool = LandscapeTunnelTool.new()
	tunnel.setup(_landscape, _history)
	tunnel.press(Vector3(5, 3, 20), 1.0)
	tunnel.release()
	tunnel.height = 7.0
	tunnel.wall_choice = 2
	tunnel.release()
	assert_eq((tunnel.get_path_node() as LandscapeTunnel).wall_layer, 1)
	_history.undo()
	assert_near((tunnel.get_path_node() as LandscapeTunnel).height, 4.0)
	_stop()


## A hill 14 m high in the middle, with a tunnel through it.
func _start_tunnel() -> LandscapeTunnel:
	_start()
	for z: int in 63:
		for x: int in 63:
			_landscape.data.set_height(x, z, maxf(0.0, 14.0 - Vector2(x - 31, z - 31).length() * 0.7))
	_tool = LandscapeTunnelTool.new()
	_tool.setup(_landscape, _history)
	_click(4, 31, 0.0)
	_click(58, 31, 0.0)
	return _paths()[0] as LandscapeTunnel


func test_dragging_from_the_hill_bends_a_tunnel() -> void:
	# The dot in the middle, and a place that is only somewhere above the tunnel.
	for grab: Vector3 in [Vector3(31, 14, 31), Vector3(22, 7.5, 33)]:
		var tunnel: LandscapeTunnel = _start_tunnel()
		assert_eq(tunnel.parts.size(), 1)
		_drag(grab, Vector3(31, 5, 40))
		assert_eq(tunnel.curve.point_count, 3)
		assert_near(tunnel.curve.get_point_position(1).z, 40.0, 0.01, "the point is between the ends")
		assert_near(tunnel.curve.get_point_position(2).x, 58.0, 0.01, "the end stays")
		assert_eq(tunnel.parts.size(), 1, "still a tunnel")
		var most: float = 0.0
		for place: Vector3 in tunnel.get_shape(_landscape, 1.0)["points"]:
			most = maxf(most, place.z)
			assert_near(place.y, 0.0, 0.01, "the floor stays level")
		assert_true(most > 39.0, "it goes round: %.1f" % most)
		# The new point can be dragged on from where it is shown.
		_drag(Vector3(31, _landscape.data.sample_height(Vector2(31, 40)), 40), Vector3(31, 5, 22))
		assert_eq(tunnel.curve.point_count, 3)
		assert_near(tunnel.curve.get_point_position(1).z, 22.0, 0.01)
		_history.undo()
		_history.undo()
		assert_eq(tunnel.curve.point_count, 2, "undo")
		_stop()


func test_a_click_behind_the_end_continues_a_tunnel() -> void:
	var tunnel: LandscapeTunnel = _start_tunnel()
	_click(61, 31, 0.0)
	assert_eq(tunnel.curve.point_count, 3)
	assert_near(tunnel.curve.get_point_position(2).x, 61.0, 0.01)
	_stop()


func test_the_height_slider_changes_one_point() -> void:
	var tunnel: LandscapeTunnel = _start_tunnel()
	_drag(Vector3(31, 14, 31), Vector3(31, 5, 40))
	_tool.whole_path = false
	_tool.set(&"height", 7.0)
	_tool.release()
	assert_near(tunnel.get_height(1), 7.0, 0.001)
	assert_near(tunnel.get_height(0), 4.0, 0.001)
	_history.undo()
	assert_near(tunnel.get_height(1), 4.0, 0.001, "undo")
	_tool.whole_path = true
	_tool.set(&"height", 5.0)
	_tool.release()
	assert_near(tunnel.get_height(0), 5.0, 0.001)
	assert_near(tunnel.get_height(1), 5.0, 0.001)
	_stop()


func test_the_second_click_may_land_on_another_road() -> void:
	_start()
	_click(5, 10)
	_click(55, 10)
	_tool.cancel()
	_click(30, 40)
	_click(30, 10) # On the first road, but the new one still needs its second point.
	assert_eq(_paths().size(), 2)
	assert_eq(_paths()[1].curve.point_count, 2)
	_stop()


func test_roads_with_an_old_crossing_are_found_and_rebuilt() -> void:
	_start()
	for at: Vector3 in [Vector3(5, 1, 20), Vector3(50, 1, 20), Vector3(50, 6, 50), Vector3(25, 6, 50), Vector3(25, 6, 5)]:
		_tool.placing = true
		_click(at.x, at.z, at.y)
	_tool.placing = false
	_tool.apply_shape()
	var path: LandscapeSpline = _paths()[0]
	assert_eq(LandscapeSpline.find_outdated(_landscape).size(), 0, "just built")
	path.build_version = 0 # From before crossings were joined.
	assert_eq(LandscapeSpline.find_outdated(_landscape).size(), 1)
	assert_true(not path._get_configuration_warnings().is_empty())
	_tool.rebuild_outdated()
	assert_eq(LandscapeSpline.find_outdated(_landscape).size(), 0)
	assert_eq(path._get_configuration_warnings().size(), 0)
	_history.undo()
	assert_eq(LandscapeSpline.find_outdated(_landscape).size(), 1)
	path.curve.remove_point(4) # Without a crossing the old build is fine.
	assert_eq(LandscapeSpline.find_outdated(_landscape).size(), 0)
	_stop()

@tool
class_name LandscapePathTool
extends LandscapeShapeTool
## Draws roads and paths as LandscapeSpline nodes and builds them into the ground.

## Something the user should know.
signal notice(text: String)
## A click changed over to another path.
signal picked(path: LandscapeSpline)

## Slider changes closer together than this become one undo step.
const SETTLE_MSEC: int = 400
const PREVIEW_STEPS: int = 12
## Shorter pieces have no dot in their middle, in metres.
const LEAST_PIECE: float = 4.0
## The outlines of the other paths, for finding the one under the pointer, are this old at most.
const OUTLINE_MSEC: int = 500
const WIDTH_HINT: String = "Width of the flat part. It is never narrower than one and a half times the point spacing, so that the path has no gaps."
const FALLOFF_HINT: String = "How far the sides blend into the ground."
const HEIGHT_HINT: String = "Height of the selected point. Raise it for a causeway, lower it for a cutting."
const LIVE_HINT: String = "Build the path again after every change."
const BUILD_HINT: String = "Shape and paint the ground along the path. Shortcut: Enter"
const KEPT_NOTICE: String = "Part of the old road stays, because the ground there has been changed since it was built."
const WEIGHT_HINT: String = "Where paths cross each other or a mesh piece, the higher weight is on top. With equal ones, the path is over the piece."
const DELETE_HINT_GROUND: String = "Remove it and give the ground its old shape back, except where it has been changed since."
const DELETE_HINT: String = "Remove the path. Ground that has been built stays as it is."

var live: bool = true
## Width and falloff sliders change all points, not only the selected one.
var whole_path: bool = true
## Clicks place points, also on the road of another path. Held with Ctrl.
var placing: bool = false
## Index of the selected point, -1 for none.
var point: int = -1:
	get:
		var path: LandscapeSpline = get_path_node()
		return mini(point, path.curve.point_count - 1) if path != null else -1

var width: float:
	get:
		return get_path_node().get_width(maxi(point, 0))
	set(value):
		_change(func(path: LandscapeSpline) -> void:
			for i: int in _edited_points():
				path.set_width(i, value))
var falloff: float:
	get:
		return get_path_node().get_falloff(maxi(point, 0))
	set(value):
		_change(func(path: LandscapeSpline) -> void:
			for i: int in _edited_points():
				path.set_falloff(i, value))
var point_height: float:
	get:
		return _point_place(get_path_node(), point).y
	set(value):
		_change(func(path: LandscapeSpline) -> void:
			var place: Vector3 = _point_place(path, point)
			place.y = value
			path.move_point(point, path.get_transform_in(_landscape).affine_inverse() * place))
var raise_ground: bool:
	get:
		return get_path_node().raise_ground
	set(value):
		_change(func(path: LandscapeSpline) -> void: path.raise_ground = value)
var lower_ground: bool:
	get:
		return get_path_node().lower_ground
	set(value):
		_change(func(path: LandscapeSpline) -> void: path.lower_ground = value)
var round_corners: bool:
	get:
		return get_path_node().round_corners
	set(value):
		_change(func(path: LandscapeSpline) -> void: path.round_corners = value)
## Position in the list, where the first entry paints nothing.
var paint_choice: int:
	get:
		return get_path_node().paint_layer + 1
	set(value):
		_change(func(path: LandscapeSpline) -> void: path.paint_layer = value - 1)
var paint_strength: float:
	get:
		return get_path_node().paint_strength
	set(value):
		_change(func(path: LandscapeSpline) -> void: path.paint_strength = value)
var weight: float:
	get:
		return get_path_node().weight
	set(value):
		_change(func(path: LandscapeSpline) -> void: path.weight = value)
## Position in the list of paths, where the first entry starts a new one.
var path_choice: int:
	get:
		return _own_paths().find(get_path_node()) + 1 if _is_usable() else 0
	set(value):
		select(_own_paths()[value - 1] if value > 0 else null)

var _path: LandscapeSpline
## State of the path before the change that is being made; empty when there is none.
var _before: Dictionary = {}
var _created: bool = false
var _changed_at: int = 0
var _dragged: bool = false
var _moved: bool = false
var _grab: Vector3
var _reach: float = 0.0
var _hovered: LandscapeSpline
## Shape of each path and the area around it, see _find_road().
var _outlines: Dictionary = {}
var _outlined_at: int = -OUTLINE_MSEC


## Whether a path belongs to this tool; the others are drawn with tools of their own.
func handles(path: LandscapeSpline) -> bool:
	return not path is LandscapeSurfacePath


func _new_path() -> LandscapeSpline:
	return LandscapeSpline.new()


## What the user sees in the ground.
func _noun() -> String:
	return "road"


## Settings that only this kind of path has.
func _add_options(_container: Control, _changed: Callable) -> void:
	pass


func _whole_hint() -> String:
	return "Off: width and falloff change only at the selected point."


## Whether the height of the selected point makes a difference.
func _uses_point_height() -> bool:
	return true


func _own_paths() -> Array[LandscapeSpline]:
	return LandscapeSpline.find_in(_landscape).filter(handles)


func get_id() -> StringName:
	return &"path"


func get_mode() -> String:
	return "Splines"


func get_title() -> String:
	return "Path"


func get_description() -> String:
	if get_path_node() == null:
		return "Click on the ground to start a new %s, or click an existing road, river or tunnel to select it. Ctrl+click starts one on top of another." % _noun()
	return "Click to continue the %s. Drag a point to move it, drag a small dot between two points to bend it, Delete removes the selected point. Esc finishes it. Click another road, river or tunnel to select that; Ctrl+click places a point there instead." % _noun()


func get_option_names() -> Array[StringName]:
	return [&"live", &"whole_path"]


func build_options(container: Control, changed: Callable) -> void:
	if not _is_usable():
		return
	if not LandscapeSpline.find_outdated(_landscape).is_empty():
		LandscapeUI.add_button(container, "Rebuild Crossings", rebuild_outdated, true, LandscapeSpline.OUTDATED)
	var names: Array[String] = ["New " + get_title().to_lower()]
	for path: LandscapeSpline in _own_paths():
		names.append(String(path.name))
	LandscapeUI.add_choice(container, get_title(), self, &"path_choice", names, changed)
	if get_path_node() == null:
		return
	LandscapeUI.add_slider(container, "Width", self, &"width", 0.5, 64.0, 0.1, changed, WIDTH_HINT, "m", false, true)
	LandscapeUI.add_slider(container, "Side falloff", self, &"falloff", 0.0, 64.0, 0.1, changed, FALLOFF_HINT, "m")
	LandscapeUI.add_check(container, "Same along the path", self, &"whole_path", changed, _whole_hint())
	if point >= 0 and _uses_point_height():
		LandscapeUI.add_slider(container, "Point height", self, &"point_height", -500.0, 500.0, 0.01, changed, HEIGHT_HINT, "m", true)
	_add_options(container, changed)
	LandscapeUI.add_check(container, "Round corners", self, &"round_corners", changed)
	LandscapeUI.add_check(container, "Raise ground", self, &"raise_ground", changed)
	LandscapeUI.add_check(container, "Lower ground", self, &"lower_ground", changed)
	LandscapeUI.add_choice(container, "Paint layer", self, &"paint_choice", _layer_names(), changed)
	LandscapeUI.add_slider(container, "Paint strength", self, &"paint_strength", 0.0, 1.0, 0.01, changed)
	LandscapeUI.add_slider(container, "Weight", self, &"weight", 0.0, 10.0, 0.05, changed, WEIGHT_HINT)
	LandscapeUI.add_check(container, "Build while editing", self, &"live", changed, LIVE_HINT)
	LandscapeUI.add_button(container, "Build " + get_title(), apply_shape, can_apply(), BUILD_HINT)
	LandscapeUI.add_button(container, "Delete " + get_title(), delete_path, true, DELETE_HINT_GROUND if get_path_node().returns_ground() else DELETE_HINT)


## The path being edited, or null.
func get_path_node() -> LandscapeSpline:
	if is_instance_valid(_path) and _is_usable() and _path.is_inside_tree() and _landscape.is_ancestor_of(_path):
		return _path
	return null


func select(path: LandscapeSpline) -> void:
	_flush()
	_path = path
	point = -1
	updated.emit()


func reset() -> void:
	_hovered = null
	_outlines = {}
	_outlined_at = -OUTLINE_MSEC
	_before = {}
	_created = false
	_dragged = false
	_path = null
	point = -1
	updated.emit()


func press(place: Vector3, reach: float) -> void:
	_flush()
	if not _is_usable():
		return
	_reach = reach
	_grab = place
	_moved = false
	var path: LandscapeSpline = get_path_node()
	# A path that has just been started always gets its second point.
	if not placing and not _is_started():
		var other: LandscapeSpline = _find_other(path, place, 0)
		if other != null and not handles(other):
			_hovered = null
			picked.emit(other)
			return
		if other != null:
			_path = other
			# A click on one of its points picks that as well, but does not drag it yet.
			point = _find_point(other, place)
			_hovered = null
			updated.emit()
			picked.emit(other)
			return
	if path == null:
		_create()
		path = _path
	else:
		var hit: int = _find_point(path, place)
		if hit >= 0:
			_begin()
			_dragged = true
			point = hit
			updated.emit()
			return
		_begin()
	var on_line: Dictionary = _find_between(path, place)
	var at: int = path.curve.point_count
	if not on_line.is_empty():
		at = on_line["index"]
		place = on_line["place"]
	elif point == 0 and at > 1:
		at = 0
	path.add_point(path.get_transform_in(_landscape).affine_inverse() * place, at)
	point = at
	_dragged = true
	updated.emit()


## Call while the pointer is over the terrain and nothing is dragged.
func hover(place: Vector3, reach: float) -> void:
	_hovered = null
	if _dragged or placing or not _is_usable() or _is_started():
		return
	_reach = reach
	var path: LandscapeSpline = get_path_node()
	_hovered = _find_other(path, place, OUTLINE_MSEC)


func _is_started() -> bool:
	return get_path_node() != null and get_path_node().curve.point_count == 1


## The path that a click would select, or null.
func get_hovered() -> LandscapeSpline:
	return _hovered if is_instance_valid(_hovered) else null


func move(place: Vector3) -> void:
	if not _dragged:
		return
	# A click is not a drag, and the hand is never quite still.
	if not _moved and place.distance_to(_grab) < _reach * 0.5:
		return
	_moved = true
	var path: LandscapeSpline = get_path_node()
	if path != null and point >= 0:
		path.is_dragged = true
		path.move_point(point, path.get_transform_in(_landscape).affine_inverse() * place)


func release() -> void:
	var was_dragged: bool = _dragged
	_dragged = false
	_flush()
	# Without a build the last one stays in place.
	if live and get_path_node() != null:
		get_path_node().is_dragged = false
	if was_dragged:
		updated.emit()


func can_apply() -> bool:
	var path: LandscapeSpline = get_path_node()
	return path != null and path.curve.point_count > 1


func apply_shape() -> void:
	_flush()
	if not can_apply():
		return
	var step: LandscapeUndoStep = _new_step()
	_build(step)
	step.commit(_undo_redo, "Landscape: Build " + get_title())


## Evens out the crossings of paths from an older version.
func rebuild_outdated() -> void:
	_flush()
	var step: LandscapeUndoStep = _new_step()
	for path: LandscapeSpline in LandscapeSpline.find_outdated(_landscape):
		path.shape_ground(_landscape, step)
	step.commit(_undo_redo, "Landscape: Rebuild Crossings")
	updated.emit()


func delete_path() -> void:
	_flush()
	var path: LandscapeSpline = get_path_node()
	if path == null:
		return
	var step: LandscapeUndoStep = _new_step()
	if path.returns_ground():
		path.shape_ground(_landscape, step, true)
	step.remove_node(path)
	step.commit(_undo_redo, "Landscape: Delete " + get_title())
	_path = null
	point = -1
	updated.emit()


## Always takes the key: it would otherwise delete the Landscape node.
func remove_selected() -> bool:
	_flush()
	var path: LandscapeSpline = get_path_node()
	if path != null and point >= 0:
		if path.curve.point_count == 1:
			delete_path()
			return true
		_begin()
		path.remove_point(point)
		_flush()
		updated.emit()
	return true


func cancel() -> bool:
	if get_path_node() == null:
		return false
	select(null)
	return true


func draw(gizmo: LandscapeBrushGizmo) -> void:
	if not _before.is_empty() and not _dragged and Time.get_ticks_msec() - _changed_at > SETTLE_MSEC:
		_flush()
	if get_hovered() != null:
		_draw_path(gizmo, get_hovered(), gizmo.COLOR_HOVER)
	if get_path_node() != null:
		_draw_path(gizmo, get_path_node(), gizmo.COLOR_SHAPE)


func _draw_path(gizmo: LandscapeBrushGizmo, path: LandscapeSpline, color: Color) -> void:
	var step: float = _landscape.data.vertex_spacing
	var shape: Dictionary = path.get_shape(_landscape, step, PREVIEW_STEPS)
	var middle: PackedVector3Array = shape["points"]
	var widths: PackedFloat32Array = shape["widths"]
	var falloffs: PackedFloat32Array = shape["falloffs"]
	if path.is_steered_from_above():
		# Its road runs through the hill, so only the route above it helps.
		var route: PackedVector3Array = []
		for place: Vector3 in middle:
			route.append(_on_ground(place))
		gizmo.add_path(route, color)
	else:
		gizmo.add_path(middle, color)
		for side: float in [-1.0, 1.0]:
			var edge: PackedVector3Array = []
			var outer: PackedVector3Array = []
			for i: int in middle.size():
				var along: Vector3 = middle[mini(i + 1, middle.size() - 1)] - middle[maxi(i - 1, 0)]
				var across: Vector3 = Vector3(-along.z, 0.0, along.x).normalized() * side
				edge.append(middle[i] + across * widths[i] * 0.5)
				outer.append(_on_ground(middle[i] + across * (widths[i] * 0.5 + falloffs[i])))
			gizmo.add_path(edge, Color(color, 0.7))
			gizmo.add_path(outer, Color(color, 0.3))
	for i: int in path.curve.point_count:
		gizmo.add_dot(_dot_place(path, i), Color.WHITE if i == point and path == get_path_node() else color)
	if path != get_path_node():
		return
	for i: int in path.curve.point_count - 1:
		if _has_middle(path, i):
			gizmo.add_dot(_middle_place(path, i), Color(color, 0.7), 0.6)


func _new_step() -> LandscapeUndoStep:
	var step: LandscapeUndoStep = LandscapeUndoStep.new(_landscape)
	step.replayed.connect(func() -> void: updated.emit())
	return step


func _create() -> void:
	_path = _new_path()
	_path.name = get_title()
	_landscape.add_child(_path, true)
	# With Editable Children the terrain belongs to another scene, and a path that
	# does too would not be saved.
	var scene: Node = _landscape.get_tree().edited_scene_root if _landscape.is_inside_tree() else null
	if scene != null and (scene == _landscape or scene.is_ancestor_of(_landscape)):
		_path.owner = scene
	else:
		_path.owner = _landscape.owner if _landscape.owner != null else _landscape
	_created = true
	_begin()


func _begin() -> void:
	if _before.is_empty():
		_path.unshare_curve(_landscape)
		_before = _path.state


## For the sliders: changes the path now and makes an undo step a little later.
func _change(action: Callable) -> void:
	var path: LandscapeSpline = get_path_node()
	if path == null:
		return
	_begin()
	action.call(path)
	path.update_gizmos()
	_changed_at = Time.get_ticks_msec()


## Turns the change made since _begin() into one undo step.
func _flush() -> void:
	if _before.is_empty():
		return
	var before: Dictionary = _before
	var created: bool = _created
	_before = {}
	_created = false
	var path: LandscapeSpline = get_path_node()
	if path == null:
		return
	var after: Dictionary = path.state
	if after == before and not created:
		return
	var step: LandscapeUndoStep = _new_step()
	if created:
		step.note_added(path)
	else:
		path.state = before
		step.set_property(path, &"state", after)
	if live and path.curve.point_count > 1:
		_build(step)
	step.commit(_undo_redo, ("Landscape: New " if created else "Landscape: Edit ") + get_title())


func _build(step: LandscapeUndoStep) -> void:
	var path: LandscapeSpline = get_path_node()
	path.shape_ground(_landscape, step)
	if path.kept_old_ground:
		notice.emit(KEPT_NOTICE)


func _edited_points() -> Array:
	return range(get_path_node().curve.point_count) if whole_path or point < 0 else [point]


func _point_place(path: LandscapeSpline, index: int) -> Vector3:
	return path.get_transform_in(_landscape) * path.curve.get_point_position(index)


func _on_ground(place: Vector3) -> Vector3:
	var height: float = _landscape.data.sample_height(Vector2(place.x, place.z), true)
	return Vector3(place.x, place.y if is_nan(height) else height, place.z)


func _find_point(path: LandscapeSpline, place: Vector3) -> int:
	var best: int = -1
	var nearest: float = 1.0
	for i: int in path.curve.point_count:
		var at: Vector3 = _dot_place(path, i)
		var distance: float = _miss(at, at, place)["miss"]
		if distance < nearest:
			nearest = distance
			best = i
	return best


## The path that a click selects instead of changing the current one, or null.
func _find_other(current: LandscapeSpline, place: Vector3, max_age: int) -> LandscapeSpline:
	if current == null:
		return _find_road(place, null, max_age, _reach)
	if _find_point(current, place) >= 0:
		return null
	if _find_on_line(current, place).is_empty() and _find_middle(current, place).is_empty():
		return _find_road(place, current, max_age, _reach)
	# Seen from far away, the line of the current path is close to everything around it.
	# A road that is right below the pointer still wins.
	var exact: LandscapeSpline = _find_road(place, null, max_age, 0.0)
	return exact if exact != current else null


## The path whose road is at a place, or null. Its whole width counts, and at least the
## reach to each side. Outlines may be max_age milliseconds old.
func _find_road(place: Vector3, except: LandscapeSpline, max_age: int, reach: float) -> LandscapeSpline:
	if Time.get_ticks_msec() - _outlined_at >= max_age:
		_outline_paths()
	var best: LandscapeSpline = null
	var nearest: float = 1.0
	var here: Vector2 = Vector2(place.x, place.z)
	for key: Variant in _outlines:
		# Paths may have been freed since.
		if not is_instance_valid(key) or key == except or not (key as LandscapeSpline).is_visible_in_tree():
			continue
		var path: LandscapeSpline = key
		var outline: Dictionary = _outlines[path]
		var points: PackedVector3Array = outline["points"]
		var widths: PackedFloat32Array = outline["widths"]
		if (outline["area"] as Rect2).grow(reach).has_point(here):
			for i: int in points.size() - 1:
				var from: Vector2 = Vector2(points[i].x, points[i].z)
				var to: Vector2 = Vector2(points[i + 1].x, points[i + 1].z)
				var distance: float = Geometry2D.get_closest_point_to_segment(here, from, to).distance_to(here)
				var share: float = distance / maxf(maxf(widths[i], widths[i + 1]) * 0.5, reach)
				if share < nearest:
					nearest = share
					best = path
		# A lone point has no road yet.
		if points.size() < 2 and best == null and _find_point(path, place) >= 0:
			best = path
	return best


func _outline_paths() -> void:
	_outlines = {}
	_outlined_at = Time.get_ticks_msec()
	for path: LandscapeSpline in LandscapeSpline.find_in(_landscape):
		var outline: Dictionary = path.get_shape(_landscape, _landscape.data.vertex_spacing, PREVIEW_STEPS)
		var area: Rect2 = Rect2()
		var points: PackedVector3Array = outline["points"]
		for i: int in points.size():
			var half: Vector2 = Vector2.ONE * float(outline["widths"][i]) * 0.5
			var part: Rect2 = Rect2(Vector2(points[i].x, points[i].z) - half, half * 2.0)
			area = part if i == 0 else area.merge(part)
		outline["area"] = area
		_outlines[path] = outline


## Where the dot of a point is shown and picked.
func _dot_place(path: LandscapeSpline, index: int) -> Vector3:
	var place: Vector3 = _point_place(path, index)
	return _lifted(path, place) if index > 0 and index < path.curve.point_count - 1 else place


func _lifted(path: LandscapeSpline, place: Vector3) -> Vector3:
	return _on_ground(place) if path.is_steered_from_above() else place


func _has_middle(path: LandscapeSpline, index: int) -> bool:
	return path.curve.get_point_position(index).distance_to(path.curve.get_point_position(index + 1)) >= LEAST_PIECE


## The dot halfway between a point and the next one.
func _middle_place(path: LandscapeSpline, index: int) -> Vector3:
	return _lifted(path, path.get_transform_in(_landscape) * path.curve.sample(index, 0.5))


## The dot between two points under the pointer, as from _find_on_line().
func _find_middle(path: LandscapeSpline, place: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var nearest: float = 1.0
	for i: int in path.curve.point_count - 1:
		if not _has_middle(path, i):
			continue
		var at: Vector3 = _middle_place(path, i)
		var distance: float = _miss(at, at, place)["miss"]
		if distance < nearest:
			nearest = distance
			best = {"index": i + 1, "place": at}
	return best


## Where a click adds a point between two others: on a dot, on the line, or for a tunnel
## anywhere above it. Empty: the click continues the path.
func _find_between(path: LandscapeSpline, place: Vector3) -> Dictionary:
	var out: Dictionary = _find_middle(path, place)
	if out.is_empty():
		out = _find_on_line(path, place)
	if out.is_empty() and path.is_steered_from_above() and not placing:
		out = _find_above(path, place)
	if not out.is_empty():
		out["place"] = _lifted(path, out["place"])
	return out


func _find_above(path: LandscapeSpline, place: Vector3) -> Dictionary:
	var to_landscape: Transform3D = path.get_transform_in(_landscape)
	var here: Vector2 = Vector2(place.x, place.z)
	var out: Dictionary = {}
	var nearest: float = INF
	var last: int = path.curve.point_count - 2
	for i: int in last + 1:
		for s: int in PREVIEW_STEPS:
			var from: Vector3 = to_landscape * path.curve.sample(i, float(s) / PREVIEW_STEPS)
			var to: Vector3 = to_landscape * path.curve.sample(i, float(s + 1) / PREVIEW_STEPS)
			var line: Vector2 = Vector2(to.x - from.x, to.z - from.z)
			var t: float = (here - Vector2(from.x, from.z)).dot(line) / maxf(line.length_squared(), 0.0001)
			var on_line: Vector3 = from.lerp(to, clampf(t, 0.0, 1.0))
			var distance: float = here.distance_to(Vector2(on_line.x, on_line.z))
			if distance >= nearest:
				continue
			nearest = distance
			# In front of the first point and behind the last one the click continues it.
			var is_outside: bool = (i == 0 and s == 0 and t < 0.0) or (i == last and s == PREVIEW_STEPS - 1 and t > 1.0)
			var half: float = lerpf(path.get_width(i), path.get_width(i + 1), (s + 0.5) / PREVIEW_STEPS) * 0.5
			out = {"index": i + 1, "place": on_line} if not is_outside and distance <= maxf(half, _reach) else {}
	return out


## Where the pointer touches the line: index for a new point, and its place.
func _find_on_line(path: LandscapeSpline, place: Vector3) -> Dictionary:
	var to_landscape: Transform3D = path.get_transform_in(_landscape)
	var best: Dictionary = {}
	var nearest: float = 1.0
	for i: int in path.curve.point_count - 1:
		for s: int in PREVIEW_STEPS:
			var from: Vector3 = to_landscape * path.curve.sample(i, float(s) / PREVIEW_STEPS)
			var to: Vector3 = to_landscape * path.curve.sample(i, float(s + 1) / PREVIEW_STEPS)
			var touch: Dictionary = _miss(from, to, place)
			if touch["miss"] < nearest:
				nearest = touch["miss"]
				best = {"index": i + 1, "place": touch["place"]}
	return best


## How far the pointer misses a line, as a share of the allowed distance. Looks
## along the line of sight, so points above the ground can be picked too.
func _miss(from: Vector3, to: Vector3, place: Vector3) -> Dictionary:
	if _sight == Vector3.ZERO:
		var closest: Vector3 = Geometry3D.get_closest_point_to_segment(place, from, to) if from != to else from
		return {"miss": closest.distance_to(place) / _reach, "place": closest}
	var far: Vector3 = _eye + _sight * (from.distance_to(_eye) + to.distance_to(_eye) + 1.0)
	var on_line: Vector3 = from
	var on_sight: Vector3
	if from == to:
		on_sight = Geometry3D.get_closest_point_to_segment(from, _eye, far)
	else:
		var pair: PackedVector3Array = Geometry3D.get_closest_points_between_segments(from, to, _eye, far)
		on_line = pair[0]
		on_sight = pair[1]
	var allowed: float = _reach * on_line.distance_to(_eye) / maxf(place.distance_to(_eye), 0.01)
	return {"miss": on_line.distance_to(on_sight) / allowed, "place": on_line}


func _layer_names() -> Array[String]:
	var out: Array[String] = ["None"]
	if _landscape.material == null:
		return out
	for layer: LandscapeLayer in _landscape.material.layers:
		var name: String = layer.layer_name if layer != null else ""
		out.append(name if name != "" else "Layer %d" % out.size())
	return out

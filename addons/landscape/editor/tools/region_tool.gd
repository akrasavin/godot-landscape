@tool
class_name LandscapeRegionTool
extends LandscapeShapeTool
## Copies a piece of terrain and pastes it anywhere, also on another landscape.

## Preview lines in each direction, and points along each of them.
const PREVIEW_LINES: int = 7
const PREVIEW_POINTS: int = 24

var blend: float = 4.0
## Stand the copy on the ground where it is pasted, instead of keeping its height.
var fit_to_ground: bool = true

var _region: LandscapeRegion
var _turns: int = 0
var _start: Vector3
var _cursor: Vector3
var _dragging: bool = false


func get_id() -> StringName:
	return &"region"


func get_title() -> String:
	return "Copy/Paste"


func get_description() -> String:
	if is_pasting():
		return "Click to paste. R turns the copy, Esc picks another area."
	return "Drag over the area to copy, with its paint and holes."


func get_option_names() -> Array[StringName]:
	return [&"blend", &"fit_to_ground"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Edge blend", self, &"blend", 0.0, 64.0, 0.1, changed, "How far the edge of the copy blends into the ground.", "m")
	LandscapeUI.add_check(container, "Fit to the ground", self, &"fit_to_ground", changed, "Raise or lower the copy to the ground where it is pasted. Off: keep its original height.")
	if is_pasting():
		LandscapeUI.add_button(container, "Turn 90°", rotate_shape, true, "Shortcut: R")
		LandscapeUI.add_button(container, "Copy Another Area", cancel, true, "Shortcut: Esc")


func is_pasting() -> bool:
	return _region != null


## The copy itself is kept, so it can be pasted on another landscape.
func reset() -> void:
	_dragging = false


func press(point: Vector3, _reach: float) -> void:
	if not _is_usable():
		return
	_cursor = point
	if is_pasting():
		_paste()
		return
	_start = point
	_dragging = true


func move(point: Vector3) -> void:
	_cursor = point


func release() -> void:
	if not _dragging:
		return
	_dragging = false
	var area: Rect2i = _selection()
	if not _is_usable() or area.size.x < 2 or area.size.y < 2:
		return
	var region: LandscapeRegion = LandscapeOps.copy_region(_landscape.data, area)
	if region.is_valid():
		_region = region
		_turns = 0
		updated.emit()


func rotate_shape() -> bool:
	if not is_pasting():
		return false
	_turns = (_turns + 1) % 4
	return true


func cancel() -> bool:
	if _dragging:
		_dragging = false
		return true
	if not is_pasting():
		return false
	_region = null
	updated.emit()
	return true


func draw(gizmo: LandscapeBrushGizmo) -> void:
	if not _is_usable():
		return
	var spacing: float = _landscape.data.vertex_spacing
	if _dragging:
		var area: Rect2i = _selection()
		gizmo.add_ground_rect(Rect2(Vector2(area.position) * spacing, Vector2(area.size - Vector2i.ONE) * spacing), gizmo.COLOR_SHAPE)
	elif is_pasting():
		var target: Rect2i = _target()
		gizmo.add_ground_rect(Rect2(Vector2(target.position) * spacing, Vector2(target.size - Vector2i.ONE) * spacing), gizmo.COLOR_SHAPE)
		_draw_copy(gizmo, target.position, _height_offset(target), spacing)


## The surface of the copy as a coarse net, so its direction is visible.
func _draw_copy(gizmo: LandscapeBrushGizmo, at: Vector2i, offset: float, spacing: float) -> void:
	var size: Vector2i = _region.size
	var heights: PackedFloat32Array = _region.heights
	for across: bool in [false, true]:
		var length: int = size.y if across else size.x
		var count: int = size.x if across else size.y
		for line: int in PREVIEW_LINES:
			var fixed: int = roundi(float(line) / (PREVIEW_LINES - 1) * (count - 1))
			var points: PackedVector3Array = []
			for i: int in PREVIEW_POINTS + 1:
				var along: int = roundi(float(i) / PREVIEW_POINTS * (length - 1))
				var source: Vector2i = Vector2i(fixed, along) if across else Vector2i(along, fixed)
				var place: Vector2i = at + _turned(source)
				var point: Vector3 = Vector3(place.x * spacing, heights[source.y * size.x + source.x] + offset, place.y * spacing)
				if points.is_empty() or points[-1] != point:
					points.append(point)
			gizmo.add_path(points, Color(gizmo.COLOR_SHAPE, 0.45))


## Where a point of the copy ends up inside the pasted area.
func _turned(source: Vector2i) -> Vector2i:
	var last: Vector2i = _region.size - Vector2i.ONE
	match _turns:
		1:
			return Vector2i(last.y - source.y, source.x)
		2:
			return last - source
		3:
			return Vector2i(source.y, last.x - source.x)
	return source


func _paste() -> void:
	var data: LandscapeData = _landscape.data
	var target: Rect2i = _target()
	var offset: float = _height_offset(target)
	_run(target, func() -> Rect2i:
		return LandscapeOps.paste_region(data, _region, target.position, _turns, offset, blend))


## Points covered by the copy when it is centred on the pointer.
func _target() -> Rect2i:
	var size: Vector2i = Vector2i(_region.size.y, _region.size.x) if _turns % 2 == 1 else _region.size
	return Rect2i(_vertex(_cursor) - size / 2, size)


func _height_offset(target: Rect2i) -> float:
	if not fit_to_ground:
		return 0.0
	var ground: LandscapeRegion = LandscapeOps.copy_region(_landscape.data, target)
	return ground.get_border_height() - _region.get_border_height() if ground.is_valid() else 0.0


func _selection() -> Rect2i:
	var a: Vector2i = _vertex(_start)
	var b: Vector2i = _vertex(_cursor)
	return Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE).intersection(Rect2i(Vector2i.ZERO, _landscape.data.get_vertex_count()))


func _vertex(point: Vector3) -> Vector2i:
	var spacing: float = _landscape.data.vertex_spacing
	return Vector2i(roundi(point.x / spacing), roundi(point.z / spacing))

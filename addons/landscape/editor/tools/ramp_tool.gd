@tool
class_name LandscapeRampTool
extends LandscapeShapeTool
## An even slope between two points.

const MIN_LENGTH: float = 0.5

var width: float = 6.0
var falloff: float = 4.0

var from: Vector3
var to: Vector3
var _exists: bool = false
## Point being dragged: 0 none, 1 from, 2 to.
var _dragged: int = 0


func get_id() -> StringName:
	return &"ramp"


func get_title() -> String:
	return "Ramp"


func get_description() -> String:
	return "Drag from the start of the ramp to its end. Drag an end to move it, then press Enter to build the ramp."


func get_option_names() -> Array[StringName]:
	return [&"width", &"falloff"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Width", self, &"width", 0.5, 64.0, 0.1, changed, "Width of the flat part.", "m", false, true)
	LandscapeUI.add_slider(container, "Side falloff", self, &"falloff", 0.0, 64.0, 0.1, changed, "How far the sides blend into the ground.", "m")
	LandscapeUI.add_button(container, "Build Ramp", apply_shape, can_apply(), "Shortcut: Enter")


func reset() -> void:
	_exists = false
	_dragged = 0
	updated.emit()


func press(point: Vector3, reach: float) -> void:
	if _exists and point.distance_to(to) <= reach:
		_dragged = 2
	elif _exists and point.distance_to(from) <= reach:
		_dragged = 1
	else:
		from = point
		to = point
		_exists = true
		_dragged = 2


func move(point: Vector3) -> void:
	match _dragged:
		1:
			from = point
		2:
			to = point


func release() -> void:
	if _dragged == 0:
		return
	_dragged = 0
	_exists = _is_long_enough()
	updated.emit()


func can_apply() -> bool:
	return _exists and _dragged == 0 and _is_usable()


func apply_shape() -> void:
	if not can_apply():
		return
	var data: LandscapeData = _landscape.data
	_run(LandscapeOps.ramp_rect(data, from, to, width, falloff), func() -> Rect2i:
		return LandscapeOps.ramp(data, from, to, width, falloff))
	reset()


func cancel() -> bool:
	if not _exists:
		return false
	reset()
	return true


func draw(gizmo: LandscapeBrushGizmo) -> void:
	if not _exists:
		return
	gizmo.add_dot(from, gizmo.COLOR_SHAPE)
	gizmo.add_dot(to, gizmo.COLOR_SHAPE)
	if not _is_long_enough():
		return
	var along: Vector3 = Vector3(to.x - from.x, 0.0, to.z - from.z).normalized()
	var side: Vector3 = Vector3(-along.z, 0.0, along.x)
	var half: Vector3 = side * width * 0.5
	gizmo.add_path([from - half, to - half, to + half, from + half, from - half], gizmo.COLOR_SHAPE)
	if falloff > 0.0:
		var outer: Vector3 = half + side * falloff
		for sign: float in [-1.0, 1.0]:
			gizmo.add_ground_line(_flat(from + outer * sign), _flat(to + outer * sign), Color(gizmo.COLOR_SHAPE, 0.45))


func _is_long_enough() -> bool:
	return _flat(from).distance_to(_flat(to)) >= MIN_LENGTH


func _flat(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)

@tool
class_name LandscapeStroke
extends RefCounted
## Runs one brush stroke at a fixed rate, so strength does not depend on the
## frame rate, and turns it into a single undo step.

const STEP: float = 1.0 / 60.0
## A slow frame may not queue up more work than this.
const MAX_STEPS: int = 4

var _landscape: Landscape
var _tool: LandscapeTool
var _brush: LandscapeBrush
var _undo_redo: Object
var _undo_step: LandscapeUndoStep
var _position: Vector2
var _time: float = 0.0
var _changed: bool = false
var _lifted: bool = false


func is_active() -> bool:
	return _undo_step != null


func begin(landscape: Landscape, tool: LandscapeTool, brush: LandscapeBrush, hit_local: Vector3, undo_redo: Object) -> void:
	_landscape = landscape
	_tool = tool
	_brush = brush
	_undo_redo = undo_redo
	_undo_step = LandscapeUndoStep.new(landscape, tool.changes_shape())
	_position = Vector2(hit_local.x, hit_local.z)
	_time = 0.0
	_changed = false
	_lifted = false
	_tool.on_stroke_begin(landscape, hit_local)
	_dab(_position, STEP)


func update(target: Vector2, delta: float) -> void:
	if not is_active() or not is_instance_valid(_landscape):
		return
	_time += delta
	# The small margin keeps rounding from dropping a step.
	var steps: int = mini(floori(_time / STEP + 0.001), MAX_STEPS)
	if steps == 0:
		return
	_time = clampf(_time - steps * STEP, 0.0, STEP)
	var start: Vector2 = target if _lifted else _position
	_lifted = false
	# Fast movements get extra dabs in between, sharing the same total strength.
	var dabs: int = maxi(steps, ceili(start.distance_to(target) / (_brush.radius * 0.5)))
	for i: int in dabs:
		_dab(start.lerp(target, float(i + 1) / dabs), steps * STEP / dabs)
	_position = target


## Call while the pointer is off the terrain: the stroke goes on where it comes
## back, without a line of dabs in between.
func lift() -> void:
	_lifted = true


func end() -> void:
	if not is_active():
		return
	if _changed:
		_undo_step.commit(_undo_redo, "Landscape: %s" % _tool.get_title())
	_undo_step = null
	_landscape = null
	_undo_redo = null


func _dab(position: Vector2, delta: float) -> void:
	_undo_step.capture(_tool.get_affected_rect(_landscape.data, position, _brush))
	if _tool.apply(_landscape.data, position, _brush, delta).has_area():
		_changed = true

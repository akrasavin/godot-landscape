@tool
class_name LandscapeShapeTool
extends LandscapeTool
## Base of the sculpt tools that are set up first and then applied once, instead
## of being painted on. Points are in the landscape's own space.

## The tool can do something else than before, so its buttons need an update.
signal updated

var _landscape: Landscape
var _undo_redo: Object
## Line of sight through the pointer, to pick things that are not on the ground.
var _eye: Vector3
var _sight: Vector3


func uses_brush() -> bool:
	return false


## Takes the editor's undo manager or a plain UndoRedo.
func setup(landscape: Landscape, undo_redo: Object) -> void:
	if landscape != _landscape:
		_landscape = landscape
		reset()
	_undo_redo = undo_redo


## Forgets what belongs to the previous landscape.
func reset() -> void:
	pass


## Call before press(), in the landscape's space.
func aim(eye: Vector3, sight: Vector3) -> void:
	_eye = eye
	_sight = sight


## Mouse button down; anything closer than reach counts as hit.
func press(_point: Vector3, _reach: float) -> void:
	pass


## Called all the time while the pointer is over the terrain.
func move(_point: Vector3) -> void:
	pass


func release() -> void:
	pass


func can_apply() -> bool:
	return false


func apply_shape() -> void:
	pass


## Turns the shape by a quarter; false when there is nothing to turn.
func rotate_shape() -> bool:
	return false


## Handles the Delete key; false leaves it to the editor.
func remove_selected() -> bool:
	return false


## Takes back the last thing set up; false when nothing is left.
func cancel() -> bool:
	return false


func draw(_gizmo: LandscapeBrushGizmo) -> void:
	pass


func _is_usable() -> bool:
	return is_instance_valid(_landscape) and _landscape.data != null and _landscape.data.is_valid()


## Runs an operation as one undo step. It must stay inside the captured area.
func _run(area: Rect2i, operation: Callable) -> void:
	var step: LandscapeUndoStep = LandscapeUndoStep.new(_landscape)
	step.capture(area)
	var changed: Rect2i = operation.call()
	if changed.has_area():
		step.commit(_undo_redo, "Landscape: %s" % get_title())

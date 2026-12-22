@tool
class_name LandscapeChunkStroke
extends RefCounted
## Adds or removes the chunks the mouse is dragged over, as one undo step.

const SIDES: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]

var _landscape: Landscape
var _adding: bool
var _undo_redo: Object
var _step: LandscapeGridStep
var _changed: bool = false


## New chunks have to touch an existing one, and the last chunk cannot be removed.
static func can_change(data: LandscapeData, component: Vector2i, adding: bool) -> bool:
	if data.is_component_active(component) == adding:
		return false
	if not adding:
		return data.component_active.count(1) > 1
	if not SIDES.any(func(side: Vector2i) -> bool: return data.is_component_active(component + side)):
		return false
	var low: Vector2i = component.min(Vector2i.ZERO)
	var high: Vector2i = (component + Vector2i.ONE).max(data.components)
	return LandscapeData.get_size_problem(data.component_quads, high - low) == ""


func is_active() -> bool:
	return _step != null


func is_adding() -> bool:
	return _adding


func begin(landscape: Landscape, adding: bool, undo_redo: Object) -> void:
	_landscape = landscape
	_adding = adding
	_undo_redo = undo_redo
	_step = LandscapeGridStep.new(landscape, false)
	_changed = false


func touch(component: Vector2i) -> void:
	if not is_active() or not is_instance_valid(_landscape) or not can_change(_landscape.data, component, _adding):
		return
	var data: LandscapeData = _landscape.data
	_changed = true
	if Rect2i(Vector2i.ZERO, data.components).has_point(component):
		data.set_component_active(component, _adding)
		return
	_step.include_cells()
	_step.shift(data.expand_to_include(component))


func end() -> void:
	if is_active() and _changed and is_instance_valid(_landscape):
		_step.commit(_undo_redo, "Landscape: Add Chunks" if _adding else "Landscape: Remove Chunks")
	_step = null
	_landscape = null
	_undo_redo = null

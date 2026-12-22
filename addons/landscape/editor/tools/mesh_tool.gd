@tool
class_name LandscapeMeshTool
extends LandscapeTool
## Base of the brushes that work on mesh pieces, from any side.

## A slow frame may not do more work than this.
const MAX_DELTA: float = 0.05

var _piece: LandscapeMeshPiece
var _undo_redo: Object
var _values: PackedFloat32Array
var _paint: PackedByteArray
var _changed: bool = false


func get_mode() -> String:
	return "Mesh"


func uses_alpha() -> bool:
	return false


func is_active() -> bool:
	return _piece != null


func begin(piece: LandscapeMeshPiece, hit: Dictionary, brush: LandscapeBrush, undo_redo: Object) -> void:
	_piece = piece
	_undo_redo = undo_redo
	_values = piece.data.values
	_paint = piece.data.paint
	_changed = false
	piece.begin_sculpting()
	_start(hit)
	update(hit, brush, 1.0 / 60.0)


func update(hit: Dictionary, brush: LandscapeBrush, delta: float) -> void:
	if is_active() and is_instance_valid(_piece) and hit["hit"] and _piece.is_usable():
		_changed = _dab(_piece.data, hit, brush, minf(delta, MAX_DELTA)) or _changed


func end() -> void:
	if not is_active():
		return
	if is_instance_valid(_piece):
		_piece.end_sculpting()
		if _changed:
			_commit()
	_piece = null
	_undo_redo = null
	_values = []
	_paint = []


## The piece being worked on.
func get_piece() -> LandscapeMeshPiece:
	return _piece


## The closest piece under a ray, unless ordinary terrain is in front of it.
static func pick(landscape: Landscape, from: Vector3, direction: Vector3, reach: float) -> Dictionary:
	var ground: Dictionary = landscape.raycast_terrain(from, direction, reach)
	var best: Dictionary = {"hit": false}
	var limit: float = from.distance_to(ground["position"]) if ground["hit"] else reach
	for node: Node in landscape.get_children():
		var piece: LandscapeMeshPiece = node as LandscapeMeshPiece
		if piece == null or not piece.is_visible_in_tree():
			continue
		var hit: Dictionary = piece.raycast_piece(from, direction, limit + 0.01)
		if hit["hit"]:
			best = hit
			best["piece"] = piece
			limit = hit["distance"]
	return best


func _start(_hit: Dictionary) -> void:
	pass


func _dab(_data: LandscapeMeshData, _hit: Dictionary, _brush: LandscapeBrush, _delta: float) -> bool:
	return false


func _commit() -> void:
	if _undo_redo == null:
		return
	var data: LandscapeMeshData = _piece.data
	var changes: Dictionary = data.get_changes(_values, _paint)
	if changes.is_empty():
		return
	var title: String = "Landscape: %s" % get_title()
	if _undo_redo is UndoRedo:
		var history: UndoRedo = _undo_redo
		history.create_action(title)
		history.add_undo_method(data.apply_changes.bind(changes, false))
		history.add_do_method(data.apply_changes.bind(changes, true))
	else:
		_undo_redo.call(&"create_action", title, UndoRedo.MERGE_DISABLE, _piece)
		_undo_redo.call(&"add_undo_method", data, &"apply_changes", changes, false)
		_undo_redo.call(&"add_do_method", data, &"apply_changes", changes, true)
	_undo_redo.call(&"commit_action", false)

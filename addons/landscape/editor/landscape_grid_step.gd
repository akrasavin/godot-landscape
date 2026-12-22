@tool
class_name LandscapeGridStep
extends RefCounted
## One undoable change of the whole terrain grid: its size, resolution, chunks or
## everything on it.

var _landscape: Landscape
var _data: LandscapeData
var _before: Dictionary
var _after: Dictionary
## Moved nodes: node, position before, position after.
var _moved: Array[Array] = []
## Mesh pieces, whose points follow the spacing of the terrain: piece, spacing and
## place before, shape before, and the same two after.
var _pieces: Array[Array] = []


## Without cells only the set of existing chunks is remembered, which is small.
func _init(landscape: Landscape, cells: bool = true) -> void:
	_landscape = landscape
	_data = landscape.data
	_before = _data.get_state(cells)
	for node: Node in landscape.get_children():
		var piece: LandscapeMeshPiece = node as LandscapeMeshPiece
		if cells and piece != null and piece.is_usable():
			_pieces.append([piece, piece.data.spacing, piece.position, piece.data.get_state()])


## Call before the first change that needs more than the set of chunks.
func include_cells() -> void:
	if _before.has("cells"):
		return
	var active: PackedByteArray = _before["active"]
	_before = _data.get_state()
	_before["active"] = active


## Moves the node so that the ground stays where it was after the grid has grown
## by this many chunks on its near sides. Child nodes stay in place as well.
func shift(chunks: Vector2i) -> void:
	if chunks == Vector2i.ZERO:
		return
	var side: float = _data.component_quads * _data.vertex_spacing
	var offset: Vector3 = Vector3(chunks.x * side, 0.0, chunks.y * side)
	_move(_landscape, _landscape.transform * -offset)
	for child: Node in _landscape.get_children():
		var child_3d: Node3D = child as Node3D
		if child_3d != null and not child_3d.top_level:
			_move(child_3d, child_3d.position + offset)


## Registers the change, which has already been made. Takes the editor's undo
## manager or a plain UndoRedo; null registers nothing.
func commit(undo_redo: Object, action_name: String) -> void:
	_after = _data.get_state(_before.has("cells"))
	_pieces = _pieces.filter(func(entry: Array) -> bool:
		var piece: LandscapeMeshPiece = entry[0]
		if is_equal_approx(entry[1], _data.vertex_spacing):
			return false
		piece.refresh()
		entry.append_array([piece.position, piece.data.get_state()])
		return true)
	if undo_redo is EditorUndoRedoManager:
		var manager: EditorUndoRedoManager = undo_redo
		manager.create_action(action_name, UndoRedo.MERGE_DISABLE, _landscape)
		manager.add_do_method(self, &"apply_after")
		manager.add_undo_method(self, &"apply_before")
		manager.commit_action(false)
	elif undo_redo is UndoRedo:
		var history: UndoRedo = undo_redo
		history.create_action(action_name)
		history.add_do_method(apply_after)
		history.add_undo_method(apply_before)
		history.commit_action(false)


func apply_before() -> void:
	_data.set_state(_before)
	_place(1)


func apply_after() -> void:
	_data.set_state(_after)
	_place(2)


func _place(index: int) -> void:
	for entry: Array in _moved:
		if is_instance_valid(entry[0]):
			(entry[0] as Node3D).position = entry[index]
	for entry: Array in _pieces:
		if is_instance_valid(entry[0]):
			var piece: LandscapeMeshPiece = entry[0]
			piece.data.set_state(entry[index * 2 + 1])
			piece.position = entry[index * 2]


func _move(node: Node3D, position: Vector3) -> void:
	for entry: Array in _moved:
		if entry[0] == node:
			entry[2] = position
			node.position = position
			return
	_moved.append([node, node.position, position])
	node.position = position

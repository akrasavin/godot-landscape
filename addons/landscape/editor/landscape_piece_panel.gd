@tool
class_name LandscapePiecePanel
extends VBoxContainer
## Settings of the selected mesh piece. Every change can be undone.

const HEIGHT_HINT: String = "How far the piece is above the ground, or below it. Lower a rock to sink it in. The up arrow in the 3D view does the same."
const SIZE_HINT: String = "Size of the piece, compared to how it was made."
const TURN_HINT: String = "Turns the piece around its middle."
const WEIGHT_HINT: String = "Where a road crosses the piece, the higher weight is on top. Roads start with 1 and pieces with 0.5."
const MATERIAL_HINT: String = "Used for everything that is not plain ground, instead of the layers of the terrain. Textures are projected from three sides."
const COVER_HINT: String = "Paints everything that is not plain ground with one layer. Earlier paint there is replaced."
const EDGE_HINT: String = "How far from its edge the piece turns into plain terrain."
const LIMIT_NOTICE: String = "The piece would become too large. Use a smaller size or height."

var lift: float:
	get:
		return _piece.lift
	set(value):
		_change("Move Mesh Piece Up or Down", _piece, &"lift", value)
var size_percent: float:
	get:
		return _piece.scale.x * 100.0
	set(value):
		_change("Scale Mesh Piece", _piece, &"scale", Vector3.ONE * value * 0.01)
var turn: float:
	get:
		return wrapf(_piece.rotation_degrees.y, 0.0, 360.0)
	set(value):
		_change("Turn Mesh Piece", _piece, &"rotation", Vector3(0.0, deg_to_rad(value), 0.0))
var weight: float:
	get:
		return _piece.weight
	set(value):
		_change("Change Weight of Mesh Piece", _piece, &"weight", value)
var own_material: Material:
	get:
		return _piece.material
	set(value):
		_change("Change Material of Mesh Piece", _piece, &"material", value)
var edge: float:
	get:
		return _piece.data.seam
	set(value):
		_change("Change Edge of Mesh Piece", _piece.data, &"seam", value)
## Position in the list; the first entry does nothing.
var cover: int:
	get:
		return 0
	set(value):
		if value > 0:
			_cover_with(value - 2)

var _piece: LandscapeMeshPiece
var _undo_redo: Object
var _picker: EditorResourcePicker
var _sliders: Dictionary[StringName, EditorSpinSlider] = {}


## Takes the editor's undo manager.
func setup(piece: LandscapeMeshPiece, undo_redo: Object) -> void:
	_piece = piece
	_undo_redo = undo_redo
	var title: Label = Label.new()
	title.text = piece.name
	title.clip_text = true
	add_child(title)
	var nothing: Callable = func() -> void: pass
	_sliders[&"lift"] = LandscapeUI.add_slider(self, "Height", self, &"lift", -32.0, 32.0, 0.01, nothing, HEIGHT_HINT, "m", true)
	_sliders[&"size_percent"] = LandscapeUI.add_slider(self, "Size", self, &"size_percent", LandscapeMeshPiece.MIN_SCALE * 100.0, LandscapeMeshPiece.MAX_SCALE * 100.0, 1.0, nothing, SIZE_HINT, "%", false, true)
	_sliders[&"turn"] = LandscapeUI.add_slider(self, "Turn", self, &"turn", 0.0, 360.0, 0.1, nothing, TURN_HINT, "°")
	_sliders[&"weight"] = LandscapeUI.add_slider(self, "Weight", self, &"weight", 0.0, 10.0, 0.05, nothing, WEIGHT_HINT)
	_sliders[&"edge"] = LandscapeUI.add_slider(self, "Soft edge", self, &"edge", 0.0, 16.0, 0.1, nothing, EDGE_HINT, "m")
	_picker = LandscapeUI.add_resource(self, "Material", self, &"own_material", "BaseMaterial3D,ShaderMaterial", nothing, MATERIAL_HINT)
	var names: Array[String] = ["Choose…", "As the ground"]
	names.append_array(LandscapeUI.layer_names(piece.get_landscape()))
	var choice: OptionButton = LandscapeUI.add_choice(self, "Paint all with", self, &"cover", names, nothing, COVER_HINT)
	choice.item_selected.connect(func(_index: int) -> void: choice.select(0))
	piece.fitted.connect(_refresh)
	piece.material_replaced.connect(_refresh)
	piece.limited.connect(func() -> void: LandscapeManagePanel.tell(LIMIT_NOTICE, true))


## Follows the arrows and rings of the 3D view, and undo.
func _refresh() -> void:
	for property: StringName in _sliders:
		_sliders[property].set_value_no_signal(get(property))
	if _picker.edited_resource != _piece.material:
		_picker.edited_resource = _piece.material


## Moving a slider makes one step.
func _change(title: String, target: Object, property: StringName, value: Variant) -> void:
	if not is_instance_valid(_piece) or target.get(property) == value:
		return
	_undo_redo.call(&"create_action", title, UndoRedo.MERGE_ENDS, _piece)
	_undo_redo.call(&"add_do_property", target, property, value)
	_undo_redo.call(&"add_undo_property", target, property, target.get(property))
	_undo_redo.call(&"commit_action")


func _cover_with(layer: int) -> void:
	var data: LandscapeMeshData = _piece.data
	var paint: PackedByteArray = data.paint
	data.cover_with(layer)
	var changes: Dictionary = data.get_changes(data.values, paint)
	if changes.is_empty():
		return
	_undo_redo.call(&"create_action", "Paint Mesh Piece", UndoRedo.MERGE_DISABLE, _piece)
	_undo_redo.call(&"add_do_method", data, &"apply_changes", changes, true)
	_undo_redo.call(&"add_undo_method", data, &"apply_changes", changes, false)
	_undo_redo.call(&"commit_action", false)

@tool
class_name LandscapeMeshPlaceTool
extends LandscapeShapeTool
## Replaces a rectangle of terrain by a mesh piece.

const MIN_CELLS: int = 8
const MESH_SIZES: Array[String] = ["Fit the area", "Original size"]
## How softly a custom mesh meets the ground, in grid cells of the piece.
const MESH_BLEND: float = 1.5
const DETAILS: Array[String] = ["Coarse", "Normal", "Fine"]

## The new piece, so that the plugin can show it.
signal placed(piece: LandscapeMeshPiece)
signal refused(text: String)

var kind: int = LandscapeMeshShapes.Kind.CAVE
var detail: int = 1
var depth: float = 12.0
var height: float = 12.0
## Position in the list, where 0 keeps the paint of the ground.
var rock: int = 2
## Mesh or PackedScene that becomes the first shape.
var mesh: Resource:
	set(value):
		mesh = value
		_source = null
## File of the mesh; empty for one that only exists in the editor.
var mesh_path: String:
	get:
		return mesh.resource_path if mesh != null and not mesh.resource_path.contains("::") else ""
	set(value):
		mesh = load(value) if value != "" and ResourceLoader.exists(value) else null
## Position in MESH_SIZES.
var mesh_size: int = 0
## Degrees around the vertical axis.
var turn: float = 0.0
## Share of the mesh that is below the ground, in percent.
var sink: float = 10.0

var _start: Vector3
var _cursor: Vector3
var _dragging: bool = false
var _source: LandscapeMeshSource
var _box: AABB
var _box_turn: float = 0.0


func get_id() -> StringName:
	return &"mesh_place"


func get_mode() -> String:
	return "Mesh"


func get_title() -> String:
	return "New Piece"


func get_description() -> String:
	return "Drag over the ground to replace it by a mesh piece, which can have caves and overhangs. Click a piece to select it, to move or delete it."


func get_option_names() -> Array[StringName]:
	return [&"kind", &"detail", &"depth", &"height", &"rock", &"mesh_path", &"mesh_size", &"turn", &"sink"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_choice(container, "Start with", self, &"kind", LandscapeMeshShapes.TITLES, _on_kind_changed.bind(changed), "The first shape. It is sized to the piece and can be sculpted further.")
	if kind == LandscapeMeshShapes.Kind.CUSTOM:
		_build_mesh_options(container, changed)
	LandscapeUI.add_slider(container, "Depth", self, &"depth", 2.0, 64.0, 0.5, changed, "How far down the piece can be dug.", "m")
	LandscapeUI.add_slider(container, "Height", self, &"height", 2.0, 64.0, 0.5, changed, "How far up the piece can be built.", "m")
	LandscapeUI.add_choice(container, "Detail", self, &"detail", DETAILS, changed, "Coarse has one point per terrain cell, Normal two and Fine three in each direction.")
	var names: Array[String] = ["As the ground"]
	names.append_array(LandscapeUI.layer_names(_landscape))
	rock = mini(rock, names.size() - 1)
	LandscapeUI.add_choice(container, "Rock layer", self, &"rock", names, changed, "Paint for the faces of the first shape.")


func _build_mesh_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_resource(container, "Mesh", self, &"mesh", "Mesh,PackedScene", changed, "A mesh or a model scene, such as a .glb file. Drag it here from the FileSystem dock. It becomes ground, with the terrain's layers instead of its own materials. On sloping ground its shape follows the slope.")
	LandscapeUI.add_choice(container, "Size", self, &"mesh_size", MESH_SIZES, changed, "Scale the mesh to the area you drag over, or keep its own size.")
	LandscapeUI.add_slider(container, "Turn", self, &"turn", 0.0, 360.0, 1.0, changed, "Turns the mesh around its vertical axis.", "°")
	LandscapeUI.add_slider(container, "Sink", self, &"sink", 0.0, 90.0, 1.0, changed, "How much of the mesh is below the ground.", "%")


func _on_kind_changed(changed: Callable) -> void:
	changed.call()
	updated.emit() # Other options belong to this shape.


func reset() -> void:
	_dragging = false


func press(point: Vector3, _reach: float) -> void:
	if _is_usable():
		_start = point
		_cursor = point
		_dragging = true


func move(point: Vector3) -> void:
	_cursor = point


func cancel() -> bool:
	var was_dragging: bool = _dragging
	_dragging = false
	return was_dragging


func release() -> void:
	if not _dragging:
		return
	_dragging = false
	if _is_usable():
		place(_selection())


func draw(gizmo: LandscapeBrushGizmo) -> void:
	if not _is_usable():
		return
	draw_pieces(_landscape, gizmo)
	if _dragging:
		var cells: Rect2i = _selection()
		var spacing: float = _landscape.data.vertex_spacing
		var color: Color = gizmo.COLOR_SHAPE if _problem(cells) == "" else Color(1.0, 0.45, 0.3, 0.95)
		gizmo.add_ground_rect(Rect2(Vector2(cells.position) * spacing, Vector2(cells.size) * spacing), color)


static func draw_pieces(landscape: Landscape, gizmo: LandscapeBrushGizmo) -> void:
	for node: Node in landscape.get_children():
		var piece: LandscapeMeshPiece = node as LandscapeMeshPiece
		if piece != null and piece.is_usable():
			var half: Vector2 = Vector2(piece.data.footprint) * piece.data.spacing * 0.5
			var corners: Array[Vector2] = []
			for corner: Vector2 in [-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)]:
				var place_of: Vector3 = piece.transform * Vector3(corner.x, 0.0, corner.y)
				corners.append(Vector2(place_of.x, place_of.z))
			for i: int in 4:
				gizmo.add_ground_line(corners[i], corners[(i + 1) % 4], Color(0.35, 0.75, 1.0, 0.5))


## Adds a piece over the given terrain cells as one undo step.
func place(cells: Rect2i) -> LandscapeMeshPiece:
	var problem: String = _problem(cells)
	if problem != "":
		refused.emit(problem)
		return null
	var terrain: LandscapeData = _landscape.data
	var data: LandscapeMeshData = LandscapeMeshData.new()
	data.create(cells.size, terrain.vertex_spacing, detail + 1, depth, _needed_height(cells))
	data.fit(terrain, cells.position)
	if kind == LandscapeMeshShapes.Kind.CUSTOM:
		var middle: Vector2 = Vector2(cells.size) * terrain.vertex_spacing * 0.5
		var size: float = _mesh_scale(cells)
		var foot: float = _ground(cells, Vector2(0.5, 0.5)) - data.get_base_y() - _mesh_box().size.y * size * sink * 0.01
		var faces: PackedVector3Array = _source.get_placed(turn, size, Vector3(middle.x, foot, middle.y))
		if not data.add_mesh(faces, false, MESH_BLEND * terrain.vertex_spacing / (detail + 1), rock - 1):
			refused.emit("That mesh is too thin to become ground. Use a thicker or larger one, or a finer detail.")
			return null
	else:
		LandscapeMeshShapes.start(data, terrain, cells.position, kind as LandscapeMeshShapes.Kind, rock - 1)
	var piece: LandscapeMeshPiece = LandscapeMeshPiece.new()
	piece.name = "%sPiece" % LandscapeMeshShapes.TITLES[kind].to_pascal_case()
	if kind == LandscapeMeshShapes.Kind.CUSTOM and mesh_path != "":
		piece.name = mesh_path.get_file().get_basename().to_pascal_case() + "Piece"
	piece.data = data
	var center: Vector2 = Vector2(cells.position) + Vector2(cells.size) * 0.5
	piece.position = Vector3(center.x, 0.0, center.y) * terrain.vertex_spacing
	piece.is_centered = true
	_landscape.add_child(piece, true)
	piece.owner = _landscape.owner if _landscape.owner != null else _landscape
	var step: LandscapeUndoStep = LandscapeUndoStep.new(_landscape)
	step.note_added(piece)
	step.commit(_undo_redo, "Landscape: %s" % get_title())
	placed.emit(piece)
	return piece


func _problem(cells: Rect2i) -> String:
	if cells.size.x < MIN_CELLS or cells.size.y < MIN_CELLS:
		return "Drag over at least %d × %d terrain cells." % [MIN_CELLS, MIN_CELLS]
	if kind == LandscapeMeshShapes.Kind.CUSTOM:
		if mesh == null:
			return "Choose a mesh for the new piece first."
		if _mesh_box().size == Vector3.ZERO:
			if mesh is Mesh:
				return "That mesh is empty."
			return "There is no mesh in %s." % (mesh_path.get_file() if mesh_path != "" else "that scene")
		var box: Vector3 = _mesh_box().size
		var room: Vector2 = _mesh_room(cells)
		if room.x <= 0.0 or room.y <= 0.0:
			return "Drag over more ground, so that there is room for the mesh inside the seam."
		if mesh_size == 1 and (box.x > room.x or box.z > room.y):
			var edge: Vector2 = Vector2(cells.size) * _landscape.data.vertex_spacing - room
			return "At its original size this mesh needs %d × %d m. Drag over more ground, or let it fit the area." % [ceili(box.x + edge.x), ceili(box.z + edge.y)]
	var fine: float = (detail + 1) / _landscape.data.vertex_spacing
	var points: float = (cells.size.x * (detail + 1.0) + 1.0) * (cells.size.y * (detail + 1.0) + 1.0) * ((depth + _needed_height(cells)) * fine + 3.0)
	if points > LandscapeMeshData.MAX_POINTS:
		return "That piece is too large. Drag over less ground, or lower its depth, height or detail."
	for node: Node in _landscape.get_children():
		var piece: LandscapeMeshPiece = node as LandscapeMeshPiece
		if piece != null and piece.is_usable() and piece.get_cells().intersects(cells):
			return "Mesh pieces cannot overlap."
	return ""


func _mesh_box() -> AABB:
	if _source == null or _box_turn != turn:
		if _source == null:
			_source = LandscapeMeshSource.new(mesh)
		_box = _source.get_box(turn)
		_box_turn = turn
	return _box


## The part of an area where a mesh is not faded out by the seam.
func _mesh_room(cells: Rect2i) -> Vector2:
	var spacing: float = _landscape.data.vertex_spacing
	return Vector2(cells.size) * spacing - Vector2.ONE * 2.0 * (LandscapeMeshData.new().seam + spacing)


func _mesh_scale(cells: Rect2i) -> float:
	if mesh_size == 1:
		return 1.0
	var box: Vector3 = _mesh_box().size
	var room: Vector2 = _mesh_room(cells)
	return minf(room.x / maxf(box.x, 0.001), room.y / maxf(box.z, 0.001))


## Height of the terrain in an area, at a place from (0, 0) to (1, 1) in it.
func _ground(cells: Rect2i, at: Vector2) -> float:
	return _landscape.data.clamped_height((Vector2(cells.position) + Vector2(cells.size) * at) * _landscape.data.vertex_spacing)


## A mesh may be taller than the height that is set, and stands on sloping ground.
func _needed_height(cells: Rect2i) -> float:
	if kind != LandscapeMeshShapes.Kind.CUSTOM or mesh == null:
		return height
	var lowest: float = INF
	for z: int in 9:
		for x: int in 9:
			lowest = minf(lowest, _ground(cells, Vector2(x, z) / 8.0))
	var top: float = _ground(cells, Vector2(0.5, 0.5)) + _mesh_box().size.y * _mesh_scale(cells) * (1.0 - sink * 0.01)
	return maxf(height, top - lowest + 2.0)


func _selection() -> Rect2i:
	var spacing: float = _landscape.data.vertex_spacing
	var last: Vector2i = _landscape.data.get_vertex_count() - Vector2i.ONE
	var a: Vector2i = Vector2i((Vector2(_start.x, _start.z) / spacing).round()).clamp(Vector2i.ZERO, last)
	var b: Vector2i = Vector2i((Vector2(_cursor.x, _cursor.z) / spacing).round()).clamp(Vector2i.ZERO, last)
	return Rect2i(a.min(b), (a - b).abs())

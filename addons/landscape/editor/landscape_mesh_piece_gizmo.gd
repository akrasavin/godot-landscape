@tool
class_name LandscapeMeshPieceGizmo
extends EditorNode3DGizmoPlugin
## Makes mesh pieces clickable in the 3D view and frames the selected one.

const COLOR: Color = Color(1.0, 0.6, 0.15)


func _init() -> void:
	create_material("frame", COLOR)
	# The 3D view only looks for clicks on what is drawn, so it is never left out.
	create_material("hidden", Color(COLOR, 0.0))


func _get_gizmo_name() -> String:
	return "LandscapeMeshPiece"


func _has_gizmo(for_node_3d: Node3D) -> bool:
	return for_node_3d is LandscapeMeshPiece


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var piece: LandscapeMeshPiece = gizmo.get_node_3d() as LandscapeMeshPiece
	if piece.get_surface_faces().is_empty():
		return
	var faces: PackedVector3Array = piece.get_block_transform() * piece.get_surface_faces()
	var height: AABB = LandscapeMeshData.get_box(faces)
	var low: float = height.position.y
	var high: float = height.end.y
	var size: Vector2 = Vector2(piece.data.footprint) * piece.data.spacing
	var box: AABB = AABB(Vector3(-size.x * 0.5, low, -size.y * 0.5), Vector3(size.x, high - low, size.y))
	var lines: PackedVector3Array = []
	for corner: int in 8:
		for axis: int in [1, 2, 4]:
			if corner & axis == 0:
				lines.append(box.get_endpoint(corner))
				lines.append(box.get_endpoint(corner | axis))
	var is_selected: bool = EditorInterface.get_selection().get_selected_nodes().has(gizmo.get_node_3d())
	gizmo.add_lines(lines, get_material("frame" if is_selected else "hidden", gizmo))
	var triangles: TriangleMesh = TriangleMesh.new()
	if triangles.create_from_faces(faces):
		gizmo.add_collision_triangles(triangles)

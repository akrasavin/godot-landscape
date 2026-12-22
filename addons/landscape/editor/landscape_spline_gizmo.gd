@tool
class_name LandscapeSplineGizmo
extends EditorNode3DGizmoPlugin
## Outlines every road in the 3D view and makes the whole road clickable, not only its line.

const COLOR: Color = Color(1.0, 0.85, 0.3, 0.9)
const COLOR_SELECTED: Color = Color(1.0, 0.6, 0.15)
## Narrower roads can still be clicked this far from their middle, in metres.
const LEAST_REACH: float = 1.0
const STEP: float = 2.0
const MAX_STEPS: int = 64
const LIFT: float = 0.05


var _materials: Array[StandardMaterial3D] = [_make_material(COLOR), _make_material(COLOR_SELECTED)]


func _init() -> void:
	add_material("line", _materials[0])
	add_material("selected", _materials[1])


## Whether hills and other objects leave the lines visible. They only should while the
## user works on paths.
func set_seen_through(on: bool) -> void:
	for material: StandardMaterial3D in _materials:
		if material.no_depth_test != on:
			material.no_depth_test = on


func _get_gizmo_name() -> String:
	return "LandscapeSpline"


func _has_gizmo(for_node_3d: Node3D) -> bool:
	return for_node_3d is LandscapeSpline


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var path: LandscapeSpline = gizmo.get_node_3d() as LandscapeSpline
	var landscape: Landscape = path.get_landscape()
	if landscape == null or landscape.data == null or not landscape.data.is_valid() or path.curve.point_count < 2:
		return
	var from_landscape: Transform3D = path.get_transform_in(landscape).affine_inverse()
	var middle: PackedVector3Array = path.get_shape(landscape, STEP, MAX_STEPS)["points"]
	if path.is_steered_from_above():
		for i: int in middle.size():
			middle[i] = _on_ground(landscape, middle[i])
	var lines: PackedVector3Array = []
	for i: int in middle.size() - 1:
		lines.append(from_landscape * (middle[i] + Vector3.UP * LIFT))
		lines.append(from_landscape * (middle[i + 1] + Vector3.UP * LIFT))
	var is_selected: bool = EditorInterface.get_selection().get_selected_nodes().has(gizmo.get_node_3d())
	gizmo.add_lines(lines, get_material("selected" if is_selected else "line", gizmo))
	gizmo.add_collision_segments(lines)
	var area: PackedVector3Array = from_landscape * make_area(path, landscape)
	var edges: PackedVector3Array = []
	for i: int in range(0, area.size(), 6):
		edges.append_array([area[i], area[i + 2], area[i + 1], area[i + 4]])
	if not path.is_steered_from_above():
		gizmo.add_lines(edges, get_material("selected" if is_selected else "line", gizmo))
	var triangles: TriangleMesh = TriangleMesh.new()
	if triangles.create_from_faces(area):
		gizmo.add_collision_triangles(triangles)


## Triangles over the road, on the ground, in the landscape's space.
static func make_area(path: LandscapeSpline, landscape: Landscape) -> PackedVector3Array:
	var shape: Dictionary = path.get_shape(landscape, STEP, MAX_STEPS)
	var middle: PackedVector3Array = shape["points"]
	var widths: PackedFloat32Array = shape["widths"]
	var left: PackedVector3Array = []
	var right: PackedVector3Array = []
	for i: int in middle.size():
		var along: Vector3 = middle[mini(i + 1, middle.size() - 1)] - middle[maxi(i - 1, 0)]
		var across: Vector3 = Vector3(-along.z, 0.0, along.x).normalized() * maxf(widths[i] * 0.5, LEAST_REACH)
		left.append(_on_ground(landscape, middle[i] - across))
		right.append(_on_ground(landscape, middle[i] + across))
	var out: PackedVector3Array = []
	for i: int in middle.size() - 1:
		out.append_array([left[i], right[i], left[i + 1], right[i], right[i + 1], left[i + 1]])
	return out


## Not create_material(): its lines are drawn over everything while selected.
static func _make_material(color: Color) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.disable_fog = true
	material.albedo_color = color
	return material


static func _on_ground(landscape: Landscape, place: Vector3) -> Vector3:
	var height: float = landscape.data.sample_height(Vector2(place.x, place.z), true)
	return Vector3(place.x, (place.y if is_nan(height) else height) + LIFT, place.z)

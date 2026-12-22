@tool
class_name LandscapeBrushGizmo
extends RefCounted
## Brush outline draped over the terrain. Drawn straight through the
## RenderingServer, so nothing is ever added to the edited scene.

const POINTS: int = 96
## Points along one side of a chunk outline.
const EDGE_POINTS: int = 32
const LIFT: float = 0.02
## Line width as a share of the distance to the camera.
const WIDTH: float = 0.0035
const CHUNK_WIDTH: float = 0.01
const COLOR_SHAPE: Color = Color(1.0, 0.85, 0.3, 0.95)
const COLOR_HOVER: Color = Color(0.35, 0.75, 1.0, 0.95)

var _mesh: ArrayMesh = ArrayMesh.new()
var _points: PackedVector3Array = []
var _colors: PackedColorArray = []
var _material: StandardMaterial3D = StandardMaterial3D.new()
var _instance: RID
## What the add_ methods draw on, set by begin().
var _data: LandscapeData
var _eye: Vector3


func _init() -> void:
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.no_depth_test = true
	_material.vertex_color_use_as_albedo = true
	_material.disable_fog = true
	_material.render_priority = 100


func draw(landscape: Landscape, center: Vector2, brush: LandscapeBrush, color: Color, camera: Camera3D, soft: bool = true) -> void:
	var eye: Vector3 = _start(landscape, camera)
	_ring(landscape.data, center, brush.radius, color, eye)
	var inner: float = brush.radius * (1.0 - brush.falloff)
	if soft and inner > brush.radius * 0.02 and brush.falloff > 0.02:
		_ring(landscape.data, center, inner, Color(color, 0.45), eye)
	finish()


## Outline of a chunk, which does not have to exist yet.
func draw_chunk(landscape: Landscape, chunk: Vector2i, color: Color, camera: Camera3D) -> void:
	var eye: Vector3 = _start(landscape, camera)
	var data: LandscapeData = landscape.data
	var side: float = data.component_quads * data.vertex_spacing
	var corners: Array[Vector2] = [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]
	for edge: int in 4:
		var from: Vector2 = (Vector2(chunk) + corners[edge]) * side
		var to: Vector2 = (Vector2(chunk) + corners[(edge + 1) % 4]) * side
		var inward: Vector2 = (to - from).normalized().orthogonal() * -1.0
		var inside: PackedVector3Array = []
		var outside: PackedVector3Array = []
		for i: int in EDGE_POINTS + 1:
			var place: Vector2 = from.lerp(to, float(i) / EDGE_POINTS)
			var point: Vector3 = Vector3(place.x, data.clamped_height(place) + LIFT, place.y)
			var width: float = point.distance_to(eye) * CHUNK_WIDTH
			outside.append(point)
			inside.append(point + Vector3(inward.x, 0.0, inward.y) * width)
		_strip(inside, outside, color)
	finish()


## Starts a drawing made of the add_ methods below; finish() shows it.
func begin(landscape: Landscape, camera: Camera3D) -> void:
	_eye = _start(landscape, camera)
	_data = landscape.data


## A line through points in the landscape's space.
func add_path(points: PackedVector3Array, color: Color) -> void:
	for i: int in points.size() - 1:
		var from: Vector3 = points[i] + Vector3.UP * LIFT
		var to: Vector3 = points[i + 1] + Vector3.UP * LIFT
		# Facing the camera, so steep lines stay visible too.
		var side: Vector3 = (to - from).cross(_eye - from).normalized() * WIDTH * 0.5
		var a: Vector3 = side * from.distance_to(_eye)
		var b: Vector3 = side * to.distance_to(_eye)
		_strip([from - a, to - b], [from + a, to + b], color)


## A straight line that follows the ground.
func add_ground_line(from: Vector2, to: Vector2, color: Color) -> void:
	var points: PackedVector3Array = []
	var count: int = clampi(ceili(from.distance_to(to) / _data.vertex_spacing), EDGE_POINTS, EDGE_POINTS * 8)
	for i: int in count + 1:
		var place: Vector2 = from.lerp(to, float(i) / count)
		var height: float = _data.sample_height(place, true)
		points.append(Vector3(place.x, _data.clamped_height(place) if is_nan(height) else height, place.y))
	add_path(points, color)


func add_ground_rect(rect: Rect2, color: Color) -> void:
	var corners: Array[Vector2] = [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
	for i: int in 4:
		add_ground_line(corners[i], corners[(i + 1) % 4], color)


## A brush outline that lies on a surface of any direction.
func add_disc(center: Vector3, normal: Vector3, radius: float, color: Color) -> void:
	var side: Vector3 = normal.cross(Vector3.RIGHT if absf(normal.x) < 0.7 else Vector3.UP).normalized()
	var up: Vector3 = normal.cross(side)
	var points: PackedVector3Array = []
	for i: int in 49:
		var angle: float = TAU * i / 48.0
		points.append(center + (side * cos(angle) + up * sin(angle)) * radius)
	add_path(points, color)
	add_path([center, center + normal * radius * 0.3], color)


## A marker that keeps its size on screen.
func add_dot(point: Vector3, color: Color, scale: float = 1.0) -> void:
	var size: float = point.distance_to(_eye) * WIDTH * 4.0 * scale
	var points: PackedVector3Array = []
	for i: int in 17:
		var direction: Vector2 = Vector2.from_angle(TAU * i / 16.0) * size
		points.append(point + Vector3(direction.x, 0.0, direction.y))
	add_path(points, color)


## Clears the outline and returns the camera position in the landscape's space.
func _start(landscape: Landscape, camera: Camera3D) -> Vector3:
	if not _instance.is_valid():
		_instance = RenderingServer.instance_create()
		RenderingServer.instance_set_base(_instance, _mesh.get_rid())
		RenderingServer.instance_geometry_set_cast_shadows_setting(_instance, RenderingServer.SHADOW_CASTING_SETTING_OFF)
		RenderingServer.instance_set_ignore_culling(_instance, true)
	RenderingServer.instance_set_scenario(_instance, landscape.get_world_3d().scenario)
	RenderingServer.instance_set_transform(_instance, landscape.global_transform)
	RenderingServer.instance_set_visible(_instance, true)
	_points.clear()
	_colors.clear()
	return landscape.to_local(camera.global_position)


func hide() -> void:
	if _instance.is_valid():
		RenderingServer.instance_set_visible(_instance, false)


func free_rids() -> void:
	if _instance.is_valid():
		RenderingServer.free_rid(_instance)
		_instance = RID()


func _ring(data: LandscapeData, center: Vector2, radius: float, color: Color, eye: Vector3) -> void:
	var inside: PackedVector3Array = []
	var outside: PackedVector3Array = []
	for i: int in POINTS + 1:
		var direction: Vector2 = Vector2.from_angle(TAU * i / POINTS)
		var on_line: Vector2 = center + direction * radius
		var height: float = data.sample_height(on_line, true)
		if is_nan(height):
			_strip(inside, outside, color)
			inside.clear()
			outside.clear()
			continue
		var point: Vector3 = Vector3(on_line.x, height + LIFT, on_line.y)
		var half: Vector3 = Vector3(direction.x, 0.0, direction.y) * point.distance_to(eye) * WIDTH * 0.5
		inside.append(point - half)
		outside.append(point + half)
	_strip(inside, outside, color)


func _strip(inside: PackedVector3Array, outside: PackedVector3Array, color: Color) -> void:
	for i: int in inside.size() - 1:
		_points.append_array([inside[i], outside[i], inside[i + 1], outside[i], outside[i + 1], inside[i + 1]])
		for corner: int in 6:
			_colors.append(color)


## Shows everything drawn since the start, as one surface: a mesh cannot have many.
func finish() -> void:
	# Held any longer, it would keep the terrain of a closed scene loaded, together
	# with edits that were discarded.
	_data = null
	_mesh.clear_surfaces()
	if _points.is_empty():
		return
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _points
	arrays[Mesh.ARRAY_COLOR] = _colors
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mesh.surface_set_material(0, _material)

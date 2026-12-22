@tool
@icon("res://addons/landscape/landscape_spline.svg")
class_name LandscapeRiver
extends LandscapeSurfacePath
## A river below a Landscape node. Its points lie on the banks: it digs a bed below them
## and fills it with flowing water up to the ground on both sides.

const SHADER_DIR: String = "res://addons/landscape/shaders/"
## Places of the water mesh from one bank to the other.
const ACROSS: Array[float] = [-1.0, -0.5, 0.0, 0.5, 1.0]

static var _shader: Shader

## How deep the bed lies below the points, in metres.
@export_range(0.1, 50.0, 0.05, "or_greater", "suffix:m") var depth: float = 1.5:
	set(value):
		depth = value
		request_surface()
## How far the water stays below the points. At the depth or more, the river is dry.
@export_range(0.0, 50.0, 0.05, "or_greater", "suffix:m") var water_level: float = 0.4:
	set(value):
		water_level = value
		request_surface()
## The water never runs uphill: the bed is dug deeper where the points would rise.
@export var flow_downhill: bool = true:
	set(value):
		flow_downhill = value
		request_surface()
## Metres per second.
@export_range(0.0, 10.0, 0.05, "or_greater", "suffix:m/s") var flow_speed: float = 1.0:
	set(value):
		flow_speed = value
		_update_look()
## The alpha value is how hard it is to see the bed.
@export var water_color: Color = Color(0.09, 0.2, 0.2, 0.85):
	set(value):
		water_color = value
		_update_look()

var _look: ShaderMaterial


func _init() -> void:
	super()
	curve_changed.connect(request_surface)


## Upstream is the end with the higher point.
func is_reversed(points: PackedVector3Array) -> bool:
	return points.size() > 1 and points[points.size() - 1].y > points[0].y


func get_shape(landscape: Landscape, step: float, max_steps: int = MAX_STEPS) -> Dictionary:
	var out: Dictionary = super(landscape, step, max_steps)
	var points: PackedVector3Array = out["points"]
	if not flow_downhill or points.is_empty():
		return out
	var order: Array = range(points.size())
	if is_reversed(points):
		order.reverse()
	var lowest: float = INF
	for i: int in order:
		lowest = minf(lowest, points[i].y)
		points[i].y = lowest
	out["points"] = points
	return out


func get_ground_shape(landscape: Landscape) -> Dictionary:
	var out: Dictionary = super(landscape)
	var points: PackedVector3Array = out["points"]
	for i: int in points.size():
		points[i].y -= depth
	out["points"] = points
	return out


func _get_state() -> Dictionary:
	var out: Dictionary = super()
	out.merge({"depth": depth, "level": water_level, "downhill": flow_downhill, "speed": flow_speed, "color": water_color, "material": material})
	return out


func _set_state(value: Dictionary) -> void:
	depth = value["depth"]
	water_level = value["level"]
	flow_downhill = value["downhill"]
	flow_speed = value["speed"]
	water_color = value["color"]
	material = value["material"]
	super(value)


func _make_surface() -> void:
	_update_look()
	if curve.point_count < 2 or water_level >= depth:
		return
	var spacing: float = _terrain.vertex_spacing
	var shape: Dictionary = get_shape(_watched, spacing)
	var points: PackedVector3Array = shape["points"]
	var last: int = points.size() - 1
	var to_path: Transform3D = get_transform_in(_watched).affine_inverse()
	var middles: PackedVector3Array = []
	var sides: PackedVector3Array = []
	var shores: PackedVector2Array = []
	for i: int in points.size():
		var middle: Vector3 = points[i] + Vector3.DOWN * water_level
		var along: Vector3 = points[mini(i + 1, last)] - points[maxi(i - 1, 0)]
		along.y = 0.0
		along = along.normalized()
		var side: Vector3 = Vector3(-along.z, 0.0, along.x)
		var half: float = maxf(shape["widths"][i] * 0.5, spacing * 0.75)
		var reach: float = half + shape["falloffs"][i] + spacing
		if i == 0:
			_add_end(middle, -along, side, half, reach, middles, sides, shores)
			_reverse(middles, sides, shores)
		middles.append(middle)
		sides.append(side)
		shores.append(Vector2(_find_shore(middle, -side, half, reach, half), _find_shore(middle, side, half, reach, half)))
		if i == last:
			_add_end(middle, along, side, half, reach, middles, sides, shores)
	# Where a bank is missing, the edge moves in step by step instead of jumping.
	for order: Array in [range(1, shores.size()), range(shores.size() - 2, -1, -1)]:
		for i: int in order:
			var beside: Vector2 = shores[i - 1 if order[0] == 1 else i + 1]
			shores[i] = shores[i].max(beside - Vector2.ONE * spacing * 0.7)
	var travelled: PackedFloat32Array = [0.0]
	for i: int in middles.size() - 1:
		travelled.append(travelled[i] + middles[i].distance_to(middles[i + 1]))
	if is_reversed(points):
		var length: float = travelled[travelled.size() - 1]
		for i: int in travelled.size():
			travelled[i] = length - travelled[i]
	_add_mesh(middles, sides, shores, travelled, to_path)


## Water beyond an end of the path, up to the ground there.
func _add_end(from: Vector3, along: Vector3, side: Vector3, half: float, reach: float, middles: PackedVector3Array, sides: PackedVector3Array, shores: PackedVector2Array) -> void:
	var end: float = _find_shore(from, along, 0.0, reach, 0.0)
	var steps: int = ceili(end / _terrain.vertex_spacing)
	for i: int in range(1, steps + 1):
		var middle: Vector3 = from + along * end * i / steps
		middles.append(middle)
		sides.append(side)
		shores.append(Vector2(_find_shore(middle, -side, 0.0, reach, half), _find_shore(middle, side, 0.0, reach, half)))


static func _reverse(middles: PackedVector3Array, sides: PackedVector3Array, shores: PackedVector2Array) -> void:
	middles.reverse()
	sides.reverse()
	shores.reverse()


## Distance at which the ground rises out of the water, or the fallback without a bank.
func _find_shore(middle: Vector3, direction: Vector3, from: float, to: float, fallback: float) -> float:
	var step: float = _terrain.vertex_spacing * 0.5
	var before: float = -INF
	var distance: float = from
	while distance <= to:
		var at: Vector3 = middle + direction * distance
		var ground: float = _terrain.sample_height(Vector2(at.x, at.z), true)
		if is_nan(ground):
			return maxf(distance - step, 0.0)
		if ground >= middle.y:
			if before == -INF:
				return distance
			# A little into the bank, so that no gap shows.
			return distance - step + step * minf((middle.y - before) / (ground - before) + 0.2, 1.0)
		before = ground
		distance += step
	return fallback


func _add_mesh(middles: PackedVector3Array, sides: PackedVector3Array, shores: PackedVector2Array, travelled: PackedFloat32Array, to_path: Transform3D) -> void:
	var places: PackedVector3Array = []
	var normals: PackedVector3Array = []
	var tangents: PackedFloat32Array = []
	var uvs: PackedVector2Array = []
	var depths: PackedVector2Array = []
	var indices: PackedInt32Array = []
	var columns: int = ACROSS.size()
	for i: int in middles.size():
		var along: Vector3 = middles[mini(i + 1, middles.size() - 1)] - middles[maxi(i - 1, 0)]
		var normal: Vector3 = (to_path.basis * sides[i].cross(along)).normalized()
		if normal.y < 0.0:
			normal = -normal
		var tangent: Vector3 = (to_path.basis * sides[i]).normalized()
		for share: float in ACROSS:
			var shore: float = shores[i].x if share < 0.0 else shores[i].y
			var place: Vector3 = middles[i] + sides[i] * shore * share
			var ground: float = _terrain.sample_height(Vector2(place.x, place.z), true)
			if is_nan(ground):
				ground = place.y
			var water: float = place.y
			if absf(share) == 1.0:
				place.y = minf(water, ground) # Without a bank the edge bends down to the ground.
			places.append(to_path * place)
			normals.append(normal)
			tangents.append_array([tangent.x, tangent.y, tangent.z, 1.0])
			uvs.append(Vector2(shore * share, travelled[i]))
			depths.append(Vector2(maxf(water - ground, 0.0), shore * (1.0 - absf(share))))
		if i == 0:
			continue
		var a: int = (i - 1) * columns
		var b: int = i * columns
		for c: int in columns - 1:
			indices.append_array([a + c, b + c, a + c + 1, a + c + 1, b + c, b + c + 1])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = places
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = depths
	arrays[Mesh.ARRAY_INDEX] = indices
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func _update_look() -> void:
	if _instance == null:
		return
	if _look == null:
		_look = ShaderMaterial.new()
		_look.shader = _get_shader()
		_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# The shader draws the retro look itself; the converter must leave it alone.
		_instance.set_meta(&"ps_process_skip", true)
	_look.set_shader_parameter(&"water_color", water_color)
	_look.set_shader_parameter(&"flow_speed", flow_speed)
	_instance.material_override = material if material != null else _look


## Follows the retro look when the terrain does: made from the shader of the terrain,
## which is put together only when there is a retro look.
static func _get_shader() -> Shader:
	if _shader == null:
		var code: String = LandscapeMaterial.new().get_shader().code
		if code.contains("#define LANDSCAPE_RETRO"):
			_shader = Shader.new()
			_shader.code = code.replace("cull_back", "cull_disabled").replace("landscape_surface.", "landscape_water.")
		else:
			_shader = load(SHADER_DIR + "landscape_water.gdshader")
	return _shader

@tool
@icon("res://addons/landscape/landscape_spline.svg")
class_name LandscapeTunnel
extends LandscapeSurfacePath
## A path below a Landscape node that goes through the hills in its way. Where enough
## ground lies above, it is a tunnel with walls, collision and a portal at each end;
## everywhere else it shapes the ground like a road. By itself it runs straight from its
## first point to its last if a hill lies between them, and otherwise dives below the ground.

## Ground that must lie above the ceiling, in metres.
const COVER: float = 0.4
const ARCH_STEPS: int = 8
## So close to a mouth, in cells, the road in front is a little wider.
const MOUTH_CELLS: float = 4.0
## Thickness of the walls where they can be seen from outside, in metres.
const FRAME: float = 0.3
## The walls reach this far below the floor there.
const FRAME_BASE: float = 1.0
## The tube may begin this many cells in front of the mouth, where the ground rises.
const LEAD_CELLS: float = 1.5
## The ground is cut along the opening in pieces of this size, in metres.
const CUT_SIZE: float = 0.4
const CUT_ROUNDS: int = 12
## Keeps the floor from flickering with the ground in front.
const FLOOR_LIFT: float = 0.02
## Ground above the ceiling where the tunnel dives, in metres.
const DIVE_COVER: float = 1.0
## Metres down per metre along; steeper only if the path is too short.
const DIVE_SLOPES: Array[float] = [0.35, 0.5, 0.7]
const SMOOTH_ROUNDS: int = 3
## The inner side of a bend reaches this far towards the bend's middle, but at least so
## wide. Closer to the middle the floor of a tunnel that rises would be too steep to walk.
const BEND_SHARE: float = 0.6
const LEAST_HALF: float = 0.75
const FLOOR_STEPS: int = 8

## From the floor to the top of the ceiling, the same at all points. Setting it clears
## the heights of single points.
@export_range(1.0, 50.0, 0.1, "or_greater", "suffix:m") var height: float = 4.0:
	set(value):
		height = value
		heights = []
		request_surface()
## The same for each point, where they differ. Empty: height counts everywhere.
@export var heights: PackedFloat32Array = []:
	set(value):
		heights = value
		request_surface()
## The floor starts at the first point, ends at the last and finds its own way between
## them. Off: it goes through the height of every point.
@export var auto_depth: bool = true:
	set(value):
		auto_depth = value
		request_surface()
## Terrain layer of the walls; -1 takes the first one that lies on slopes by itself.
@export_range(-1, 7) var wall_layer: int = -1:
	set(value):
		wall_layer = value
		request_surface()

## Where the path is below the ground, as metres along it from and to. Negative or
## beyond the end where the path itself starts or ends in the hill. Set by the build.
@export_storage var parts: PackedVector2Array = []:
	set(value):
		parts = value
		request_surface()

## Heights of the floor at equal steps along the path, for auto_depth. Set by the build,
## because later the ground above no longer shows where it was.
@export_storage var floor_heights: PackedFloat32Array = []:
	set(value):
		floor_heights = value
		request_surface()

var _body: StaticBody3D
var _faces: PackedVector3Array = []
## Cells of the terrain that are open. The tunnel draws their ground itself, without the
## part that would stand inside the tube.
var _cells: Array[Vector2i] = []
var _tubes: Array[Tube] = []
var _ground: ArrayMesh = ArrayMesh.new()
var _ground_instance: MeshInstance3D
var _ground_material: ShaderMaterial = ShaderMaterial.new()
var _is_cutting: bool = false


## The inside of one part: its middle line on the floor with the sizes at each point.
class Tube:
	var points: PackedVector3Array = []
	var left: PackedFloat32Array = []
	var right: PackedFloat32Array = []
	var ceilings: PackedFloat32Array = []

	func insert(index: int, place: Vector3, like: int) -> void:
		var sizes: Array[float] = [left[like], right[like], ceilings[like]]
		points.insert(index, place)
		left.insert(index, sizes[0])
		right.insert(index, sizes[1])
		ceilings.insert(index, sizes[2])

	## Metres from a place to the outline, negative inside. Only the pieces from first to
	## last count. The outline may be grown to all sides, except below the floor.
	func measure(place: Vector3, first: int, last: int, grow: float) -> float:
		var here: Vector2 = Vector2(place.x, place.z)
		var nearest: float = INF
		var out: float = INF
		for i: int in range(maxi(first, 0), mini(last, points.size() - 2) + 1):
			var from: Vector2 = Vector2(points[i].x, points[i].z)
			var line: Vector2 = Vector2(points[i + 1].x, points[i + 1].z) - from
			var length: float = maxf(line.length(), 0.0001)
			var ahead: float = (here - from).dot(line) / length
			var t: float = clampf(ahead / length, 0.0, 1.0)
			var distance: float = here.distance_squared_to(from + line * t)
			if distance >= nearest:
				continue
			nearest = distance
			var aside: float = (here - from).dot(Vector2(-line.y, line.x)) / length
			var one: float = lerpf(left[i], left[i + 1], t) + grow
			var two: float = lerpf(right[i], right[i + 1], t) + grow
			var top: float = lerpf(ceilings[i], ceilings[i + 1], t) + grow
			var up: float = place.y - lerpf(points[i].y, points[i + 1].y, t)
			var spring: float = maxf(top - maxf(one, two), top * 0.4)
			var half: float = one if aside < 0.0 else two
			if up <= spring:
				out = absf(aside) - half
			else:
				out = (Vector2(aside / half, (up - spring) / (top - spring)).length() - 1.0) * minf(half, top - spring)
			out = maxf(out, -up)
			if i == 0:
				out = maxf(out, -ahead)
			if i == points.size() - 2:
				out = maxf(out, ahead - length)
		return out


func _exit_tree() -> void:
	is_dragged = false
	_close_mouths()
	if is_instance_valid(_watched) and _watched.data != null:
		LandscapeMeshPiece.share_fine_areas(_watched, self)
	super()


func get_height(index: int) -> float:
	return _value(heights, index, height)


## Changes the height at one point only.
func set_height(index: int, value: float) -> void:
	var all: PackedFloat32Array = []
	for i: int in curve.point_count:
		all.append(value if i == index else get_height(i))
	heights = all


func add_point(place: Vector3, index: int = -1) -> void:
	var count: int = curve.point_count
	var at: int = count if index < 0 else mini(index, count)
	var all: PackedFloat32Array = heights.duplicate()
	if not all.is_empty():
		all.resize(mini(all.size(), count))
		while all.size() < count:
			all.append(get_height(all.size()))
		all.insert(at, (get_height(maxi(at - 1, 0)) + get_height(mini(at, count - 1))) * 0.5)
	super(place, index)
	heights = all


func remove_point(index: int) -> void:
	super(index)
	if index < heights.size():
		var all: PackedFloat32Array = heights.duplicate()
		all.remove_at(index)
		heights = all


func get_layer_properties() -> Array[StringName]:
	return [&"paint_layer", &"wall_layer"]


func get_collision_faces() -> PackedVector3Array:
	return _faces


func get_mouth_areas() -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	for cell: Vector2i in _cells:
		var here: Rect2i = Rect2i(cell, Vector2i.ONE)
		var found: bool = false
		for i: int in out.size():
			if not found and out[i].grow(2).intersects(here):
				out[i] = out[i].merge(here)
				found = true
		if not found:
			out.append(here)
	return out


## Whether a place in the landscape's space is inside the tunnel or its walls.
func is_covered(place: Vector3) -> bool:
	return _tubes.any(func(tube: Tube) -> bool: return tube.measure(place, 0, tube.points.size(), FRAME) < 0.02)


func returns_ground() -> bool:
	return true


## While a point is dragged the last build stays as it is: the ground is not shaped for
## the new place yet.
func update_surface() -> void:
	if not is_dragged:
		super()


func is_steered_from_above() -> bool:
	return auto_depth


func get_shape(landscape: Landscape, step: float, max_steps: int = MAX_STEPS) -> Dictionary:
	var out: Dictionary = super(landscape, step, max_steps)
	var points: PackedVector3Array = out["points"]
	var ceilings: PackedFloat32Array = []
	for at: float in out["at"]:
		ceilings.append(lerpf(get_height(int(at)), get_height(ceili(at)), at - int(at)))
	out["heights"] = ceilings
	if not auto_depth or points.size() < 2:
		return out
	var floors: PackedFloat32Array = floor_heights
	if floors.size() < 2:
		floors = _get_end_heights(landscape)
	var along: PackedFloat32Array = _measure_flat(points)
	for i: int in points.size():
		var at: float = along[i] / maxf(along[-1], 0.001) * (floors.size() - 1)
		var before: int = mini(int(at), floors.size() - 2)
		points[i].y = lerpf(floors[before], floors[before + 1], at - before)
	out["points"] = points
	return out


## Gives every point the height that the floor has there, so that turning auto_depth
## off does not change the tunnel much.
func take_over_depth(landscape: Landscape) -> void:
	var points: PackedVector3Array = get_shape(landscape, landscape.data.vertex_spacing)["points"]
	var to_landscape: Transform3D = get_transform_in(landscape)
	for i: int in range(1, curve.point_count - 1):
		var place: Vector3 = to_landscape * curve.get_point_position(i)
		var nearest: float = INF
		for point: Vector3 in points:
			var distance: float = Vector2(point.x - place.x, point.z - place.z).length_squared()
			if distance < nearest:
				nearest = distance
				place.y = point.y
		curve.set_point_position(i, to_landscape.affine_inverse() * place)
	auto_depth = false
	_update_handles()


## The ground keeps its road only outside the hills. Close to a mouth it is a little
## wider, so that the sides do not reach into the opening.
func get_ground_shape(landscape: Landscape) -> Dictionary:
	var out: Dictionary = super(landscape)
	var shape_widths: PackedFloat32Array = out["widths"]
	var widths_here: PackedFloat32Array = shape_widths.duplicate()
	var spacing: float = landscape.data.vertex_spacing
	var along: PackedFloat32Array = _measure(out["points"])
	for i: int in along.size():
		for part: Vector2 in parts:
			if along[i] > part.x + 0.01 and along[i] < part.y - 0.01:
				widths_here[i] = -1.0
			elif widths_here[i] > 0.0 and minf(absf(along[i] - part.x), absf(along[i] - part.y)) <= MOUTH_CELLS * spacing:
				widths_here[i] = shape_widths[i] + 2.0 * spacing
	out["widths"] = widths_here
	return out


func _get_state() -> Dictionary:
	var out: Dictionary = super()
	out.merge({"height": height, "heights": heights.duplicate(), "auto_depth": auto_depth, "walls": wall_layer, "material": material})
	return out


func _set_state(value: Dictionary) -> void:
	height = value["height"]
	heights = value["heights"].duplicate()
	auto_depth = value["auto_depth"]
	wall_layer = value["walls"]
	material = value["material"]
	super(value)


## The road of the last build has been taken back here, so the hill is complete.
func _build_road(landscape: Landscape, step: LandscapeUndoStep) -> Rect2i:
	step.set_property(self, &"floor_heights", _find_floor(landscape) if auto_depth else PackedFloat32Array())
	step.set_property(self, &"parts", _find_parts(landscape))
	return super(landscape, step)


func _get_end_heights(landscape: Landscape) -> PackedFloat32Array:
	var to_landscape: Transform3D = get_transform_in(landscape)
	return [(to_landscape * curve.get_point_position(0)).y, (to_landscape * curve.get_point_position(curve.point_count - 1)).y]


func _find_floor(landscape: Landscape) -> PackedFloat32Array:
	var spacing: float = landscape.data.vertex_spacing
	var shape: Dictionary = get_shape(landscape, spacing)
	var points: PackedVector3Array = shape["points"]
	var ends: PackedFloat32Array = _get_end_heights(landscape)
	var along: PackedFloat32Array = _measure_flat(points)
	var length: float = along[-1] if not along.is_empty() else 0.0
	if length < spacing:
		return ends
	# At equal steps, unlike the points of the shape.
	var count: int = maxi(ceili(length / spacing), 2) + 1
	var gap: float = length / (count - 1)
	var ground: PackedFloat32Array = []
	var places: PackedVector3Array = []
	var ceilings: PackedFloat32Array = []
	var next: int = 1
	for i: int in count:
		while next < points.size() - 1 and along[next] < i * gap:
			next += 1
		var t: float = clampf((i * gap - along[next - 1]) / maxf(along[next] - along[next - 1], 0.0001), 0.0, 1.0)
		var half: float = lerpf(shape["widths"][next - 1], shape["widths"][next], t) * 0.5 + spacing
		var place: Vector3 = points[next - 1].lerp(points[next], t)
		ceilings.append(lerpf(shape["heights"][next - 1], shape["heights"][next], t))
		place.y = lerpf(ends[0], ends[1], float(i) / (count - 1))
		places.append(place)
		ground.append(_find_lowest(landscape.data, place, _across(points, next) * half, half))
	var straight: PackedVector3Array = _join(places, shape, spacing)
	if _is_tunnel(straight, ground, ceilings, gap, spacing):
		return _get_heights(straight)
	for slope: float in DIVE_SLOPES:
		var dive: PackedVector3Array = _join(_dive(places, ground, ceilings, gap, maxf(slope, absf(ends[1] - ends[0]) / length * 1.3)), shape, spacing)
		if _is_tunnel(dive, ground, ceilings, gap, spacing):
			return _get_heights(dive)
	return _get_heights(straight)


## The lowest ground across the path; endless where there is none.
func _find_lowest(data: LandscapeData, place: Vector3, side: Vector3, half: float) -> float:
	var out: float = INF
	var steps: int = maxi(ceili(half / data.vertex_spacing), 1)
	for i: int in range(-steps, steps + 1):
		var at: Vector3 = place + side * (float(i) / steps)
		var here: float = data.sample_height(Vector2(at.x, at.z), true)
		if is_nan(here):
			return INF
		out = minf(out, here)
	return out


## Goes down from both ends as far as the ground asks for.
func _dive(places: PackedVector3Array, ground: PackedFloat32Array, ceilings: PackedFloat32Array, gap: float, slope: float) -> PackedVector3Array:
	var out: PackedVector3Array = places.duplicate()
	var last: int = out.size() - 1
	for i: int in out.size():
		out[i].y = minf(out[i].y, ground[i] - ceilings[i] - DIVE_COVER)
	for i: int in range(1, out.size()):
		out[i].y = minf(out[i].y, out[i - 1].y + slope * gap)
	for i: int in range(last - 1, -1, -1):
		out[i].y = minf(out[i].y, out[i + 1].y + slope * gap)
	for i: int in out.size():
		out[i].y = maxf(out[i].y, maxf(places[0].y - slope * gap * i, places[last].y - slope * gap * (last - i)))
	for round_index: int in SMOOTH_ROUNDS:
		var before: PackedVector3Array = out.duplicate()
		for i: int in range(1, last):
			out[i].y = (before[i - 1].y + before[i].y * 2.0 + before[i + 1].y) * 0.25
	return out


## Whether enough of it lies below the ground to be worth two portals.
func _is_tunnel(places: PackedVector3Array, ground: PackedFloat32Array, ceilings: PackedFloat32Array, gap: float, spacing: float) -> bool:
	var longest: float = 0.0
	var here: float = 0.0
	for i: int in places.size():
		var is_below: bool = ground[i] != INF and ground[i] > places[i].y + ceilings[i] + COVER
		here = here + gap if is_below else 0.0
		longest = maxf(longest, here)
	return longest >= maxf(spacing * 4.0, _get_highest() * 0.5)


func _join(places: PackedVector3Array, shape: Dictionary, spacing: float) -> PackedVector3Array:
	var sizes: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
	var names: Array[String] = ["widths", "falloffs"]
	for k: int in 2:
		var values: PackedFloat32Array = shape[names[k]]
		for i: int in places.size():
			sizes[k].append(values[roundi(float(i) / (places.size() - 1) * (values.size() - 1))])
	return LandscapeOps.join_crossings(places, sizes[0], sizes[1], spacing, _get_join_limit())


static func _get_heights(places: PackedVector3Array) -> PackedFloat32Array:
	var out: PackedFloat32Array = []
	for place: Vector3 in places:
		out.append(place.y)
	return out


static func _measure_flat(points: PackedVector3Array) -> PackedFloat32Array:
	var out: PackedFloat32Array = []
	for i: int in points.size():
		out.append(0.0 if i == 0 else out[i - 1] + Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z).length())
	return out


func _find_parts(landscape: Landscape) -> PackedVector2Array:
	var data: LandscapeData = landscape.data
	var shape: Dictionary = get_shape(landscape, data.vertex_spacing)
	var points: PackedVector3Array = shape["points"]
	var along: PackedFloat32Array = _measure(points)
	var runs: Array[Vector2i] = []
	var is_low: bool = false # Whether the walls would stand free since the last run.
	for i: int in points.size():
		var side: Vector3 = _across(points, i) * maxf(shape["widths"][i] * 0.5, data.vertex_spacing * 0.75)
		var is_below: bool = true
		for share: float in [-1.0, 0.0, 1.0]:
			var at: Vector3 = points[i] + side * share
			var ground: float = data.sample_height(Vector2(at.x, at.z), true)
			is_below = is_below and ground > at.y + shape["heights"][i] + COVER # False without ground.
			is_low = is_low or not ground > at.y + shape["heights"][i] * 0.5
		if not is_below:
			continue
		# A short or shallow dip is not worth two portals.
		var joins: bool = not runs.is_empty() and (i - runs.back().y <= 4 or not is_low)
		is_low = false
		if joins:
			runs[-1].y = i
		else:
			runs.append(Vector2i(i, i))
	var out: PackedVector2Array = []
	for run: Vector2i in runs:
		if run.y > run.x:
			out.append(Vector2(
				along[run.x - 1] if run.x > 0 else -1.0,
				along[run.y + 1] if run.y < points.size() - 1 else along[-1] + 1.0))
	return out


## Further apart, one part can pass below the other.
func _get_join_limit() -> float:
	return _get_highest() + COVER


func _get_highest() -> float:
	var out: float = get_height(0)
	for i: int in curve.point_count:
		out = maxf(out, get_height(i))
	return out


static func _measure(points: PackedVector3Array) -> PackedFloat32Array:
	var out: PackedFloat32Array = []
	for i: int in points.size():
		out.append(0.0 if i == 0 else out[i - 1] + points[i].distance_to(points[i - 1]))
	return out


static func _across(points: PackedVector3Array, index: int) -> Vector3:
	var along: Vector3 = points[mini(index + 1, points.size() - 1)] - points[maxi(index - 1, 0)]
	return Vector3(-along.z, 0.0, along.x).normalized()


func _make_surface() -> void:
	var old: Array[Vector2i] = _cells
	_cells = []
	_tubes = []
	_faces = []
	_ground.clear_surfaces()
	var walls: SurfaceTool = SurfaceTool.new()
	var floors: SurfaceTool = SurfaceTool.new()
	var ground: SurfaceTool = SurfaceTool.new()
	for surface: SurfaceTool in [walls, floors, ground]:
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i: int in 2:
		ground.set_custom_format(i, SurfaceTool.CUSTOM_RGBA8_UNORM)
	if is_visible_in_tree():
		var shape: Dictionary = get_shape(_watched, _terrain.vertex_spacing)
		var along: PackedFloat32Array = _measure(shape["points"])
		for part: Vector2 in parts:
			_add_part(part, shape, along, walls, floors, ground)
	_swap_mouths(old)
	if not _faces.is_empty():
		for surface: SurfaceTool in [walls, floors]:
			surface.generate_normals()
			surface.generate_tangents()
			surface.commit(_mesh)
		if not _cells.is_empty():
			ground.commit(_ground)
	_update_look()
	_update_body()


func _add_part(part: Vector2, shape: Dictionary, along: PackedFloat32Array, walls: SurfaceTool, floors: SurfaceTool, ground: SurfaceTool) -> void:
	var tube: Tube = Tube.new()
	var halves: PackedFloat32Array = []
	for i: int in along.size():
		if along[i] >= part.x - 0.01 and along[i] <= part.y + 0.01:
			tube.points.append(shape["points"][i])
			tube.ceilings.append(shape["heights"][i])
			halves.append(maxf(shape["widths"][i] * 0.5, _terrain.vertex_spacing * 0.75))
	if tube.points.size() < 2:
		return
	var has_start: bool = part.x >= 0.0
	var has_end: bool = part.y <= along[-1] + 0.01
	tube.left = _limit_side(tube.points, halves, -1.0)
	tube.right = _limit_side(tube.points, halves, 1.0)
	for i: int in ([0] if has_start else []) + ([-1] if has_end else []):
		tube.left[i] = minf(tube.left[i], tube.right[i])
		tube.right[i] = tube.left[i]
	if has_start:
		tube.insert(0, _get_lead(tube.points[0], tube.points[1]), 0)
	if has_end:
		tube.insert(tube.points.size(), _get_lead(tube.points[-1], tube.points[-2]), tube.points.size() - 1)
	var near: Dictionary[Vector2i, Vector2i] = _find_cells(tube)
	if has_start:
		_trim_lead(tube, near, 0, 1)
	if has_end:
		_trim_lead(tube, near, tube.points.size() - 1, tube.points.size() - 2)
	_tubes.append(tube)
	for cell: Vector2i in near:
		_cut_cell(cell, near[cell], tube, ground)
	_add_tube(tube, walls, floors)
	_add_shell(tube, walls)
	if has_start:
		_add_front(tube, 0, walls)
	else:
		_add_cap(tube, 0, walls)
	if has_end:
		_add_front(tube, tube.points.size() - 1, walls)
	else:
		_add_cap(tube, tube.points.size() - 1, walls)


## A place in front of a mouth, on the line that the floor has there.
func _get_lead(mouth: Vector3, next: Vector3) -> Vector3:
	var out: Vector3 = mouth - next
	return mouth + out / maxf(Vector2(out.x, out.z).length(), 0.0001) * LEAD_CELLS * _terrain.vertex_spacing


## Cells whose ground may run through the tube, each with the pieces of the tube near it.
func _find_cells(tube: Tube) -> Dictionary[Vector2i, Vector2i]:
	var out: Dictionary[Vector2i, Vector2i] = {}
	var spacing: float = _terrain.vertex_spacing
	var last: Vector2i = _terrain.get_vertex_count() - Vector2i.ONE
	for i: int in tube.points.size() - 1:
		var from: Vector3 = tube.points[i]
		var to: Vector3 = tube.points[i + 1]
		var reach: Vector2 = Vector2.ONE * (maxf(maxf(tube.left[i], tube.left[i + 1]), maxf(tube.right[i], tube.right[i + 1])) + FRAME)
		var top: float = maxf(from.y + tube.ceilings[i], to.y + tube.ceilings[i + 1]) + FRAME
		var low: Vector2i = Vector2i(((Vector2(minf(from.x, to.x), minf(from.z, to.z)) - reach) / spacing).floor()).clamp(Vector2i.ZERO, last)
		var high: Vector2i = Vector2i(((Vector2(maxf(from.x, to.x), maxf(from.z, to.z)) + reach) / spacing).ceil()).clamp(Vector2i.ZERO, last)
		for z: int in range(low.y, high.y):
			for x: int in range(low.x, high.x):
				var corners: Array[float] = [_terrain.get_height(x, z), _terrain.get_height(x + 1, z), _terrain.get_height(x, z + 1), _terrain.get_height(x + 1, z + 1)]
				if corners.min() < top and corners.max() > minf(from.y, to.y):
					var cell: Vector2i = Vector2i(x, z)
					out[cell] = Vector2i(out[cell].x, i) if out.has(cell) else Vector2i(i, i)
	return out


## Shortens the tube in front of a mouth to where the ground begins to rise.
func _trim_lead(tube: Tube, near: Dictionary[Vector2i, Vector2i], end: int, mouth: int) -> void:
	var place: Vector3 = tube.points[mouth]
	var out: Vector3 = tube.points[end] - place
	var flat: Vector2 = Vector2(out.x, out.z)
	var length: float = flat.length()
	var farthest: float = 0.0
	var piece: int = mini(end, mouth)
	for cell: Vector2i in near:
		if near[cell].x > piece or near[cell].y < piece:
			continue
		for i: int in 25:
			var part: Vector2 = Vector2(i % 5, i / 5) * 0.25
			var at: Vector3 = _get_cell_place(cell, part)
			var ahead: float = Vector2(at.x - place.x, at.z - place.z).dot(flat) / length
			if ahead > farthest and at.y > place.y + out.y * ahead / length + 0.05 and tube.measure(at, piece, piece, FRAME) < 0.0:
				farthest = ahead
	tube.points[end] = place + out * minf((farthest + FRAME) / length, 1.0)


## A place on the ground of a cell, which is two flat triangles.
func _get_cell_place(cell: Vector2i, part: Vector2) -> Vector3:
	var low: float = _terrain.get_height(cell.x, cell.y)
	var high: float = _terrain.get_height(cell.x + 1, cell.y + 1)
	var height_here: float = 0.0
	if part.x >= part.y:
		var beside: float = _terrain.get_height(cell.x + 1, cell.y)
		height_here = low + (beside - low) * part.x + (high - beside) * part.y
	else:
		var beside: float = _terrain.get_height(cell.x, cell.y + 1)
		height_here = low + (beside - low) * part.y + (high - beside) * part.x
	return Vector3((cell.x + part.x) * _terrain.vertex_spacing, height_here, (cell.y + part.y) * _terrain.vertex_spacing)


## Opens a cell and draws what is left of its ground outside the tube.
func _cut_cell(cell: Vector2i, pieces: Vector2i, tube: Tube, to: SurfaceTool) -> void:
	var middle: Vector2 = (Vector2(cell) + Vector2.ONE * 0.5) * _terrain.vertex_spacing
	if _terrain.is_user_hole(cell.x, cell.y) or is_nan(_terrain.sample_height(middle, true)):
		return
	var kept: Array[PackedVector2Array] = []
	var is_cut: bool = false
	for corners: PackedVector2Array in [PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)]), PackedVector2Array([Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)])]:
		var places: PackedVector3Array = []
		var off: PackedFloat32Array = []
		for corner: Vector2 in corners:
			# On the diagonal both triangles give the same height.
			places.append(_get_cell_place(cell, corner))
			off.append(tube.measure(places[-1], pieces.x - 2, pieces.y + 2, FRAME * 0.5))
		is_cut = _cut_triangle(corners, places, off, tube, pieces, CUT_ROUNDS, kept) or is_cut
	if not is_cut:
		return
	var is_new: bool = not _cells.has(cell)
	if is_new:
		_cells.append(cell)
	# The other tunnel mouth, or the mesh piece, already draws this ground.
	if is_new and not _is_piece_at(cell):
		_draw_ground(cell, kept, to)


## Collects the parts of a triangle that lie outside the tube. Returns whether some of it
## lies inside.
func _cut_triangle(corners: PackedVector2Array, places: PackedVector3Array, off: PackedFloat32Array, tube: Tube, pieces: Vector2i, rounds: int, kept: Array[PackedVector2Array]) -> bool:
	var longest: int = 0
	var length: float = 0.0
	for i: int in 3:
		var here: float = places[i].distance_to(places[(i + 1) % 3])
		if here > length:
			length = here
			longest = i
	var lowest: float = minf(off[0], minf(off[1], off[2]))
	var highest: float = maxf(off[0], maxf(off[1], off[2]))
	if lowest > length:
		kept.append(corners)
		return false
	if highest < -length:
		return true
	if length > CUT_SIZE and rounds > 0:
		var a: int = longest
		var b: int = (a + 1) % 3
		var c: int = (a + 2) % 3
		var corner: Vector2 = (corners[a] + corners[b]) * 0.5
		var place: Vector3 = (places[a] + places[b]) * 0.5
		var here: float = tube.measure(place, pieces.x - 2, pieces.y + 2, FRAME * 0.5)
		var one: bool = _cut_triangle([corners[a], corner, corners[c]], [places[a], place, places[c]], [off[a], here, off[c]], tube, pieces, rounds - 1, kept)
		var two: bool = _cut_triangle([corner, corners[b], corners[c]], [place, places[b], places[c]], [here, off[b], off[c]], tube, pieces, rounds - 1, kept)
		return one or two
	if lowest >= 0.0:
		kept.append(corners)
		return false
	if highest <= 0.0:
		return true
	var outline: PackedVector2Array = []
	for i: int in 3:
		var next: int = (i + 1) % 3
		if off[i] >= 0.0:
			outline.append(corners[i])
		if (off[i] >= 0.0) != (off[next] >= 0.0):
			outline.append(corners[i].lerp(corners[next], off[i] / (off[i] - off[next])))
	for i: int in range(1, outline.size() - 1):
		kept.append(PackedVector2Array([outline[0], outline[i], outline[i + 1]]))
	return true


## In the landscape's space and with the terrain's own material, so that it does not
## stand out.
func _draw_ground(cell: Vector2i, triangles: Array[PackedVector2Array], to: SurfaceTool) -> void:
	var to_path: Transform3D = get_transform_in(_watched).affine_inverse()
	var last: Vector2i = _terrain.get_vertex_count() - Vector2i.ONE
	var normals: PackedVector3Array = []
	var lows: PackedColorArray = []
	var highs: PackedColorArray = []
	for corner: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var at: Vector2i = cell + corner
		normals.append(Vector3(
			_terrain.get_height(maxi(at.x - 1, 0), at.y) - _terrain.get_height(mini(at.x + 1, last.x), at.y),
			2.0 * _terrain.vertex_spacing,
			_terrain.get_height(at.x, maxi(at.y - 1, 0)) - _terrain.get_height(at.x, mini(at.y + 1, last.y))).normalized())
		var weights: PackedFloat32Array = []
		for layer: int in 8:
			weights.append(_terrain.get_weight(at.x, at.y, layer))
		lows.append(Color(weights[0], weights[1], weights[2], weights[3]))
		highs.append(Color(weights[4], weights[5], weights[6], weights[7]))
	for triangle: PackedVector2Array in triangles:
		for part: Vector2 in triangle:
			var place: Vector3 = _get_cell_place(cell, part)
			to.set_normal(normals[0].lerp(normals[1], part.x).lerp(normals[2].lerp(normals[3], part.x), part.y).normalized())
			to.set_uv(Vector2.ZERO)
			to.set_custom(0, lows[0].lerp(lows[1], part.x).lerp(lows[2].lerp(lows[3], part.x), part.y))
			to.set_custom(1, highs[0].lerp(highs[1], part.x).lerp(highs[2].lerp(highs[3], part.x), part.y))
			to.add_vertex(place)
			_faces.append(to_path * place)


func _is_piece_at(cell: Vector2i) -> bool:
	for node: Node in _watched.get_children():
		if node is LandscapeMeshPiece and node.visible and (node as LandscapeMeshPiece).get_cells().has_point(cell):
			return true
	return false


## How wide one side may be. In a bend that is tighter than the tunnel is wide, walls and
## floor of the inner side would fold over each other.
func _limit_side(points: PackedVector3Array, halves: PackedFloat32Array, sign: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = halves.duplicate()
	var last: int = points.size() - 1
	for i: int in range(1, last):
		var before: Vector2 = Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z)
		var after: Vector2 = Vector2(points[i + 1].x - points[i].x, points[i + 1].z - points[i].z)
		var turn: float = before.angle_to(after) * sign
		if turn > 0.0001:
			out[i] = minf(out[i], maxf((before.length() + after.length()) * 0.5 / turn * BEND_SHARE, minf(LEAST_HALF, halves[i])))
	for order: Array in [range(1, last + 1), range(last - 1, -1, -1)]:
		for i: int in order:
			var beside: int = i - 1 if order[0] == 1 else i + 1
			out[i] = minf(out[i], out[beside] + points[i].distance_to(points[beside]) * 0.5)
	return out


## The outline of the inside from the left to the right end of the floor, as x and y.
func _make_arch(left: float, right: float, ceiling: float) -> PackedVector2Array:
	var spring: float = maxf(ceiling - maxf(left, right), ceiling * 0.4)
	var out: PackedVector2Array = [Vector2(-left, 0.0)]
	for i: int in ARCH_STEPS + 1:
		var angle: float = PI * (1.0 - float(i) / ARCH_STEPS)
		out.append(Vector2(cos(angle) * (left if cos(angle) < 0.0 else right), spring + sin(angle) * (ceiling - spring)))
	out.append(Vector2(right, 0.0))
	return out


## The outside of the walls, wherever the ground does not hide it.
func _add_shell(tube: Tube, walls: SurfaceTool) -> void:
	walls.set_smooth_group(-1)
	var is_seen: PackedByteArray = []
	for i: int in tube.points.size():
		var side: Vector3 = _across(tube.points, i)
		var lowest: float = INF
		for share: float in [-1.0, -0.5, 0.0, 0.5, 1.0]:
			var at: Vector3 = tube.points[i] + side * share * ((tube.left[i] if share < 0.0 else tube.right[i]) + FRAME + _terrain.vertex_spacing * 0.5)
			var ground: float = _terrain.sample_height(Vector2(at.x, at.z), true)
			lowest = minf(lowest, -INF if is_nan(ground) else ground)
		is_seen.append(1 if lowest < tube.points[i].y + tube.ceilings[i] + FRAME + 0.2 else 0)
	var travelled: float = 0.0
	for i: int in tube.points.size() - 1:
		var length: float = tube.points[i].distance_to(tube.points[i + 1])
		if is_seen[i] == 1 or is_seen[i + 1] == 1:
			var rings: Array[PackedVector3Array] = [_place_frame(tube, i, FRAME), _place_frame(tube, i + 1, FRAME)]
			var middle: Vector3 = (tube.points[i] + tube.points[i + 1]) * 0.5 + Vector3.UP * minf(tube.ceilings[i], tube.ceilings[i + 1]) * 0.3
			var around: float = 0.0
			for k: int in rings[0].size() - 1:
				var wide: float = rings[0][k].distance_to(rings[0][k + 1])
				_add_quad(walls, rings[0][k], rings[1][k], rings[0][k + 1], rings[1][k + 1], Vector2(travelled, -around), Vector2(travelled + length, -around - wide), (rings[0][k] + rings[0][k + 1]) * 0.5 - middle)
				around += wide
		travelled += length


## The thickness of the walls, seen from in front of a mouth.
func _add_front(tube: Tube, index: int, walls: SurfaceTool) -> void:
	walls.set_smooth_group(-1)
	var outer: PackedVector3Array = _place_frame(tube, index, FRAME)
	var inner: PackedVector3Array = _place_frame(tube, index, 0.0)
	var facing: Vector3 = tube.points[index] - tube.points[1 if index == 0 else index - 1]
	var around: float = 0.0
	for k: int in outer.size() - 1:
		var wide: float = outer[k].distance_to(outer[k + 1])
		_add_quad(walls, inner[k], outer[k], inner[k + 1], outer[k + 1], Vector2(0.0, -around), Vector2(FRAME, -around - wide), facing)
		around += wide
	_add_quad(walls, inner[0], inner[-1], inner[1], inner[-2], Vector2.ZERO, Vector2(tube.left[index] + tube.right[index], -FRAME_BASE), facing)


## The outline of the walls, down to below the floor.
func _place_frame(tube: Tube, index: int, grow: float) -> PackedVector3Array:
	var side: Vector3 = _across(tube.points, index)
	var arch: PackedVector2Array = _make_arch(tube.left[index] + grow, tube.right[index] + grow, tube.ceilings[index] + grow)
	arch.insert(0, Vector2(arch[0].x, -FRAME_BASE))
	arch.append(Vector2(arch[-1].x, -FRAME_BASE))
	var out: PackedVector3Array = []
	for at: Vector2 in arch:
		out.append(tube.points[index] + side * at.x + Vector3.UP * (at.y + FLOOR_LIFT))
	return out


func _add_tube(tube: Tube, walls: SurfaceTool, floors: SurfaceTool) -> void:
	var points: PackedVector3Array = tube.points
	var left: PackedFloat32Array = tube.left
	var right: PackedFloat32Array = tube.right
	var ceilings: PackedFloat32Array = tube.ceilings
	var travelled: float = 0.0
	walls.set_smooth_group(0)
	floors.set_smooth_group(0)
	for i: int in points.size() - 1:
		var length: float = points[i].distance_to(points[i + 1])
		var rings: Array[PackedVector3Array] = [_place_arch(tube, i), _place_arch(tube, i + 1)]
		var middle: Vector3 = (points[i] + points[i + 1]) * 0.5 + Vector3.UP * minf(ceilings[i], ceilings[i + 1]) * 0.5
		var around: float = 0.0
		for k: int in rings[0].size() - 1:
			var wide: float = rings[0][k].distance_to(rings[0][k + 1])
			_add_quad(walls, rings[0][k], rings[1][k], rings[0][k + 1], rings[1][k + 1], Vector2(travelled, -around), Vector2(travelled + length, -around - wide), middle - rings[0][k])
			around += wide
		# In strips, because in a rising bend the floor is steeper on its inner side.
		for k: int in FLOOR_STEPS:
			var one: float = float(k) / FLOOR_STEPS
			var two: float = float(k + 1) / FLOOR_STEPS
			_add_quad(floors, rings[0][0].lerp(rings[0][-1], one), rings[0][0].lerp(rings[0][-1], two), rings[1][0].lerp(rings[1][-1], one), rings[1][0].lerp(rings[1][-1], two), Vector2(lerpf(-left[i], right[i], one), travelled), Vector2(lerpf(-left[i], right[i], two), travelled + length), Vector3.UP)
		travelled += length


func _place_arch(tube: Tube, index: int) -> PackedVector3Array:
	var ring: PackedVector3Array = _place_frame(tube, index, 0.0)
	return ring.slice(1, -1)


func _add_cap(tube: Tube, index: int, walls: SurfaceTool) -> void:
	var ring: PackedVector3Array = _place_arch(tube, index)
	var arch: PackedVector2Array = _make_arch(tube.left[index], tube.right[index], tube.ceilings[index])
	var inside: Vector3 = tube.points[1 if index == 0 else index - 1] - tube.points[index]
	walls.set_smooth_group(-1)
	for i: int in range(1, ring.size() - 1):
		_add_triangle(walls, [ring[0], ring[i], ring[i + 1]], [arch[0], arch[i], arch[i + 1]], inside)


## The corners are a, b, c and d row by row; facing tells which side is seen.
func _add_quad(to: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, uv_from: Vector2, uv_to: Vector2, facing: Vector3) -> void:
	_add_triangle(to, [a, b, c], [uv_from, Vector2(uv_to.x, uv_from.y), Vector2(uv_from.x, uv_to.y)], facing)
	_add_triangle(to, [b, d, c], [Vector2(uv_to.x, uv_from.y), uv_to, Vector2(uv_from.x, uv_to.y)], facing)


func _add_triangle(to: SurfaceTool, corners: PackedVector3Array, uvs: PackedVector2Array, facing: Vector3) -> void:
	var to_path: Transform3D = get_transform_in(_watched).affine_inverse()
	# The front of a triangle is where its corners run clockwise.
	var is_front: bool = (corners[2] - corners[0]).cross(corners[1] - corners[0]).dot(facing) >= 0.0
	for i: int in ([0, 1, 2] if is_front else [0, 2, 1]):
		to.set_uv(uvs[i])
		to.add_vertex(to_path * corners[i])
		_faces.append(to_path * corners[i])


func _update_look() -> void:
	var layers: Array[LandscapeLayer] = []
	if _watched.material != null:
		layers = _watched.material.layers
	var wall: LandscapeLayer = layers[wall_layer] if wall_layer >= 0 and wall_layer < layers.size() else null
	if wall_layer < 0:
		for layer: LandscapeLayer in layers:
			if wall == null and layer != null and layer.auto_slope != Vector2.ZERO:
				wall = layer
	var looks: Array[Material] = [_make_layer_material(wall)]
	looks.append(_make_layer_material(layers[paint_layer]) if paint_layer >= 0 and paint_layer < layers.size() else looks[0])
	for i: int in _mesh.get_surface_count():
		_mesh.surface_set_material(i, material if material != null else looks[i])
	if _ground_instance == null:
		_ground_instance = MeshInstance3D.new()
		_ground_instance.mesh = _ground
		_ground_instance.material_override = _ground_material
		add_child(_ground_instance, false, Node.INTERNAL_MODE_BACK)
	_ground_instance.transform = get_transform_in(_watched).affine_inverse()
	var look: LandscapeMaterial = _watched.material if _watched.material != null else LandscapeMaterial.new()
	_ground_material.shader = look.get_shader(_watched.get_lighting(), true)
	look.apply_to(_ground_material.get_rid())


func _update_body() -> void:
	if _body == null:
		_body = StaticBody3D.new()
		var holder: CollisionShape3D = CollisionShape3D.new()
		holder.shape = ConcavePolygonShape3D.new()
		(holder.shape as ConcavePolygonShape3D).backface_collision = true
		_body.add_child(holder)
		add_child(_body, false, Node.INTERNAL_MODE_BACK)
	_body.collision_layer = _watched.collision_layer
	_body.collision_mask = _watched.collision_mask
	var holder: CollisionShape3D = _body.get_child(0)
	holder.disabled = _faces.is_empty()
	(holder.shape as ConcavePolygonShape3D).set_faces(_faces)


## Opens the cells of all mouths. Also called when a mesh piece has closed its own.
func open_mouths() -> void:
	if _terrain == null:
		return
	_is_cutting = true
	for cell: Vector2i in _cells:
		_terrain.set_cut(Rect2i(cell, Vector2i.ONE), true)
	_is_cutting = false


func _swap_mouths(old: Array[Vector2i]) -> void:
	if old.is_empty() and _cells.is_empty():
		return
	open_mouths()
	var changed: Array[Vector2i] = _close_unused()
	changed.append_array(old)
	changed.append_array(_cells)
	_rebuild_ground(changed)
	LandscapeMeshPiece.share_fine_areas(_watched, null)


func _close_mouths() -> void:
	var old: Array[Vector2i] = _cells
	_cells = []
	_tubes = []
	if _terrain == null or old.is_empty():
		return
	var changed: Array[Vector2i] = _close_unused()
	changed.append_array(old)
	_rebuild_ground(changed)


## Closes every opening of the terrain that no mesh piece and no tunnel needs, whoever
## has made it. Nothing can be left open by mistake that way.
func _close_unused() -> Array[Vector2i]:
	var needed: Dictionary[Vector2i, bool] = {}
	for path: LandscapeSpline in find_in(_watched):
		if path is LandscapeTunnel:
			for cell: Vector2i in (path as LandscapeTunnel)._cells:
				needed[cell] = true
	var out: Array[Vector2i] = []
	_is_cutting = true
	for cell: Vector2i in _terrain.get_cut_cells():
		if not needed.has(cell) and not _is_piece_at(cell):
			_terrain.set_cut(Rect2i(cell, Vector2i.ONE), false)
			out.append(cell)
	_is_cutting = false
	return out


## The ground at the mouths is drawn here, so its paint and holes matter too.
func _on_region_changed(rect: Rect2i, channels: int) -> void:
	if not _is_cutting:
		super(rect, channels | LandscapeData.CHANNEL_HEIGHT)


func _rebuild_ground(cells: Array[Vector2i]) -> void:
	var chunks: Dictionary[Vector2i, bool] = {}
	for cell: Vector2i in cells:
		for chunk: Vector2i in _terrain.components_in_rect(Rect2i(cell, Vector2i.ONE)):
			chunks[chunk] = true
	_watched.rebuild_collision.call_deferred(chunks.keys())

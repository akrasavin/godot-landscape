@tool
@icon("res://addons/landscape/landscape_spline.svg")
class_name LandscapeSpline
extends Path3D
## A road or path below a Landscape node. It shapes and paints the ground when it
## is built in the editor and does nothing in the game.

const OUTDATED: String = "The road was built before crossings were evened out, so it has a pit or a step where it crosses itself. Press Rebuild Crossings in the Splines tab of the Landscape panel."
## 1: where a path crosses itself, both parts meet in one height.
const BUILD_VERSION: int = 1
const CROSSING_STEPS: int = 12
const DEFAULT_WIDTH: float = 6.0
const DEFAULT_FALLOFF: float = 4.0
const DEFAULT_WEIGHT: float = 1.0
const MAX_STEPS: int = 512

## Width of the flat part at each point, in metres.
@export var widths: PackedFloat32Array = []
## Distance over which the sides blend into the ground, at each point.
@export var falloffs: PackedFloat32Array = []
@export var raise_ground: bool = true
@export var lower_ground: bool = true
## Layer painted along the path; -1 paints nothing.
@export_range(-1, 7) var paint_layer: int = -1
@export_range(0.0, 1.0, 0.01) var paint_strength: float = 1.0
## Where paths cross each other or a mesh piece, the higher weight is on top.
@export_range(0.0, 10.0, 0.05, "or_greater") var weight: float = DEFAULT_WEIGHT:
	set(value):
		weight = value
		_tell_pieces()
@export var round_corners: bool = true:
	set(value):
		if value == round_corners:
			return
		round_corners = value
		if is_node_ready() or not is_inside_tree():
			_update_handles()

## What the last build changed in the ground, so that it can be taken back when the
## path is built again. Saved with the scene.
@export_storage var build_record: PackedByteArray = []:
	set(value):
		build_record = value
		_tell_pieces()
		update_gizmos()
## Name of the node that made it; a copy of the path has another one.
@export_storage var build_name: String = ""
## Its weight at that time: roads are taken back in the order they were built.
@export_storage var build_weight: float = DEFAULT_WEIGHT
## BUILD_VERSION at that time.
@export_storage var build_version: int = 0:
	set(value):
		build_version = value
		update_configuration_warnings()

## Set while the user drags a point, until the path is built.
var is_dragged: bool = false

## The last build could not take back all of the one before it, because the ground
## has been changed since.
var kept_old_ground: bool = false

## Everything about the path in one value, for undo.
var state: Dictionary:
	get:
		return _get_state()
	set(value):
		_set_state(value)


func _init() -> void:
	# A loaded scene sets the curve before it attaches this script.
	if curve == null:
		curve = Curve3D.new()


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		_tell_pieces()


func _exit_tree() -> void:
	_tell_pieces()


func _get_configuration_warnings() -> PackedStringArray:
	if get_landscape() == null:
		return ["Place this node below a Landscape node."]
	if is_outdated():
		return [OUTDATED]
	return []


## Whether it was built when the ground was not yet joined where a path crosses itself.
func is_outdated() -> bool:
	return build_name != "" and build_version < BUILD_VERSION and _has_uneven_crossing()


static func find_outdated(landscape: Landscape) -> Array[LandscapeSpline]:
	return find_in(landscape).filter(func(path: LandscapeSpline) -> bool: return path.is_outdated())


func _has_uneven_crossing() -> bool:
	var points: PackedVector3Array = []
	for i: int in curve.point_count - 1:
		for s: int in CROSSING_STEPS:
			points.append(curve.sample(i, float(s) / CROSSING_STEPS))
	if curve.point_count > 1:
		points.append(curve.get_point_position(curve.point_count - 1))
	for i: int in points.size() - 1:
		var a: Vector2 = Vector2(points[i].x, points[i].z)
		var b: Vector2 = Vector2(points[i + 1].x, points[i + 1].z)
		for k: int in range(i + 2, points.size() - 1):
			var hit: Variant = Geometry2D.segment_intersects_segment(a, b, Vector2(points[k].x, points[k].z), Vector2(points[k + 1].x, points[k + 1].z))
			if hit != null and absf(points[i].y - points[k].y) > 0.1 and absf(points[i].y - points[k].y) < _get_join_limit():
				return true
	return false


static func find_in(landscape: Landscape) -> Array[LandscapeSpline]:
	var out: Array[LandscapeSpline] = []
	for node: Node in landscape.find_children("*", "Path3D", true, false):
		if node is LandscapeSpline:
			out.append(node)
	return out


## The paths whose road is in the ground, from the first built to the last.
static func find_built(landscape: Landscape) -> Array[LandscapeSpline]:
	var out: Array[LandscapeSpline] = []
	for path: LandscapeSpline in find_in(landscape):
		if path.build_name != "" and path.curve.point_count > 1 and path._is_own_record(landscape) and not path.is_queued_for_deletion():
			out.append(path)
	return _sorted(out, &"build_weight")


## By a weight, and with equal ones as in the scene tree.
static func _sorted(paths: Array[LandscapeSpline], by: StringName) -> Array[LandscapeSpline]:
	var place: Dictionary[LandscapeSpline, int] = {}
	for path: LandscapeSpline in paths:
		place[path] = place.size()
	paths.sort_custom(func(a: LandscapeSpline, b: LandscapeSpline) -> bool:
		return place[a] < place[b] if a.get(by) == b.get(by) else a.get(by) < b.get(by))
	return paths


## Mesh pieces depend on the roads that cross them.
func _tell_pieces() -> void:
	var landscape: Landscape = get_landscape()
	if landscape == null:
		return
	for node: Node in landscape.get_children():
		if node is LandscapeMeshPiece:
			(node as LandscapeMeshPiece).request_fit()


func get_landscape() -> Landscape:
	var node: Node = get_parent()
	while node != null and not node is Landscape:
		node = node.get_parent()
	return node as Landscape


## Takes a point of this path into the landscape's space.
func get_transform_in(landscape: Landscape) -> Transform3D:
	# Not with global transforms: a scene that is being loaded has none yet.
	var out: Transform3D = transform
	var node: Node = get_parent()
	while node != null and node != landscape:
		if node is Node3D:
			out = (node as Node3D).transform * out
		node = node.get_parent()
	return out


## A copied path shares its curve with the original until this is called.
func unshare_curve(landscape: Landscape) -> void:
	for other: LandscapeSpline in find_in(landscape):
		if other != self and other.curve == curve:
			curve = curve.duplicate() as Curve3D
			return


func get_width(index: int) -> float:
	return _value(widths, index, DEFAULT_WIDTH)


func set_width(index: int, value: float) -> void:
	_fit()
	widths[index] = value


func get_falloff(index: int) -> float:
	return _value(falloffs, index, DEFAULT_FALLOFF)


func set_falloff(index: int, value: float) -> void:
	_fit()
	falloffs[index] = value


## Adds a point in the path's own space; at the end without an index.
func add_point(place: Vector3, index: int = -1) -> void:
	_fit()
	var count: int = curve.point_count
	var at: int = count if index < 0 else mini(index, count)
	var before: int = clampi(at - 1, 0, maxi(count - 1, 0))
	var after: int = clampi(at, 0, maxi(count - 1, 0))
	var width: float = (get_width(before) + get_width(after)) * 0.5
	var falloff: float = (get_falloff(before) + get_falloff(after)) * 0.5
	curve.add_point(place, Vector3.ZERO, Vector3.ZERO, at if at < count else -1)
	widths.insert(at, width)
	falloffs.insert(at, falloff)
	_update_handles()


func move_point(index: int, place: Vector3) -> void:
	curve.set_point_position(index, place)
	_update_handles()


func remove_point(index: int) -> void:
	_fit()
	curve.remove_point(index)
	widths.remove_at(index)
	falloffs.remove_at(index)
	_update_handles()


## The path as short straight pieces in the landscape's space, with the width and
## falloff at each point. "at" tells where that is: 1.5 is halfway from point 1 to
## point 2. Pieces are about step metres long.
func get_shape(landscape: Landscape, step: float, max_steps: int = MAX_STEPS) -> Dictionary:
	var to_landscape: Transform3D = get_transform_in(landscape)
	var points: PackedVector3Array = []
	var all_widths: PackedFloat32Array = []
	var all_falloffs: PackedFloat32Array = []
	var at: PackedFloat32Array = []
	for i: int in curve.point_count - 1:
		var length: float = curve.get_point_position(i).distance_to(curve.get_point_position(i + 1))
		var steps: int = clampi(ceili(length / maxf(step, 0.01)), 1, max_steps)
		for s: int in steps + (1 if i == curve.point_count - 2 else 0):
			var t: float = float(s) / steps
			points.append(to_landscape * curve.sample(i, t))
			at.append(i + t)
			all_widths.append(lerpf(get_width(i), get_width(i + 1), t))
			all_falloffs.append(lerpf(get_falloff(i), get_falloff(i + 1), t))
	if landscape.data != null:
		points = LandscapeOps.join_crossings(points, all_widths, all_falloffs, landscape.data.vertex_spacing, _get_join_limit())
	return {"points": points, "widths": all_widths, "falloffs": all_falloffs, "at": at}


## Whether deleting the path also takes its road out of the ground.
func returns_ground() -> bool:
	return false


## Whether points between the ends only steer to the side. They are shown on the ground.
func is_steered_from_above() -> bool:
	return false


## Where the path crosses itself, parts less far apart in height than this meet.
func _get_join_limit() -> float:
	return INF


## The shape that is built into the ground. Points with a negative width have no road.
func get_ground_shape(landscape: Landscape) -> Dictionary:
	return get_shape(landscape, landscape.data.vertex_spacing)


## Properties that hold the index of a paint layer.
func get_layer_properties() -> Array[StringName]:
	return [&"paint_layer"]


## Shapes and paints the ground. Takes the editor's undo manager or a plain
## UndoRedo; without one the change cannot be undone.
func apply_to_landscape(undo_redo: Object = null) -> Rect2i:
	var landscape: Landscape = get_landscape()
	if landscape == null or landscape.data == null or not landscape.data.is_valid():
		return Rect2i()
	var step: LandscapeUndoStep = LandscapeUndoStep.new(landscape)
	var changed: Rect2i = shape_ground(landscape, step)
	if changed.has_area():
		step.commit(undo_redo, "Landscape: Build Path")
	return changed


## The same as part of a larger undo step. The road from the last build is taken
## back first, except where the ground has been changed since. Roads that lie over this
## one are lifted off before and put back after it. For a path that is about to be
## deleted only the first half happens.
func shape_ground(landscape: Landscape, step: LandscapeUndoStep, is_removed: bool = false) -> Rect2i:
	var data: LandscapeData = landscape.data
	var changed: Rect2i = Rect2i()
	kept_old_ground = false
	var others: Array[LandscapeSpline] = _find_crossing(landscape)
	var heights: PackedFloat32Array = data.heights if not others.is_empty() else PackedFloat32Array()
	var weights: PackedByteArray = data.weights if not others.is_empty() else PackedByteArray()
	var records: Dictionary[LandscapeSpline, PackedByteArray] = {}
	var all: Array[LandscapeSpline] = [self]
	all.append_array(others)
	# In the order of the scene tree, which decides between equal weights.
	all.assign(find_in(landscape).filter(func(path: LandscapeSpline) -> bool: return path in all))
	var backwards: Array[LandscapeSpline] = _sorted(all.duplicate(), &"build_weight")
	backwards.reverse()
	for path: LandscapeSpline in backwards:
		if path.build_record.is_empty() or not path._is_own_record(landscape):
			continue
		records[path] = path.build_record
		step.capture_components(LandscapeOps.record_components(data, path.build_record))
		var kept: int = LandscapeOps.take_back(data, path.build_record)
		if path == self:
			kept_old_ground = kept != 0
		if kept >= 0:
			changed = _merged(changed, LandscapeOps.record_rect(path.build_record))
	if is_removed:
		all.erase(self)
	for path: LandscapeSpline in _sorted(all, &"weight"):
		changed = _merged(changed, path._build_road(landscape, step))
	for path: LandscapeSpline in others:
		if records.has(path):
			LandscapeOps.keep_changes(data, records[path], heights, weights, [records.get(self, PackedByteArray()), build_record])
	return changed


func _build_road(landscape: Landscape, step: LandscapeUndoStep) -> Rect2i:
	var data: LandscapeData = landscape.data
	var shape: Dictionary = get_ground_shape(landscape)
	step.capture_components(LandscapeOps.spline_components(data, shape["points"], shape["widths"], shape["falloffs"]))
	var record: PackedByteArray = LandscapeOps.build_spline(data, shape["points"], shape["widths"], shape["falloffs"], raise_ground, lower_ground, paint_layer, paint_strength)
	step.set_property(self, &"build_record", record)
	step.set_property(self, &"build_name", String(name))
	step.set_property(self, &"build_weight", weight)
	step.set_property(self, &"build_version", BUILD_VERSION)
	is_dragged = false
	return LandscapeOps.record_rect(record)


static func _merged(a: Rect2i, b: Rect2i) -> Rect2i:
	if not a.has_area() or not b.has_area():
		return a if a.has_area() else b
	return a.merge(b)


## Built roads that are, or will be, over this one where they meet, and those over them.
func _find_crossing(landscape: Landscape) -> Array[LandscapeSpline]:
	var built: Array[LandscapeSpline] = find_built(landscape)
	built.erase(self)
	var out: Array[LandscapeSpline] = []
	if built.is_empty():
		return out
	var tree: Array[LandscapeSpline] = find_in(landscape)
	var area: Dictionary[LandscapeSpline, Rect2i] = {self: _get_area(landscape)}
	for path: LandscapeSpline in built:
		area[path] = path._get_area(landscape)
	var inside: Array[LandscapeSpline] = [self]
	while not inside.is_empty():
		var below: LandscapeSpline = inside.pop_back()
		for path: LandscapeSpline in built.duplicate():
			var is_later: bool = tree.find(path) > tree.find(below)
			var was_over: bool = path.build_weight > below.build_weight or (path.build_weight == below.build_weight and is_later)
			var will_be_over: bool = path.weight > below.weight or (path.weight == below.weight and is_later)
			if not (was_over or will_be_over) or not area[path].intersects(area[below]):
				continue
			built.erase(path)
			# The record of a road from before the grid was changed cannot be used.
			if path.build_record.is_empty() or not LandscapeOps.record_components(landscape.data, path.build_record).is_empty():
				out.append(path)
				inside.append(path)
	return out


## Terrain cells that the road was built on or will be.
func _get_area(landscape: Landscape) -> Rect2i:
	var spacing: float = landscape.data.vertex_spacing
	var shape: Dictionary = get_shape(landscape, spacing)
	var out: Rect2i = LandscapeOps.record_rect(build_record)
	var points: PackedVector3Array = shape["points"]
	for i: int in points.size():
		var reach: float = shape["widths"][i] * 0.5 + shape["falloffs"][i] + spacing * 2.0
		var from: Vector2 = Vector2(points[i].x - reach, points[i].z - reach) / spacing
		out = _merged(out, Rect2i(Vector2i(from.floor()), Vector2i.ONE * (ceili(reach * 2.0 / spacing) + 1)))
	return out


## A copy of a path brings along the record of the original, whose road is not its.
func _is_own_record(landscape: Landscape) -> bool:
	if build_name == String(name):
		return true
	for other: LandscapeSpline in find_in(landscape):
		if other != self and other.build_record == build_record:
			return false
	return true


func _get_state() -> Dictionary:
	var points: PackedVector3Array = []
	var tilts: PackedFloat32Array = []
	for i: int in curve.point_count:
		points.append_array([curve.get_point_position(i), curve.get_point_in(i), curve.get_point_out(i)])
		tilts.append(curve.get_point_tilt(i))
	return {
		"points": points, "tilts": tilts, "widths": widths.duplicate(), "falloffs": falloffs.duplicate(),
		"raise": raise_ground, "lower": lower_ground,
		"layer": paint_layer, "strength": paint_strength, "round": round_corners, "weight": weight,
	}


func _set_state(value: Dictionary) -> void:
	round_corners = value["round"]
	widths = value["widths"].duplicate()
	falloffs = value["falloffs"].duplicate()
	raise_ground = value["raise"]
	lower_ground = value["lower"]
	paint_layer = value["layer"]
	paint_strength = value["strength"]
	weight = value.get("weight", weight)
	# Not a new curve: undo steps of Godot's own path editor point at this one.
	var points: PackedVector3Array = value["points"]
	var tilts: PackedFloat32Array = value["tilts"]
	curve.clear_points()
	for i: int in tilts.size():
		curve.add_point(points[i * 3], points[i * 3 + 1], points[i * 3 + 2])
		curve.set_point_tilt(i, tilts[i])
	update_gizmos()


func _value(values: PackedFloat32Array, index: int, fallback: float) -> float:
	return fallback if values.is_empty() else values[clampi(index, 0, values.size() - 1)]


## Godot's own path editor changes the points only.
func _fit() -> void:
	while widths.size() < curve.point_count:
		widths.append(_value(widths, widths.size(), DEFAULT_WIDTH))
	while falloffs.size() < curve.point_count:
		falloffs.append(_value(falloffs, falloffs.size(), DEFAULT_FALLOFF))
	widths.resize(curve.point_count)
	falloffs.resize(curve.point_count)


func _update_handles() -> void:
	var last: int = curve.point_count - 1
	for i: int in curve.point_count:
		var before: Vector3 = Vector3.ZERO
		var after: Vector3 = Vector3.ZERO
		if round_corners and i > 0 and i < last:
			var here: Vector3 = curve.get_point_position(i)
			var previous: Vector3 = curve.get_point_position(i - 1)
			var next: Vector3 = curve.get_point_position(i + 1)
			var along: Vector3 = (next - previous).normalized()
			before = -along * here.distance_to(previous) / 3.0
			after = along * here.distance_to(next) / 3.0
		curve.set_point_in(i, before)
		curve.set_point_out(i, after)

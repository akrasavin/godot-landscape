@tool
class_name LandscapeMeshPiece
extends Node3D
## A block of ground below a Landscape node that can take any shape: caves,
## overhangs, arches. It cuts its own hole into the terrain, stands exactly on the
## terrain's edges and wears the same material. While it is hidden or out of the scene
## the terrain below it is whole again.

## The piece has been put on the terrain, perhaps at another place than it was given.
signal fitted
## A height or size was not possible, because the piece would need too many points.
signal limited
signal material_replaced

const MIN_SCALE: float = 0.1
const MAX_SCALE: float = 10.0
## Terrain cells between a pasted piece and its neighbours.
const FREE_MARGIN: int = 2
## How far, and in what steps, a free place is looked for, in cells.
const FREE_REACH: int = 160
const FREE_STEP: int = 2
const FOLDER_SUFFIX: String = "_landscape"
const GROUP: StringName = &"landscape_mesh_pieces"
## In the editor, collision and click shapes wait until a piece has been still for this
## long. Making them takes longer than drawing the piece.
const SETTLE_TIME: float = 0.2
const MASK_ALL: int = LandscapeData.CHANNEL_HEIGHT | LandscapeData.CHANNEL_WEIGHT

@export var data: LandscapeMeshData:
	set(value):
		if data != null and data.changed.is_connected(_on_data_changed):
			data.changed.disconnect(_on_data_changed)
		data = value
		if data != null:
			data.changed.connect(_on_data_changed)
		_fit_needed = true

## How far the shape is above the ground, or below it. The ground around it stays.
## Moving the node up or down changes this.
@export_range(-64.0, 64.0, 0.01, "or_greater", "or_less", "suffix:m") var lift: float = 0.0:
	set(value):
		lift = value
		_fit_needed = true
## Where a road crosses the piece, the higher weight is on top. With equal ones it is
## the road.
@export_range(0.0, 10.0, 0.05, "or_greater") var weight: float = 0.5:
	set(value):
		weight = value
		_fit_needed = true
## Used for everything that is not plain ground, instead of the layers of the terrain.
@export var material: Material:
	set(value):
		if material != null and material.changed.is_connected(_on_own_material_changed):
			material.changed.disconnect(_on_own_material_changed)
		material = value
		if material != null:
			material.changed.connect(_on_own_material_changed)
		_own_look = null
		_mesh_needed = true
		material_replaced.emit()

## The node is in the middle of the block. False only in scenes from before that, where
## it was at the corner; those are corrected when they are opened.
@export_storage var is_centered: bool = false

var _landscape: Landscape
var _terrain: LandscapeData
## Terrain cells the piece needs. A turned one needs more than its own size.
var _cells: Rect2i
var _turn: float = 0.0
var _scale: float = 1.0
var _is_placed: bool = false
## The last height and size that worked.
var _good: Vector2 = Vector2(0.0, 1.0)
## Where the piece was put on the terrain.
var _placed: Transform3D
## Cells of the terrain that are open for this piece.
var _cut: Rect2i
var _body: StaticBody3D
var _shape: ConcavePolygonShape3D
var _holder: CollisionShape3D
var _instance: MeshInstance3D
var _mesh: ArrayMesh = ArrayMesh.new()
var _material: ShaderMaterial = ShaderMaterial.new()
## What wears the piece's own material. A node of its own, so that PS-Process converts it
## like any other mesh.
var _own_instance: MeshInstance3D
var _own_mesh: ArrayMesh = ArrayMesh.new()
var _own_look: Material
var _lighting: int = -1
var _fit_needed: bool = true
var _mesh_needed: bool = false
var _faces: PackedVector3Array = []
var _shape_needed: bool = false
## Seconds until the collision is made.
var _wait: float = 0.0
## While a brush is at work the collision waits for the end of the stroke.
var _is_sculpting: bool = false

## Terrain chunks that need new collision, by the id of their landscape. Collected, so
## that many pieces, or many steps of one, rebuild each chunk only once.
static var _chunks: Dictionary[int, Dictionary] = {}


func _init() -> void:
	set_notify_local_transform(true)


func _enter_tree() -> void:
	_landscape = get_parent() as Landscape
	if _landscape == null:
		return
	_own_data()
	add_to_group(GROUP)
	if Engine.is_editor_hint() and owner == null:
		_leave_other_scene.call_deferred() # Pasted: it gets its owner in a moment.
	if _instance == null:
		_create_nodes()
	_landscape.material_changed.connect(_on_material_changed)
	_watch_terrain()
	_fit_needed = true
	_update()
	_settle(false)


func _exit_tree() -> void:
	if not is_instance_valid(_landscape):
		return
	remove_from_group(GROUP)
	_landscape.material_changed.disconnect(_on_material_changed)
	_close()
	_flush_chunks.call_deferred(_landscape.get_instance_id())
	_update_fine_areas(self)
	_unwatch_terrain()
	_landscape = null


func _get_configuration_warnings() -> PackedStringArray:
	if not get_parent() is Landscape:
		return ["A mesh piece only works directly below a Landscape node. Drag it onto the Landscape in the scene tree."]
	if data == null or not data.is_valid():
		return ["This mesh piece has no shape. Make pieces with New Piece in the Mesh tab of the Landscape panel."]
	var out: PackedStringArray = []
	if _terrain != null and _terrain.is_valid() and not _can_fit():
		out.append("This mesh piece is too large for the point spacing of the terrain.")
	for node: Node in get_parent().get_children():
		var other: LandscapeMeshPiece = node as LandscapeMeshPiece
		if other != null and other != self and visible and other.visible and is_usable() and other.is_usable() and _cells.intersects(other.get_cells()):
			out.append("It overlaps %s, so the ground between them does not fit. Move one of them away." % other.name)
	return out


func _notification(what: int) -> void:
	if what == NOTIFICATION_EDITOR_PRE_SAVE and _landscape != null and data != null and owner != null:
		# Before the scene is written, or it would hold the whole block until the next save.
		if needs_file(""):
			save_data(owner.scene_file_path)
	# A piece always stands upright, and has one size for all directions.
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED and transform != _placed:
		_fit_needed = true
	if what == NOTIFICATION_VISIBILITY_CHANGED and _landscape != null and data != null and visible != _cut.has_area():
		_fit_needed = true


func _process(delta: float) -> void:
	if _landscape == null:
		return
	if _landscape.data != _terrain:
		_close()
		_unwatch_terrain()
		_watch_terrain()
		_fit_needed = true
	if _landscape.get_lighting() != _lighting:
		_on_material_changed()
	if _fit_needed or _mesh_needed:
		_update()
		_wait = SETTLE_TIME if Engine.is_editor_hint() else 0.0
	if _shape_needed and not _is_sculpting:
		_wait -= delta
		if _wait <= 0.0:
			_settle(true)


func get_landscape() -> Landscape:
	return _landscape


## Corner of the block, in vertices of the terrain.
func get_origin() -> Vector2i:
	return _cells.position


func get_cells() -> Rect2i:
	return _cells


## Where the block starts, in the landscape's space. It is never turned; positions in
## the data and in the mesh are relative to it.
func get_block_origin() -> Vector3:
	return Vector3(_cells.position.x * data.spacing, data.get_base_y(), _cells.position.y * data.spacing)


## From the space of the block to that of this node.
func get_block_transform() -> Transform3D:
	return _placed.affine_inverse() * Transform3D(Basis.IDENTITY, get_block_origin())


## The closest place beside this one that is free, for a copy that lies on its original.
## Vector2i.ZERO when it is free already or when there is no room.
func find_free_offset() -> Vector2i:
	if not is_usable():
		return Vector2i.ZERO
	var taken: Array[Rect2i] = []
	for node: Node in _landscape.get_children():
		var other: LandscapeMeshPiece = node as LandscapeMeshPiece
		if other != null and other != self and other.is_usable():
			taken.append(other.get_cells())
	if _is_free(_cells, taken):
		return Vector2i.ZERO
	# Square rings from the inside out; the corners of one are farther than its sides.
	var best: Vector2i = Vector2i.ZERO
	for reach: int in range(FREE_STEP, FREE_REACH, FREE_STEP):
		if best != Vector2i.ZERO and reach * reach >= best.length_squared():
			break
		for along: int in range(-reach, reach + 1, FREE_STEP):
			for offset: Vector2i in [Vector2i(reach, along), Vector2i(-reach, along), Vector2i(along, reach), Vector2i(along, -reach)]:
				if best != Vector2i.ZERO and offset.length_squared() >= best.length_squared():
					continue
				if _is_free(Rect2i(_cells.position + offset, _cells.size), taken):
					best = offset
	return best


func _is_free(cells: Rect2i, taken: Array[Rect2i]) -> bool:
	if not Rect2i(Vector2i.ZERO, _terrain.get_vertex_count() - Vector2i.ONE).encloses(cells):
		return false
	var wanted: Rect2i = cells.grow(FREE_MARGIN)
	return not taken.any(func(other: Rect2i) -> bool: return other.intersects(wanted))


## True for a file in the folder of a scene other than the one at home. After Save As
## and for copies of scenes: writing to it would change the other scene.
static func is_of_other_scene(path: String, home: String) -> bool:
	var folder: String = path.get_base_dir()
	if not folder.ends_with(FOLDER_SUFFIX) or folder == home.get_basename() + FOLDER_SUFFIX:
		return false
	var other: String = folder.trim_suffix(FOLDER_SUFFIX)
	return FileAccess.file_exists(other + ".tscn") or FileAccess.file_exists(other + ".scn")


## True when the data has no file yet, or that of another scene. Without a scene path
## only the first is checked.
func needs_file(scene_path: String) -> bool:
	var path: String = data.resource_path
	return path == "" or path.contains("::") or (scene_path != "" and is_of_other_scene(path, scene_path))


## Gives the data a file of its own next to the scene; inside it would be huge.
func save_data(scene_path: String) -> Error:
	var path: String = data.resource_path
	if needs_file(scene_path):
		if scene_path == "":
			return ERR_UNCONFIGURED
		var folder: String = scene_path.get_basename() + FOLDER_SUFFIX + "/"
		DirAccess.make_dir_recursive_absolute(folder)
		var number: int = 1
		while FileAccess.file_exists(folder + "piece_%d.res" % number):
			number += 1
		path = folder + "piece_%d.res" % number
	var error: Error = ResourceSaver.save(data, path, ResourceSaver.FLAG_COMPRESS)
	if error == OK:
		data.take_over_path(path)
		data.set_modified(false)
	return error


func is_usable() -> bool:
	return data != null and data.is_valid() and data.is_fitted() and _landscape != null


## Brings the hole, the mesh and the collision up to date now.
func refresh() -> void:
	_update()
	if not _is_sculpting:
		_settle(true)


## Everything that can be seen.
func _update() -> void:
	if data == null or not data.is_valid() or _terrain == null or not _terrain.is_valid():
		_fit_needed = false
		_mesh_needed = false
		return
	if _fit_needed:
		_fit_needed = false
		_fit()
	if _mesh_needed:
		_mesh_needed = false
		if data.is_fitted():
			_build_mesh()


## The collision of the piece and of the terrain around it, and what the editor needs.
func _settle(now: bool) -> void:
	if _shape_needed and _landscape != null:
		_shape_needed = false
		_shape.set_faces(_faces)
		_holder.disabled = not visible
		if Engine.is_editor_hint():
			update_gizmos()
			for node: Node in _landscape.get_children():
				if node is LandscapeMeshPiece:
					node.update_configuration_warnings()
	if now:
		_flush_chunks(_landscape.get_instance_id() if _landscape != null else 0)
	else:
		_flush_chunks.call_deferred(_landscape.get_instance_id())


static func _flush_chunks(landscape_id: int) -> void:
	if not _chunks.has(landscape_id):
		return
	var list: Array[Vector2i] = []
	list.assign(_chunks[landscape_id].keys())
	_chunks.erase(landscape_id)
	var landscape: Landscape = instance_from_id(landscape_id) as Landscape
	if landscape != null and landscape.is_inside_tree() and not list.is_empty():
		landscape.rebuild_collision(list)


## The triangles of the surface, for clicks in the editor.
func get_surface_faces() -> PackedVector3Array:
	return _faces


func begin_sculpting() -> void:
	_is_sculpting = true


func end_sculpting() -> void:
	_is_sculpting = false


## The surface under a ray in world space, like Landscape.raycast_terrain().
func raycast_piece(from: Vector3, direction: Vector3, max_distance: float) -> Dictionary:
	if not is_usable():
		return {"hit": false}
	var along: Vector3 = direction.normalized()
	var from_piece: Transform3D = _landscape.global_transform * Transform3D(Basis.IDENTITY, get_block_origin())
	var to_piece: Transform3D = from_piece.affine_inverse()
	var local_along: Vector3 = to_piece.basis * along
	var hit: Dictionary = data.raycast(to_piece * from, local_along, max_distance * local_along.length())
	if hit["hit"]:
		hit["local"] = hit["position"]
		hit["local_normal"] = hit["normal"]
		hit["position"] = from_piece * (hit["position"] as Vector3)
		hit["distance"] = from.distance_to(hit["position"])
		hit["normal"] = (from_piece.basis * (hit["normal"] as Vector3)).normalized()
	return hit


func _create_nodes() -> void:
	_instance = MeshInstance3D.new()
	_instance.mesh = _mesh
	_instance.material_override = _material
	# The shader draws the retro look itself; the converter must leave it alone.
	_instance.set_meta(&"ps_process_skip", true)
	add_child(_instance, false, Node.INTERNAL_MODE_BACK)
	_own_instance = MeshInstance3D.new()
	_own_instance.mesh = _own_mesh
	add_child(_own_instance, false, Node.INTERNAL_MODE_BACK)
	_body = StaticBody3D.new()
	_shape = ConcavePolygonShape3D.new()
	_holder = CollisionShape3D.new()
	_holder.shape = _shape
	_body.add_child(_holder)
	add_child(_body, false, Node.INTERNAL_MODE_BACK)


## A copy of a piece gets a block of its own: the data also holds the terrain under it.
func _own_data() -> void:
	if data == null:
		return
	_leave_other_scene()
	# In the editor two instances of one scene share their terrain and their pieces.
	var others: Array[Node] = get_parent().get_children() if Engine.is_editor_hint() else get_tree().get_nodes_in_group(GROUP)
	for node: Node in others:
		var other: LandscapeMeshPiece = node as LandscapeMeshPiece
		if other != null and other != self and other.data == data:
			data = data.duplicate() as LandscapeMeshData
			return


## A piece pasted from another scene, or in a copy of a scene file, may not write into
## the files of that scene.
func _leave_other_scene() -> void:
	if Engine.is_editor_hint() and data != null and owner != null and is_of_other_scene(data.resource_path, owner.scene_file_path):
		data = data.duplicate() as LandscapeMeshData


func _can_fit() -> bool:
	return is_equal_approx(data.spacing, _terrain.vertex_spacing) or data.can_resample(_terrain.vertex_spacing)


func _fit() -> void:
	var spacing: float = _terrain.vertex_spacing
	if not _can_fit():
		_close()
		_shape_needed = true # Shows the warning.
		return
	if not is_equal_approx(data.spacing, spacing):
		data.resample(spacing)
	var half: Vector2 = Vector2(data.footprint) * 0.5
	if not is_centered:
		is_centered = true
		position += Vector3(half.x, 0.0, half.y) * spacing
	if _is_placed and absf(position.y - _placed.origin.y) > 0.0005:
		lift += position.y - _placed.origin.y
	_is_placed = true
	_scale = _wanted_scale()
	var turn: float = transform.basis.orthonormalized().get_euler(EULER_ORDER_YXZ).y
	if absf(angle_difference(turn, _turn)) > 0.0001:
		_turn = turn if absf(turn) > 0.0001 else 0.0
	if not _place(half, spacing):
		lift = _good.x
		_scale = _good.y
		limited.emit()
		if not _place(half, spacing):
			lift = 0.0
			_scale = 1.0
			_place(half, spacing)
	_good = Vector2(lift, _scale)
	transform = _placed
	_fit_needed = false # Set again by the lines above.
	_instance.transform = get_block_transform()
	_own_instance.transform = _instance.transform
	_body.transform = _instance.transform
	_apply_material()
	_mesh_needed = true
	fitted.emit()


## The rings and handles of the editor can scale one direction alone: the one that has
## changed most counts.
func _wanted_scale() -> float:
	var given: Vector3 = transform.basis.get_scale().abs()
	var out: float = _scale
	for axis: int in 3:
		if absf(given[axis] / _scale - 1.0) > maxf(absf(out / _scale - 1.0), 0.001):
			out = given[axis]
	return clampf(out, MIN_SCALE, MAX_SCALE)


func _place(size: Vector2, spacing: float) -> bool:
	var half: Vector2 = size * _scale
	# Unturned, its points lie exactly on those of the terrain.
	var middle: Vector2 = (Vector2(position.x, position.z) / spacing - half).round() + half
	var wanted: Rect2i = data.get_cells(middle, _turn, _scale)
	var last: Vector2i = _terrain.get_vertex_count() - Vector2i.ONE - wanted.size
	middle += Vector2(wanted.position.clamp(Vector2i.ZERO, last.max(Vector2i.ZERO)) - wanted.position)
	var cells: Rect2i = data.get_cells(middle, _turn, _scale)
	var roads: Dictionary = _find_roads(cells)
	if not data.place(_terrain, middle, _turn, lift, _scale, roads.get("heights", PackedFloat32Array()), roads.get("weights", PackedByteArray()), roads.get("gap", PackedFloat32Array())):
		return false
	_cells = cells
	var wanted_cut: Rect2i = _cells if visible else Rect2i()
	if wanted_cut != _cut:
		_close()
		_cut = wanted_cut
		_set_holes(_cut, true)
		_update_fine_areas(null)
	_placed = Transform3D(Basis(Vector3.UP, _turn) * Basis.from_scale(Vector3.ONE * _scale), Vector3(middle.x * spacing, data.get_base_y() + lift, middle.y * spacing))
	return true


## The ground as it was without the roads here, and where roads lie over the piece.
func _find_roads(cells: Rect2i) -> Dictionary:
	var rect: Rect2i = Rect2i(cells.position, cells.size + Vector2i.ONE)
	var records: Array = []
	var gap: PackedFloat32Array = []
	var paths: Array[LandscapeSpline] = LandscapeSpline.find_built(_landscape)
	paths.reverse()
	for path: LandscapeSpline in paths:
		if LandscapeOps.record_rect(path.build_record).intersects(rect):
			records.append(path.build_record)
		if path.weight >= weight and (path.raise_ground or path.lower_ground):
			var shape: Dictionary = path.get_ground_shape(_landscape)
			gap = LandscapeOps.spline_gap(_terrain, cells, shape["points"], shape["widths"], shape["falloffs"], gap)
	var out: Dictionary = LandscapeOps.ground_before(_terrain, records, rect) if not records.is_empty() else {}
	if not gap.is_empty():
		out["gap"] = gap
	return out


## Puts the piece on the terrain again, in the next frame.
func request_fit() -> void:
	_fit_needed = true


## Closes the ground again, except below other pieces: a copy starts right on top of
## its original.
func _close() -> void:
	var cut: Rect2i = _cut
	_cut = Rect2i()
	if not cut.has_area() or _terrain == null:
		return
	_set_holes(cut, false)
	for node: Node in _landscape.get_children():
		var other: LandscapeMeshPiece = node as LandscapeMeshPiece
		if other != null and other != self and other._terrain == _terrain and other._cut.intersects(cut):
			_set_holes(other._cut.intersection(cut), true)
	for path: LandscapeSpline in LandscapeSpline.find_in(_landscape):
		if path is LandscapeTunnel:
			(path as LandscapeTunnel).open_mouths()


func _update_fine_areas(without: LandscapeMeshPiece) -> void:
	if _terrain != null and _landscape.data == _terrain:
		share_fine_areas(_landscape, without)


## Around open ground the terrain keeps its full detail at any distance.
static func share_fine_areas(landscape: Landscape, without: Node) -> void:
	var areas: Array[Rect2i] = []
	for path: LandscapeSpline in LandscapeSpline.find_in(landscape):
		if path is LandscapeTunnel and path != without:
			areas.append_array((path as LandscapeTunnel).get_mouth_areas())
	for node: Node in landscape.get_children():
		var piece: LandscapeMeshPiece = node as LandscapeMeshPiece
		if piece != null and piece != without and piece._cut.has_area():
			areas.append(piece._cut)
	landscape.set_fine_areas(areas)


func _set_holes(cells: Rect2i, open: bool) -> void:
	if cells.has_area() and _terrain.set_cut(cells, open, data != null and data.resource_path != ""):
		var chunks: Dictionary = _chunks.get_or_add(_landscape.get_instance_id(), {})
		for chunk: Vector2i in _terrain.components_in_rect(cells):
			chunks[chunk] = true
		_shape_needed = true


func _build_mesh() -> void:
	var arrays: Array = data.build_arrays()
	_mesh.clear_surfaces()
	_own_mesh.clear_surfaces()
	if arrays.is_empty():
		return
	_faces = LandscapeMeshData.get_faces(arrays)
	arrays.resize(Mesh.ARRAY_MAX)
	var format: int = Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT | Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
	if material != null:
		var parts: Array = LandscapeMeshData.split_arrays(arrays)
		arrays = parts[0]
		if not (parts[1] as Array).is_empty():
			_own_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, parts[1])
			_own_mesh.surface_set_material(0, _get_own_look())
	if not arrays.is_empty():
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, format)
	_shape_needed = true


## The surface has no unwrapped texture coordinates, so textures are projected from
## three sides. The material itself is not changed.
func _get_own_look() -> Material:
	if _own_look == null:
		_own_look = material
		var plain: BaseMaterial3D = material as BaseMaterial3D
		if plain != null and not plain.uv1_triplanar:
			_own_look = plain.duplicate() as Material
			(_own_look as BaseMaterial3D).uv1_triplanar = true
	return _own_look


func _on_own_material_changed() -> void:
	_own_look = null
	_mesh_needed = true


func _apply_material() -> void:
	_body.collision_layer = _landscape.collision_layer
	_body.collision_mask = _landscape.collision_mask
	_lighting = _landscape.get_lighting()
	var look: LandscapeMaterial = _landscape.material if _landscape.material != null else LandscapeMaterial.new()
	_material.shader = look.get_shader(_lighting, true)
	look.apply_to(_material.get_rid())
	if is_usable():
		_material.set_shader_parameter(&"piece_origin", get_block_origin())


func _watch_terrain() -> void:
	_terrain = _landscape.data
	if _terrain != null:
		_terrain.region_changed.connect(_on_region_changed)
		_terrain.changed.connect(_on_terrain_replaced)


func _unwatch_terrain() -> void:
	if _terrain != null:
		_terrain.region_changed.disconnect(_on_region_changed)
		_terrain.changed.disconnect(_on_terrain_replaced)
	_terrain = null


func _on_region_changed(rect: Rect2i, channels: int) -> void:
	# One vertex further, because the slope at the edge depends on it.
	if channels & MASK_ALL and rect.grow(2).intersects(_cells):
		_fit_needed = true


func _on_terrain_replaced() -> void:
	_terrain.set_cut(_cut, false)
	_cut = Rect2i()
	_fit_needed = true


func _on_material_changed() -> void:
	if _instance != null and _landscape != null:
		_apply_material()


func _on_data_changed() -> void:
	_mesh_needed = true
	if not data.is_fitted():
		_fit_needed = true

@tool
@icon("res://addons/landscape/landscape_spline.svg")
class_name LandscapeSurfacePath
extends LandscapeSpline
## Base of the paths that show a mesh of their own, like the water of a river. The mesh
## is made from the path and the terrain, also in the game, and never saved.

## In the editor the mesh follows changes at most this often, in seconds.
const UPDATE_TIME: float = 0.1

## Replaces the look that the path has by itself.
@export var material: Material:
	set(value):
		material = value
		request_surface()

var _mesh: ArrayMesh = ArrayMesh.new()
var _instance: MeshInstance3D
var _watched: Landscape
var _terrain: LandscapeData
var _is_outdated: bool = false
var _wait: float = 0.0


func _enter_tree() -> void:
	super()
	_watched = get_landscape()
	if _watched == null:
		return
	if _instance == null:
		_instance = MeshInstance3D.new()
		_instance.mesh = _mesh
		add_child(_instance, false, Node.INTERNAL_MODE_BACK)
	_watched.material_changed.connect(request_surface)
	_watch_terrain()
	# At once: in the game nothing may fall through a tunnel in the first frame.
	update_surface()


func _exit_tree() -> void:
	super()
	if is_instance_valid(_watched):
		_watched.material_changed.disconnect(request_surface)
	_unwatch_terrain()
	_watched = null


func _process(delta: float) -> void:
	if _watched == null:
		return
	if _watched.data != _terrain:
		_unwatch_terrain()
		_watch_terrain()
		request_surface()
	_wait -= delta
	if _is_outdated and _wait <= 0.0:
		update_surface()
		_wait = UPDATE_TIME if Engine.is_editor_hint() else 0.0


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		request_surface()


func get_surface() -> ArrayMesh:
	return _mesh


## Makes the mesh again soon.
func request_surface() -> void:
	_is_outdated = true


## Makes the mesh again now.
func update_surface() -> void:
	_is_outdated = false
	_mesh.clear_surfaces()
	if _watched != null and _terrain != null and _terrain.is_valid():
		_make_surface()


func _make_surface() -> void:
	pass


## Where changes of the terrain matter, in vertices.
func _get_watched_area() -> Rect2i:
	return _get_area(_watched)


func _watch_terrain() -> void:
	_terrain = _watched.data
	if _terrain != null:
		_terrain.region_changed.connect(_on_region_changed)
		_terrain.changed.connect(request_surface)


func _unwatch_terrain() -> void:
	if _terrain != null:
		_terrain.region_changed.disconnect(_on_region_changed)
		_terrain.changed.disconnect(request_surface)
	_terrain = null


func _on_region_changed(rect: Rect2i, channels: int) -> void:
	if not _is_outdated and channels & LandscapeData.CHANNEL_HEIGHT and rect.grow(1).intersects(_get_watched_area()):
		request_surface()


## The material of a terrain layer for a mesh whose UVs are in metres.
static func _make_layer_material(layer: LandscapeLayer) -> StandardMaterial3D:
	var out: StandardMaterial3D = StandardMaterial3D.new()
	out.roughness = 0.95
	if layer == null:
		out.albedo_color = Color(0.42, 0.41, 0.39)
		return out
	out.albedo_color = layer.tint
	out.albedo_texture = layer.albedo_height
	out.roughness = layer.roughness
	if layer.normal_roughness != null and layer.normal_is_standard:
		out.normal_enabled = true
		out.normal_texture = layer.normal_roughness
	out.uv1_scale = Vector3.ONE / maxf(layer.tile_size, 0.01)
	return out

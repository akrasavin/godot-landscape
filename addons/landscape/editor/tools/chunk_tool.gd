@tool
class_name LandscapeChunkTool
extends LandscapeTool
## Adds or removes whole chunks of the terrain. It works on the grid and has no brush.

## Returned when the ray meets no chunk.
const NONE: Vector2i = Vector2i(-1000000, -1000000)

var adding: bool


func _init(adds: bool) -> void:
	adding = adds


func get_id() -> StringName:
	return &"add_chunks" if adding else &"remove_chunks"


func get_mode() -> String:
	return "Manage"


func get_title() -> String:
	return "Add Chunks" if adding else "Remove Chunks"


func get_description() -> String:
	if adding:
		return "Click or drag next to the terrain to add ground there. Hold Ctrl to remove."
	return "Click or drag over chunks to remove them. Hold Ctrl to add. A chunk that is added back keeps its old shape."


func uses_brush() -> bool:
	return false


## Finds the chunk under a world-space ray. Missing chunks are looked for at the
## height of the ground next to them.
static func pick(landscape: Landscape, from: Vector3, direction: Vector3, distance: float, find_missing: bool) -> Vector2i:
	var data: LandscapeData = landscape.data
	var hit: Dictionary = landscape.raycast_terrain(from, direction, distance, true)
	if not find_missing:
		return _chunk_at(data, landscape.to_local(hit["position"])) if hit["hit"] else NONE
	var start: Vector3 = landscape.to_local(from)
	var ray: Vector3 = landscape.global_basis.inverse() * direction
	var point: Vector3 = Vector3.ZERO
	var height: float = 0.0
	# The height depends on the place and the place on the height.
	for i: int in 4:
		var along: float = (height - start.y) / ray.y if not is_zero_approx(ray.y) else -1.0
		if along <= 0.0:
			return NONE
		point = start + ray * along
		height = data.clamped_height(Vector2(point.x, point.z))
	if hit["hit"] and from.distance_to(hit["position"]) < from.distance_to(landscape.to_global(point)):
		return _chunk_at(data, landscape.to_local(hit["position"]))
	return _chunk_at(data, point)


static func _chunk_at(data: LandscapeData, local: Vector3) -> Vector2i:
	var side: float = data.component_quads * data.vertex_spacing
	return Vector2i(floori(local.x / side), floori(local.z / side))

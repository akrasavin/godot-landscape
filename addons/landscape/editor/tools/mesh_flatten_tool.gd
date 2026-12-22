@tool
class_name LandscapeMeshFlattenTool
extends LandscapeMeshTool
## Pulls the surface to the plane where the stroke began.


func get_id() -> StringName:
	return &"mesh_flatten"


func get_title() -> String:
	return "Flatten"


func get_description() -> String:
	return "Press down a flat face: floors, walls or ceilings. The place you start at sets the plane."


var _normal: Vector3
var _point: Vector3


func _start(hit: Dictionary) -> void:
	_normal = hit["local_normal"]
	_point = hit["local"]


func _dab(data: LandscapeMeshData, hit: Dictionary, brush: LandscapeBrush, delta: float) -> bool:
	return data.flatten(hit["local"], _normal, _point, brush.radius, brush.falloff, minf(brush.strength * 15.0 * delta, 1.0))

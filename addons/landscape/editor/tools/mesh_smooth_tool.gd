@tool
class_name LandscapeMeshSmoothTool
extends LandscapeMeshTool
## Evens out the surface of a mesh piece.


func get_id() -> StringName:
	return &"mesh_smooth"


func get_title() -> String:
	return "Smooth"


func get_description() -> String:
	return "Even out bumps and sharp edges of a mesh piece."


func _dab(data: LandscapeMeshData, hit: Dictionary, brush: LandscapeBrush, delta: float) -> bool:
	return data.smooth(hit["local"], brush.radius, brush.falloff, minf(brush.strength * 30.0 * delta, 1.0))

@tool
class_name LandscapeMeshSculptTool
extends LandscapeMeshTool
## Adds or digs ground, also on walls and ceilings.

## Brush sizes per second at full strength.
const SPEED: float = 2.0


func get_id() -> StringName:
	return &"mesh_sculpt"


func get_title() -> String:
	return "Sculpt"


func get_description() -> String:
	return "Add ground on a mesh piece, in the direction its surface faces. Hold Ctrl to dig."


func _dab(data: LandscapeMeshData, hit: Dictionary, brush: LandscapeBrush, delta: float) -> bool:
	var amount: float = brush.strength * brush.radius * SPEED * delta
	return data.sculpt(hit["local"], brush.radius, brush.falloff, -amount if brush.invert else amount)

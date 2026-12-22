@tool
class_name LandscapeSculptTool
extends LandscapeTool
## Raises the ground; Ctrl lowers it.


func get_id() -> StringName:
	return &"sculpt"


func get_title() -> String:
	return "Sculpt"


func get_description() -> String:
	return "Raise the ground. Hold Ctrl to lower it."


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.sculpt(data, center, brush, delta)

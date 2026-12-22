@tool
class_name LandscapeHoleTool
extends LandscapeTool
## Opens holes, for example for cave entrances and cellars.


func get_id() -> StringName:
	return &"hole"


func get_title() -> String:
	return "Holes"


func get_description() -> String:
	return "Cut holes that can be seen and walked through. Hold Ctrl to close them."


func is_soft() -> bool:
	return false


func get_affected_rect(data: LandscapeData, center: Vector2, brush: LandscapeBrush) -> Rect2i:
	return LandscapeOps.hole_rect(data, center, brush)


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, _delta: float) -> Rect2i:
	return LandscapeOps.paint_hole(data, center, brush, not brush.invert)

@tool
class_name LandscapeErosionTool
extends LandscapeTool
## Lets steep ground slide down.

## Steepest slope that holds, in degrees.
var talus: float = 35.0


func get_id() -> StringName:
	return &"erosion"


func get_title() -> String:
	return "Erosion"


func get_description() -> String:
	return "Let steep ground slide down and pile up below, like loose soil."


func get_option_names() -> Array[StringName]:
	return [&"talus"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Slope that holds", self, &"talus", 0.0, 80.0, 1.0, changed, "Only steeper ground slides.", "°")


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.erode_thermal(data, center, brush, delta, talus)

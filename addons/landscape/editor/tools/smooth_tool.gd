@tool
class_name LandscapeSmoothTool
extends LandscapeTool
## Evens out bumps. Any other tool turns into this one while Shift is held.

## How many vertices to each side are averaged.
var kernel: int = 4


func get_id() -> StringName:
	return &"smooth"


func get_title() -> String:
	return "Smooth"


func get_description() -> String:
	return "Even out bumps. Hold Shift with any tool to smooth for a moment."


func get_option_names() -> Array[StringName]:
	return [&"kernel"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Filter size", self, &"kernel", 1.0, 16.0, 1.0, changed, "Larger values smooth out wider bumps.")


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.smooth(data, center, brush, delta, kernel)

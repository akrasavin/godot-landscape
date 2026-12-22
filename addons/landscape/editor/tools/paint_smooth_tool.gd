@tool
class_name LandscapePaintSmoothTool
extends LandscapePaintBaseTool
## Softens the borders of the selected layer.

## How many vertices to each side are averaged.
var kernel: int = 4


func get_id() -> StringName:
	return &"paint_smooth"


func get_title() -> String:
	return "Blend Edges"


func get_description() -> String:
	return "Soften the borders of the selected layer. Hold Shift with any paint tool to do this for a moment."


func get_option_names() -> Array[StringName]:
	return [&"kernel"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Softness", self, &"kernel", 1.0, 16.0, 1.0, changed, "Larger values make wider, softer borders.")


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.smooth_weight(data, center, brush, delta, layer, kernel)

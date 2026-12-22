@tool
class_name LandscapePaintTool
extends LandscapePaintBaseTool
## Paints the selected layer; Ctrl erases it.


## How much of the ground the layer may cover; lower values let others show through.
var max_coverage: float = 1.0


func get_id() -> StringName:
	return &"paint"


func get_title() -> String:
	return "Paint"


func get_description() -> String:
	return "Paint the selected layer. Hold Ctrl to erase it."


func get_option_names() -> Array[StringName]:
	return [&"max_coverage"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Maximum coverage", self, &"max_coverage", 0.05, 1.0, 0.01, changed, "Painting stops at this amount, so the layers below still show through.")


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.paint_weight(data, center, brush, delta, layer, max_coverage)

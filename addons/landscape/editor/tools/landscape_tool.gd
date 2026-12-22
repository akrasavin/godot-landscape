@tool
class_name LandscapeTool
extends RefCounted
## Base of the brush tools shown in the Landscape dock.


## Stable name, used to store the tool's settings.
func get_id() -> StringName:
	return &""


## Tab of the dock the tool belongs to.
func get_mode() -> String:
	return "Sculpt"


func get_title() -> String:
	return ""


func get_description() -> String:
	return ""


## Properties of this tool that are remembered between editor sessions.
func get_option_names() -> Array[StringName]:
	return []


## Adds controls for the tool's own options.
func build_options(_container: Control, _changed: Callable) -> void:
	pass


## False for tools that are not painted on with a brush.
func uses_brush() -> bool:
	return true


## False when the brush has a hard edge and works at once, so it only has a size.
func is_soft() -> bool:
	return true


## False for plain round brushes, without a falloff shape or an image.
func uses_alpha() -> bool:
	return true


## Vertices one dab can change; the undo step keeps a copy of them.
func get_affected_rect(data: LandscapeData, center: Vector2, brush: LandscapeBrush) -> Rect2i:
	return LandscapeOps.brush_rect(data, center, brush)


## False for tools that leave the shape alone, so collision is not rebuilt.
func changes_shape() -> bool:
	return true


func on_stroke_begin(_landscape: Landscape, _hit_local: Vector3) -> void:
	pass


## Applies one dab and returns the changed vertices.
func apply(_data: LandscapeData, _center: Vector2, _brush: LandscapeBrush, _delta: float) -> Rect2i:
	return Rect2i()

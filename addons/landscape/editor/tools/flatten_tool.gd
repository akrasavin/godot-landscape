@tool
class_name LandscapeFlattenTool
extends LandscapeTool
## Pulls the ground to one height, or to the slope under the first click.

var mode: int = LandscapeOps.FLATTEN_BOTH
## Use the height under the first click instead of target_height.
var pick_on_click: bool = true
var target_height: float = 0.0
## Follow the slope under the first click instead of a level plane.
var use_slope: bool = false

var _anchor: Vector3
var _normal: Vector3 = Vector3.UP


func get_id() -> StringName:
	return &"flatten"


func get_title() -> String:
	return "Flatten"


func get_description() -> String:
	return "Pull the ground to the height where the stroke starts."


func get_option_names() -> Array[StringName]:
	return [&"mode", &"pick_on_click", &"target_height", &"use_slope"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_choice(container, "Mode", self, &"mode", ["Raise and lower", "Raise only", "Lower only"], changed)
	LandscapeUI.add_check(container, "Height from first click", self, &"pick_on_click", changed)
	LandscapeUI.add_slider(container, "Target height", self, &"target_height", -500.0, 500.0, 0.01, changed, "Used when the height is not taken from the click.", "m", true)
	LandscapeUI.add_check(container, "Follow slope", self, &"use_slope", changed)


func on_stroke_begin(landscape: Landscape, hit_local: Vector3) -> void:
	_anchor = hit_local if pick_on_click else Vector3(hit_local.x, target_height, hit_local.z)
	_normal = landscape.data.sample_normal(Vector2(hit_local.x, hit_local.z)) if use_slope else Vector3.UP


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.flatten(data, center, brush, delta, _anchor, mode, _normal)

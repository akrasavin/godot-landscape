@tool
class_name LandscapeRiverTool
extends LandscapePathTool
## Draws rivers: like paths, with a bed below the points and water in it.

const DEPTH_HINT: String = "How deep the bed is dug below the points."
const LEVEL_HINT: String = "How far the water stays below the points. At the depth or more, the river is dry."
const DOWNHILL_HINT: String = "The water never runs uphill: the bed is dug deeper where the ground rises. The river flows from its higher end to its lower one."
const SPEED_HINT: String = "How fast the water moves. This only changes its look."

var depth: float:
	get:
		return _river().depth
	set(value):
		_change(func(river: LandscapeRiver) -> void: river.depth = value)
var water_level: float:
	get:
		return _river().water_level
	set(value):
		_change(func(river: LandscapeRiver) -> void: river.water_level = value)
var flow_downhill: bool:
	get:
		return _river().flow_downhill
	set(value):
		_change(func(river: LandscapeRiver) -> void: river.flow_downhill = value)
var flow_speed: float:
	get:
		return _river().flow_speed
	set(value):
		_change(func(river: LandscapeRiver) -> void: river.flow_speed = value)
var water_color: Color:
	get:
		return _river().water_color
	set(value):
		_change(func(river: LandscapeRiver) -> void: river.water_color = value)
var material: Material:
	get:
		return _river().material
	set(value):
		_change(func(river: LandscapeRiver) -> void: river.material = value)


func get_id() -> StringName:
	return &"river"


func get_title() -> String:
	return "River"


func handles(path: LandscapeSpline) -> bool:
	return path is LandscapeRiver


func _new_path() -> LandscapeSpline:
	return LandscapeRiver.new()


func _noun() -> String:
	return "river"


func _river() -> LandscapeRiver:
	return get_path_node() as LandscapeRiver


func _add_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Depth", self, &"depth", 0.1, 20.0, 0.05, changed, DEPTH_HINT, "m")
	LandscapeUI.add_slider(container, "Water level", self, &"water_level", 0.0, 20.0, 0.05, changed, LEVEL_HINT, "m below")
	LandscapeUI.add_check(container, "Flow downhill", self, &"flow_downhill", changed, DOWNHILL_HINT)
	LandscapeUI.add_slider(container, "Flow speed", self, &"flow_speed", 0.0, 10.0, 0.05, changed, SPEED_HINT, "m/s")
	LandscapeUI.add_color(container, "Water color", self, &"water_color", changed, "The alpha value is how hard it is to see the bed.")
	LandscapeUI.add_resource(container, "Water material", self, &"material", "BaseMaterial3D,ShaderMaterial", changed, "Your own material instead of the built-in water. UVs are metres across and downstream.")

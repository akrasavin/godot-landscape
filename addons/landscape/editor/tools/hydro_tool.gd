@tool
class_name LandscapeHydroTool
extends LandscapeTool
## Rain that washes channels into slopes.

const MAX_DROPLETS: float = 20000.0

## Drops per point of the terrain and second.
var rain: float = 1.0
var carving: float = 1.0
var flow_length: int = 64

var _dabs: int = 0


func get_id() -> StringName:
	return &"hydro"


func get_title() -> String:
	return "Hydro Erosion"


func get_description() -> String:
	return "Let rain wash channels into slopes and carry the soil down."


func get_option_names() -> Array[StringName]:
	return [&"rain", &"carving", &"flow_length"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Rain", self, &"rain", 0.1, 5.0, 0.1, changed, "More rain spreads the wear more evenly.")
	LandscapeUI.add_slider(container, "Carving", self, &"carving", 0.1, 4.0, 0.1, changed, "How much soil the water can carry.")
	LandscapeUI.add_slider(container, "Flow length", self, &"flow_length", 8.0, 256.0, 1.0, changed, "How far a drop runs, in points of the terrain.")


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	_dabs += 1
	var points: float = PI * pow(brush.radius / data.vertex_spacing, 2.0)
	return LandscapeOps.erode_hydraulic(data, center, brush, delta, {
		"seed": _dabs,
		"droplets": minf(rain * points, MAX_DROPLETS),
		"capacity": carving,
		"max_steps": flow_length,
	})

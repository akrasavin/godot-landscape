@tool
class_name LandscapeMeshNoiseTool
extends LandscapeMeshTool
## Adds a fixed rocky pattern to the surface.


func get_id() -> StringName:
	return &"mesh_noise"


func get_title() -> String:
	return "Roughen"


func get_description() -> String:
	return "Break up smooth faces into rock. Hold Ctrl for the opposite pattern."


var bump_size: float = 2.0


func get_option_names() -> Array[StringName]:
	return [&"bump_size"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Bump size", self, &"bump_size", 0.5, 16.0, 0.1, changed, "Width of the bumps.", "m")


func _dab(data: LandscapeMeshData, hit: Dictionary, brush: LandscapeBrush, delta: float) -> bool:
	var amount: float = brush.strength * bump_size * 2.0 * delta
	return data.roughen(hit["local"], brush.radius, brush.falloff, -amount if brush.invert else amount, bump_size, 7)

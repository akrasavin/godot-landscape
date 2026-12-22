@tool
class_name LandscapeNoiseTool
extends LandscapeTool
## Makes the ground uneven.

var bump_size: float = 12.0
var bump_height: float = 6.0
var noise_seed: int = 0


func get_id() -> StringName:
	return &"noise"


func get_title() -> String:
	return "Noise"


func get_description() -> String:
	return "Make the ground uneven. The longer you paint, the higher the bumps."


func get_option_names() -> Array[StringName]:
	return [&"bump_size", &"bump_height", &"noise_seed"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Bump size", self, &"bump_size", 0.5, 256.0, 0.1, changed, "Distance from one bump to the next.", "m", false, true)
	LandscapeUI.add_slider(container, "Bump height", self, &"bump_height", 0.1, 50.0, 0.1, changed, "Growth in one second at full strength.", "m", false, true)
	LandscapeUI.add_slider(container, "Seed", self, &"noise_seed", 0.0, 999.0, 1.0, changed, "Another number gives another pattern.")


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.noise(data, center, brush, delta, noise_seed, bump_size, bump_height)

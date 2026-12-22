@tool
class_name LandscapePaintNoiseTool
extends LandscapePaintBaseTool
## Paints the selected layer in natural-looking patches.

var patch_size: float = 12.0
var noise_seed: int = 0


func get_id() -> StringName:
	return &"paint_noise"


func get_title() -> String:
	return "Patches"


func get_description() -> String:
	return "Scatter the selected layer in random patches."


func get_option_names() -> Array[StringName]:
	return [&"patch_size", &"noise_seed"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_slider(container, "Patch size", self, &"patch_size", 0.5, 128.0, 0.1, changed, "", "m", false, true)
	LandscapeUI.add_slider(container, "Seed", self, &"noise_seed", 0.0, 999.0, 1.0, changed, "Another number gives another pattern.")


func apply(data: LandscapeData, center: Vector2, brush: LandscapeBrush, delta: float) -> Rect2i:
	return LandscapeOps.noise_weight(data, center, brush, delta, layer, noise_seed, patch_size)

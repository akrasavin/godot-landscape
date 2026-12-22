@tool
class_name LandscapeMeshPaintTool
extends LandscapeMeshTool
## Paints a layer of the landscape on a mesh piece.


func get_id() -> StringName:
	return &"mesh_paint"


func get_title() -> String:
	return "Paint"


func get_description() -> String:
	return "Paint a layer on a mesh piece. Hold Ctrl to bring back the paint of the ground."


var layer: int = 1
## Set by the plugin, to list its layers.
var landscape: Landscape


func get_option_names() -> Array[StringName]:
	return [&"layer"]


func build_options(container: Control, changed: Callable) -> void:
	var names: Array[String] = LandscapeUI.layer_names(landscape)
	if names.is_empty():
		var note: Label = Label.new()
		note.text = "Add a layer in the Paint tab first."
		container.add_child(note)
		return
	layer = mini(layer, names.size() - 1)
	LandscapeUI.add_choice(container, "Layer", self, &"layer", names, changed)


func changes_shape() -> bool:
	return false


func _dab(data: LandscapeMeshData, hit: Dictionary, brush: LandscapeBrush, delta: float) -> bool:
	var amount: float = minf(brush.strength * 12.0 * delta, 1.0)
	return data.paint_layer(hit["local"], brush.radius, brush.falloff, amount, -1 if brush.invert else layer)

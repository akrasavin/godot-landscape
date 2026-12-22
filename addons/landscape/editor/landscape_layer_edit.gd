@tool
class_name LandscapeLayerEdit
extends RefCounted
## Undoable changes to the list of paint layers. Moving or removing a layer also
## rearranges what has been painted.

const MAX_LAYERS: int = 8


static func add(landscape: Landscape, layer: LandscapeLayer, undo_redo: Object) -> void:
	var step: LandscapeUndoStep = LandscapeUndoStep.new(landscape, false)
	if landscape.material == null:
		var material: LandscapeMaterial = LandscapeMaterial.new()
		material.layers = [layer]
		step.set_property(landscape, &"material", material)
	elif landscape.material.layers.size() < MAX_LAYERS:
		var layers: Array[LandscapeLayer] = landscape.material.layers.duplicate()
		layers.append(layer)
		step.set_property(landscape.material, &"layers", layers)
	else:
		return
	step.commit(undo_redo, "Landscape: Add Layer")


static func remove(landscape: Landscape, index: int, undo_redo: Object) -> void:
	var order: PackedInt32Array = PackedInt32Array(range(landscape.material.layers.size()))
	order.remove_at(index)
	_rearrange(landscape, order, undo_redo, "Landscape: Remove Layer")


static func move(landscape: Landscape, from: int, to: int, undo_redo: Object) -> void:
	if from == to:
		return
	var order: PackedInt32Array = PackedInt32Array(range(landscape.material.layers.size()))
	order.remove_at(from)
	order.insert(to, from)
	_rearrange(landscape, order, undo_redo, "Landscape: Move Layer")


static func _rearrange(landscape: Landscape, order: PackedInt32Array, undo_redo: Object, title: String) -> void:
	var step: LandscapeUndoStep = LandscapeUndoStep.new(landscape, false)
	step.capture(Rect2i(Vector2i.ZERO, landscape.data.get_vertex_count()))
	var layers: Array[LandscapeLayer] = []
	for index: int in order:
		layers.append(landscape.material.layers[index])
	landscape.data.remap_layers(order)
	for path: LandscapeSpline in LandscapeSpline.find_in(landscape):
		for property: StringName in path.get_layer_properties():
			var old: int = path.get(property)
			var layer: int = order.find(old) if old >= 0 else -1
			if layer != old:
				step.set_property(path, property, layer)
	step.set_property(landscape.material, &"layers", layers)
	step.commit(undo_redo, title)

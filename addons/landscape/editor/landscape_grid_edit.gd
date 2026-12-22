@tool
class_name LandscapeGridEdit
extends RefCounted
## Changes of the whole terrain, each one undo step.


## Fewest chunks that give every pixel of a heightmap its own point.
static func fit_components(size: Vector2i, quads: int) -> Vector2i:
	return Vector2i(maxi(ceili((size.x - 1) / float(quads)), 1), maxi(ceili((size.y - 1) / float(quads)), 1))


## Returns an error text, empty when it worked.
static func resample(landscape: Landscape, quads: int, spacing: float, undo_redo: Object) -> String:
	for node: Node in landscape.get_children():
		var piece: LandscapeMeshPiece = node as LandscapeMeshPiece
		if piece != null and piece.is_usable() and not piece.data.can_resample(spacing):
			return "%s is too large for that point spacing. Use a wider spacing, or delete the piece first." % piece.name
	var step: LandscapeGridStep = LandscapeGridStep.new(landscape)
	landscape.data.resample(quads, spacing)
	step.commit(undo_redo, "Landscape: Change Resolution")
	return ""


static func set_heights(landscape: Landscape, image: Image, undo_redo: Object) -> void:
	var step: LandscapeGridStep = LandscapeGridStep.new(landscape)
	landscape.data.set_heights_image(image)
	# Collision normally follows single chunks; here all of them have changed.
	landscape.data.emit_changed()
	step.commit(undo_redo, "Landscape: Import Heightmap")


## Returns an error text, empty when it worked.
static func import_weights(landscape: Landscape, layer: int, path: String, undo_redo: Object) -> String:
	var step: LandscapeGridStep = LandscapeGridStep.new(landscape)
	var error: String = LandscapeIO.import_weights(landscape.data, layer, path)
	if error == "":
		step.commit(undo_redo, "Landscape: Import Layer Map")
	return error

@tool
class_name LandscapeFinder
extends RefCounted
## Finds the terrain to work on while none is selected.


## The landscape of a scene, or null when it has none or several. Landscapes inside
## instanced scenes only count when their children are editable there.
static func find_only(scene: Node) -> Landscape:
	if scene == null:
		return null
	var found: Landscape = scene as Landscape
	for node: Node in scene.find_children("*", "Landscape", true, false):
		if not _is_editable(scene, node):
			continue
		if found != null:
			return null
		found = node as Landscape
	return found


static func _is_editable(scene: Node, node: Node) -> bool:
	var owner: Node = node.owner
	while owner != null and owner != scene:
		if not scene.is_editable_instance(owner):
			return false
		owner = owner.owner
	return owner == scene

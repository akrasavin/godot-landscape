@tool
class_name LandscapeUndoStep
extends RefCounted
## One undoable landscape edit: exact copies of the touched components from
## before and after it.

## The step was undone or done again.
signal replayed

var _data: LandscapeData
var _landscape: WeakRef
var _changes_shape: bool
var _before: Dictionary[Vector2i, PackedByteArray] = {}
var _after: Dictionary[Vector2i, PackedByteArray] = {}

## Property changes that belong to the same step: object, name, before, after.
var _properties: Array[Array] = []
## Nodes that this step adds or removes: node, parent, owner, index, added, and the
## owners of everything below them.
var _nodes: Array[Array] = []


func _init(landscape: Landscape, changes_shape: bool = true) -> void:
	_changes_shape = changes_shape
	_data = landscape.data
	_landscape = weakref(landscape)


## Call before every write, with the area that is about to change.
func capture(rect: Rect2i) -> void:
	for component: Vector2i in _data.components_in_rect(rect):
		if not _before.has(component):
			_before[component] = _data.snapshot(_data.component_rect(component))


func capture_components(components: Array[Vector2i]) -> void:
	for component: Vector2i in components:
		if not _before.has(component):
			_before[component] = _data.snapshot(_data.component_rect(component))


## Registers a node that has just been added to the scene.
func note_added(node: Node) -> void:
	_nodes.append([node, node.get_parent(), node.owner, node.get_index(), true, {}])


func remove_node(node: Node) -> void:
	_nodes.append([node, node.get_parent(), node.owner, node.get_index(), false, {}])
	_take_out(_nodes.back())


## Sets a property as part of this step.
func set_property(object: Object, property: StringName, value: Variant) -> void:
	_properties.append([object, property, object.get(property), value])
	object.set(property, value)


## Registers the edit, which has already been applied. Takes the editor's undo
## manager or a plain UndoRedo; null only updates the collision.
func commit(undo_redo: Object, action_name: String) -> void:
	for component: Vector2i in _before:
		_after[component] = _data.snapshot(_data.component_rect(component))
	_update_collision()
	if undo_redo is UndoRedo:
		var history: UndoRedo = undo_redo
		history.create_action(action_name)
		history.add_do_method(apply_after)
		history.add_undo_method(apply_before)
		_add_properties(history)
		history.commit_action(false)
	elif undo_redo != null:
		# The editor's manager. Not named by its class: exported games do not have it,
		# and paths in them load this script.
		undo_redo.call(&"create_action", action_name, UndoRedo.MERGE_DISABLE, _landscape.get_ref())
		undo_redo.call(&"add_do_method", self, &"apply_after")
		undo_redo.call(&"add_undo_method", self, &"apply_before")
		_add_properties(undo_redo)
		undo_redo.call(&"commit_action", false)


## Both undo classes share these methods but no base class.
func _add_properties(undo_redo: Object) -> void:
	for entry: Array in _nodes:
		# Frees the node together with the history that could bring it back.
		undo_redo.call(&"add_do_reference" if entry[4] else &"add_undo_reference", entry[0])
	for change: Array in _properties:
		undo_redo.call(&"add_do_property", change[0], change[1], change[3])
		undo_redo.call(&"add_undo_property", change[0], change[1], change[2])


func apply_before() -> void:
	_restore(_before)
	_place_nodes(false)
	replayed.emit()


func apply_after() -> void:
	_restore(_after)
	_place_nodes(true)
	replayed.emit()


func _place_nodes(forward: bool) -> void:
	for entry: Array in _nodes:
		var node: Node = entry[0]
		var parent: Node = entry[1]
		if entry[4] != forward:
			_take_out(entry)
			continue
		parent.add_child(node, true)
		parent.move_child(node, mini(entry[3], parent.get_child_count() - 1))
		node.owner = entry[2]
		var owners: Dictionary = entry[5]
		for below: Node in owners:
			below.owner = owners[below]


## Nodes lose their owner when they leave the scene, and without one they are not
## saved.
func _take_out(entry: Array) -> void:
	var node: Node = entry[0]
	var owners: Dictionary = {}
	for below: Node in node.find_children("*", "", true, false):
		if below.owner != null:
			owners[below] = below.owner
	entry[5] = owners
	node.get_parent().remove_child(node)


func _restore(snapshots: Dictionary[Vector2i, PackedByteArray]) -> void:
	for component: Vector2i in snapshots:
		_data.restore(snapshots[component])
	_update_collision()


func _update_collision() -> void:
	if not _changes_shape:
		return
	var landscape: Landscape = _landscape.get_ref() as Landscape
	if landscape != null and landscape.data == _data and not _before.is_empty():
		landscape.rebuild_collision(_before.keys())

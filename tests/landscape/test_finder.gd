extends "res://tests/landscape/assert.gd"


func _add(parent: Node, node: Node, owner: Node) -> Node:
	parent.add_child(node)
	node.owner = owner
	return node


func test_finds_the_only_landscape_at_any_depth() -> void:
	var scene: Node3D = Node3D.new()
	var group: Node = _add(scene, Node3D.new(), scene)
	var landscape: Node = _add(group, Landscape.new(), scene)
	assert_eq(LandscapeFinder.find_only(scene), landscape)
	scene.free()


func test_finds_a_landscape_that_is_the_scene_itself() -> void:
	var landscape: Landscape = Landscape.new()
	assert_eq(LandscapeFinder.find_only(landscape), landscape)
	landscape.free()


func test_finds_nothing_without_a_clear_choice() -> void:
	assert_eq(LandscapeFinder.find_only(null), null)
	var scene: Node3D = Node3D.new()
	assert_eq(LandscapeFinder.find_only(scene), null)
	_add(scene, Landscape.new(), scene)
	_add(scene, Landscape.new(), scene)
	assert_eq(LandscapeFinder.find_only(scene), null)
	scene.free()


func test_skips_landscapes_of_closed_instances() -> void:
	var scene: Node3D = Node3D.new()
	var inner: Node3D = Node3D.new()
	_add(inner, Landscape.new(), inner)
	var packed: PackedScene = PackedScene.new()
	packed.pack(inner)
	inner.free()
	var instance: Node = _add(scene, packed.instantiate(), scene)
	assert_eq(LandscapeFinder.find_only(scene), null)
	scene.set_editable_instance(instance, true)
	assert_eq(LandscapeFinder.find_only(scene), instance.get_child(0))
	var own: Node = _add(scene, Landscape.new(), scene)
	scene.set_editable_instance(instance, false)
	assert_eq(LandscapeFinder.find_only(scene), own)
	scene.free()

@tool
class_name LandscapeMeshSource
extends RefCounted
## A model that a mesh piece starts from: reads its triangles and places them.

var _faces: PackedVector3Array = []


## Takes a Mesh or a PackedScene, of which all visible meshes are used.
func _init(resource: Resource) -> void:
	if resource is Mesh:
		_faces = (resource as Mesh).get_faces()
	elif resource is PackedScene and (resource as PackedScene).can_instantiate():
		var top: Node = (resource as PackedScene).instantiate()
		_collect(top, Transform3D.IDENTITY)
		top.free()


func is_empty() -> bool:
	return _faces.is_empty()


## The size of the model after a turn around the vertical axis, in degrees.
func get_box(turn: float) -> AABB:
	return LandscapeMeshData.get_box(Transform3D(Basis(Vector3.UP, deg_to_rad(turn)), Vector3.ZERO) * _faces)


## The triangles, turned and scaled, with the middle of the underside at a point.
func get_placed(turn: float, scale: float, foot: Vector3) -> PackedVector3Array:
	var box: AABB = get_box(turn)
	var middle: Vector3 = Vector3(box.get_center().x, box.position.y, box.get_center().z)
	return Transform3D(Basis(Vector3.UP, deg_to_rad(turn)) * scale, foot - middle * scale) * _faces


func _collect(node: Node, above: Transform3D) -> void:
	var here: Transform3D = above
	var spatial: Node3D = node as Node3D
	if spatial != null:
		if not spatial.visible:
			return
		here = spatial.transform if spatial.top_level else above * spatial.transform
	var instance: MeshInstance3D = node as MeshInstance3D
	if instance != null and instance.mesh != null:
		_faces.append_array(here * instance.mesh.get_faces())
	for child: Node in node.get_children():
		_collect(child, here)

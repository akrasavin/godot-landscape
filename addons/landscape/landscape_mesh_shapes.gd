@tool
class_name LandscapeMeshShapes
extends RefCounted
## Starting shapes for a new mesh piece, sized to fit it. They are ordinary digging
## and adding, so everything can be sculpted further. CUSTOM is up to the caller.

enum Kind { PLAIN, CAVE, OVERHANG, ARCH, PIT, ISLAND, CUSTOM }

const TITLES: Array[String] = ["Plain ground", "Cave", "Overhang", "Arch", "Pit", "Floating island", "Custom mesh"]


## Needs a fitted piece. rock is the layer that covers the new surfaces; -1 keeps
## the paint of the ground.
static func start(data: LandscapeMeshData, terrain: LandscapeData, origin: Vector2i, kind: Kind, rock: int) -> void:
	var size: Vector2 = Vector2(data.footprint) * data.spacing
	var corner: Vector2 = Vector2(origin) * data.spacing
	var middle: Vector2 = size * 0.5
	var ground: Callable = func(at: Vector2) -> float:
		return terrain.sample_height(corner + at, true) - data.get_base_y()
	var normal: Vector3 = terrain.sample_normal(corner + middle)
	# Openings face downhill, where one can walk in.
	var front: Vector2 = Vector2(normal.x, normal.z).normalized() if absf(normal.y) < 0.995 else Vector2.DOWN
	var reach: float = minf(size.x, size.y) * 0.5
	var bump: float = reach * 0.05
	match kind:
		Kind.CAVE:
			var width: float = reach * 0.24
			var door: Vector2 = middle + front * reach * 0.6
			var room: Vector2 = middle - front * reach * 0.25
			var level: float = ground.call(door) + width * 0.6
			var deep: float = minf(level, ground.call(room) - width * 3.4)
			var path: PackedVector3Array = [_at(door + front * width, level + width * 0.4), _at(door, level), _at(room, deep)]
			data.add_tube(path, width, width * 0.7, true, width * 0.3, bump, rock)
			data.add_shape(LandscapeMeshData.SHAPE_ELLIPSOID, Transform3D(Basis.IDENTITY, _at(room, deep + width * 0.3)), Vector3(reach * 0.95, width * 2.6, reach * 0.95), true, width * 0.5, bump, rock)
		Kind.OVERHANG:
			var foot: float = ground.call(middle)
			var tall: float = reach * 0.75
			data.add_shape(LandscapeMeshData.SHAPE_BOX, Transform3D(Basis.IDENTITY, _at(middle - front * reach * 0.25, foot + tall * 0.3)), Vector3(reach * 0.75, tall, reach * 0.75), false, reach * 0.15, bump * 1.5, rock)
			data.add_shape(LandscapeMeshData.SHAPE_ELLIPSOID, Transform3D(Basis.IDENTITY, _at(middle + front * reach * 0.12, foot + tall * 0.85)), Vector3(reach * 1.15, tall * 0.5, reach * 1.15), false, reach * 0.12, bump * 1.5, rock)
		Kind.ARCH:
			var side: Vector2 = front.orthogonal() * reach * 0.55
			var top: float = ground.call(middle) + reach * 0.75
			var path: PackedVector3Array = []
			for i: int in 13:
				var angle: float = PI * i / 12.0
				var place: Vector2 = middle + side * cos(angle)
				path.append(_at(place, lerpf(ground.call(place) - reach * 0.1, top, sin(angle))))
			data.add_tube(path, reach * 0.17, 0.0, false, reach * 0.12, bump, rock)
		Kind.PIT:
			var top: float = ground.call(middle)
			data.add_tube([_at(middle, top + reach), _at(middle, top - reach * 0.7)], reach * 0.45, 0.0, true, reach * 0.12, bump * 1.5, rock)
		Kind.ISLAND:
			var level: float = ground.call(middle) + reach * 0.85
			data.add_shape(LandscapeMeshData.SHAPE_ELLIPSOID, Transform3D(Basis.IDENTITY, _at(middle, level)), Vector3(reach, reach * 0.7, reach), false, 0.0, bump * 2.0, rock)


static func _at(place: Vector2, height: float) -> Vector3:
	return Vector3(place.x, height, place.y)

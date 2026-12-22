@tool
class_name LandscapeMirrorTool
extends LandscapeShapeTool
## Makes one half of the terrain the image of the other.

const DIRECTIONS: Array[String] = ["-X to +X", "+X to -X", "-Z to +Z", "+Z to -Z"]

var axis: int = LandscapeOps.MIRROR_X_LOW_TO_HIGH
var rotate: bool = false
var blend: float = 8.0


func get_id() -> StringName:
	return &"mirror"


func get_title() -> String:
	return "Mirror"


func get_description() -> String:
	return "Copy one half of the terrain onto the other, with its paint and holes. The marked half is replaced."


func get_option_names() -> Array[StringName]:
	return [&"axis", &"rotate", &"blend"]


func build_options(container: Control, changed: Callable) -> void:
	LandscapeUI.add_choice(container, "Direction", self, &"axis", DIRECTIONS, changed)
	LandscapeUI.add_check(container, "Turn instead", self, &"rotate", changed, "Turn the copied half around the middle instead of reflecting it, as on a two-player map.")
	LandscapeUI.add_slider(container, "Blend", self, &"blend", 0.0, 64.0, 0.1, changed, "Only for a turned half: smooths the seam in the middle over this distance to each side.", "m")
	LandscapeUI.add_button(container, "Mirror Terrain", apply_shape, true, "Shortcut: Enter")


func can_apply() -> bool:
	return _is_usable()


func apply_shape() -> void:
	if not can_apply():
		return
	var data: LandscapeData = _landscape.data
	_run(Rect2i(Vector2i.ZERO, data.get_vertex_count()), func() -> Rect2i:
		return LandscapeOps.mirror(data, axis, rotate, blend if rotate else 0.0))


func draw(gizmo: LandscapeBrushGizmo) -> void:
	if not _is_usable():
		return
	var low: Vector2 = Vector2.ZERO
	var high: Vector2 = Vector2(_landscape.data.get_vertex_count() - Vector2i.ONE) * _landscape.data.vertex_spacing
	match axis:
		LandscapeOps.MIRROR_X_LOW_TO_HIGH:
			low.x = high.x * 0.5
		LandscapeOps.MIRROR_X_HIGH_TO_LOW:
			high.x *= 0.5
		LandscapeOps.MIRROR_Z_LOW_TO_HIGH:
			low.y = high.y * 0.5
		LandscapeOps.MIRROR_Z_HIGH_TO_LOW:
			high.y *= 0.5
	gizmo.add_ground_rect(Rect2(low, high - low), gizmo.COLOR_SHAPE)

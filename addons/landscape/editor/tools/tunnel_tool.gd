@tool
class_name LandscapeTunnelTool
extends LandscapePathTool
## Draws tunnels: like paths, but hills in the way are dug through instead of lowered.

const HEIGHT_HINT_TUNNEL: String = "From the floor to the top of the ceiling. Turn off Same along the path to change it only at the selected point."
const WALLS_HINT: String = "Terrain layer of the walls and portals. Automatic takes the layer that lies on steep slopes by itself."
const DEPTH_HINT: String = "On: goes straight through a hill, or dives below flat ground, from the first point to the last. Off: goes through the height of every point."
const TOO_SHORT: String = "Too short to get below the ground, so this is an open path. Put the ends further apart, or lower Tunnel height."
const NO_HILL: String = "Nowhere deep enough, so this is an open path. Turn on Automatic depth, or lower Point height."

var height: float:
	get:
		return _tunnel().get_height(maxi(point, 0))
	set(value):
		_change(func(tunnel: LandscapeTunnel) -> void:
			if whole_path or point < 0:
				tunnel.height = value
			else:
				tunnel.set_height(point, value))
var auto_depth: bool:
	get:
		return _tunnel().auto_depth
	set(value):
		_change(func(tunnel: LandscapeTunnel) -> void:
			if value:
				tunnel.auto_depth = true
			elif tunnel.auto_depth:
				tunnel.take_over_depth(_landscape))
## Position in the list, where the first entry is automatic.
var wall_choice: int:
	get:
		return _tunnel().wall_layer + 1
	set(value):
		_change(func(tunnel: LandscapeTunnel) -> void: tunnel.wall_layer = value - 1)
var material: Material:
	get:
		return _tunnel().material
	set(value):
		_change(func(tunnel: LandscapeTunnel) -> void: tunnel.material = value)


func get_id() -> StringName:
	return &"tunnel"


func get_title() -> String:
	return "Tunnel"


func get_description() -> String:
	if get_path_node() == null:
		return "Click where the tunnel begins, then where it ends. It finds its own depth. " + super()
	return super()


func handles(path: LandscapeSpline) -> bool:
	return path is LandscapeTunnel


func _new_path() -> LandscapeSpline:
	return LandscapeTunnel.new()


func _noun() -> String:
	return "tunnel"


func _tunnel() -> LandscapeTunnel:
	return get_path_node() as LandscapeTunnel


func _whole_hint() -> String:
	return "Off: width, falloff and tunnel height change only at the selected point."


## Points in between only steer the tunnel to the side then.
func _uses_point_height() -> bool:
	return not _tunnel().auto_depth or point == 0 or point == _tunnel().curve.point_count - 1


func _add_options(container: Control, changed: Callable) -> void:
	if _tunnel().build_name != "" and _tunnel().parts.is_empty():
		var label: Label = Label.new()
		label.text = TOO_SHORT if _tunnel().auto_depth else NO_HILL
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		container.add_child(label)
	LandscapeUI.add_check(container, "Automatic depth", self, &"auto_depth", changed, DEPTH_HINT)
	LandscapeUI.add_slider(container, "Tunnel height", self, &"height", 1.0, 20.0, 0.1, changed, HEIGHT_HINT_TUNNEL, "m")
	var layers: Array[String] = _layer_names()
	layers[0] = "Automatic"
	LandscapeUI.add_choice(container, "Walls", self, &"wall_choice", layers, changed, WALLS_HINT)
	LandscapeUI.add_resource(container, "Tunnel material", self, &"material", "BaseMaterial3D,ShaderMaterial", changed, "Your own material for walls, floor and portals.")

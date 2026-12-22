@tool
class_name LandscapeBrushSettings
extends RefCounted
## One brush per tool, together with the tool's options, remembered between
## editor sessions.

const BRUSH_DIR: String = "res://addons/landscape/brushes/"
const SAVED: Array[StringName] = [
	&"radius", &"strength", &"falloff", &"falloff_shape",
	&"alpha_rotation", &"alpha_tiled", &"alpha_tile_size",
]

var _brushes: Dictionary[StringName, LandscapeBrush] = {}
## File name of each tool's brush image; empty for a plain circle.
var _alphas: Dictionary[StringName, String] = {}
var _stored: Dictionary = {}


func load_from(stored: Dictionary) -> void:
	_stored = stored.duplicate(true)
	_brushes.clear()
	_alphas.clear()


func to_dictionary(tools: Array[LandscapeTool]) -> Dictionary:
	var out: Dictionary = _stored.duplicate(true)
	for tool: LandscapeTool in tools:
		var id: StringName = tool.get_id()
		if not _brushes.has(id):
			continue
		var values: Dictionary = {"alpha": _alphas.get(id, "")}
		for property: StringName in SAVED:
			values[String(property)] = _brushes[id].get(property)
		var options: Dictionary = {}
		for option: StringName in tool.get_option_names():
			options[String(option)] = tool.get(option)
		out[String(id)] = {"brush": values, "options": options}
	return out


## The tool's brush; restores the brush and the tool's options on first use.
func get_brush(tool: LandscapeTool) -> LandscapeBrush:
	var id: StringName = tool.get_id()
	if not _brushes.has(id):
		var brush: LandscapeBrush = LandscapeBrush.new()
		_brushes[id] = brush
		var stored: Dictionary = _stored.get(String(id), {})
		var values: Dictionary = stored.get("brush", {})
		for property: StringName in SAVED:
			if values.has(String(property)):
				brush.set(property, values[String(property)])
		set_alpha(tool, values.get("alpha", ""))
		var options: Dictionary = stored.get("options", {})
		for option: StringName in tool.get_option_names():
			if options.has(String(option)):
				tool.set(option, options[String(option)])
	return _brushes[id]


func get_alpha_name(tool: LandscapeTool) -> String:
	return _alphas.get(tool.get_id(), "")


func set_alpha(tool: LandscapeTool, file: String) -> void:
	var texture: Texture2D = null
	if file != "" and ResourceLoader.exists(BRUSH_DIR + file):
		texture = load(BRUSH_DIR + file) as Texture2D
	_alphas[tool.get_id()] = file if texture != null else ""
	_brushes[tool.get_id()].alpha = texture.get_image() if texture != null else null


static func list_alphas() -> PackedStringArray:
	var out: PackedStringArray = []
	for file: String in ResourceLoader.list_directory(BRUSH_DIR):
		if file.get_extension().to_lower() in ["png", "exr", "webp", "jpg", "tga"]:
			out.append(file)
	return out

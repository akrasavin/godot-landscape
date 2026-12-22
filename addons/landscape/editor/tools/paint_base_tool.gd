@tool
class_name LandscapePaintBaseTool
extends LandscapeTool
## Base of the tools that work on the selected paint layer.

## Index of the layer in the landscape's material; the dock sets it.
var layer: int = 0


func get_mode() -> String:
	return "Paint"


func changes_shape() -> bool:
	return false

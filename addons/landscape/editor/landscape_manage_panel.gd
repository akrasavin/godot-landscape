@tool
class_name LandscapeManagePanel
extends VBoxContainer
## The Manage tab below its tools: resolution, and import and export of files.

const HEIGHT_FILTER: String = "*.png,*.exr,*.r16,*.raw"
const QUADS_HINT: String = "Cells along one side of a chunk. Small chunks give finer control over detail and gaps, large ones draw faster on big terrains."
const SPACING_HINT: String = "Distance between two points of the ground. Smaller values allow finer shapes."
const RANGE_HINT: String = "Height that black (lowest) and white (highest) stand for. EXR files hold metres and ignore it."

var quads_index: int = 0
var spacing: float = 1.0
var low: float = 0.0
var high: float = 100.0
var layer: int = 0

var _landscape: Landscape
var _undo_redo: EditorUndoRedoManager
var _quads: OptionButton
var _spacing: EditorSpinSlider
var _summary: Label
var _apply: Button
var _low: EditorSpinSlider
var _high: EditorSpinSlider
var _layer: OptionButton
var _layer_section: FoldableContainer
var _files: EditorFileDialog
## Runs with the path chosen in the file window.
var _on_file: Callable


func setup(undo_redo: EditorUndoRedoManager) -> void:
	_undo_redo = undo_redo
	var resolution: VBoxContainer = _add_section("Resolution")
	_quads = LandscapeUI.add_choice(resolution, "Chunk size", self, &"quads_index", get_quads_names(), _refresh_summary, QUADS_HINT)
	_spacing = LandscapeUI.add_slider(resolution, "Point spacing", self, &"spacing", 0.1, 16.0, 0.01, _refresh_summary, SPACING_HINT, "m")
	_summary = Label.new()
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	resolution.add_child(_summary)
	_apply = _add_button(resolution, "Apply Resolution", "Rebuild the terrain with these settings. Its shape, paint and holes stay.", _on_apply_pressed)
	var heights: VBoxContainer = _add_section("Heightmap")
	_low = LandscapeUI.add_slider(heights, "Lowest height", self, &"low", -1000.0, 1000.0, 0.01, _ignore, RANGE_HINT, "m", true)
	_high = LandscapeUI.add_slider(heights, "Highest height", self, &"high", -1000.0, 1000.0, 0.01, _ignore, RANGE_HINT, "m", true)
	_add_file_buttons(heights, HEIGHT_FILTER, "heights", import_heights, export_heights)
	var layers: VBoxContainer = _add_section("Layer Map")
	_layer_section = layers.get_parent() as FoldableContainer
	_layer = LandscapeUI.add_choice(layers, "Layer", self, &"layer", ["None"], _ignore, "White means fully covered by this layer.")
	_add_file_buttons(layers, "*.png", "layer", import_weights, export_weights)
	_files = EditorFileDialog.new()
	_files.access = EditorFileDialog.ACCESS_FILESYSTEM
	_files.file_selected.connect(func(path: String) -> void: _on_file.call(path))
	add_child(_files)


static func get_quads_names() -> Array[String]:
	var out: Array[String] = []
	for quads: int in LandscapeNewDialog.QUADS:
		out.append("%d × %d" % [quads, quads])
	return out


static func describe_size(cells: Vector2i, point_spacing: float) -> String:
	return "%d × %d points, %s × %s m" % [cells.x + 1, cells.y + 1, String.num(cells.x * point_spacing, 1), String.num(cells.y * point_spacing, 1)]


static func tell(text: String, is_error: bool = false) -> void:
	EditorInterface.get_editor_toaster().push_toast("Landscape: " + text, EditorToaster.SEVERITY_ERROR if is_error else EditorToaster.SEVERITY_INFO)


## Only a landscape with terrain data has something to manage here.
func show_landscape(landscape: Landscape) -> void:
	_landscape = landscape
	visible = landscape != null and landscape.data != null and landscape.data.is_valid()
	refresh()


## Shows the current grid and layers, for example after an undo.
func refresh() -> void:
	if not visible or not is_instance_valid(_landscape) or _landscape.data == null:
		return
	quads_index = maxi(LandscapeNewDialog.QUADS.find(_landscape.data.component_quads), 0)
	spacing = _landscape.data.vertex_spacing
	_quads.select(quads_index)
	_spacing.set_value_no_signal(spacing)
	_layer.clear()
	var layers: Array[LandscapeLayer] = []
	if _landscape.material != null:
		layers = _landscape.material.layers
	for index: int in layers.size():
		var layer_name: String = layers[index].layer_name if layers[index] != null else ""
		_layer.add_item(layer_name if layer_name != "" else "Layer %d" % (index + 1))
	layer = clampi(layer, 0, maxi(layers.size() - 1, 0))
	_layer_section.visible = not layers.is_empty()
	if not layers.is_empty():
		_layer.select(layer)
	_refresh_summary()


func import_heights(path: String) -> void:
	var loaded: Dictionary = LandscapeIO.import_heights(path, low, high)
	if loaded["error"] != "":
		tell(loaded["error"], true)
		return
	var image: Image = loaded["image"]
	LandscapeGridEdit.set_heights(_landscape, image, _undo_redo)
	var text: String = "Heightmap imported."
	if image.get_size() != _landscape.data.get_vertex_count():
		text += " It was stretched to fit the terrain."
	if loaded["bits"] == 8:
		text += " The file has only 256 height steps, so slopes may look stepped. Use a 16-bit file for smooth ground."
	tell(text)


## The heights of the file are kept in the panel, so importing it again fits.
func export_heights(path: String) -> void:
	var saved: Dictionary = LandscapeIO.export_heights(_landscape.data, path)
	if saved["error"] != "":
		tell(saved["error"], true)
		return
	var span: Vector2 = saved["range"]
	low = span.x
	high = span.y
	_low.set_value_no_signal(low)
	_high.set_value_no_signal(high)
	tell("Heightmap exported. Lowest %.2f m, highest %.2f m." % [low, high])


func import_weights(path: String) -> void:
	var error: String = LandscapeGridEdit.import_weights(_landscape, layer, path, _undo_redo)
	tell(error if error != "" else "Layer map imported.", error != "")


func export_weights(path: String) -> void:
	var error: String = LandscapeIO.export_weights(_landscape.data, layer, path)
	tell(error if error != "" else "Layer map exported.", error != "")


func _ignore() -> void:
	pass


func _refresh_summary() -> void:
	if not is_instance_valid(_landscape) or _landscape.data == null:
		return
	var data: LandscapeData = _landscape.data
	var quads: int = LandscapeNewDialog.QUADS[quads_index]
	var side: float = data.component_quads * data.vertex_spacing
	var chunks: Vector2i = LandscapeData.get_resampled_components(Vector2(data.components) * side, quads, spacing)
	var problem: String = LandscapeData.get_size_problem(quads, chunks)
	var same: bool = quads == data.component_quads and is_equal_approx(spacing, data.vertex_spacing)
	_apply.disabled = same or problem != ""
	if problem != "":
		_summary.text = problem
		return
	_summary.text = "%s\n%d × %d chunks" % [describe_size(chunks * quads, spacing), chunks.x, chunks.y]
	if not same and spacing > data.vertex_spacing:
		_summary.text += "\nCoarser than now, so fine detail will be lost."


func _on_apply_pressed() -> void:
	var problem: String = LandscapeGridEdit.resample(_landscape, LandscapeNewDialog.QUADS[quads_index], spacing, _undo_redo)
	if problem != "":
		tell(problem, true)


func _add_section(text: String) -> VBoxContainer:
	var fold: FoldableContainer = FoldableContainer.new()
	fold.title = text
	add_child(fold)
	var column: VBoxContainer = VBoxContainer.new()
	fold.add_child(column)
	return column


func _add_button(parent: Control, text: String, tooltip: String, action: Callable) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.tooltip_text = tooltip
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _add_file_buttons(parent: Control, filter: String, suffix: String, load_action: Callable, save_action: Callable) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	parent.add_child(row)
	_add_button(row, "Import…", "Replace what is on the terrain by a file.", func() -> void: _ask_file(false, filter, suffix, load_action))
	_add_button(row, "Export…", "Write to a file.", func() -> void: _ask_file(true, filter, suffix, save_action))


func _ask_file(saving: bool, filter: String, suffix: String, action: Callable) -> void:
	_on_file = action
	_files.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE if saving else EditorFileDialog.FILE_MODE_OPEN_FILE
	_files.clear_filters()
	_files.add_filter(filter)
	if saving:
		_files.current_file = "%s_%s.png" % [String(_landscape.name).to_snake_case(), suffix]
	_files.popup_file_dialog()

@tool
class_name LandscapeNewDialog
extends ConfirmationDialog
## Asks for the size of a new terrain, or takes it from a heightmap.

signal data_ready(data: LandscapeData)

const GROUND: String = "res://addons/landscape/materials/ground_material.tres"
const GROUND_HINT: String = "Starts with eight layers to paint with: Grass, Rock, Dry earth, Sand, Gravel, Mud, Forest floor and Snow. Rock appears on steep slopes by itself. A terrain can have eight layers, so remove one in the Paint tab to make room for your own. Off: no layers yet."
const QUADS: Array[int] = [31, 63, 127, 255]

var quads_index: int = 1
var chunks_x: int = 4
var chunks_z: int = 4
var spacing: float = 1.0
var low: float = 0.0
var high: float = 100.0
var has_ground: bool = true

var _path: String = ""
var _image_size: Vector2i
var _summary: Label
var _file_button: Button
var _height_rows: VBoxContainer
var _x_slider: EditorSpinSlider
var _z_slider: EditorSpinSlider
var _files: EditorFileDialog


func _init() -> void:
	title = "New Landscape"
	ok_button_text = "Create"
	var column: VBoxContainer = VBoxContainer.new()
	column.custom_minimum_size = Vector2(400.0, 0.0)
	add_child(column)
	LandscapeUI.add_choice(column, "Chunk size", self, &"quads_index", LandscapeManagePanel.get_quads_names(), _on_quads_changed, LandscapeManagePanel.QUADS_HINT)
	_x_slider = LandscapeUI.add_slider(column, "Chunks along X", self, &"chunks_x", 1.0, 64.0, 1.0, _refresh)
	_z_slider = LandscapeUI.add_slider(column, "Chunks along Z", self, &"chunks_z", 1.0, 64.0, 1.0, _refresh)
	LandscapeUI.add_slider(column, "Point spacing", self, &"spacing", 0.1, 16.0, 0.01, _refresh, LandscapeManagePanel.SPACING_HINT, "m")
	_file_button = Button.new()
	_file_button.clip_text = true
	_file_button.pressed.connect(_on_file_pressed)
	LandscapeUI.add_row(column, "Start from", _file_button, "Flat ground or a heightmap file.")
	_height_rows = VBoxContainer.new()
	column.add_child(_height_rows)
	LandscapeUI.add_slider(_height_rows, "Lowest height", self, &"low", -1000.0, 1000.0, 0.01, _refresh, LandscapeManagePanel.RANGE_HINT, "m", true)
	LandscapeUI.add_slider(_height_rows, "Highest height", self, &"high", -1000.0, 1000.0, 0.01, _refresh, LandscapeManagePanel.RANGE_HINT, "m", true)
	LandscapeUI.add_check(column, "Ready-made ground", self, &"has_ground", _refresh, GROUND_HINT)
	column.add_child(HSeparator.new())
	_summary = Label.new()
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Without a width the text wraps after every word and makes the window very tall.
	_summary.custom_minimum_size = Vector2(400.0, 52.0)
	column.add_child(_summary)
	_files = EditorFileDialog.new()
	_files.access = EditorFileDialog.ACCESS_FILESYSTEM
	_files.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	_files.add_filter(LandscapeManagePanel.HEIGHT_FILTER, "Heightmap")
	_files.file_selected.connect(use_file)
	add_child(_files)
	confirmed.connect(_on_confirmed)
	use_file("")


## A copy, so that a terrain can change its layers without changing the plugin.
static func make_ground() -> LandscapeMaterial:
	return (load(GROUND) as LandscapeMaterial).duplicate(true) as LandscapeMaterial


## Takes the number of chunks from a heightmap; an empty path means flat ground.
func use_file(path: String) -> void:
	_path = ""
	var problem: String = ""
	if path != "":
		var loaded: Dictionary = LandscapeIO.import_heights(path, 0.0, 1.0)
		problem = loaded["error"]
		if problem == "":
			_path = path
			_image_size = (loaded["image"] as Image).get_size()
			_height_rows.visible = loaded["bits"] != 32
			_on_quads_changed()
	if _path == "":
		_height_rows.hide()
	_file_button.text = "Flat ground" if _path == "" else _path.get_file()
	_refresh()
	if problem != "":
		_summary.text = problem


func _on_file_pressed() -> void:
	if _path != "":
		use_file("")
	else:
		_files.popup_file_dialog()


func _on_quads_changed() -> void:
	if _path != "":
		var fit: Vector2i = LandscapeGridEdit.fit_components(_image_size, QUADS[quads_index])
		chunks_x = fit.x
		chunks_z = fit.y
		_x_slider.max_value = maxi(64, chunks_x)
		_z_slider.max_value = maxi(64, chunks_z)
		_x_slider.set_value_no_signal(chunks_x)
		_z_slider.set_value_no_signal(chunks_z)
	_refresh()


func _refresh() -> void:
	var quads: int = QUADS[quads_index]
	var problem: String = LandscapeData.get_size_problem(quads, Vector2i(chunks_x, chunks_z))
	get_ok_button().disabled = problem != ""
	if problem != "":
		_summary.text = problem
		return
	var cells: Vector2i = Vector2i(chunks_x, chunks_z) * quads
	_summary.text = LandscapeManagePanel.describe_size(cells, spacing)
	if _path != "" and _image_size != cells + Vector2i.ONE:
		_summary.text += "\nThe heightmap (%d × %d) will be stretched to fit." % [_image_size.x, _image_size.y]


func _on_confirmed() -> void:
	var image: Image = null
	if _path != "":
		var loaded: Dictionary = LandscapeIO.import_heights(_path, low, high)
		if loaded["error"] != "":
			LandscapeManagePanel.tell(loaded["error"], true)
			return
		image = loaded["image"]
	var data: LandscapeData = LandscapeData.new()
	data.create(QUADS[quads_index], Vector2i(chunks_x, chunks_z), spacing)
	if image != null:
		data.set_heights_image(image)
	data_ready.emit(data)

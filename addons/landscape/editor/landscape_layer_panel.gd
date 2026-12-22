@tool
class_name LandscapeLayerPanel
extends VBoxContainer
## Layer list of the Paint tab with the settings of the selected layer.

signal layer_selected(index: int)
## The user picked a layer from the list.
signal layer_clicked
signal overlay_toggled(on: bool)

const THUMBNAIL: int = 40

var _landscape: Landscape
var _undo_redo: EditorUndoRedoManager
var _selected: int = 0
var _list: ItemList
var _add_button: Button
var _remove_button: Button
var _overlay: CheckBox
var _details: VBoxContainer
## Set while a control of this panel writes, so it is not rebuilt under the mouse.
var _writing: bool = false
var _thumbnails: Dictionary[Texture2D, ImageTexture] = {}


func setup(undo_redo: EditorUndoRedoManager) -> void:
	_undo_redo = undo_redo
	_list = ItemList.new()
	_list.auto_height = true
	_list.allow_reselect = true
	_list.fixed_icon_size = Vector2i(THUMBNAIL, THUMBNAIL)
	_list.tooltip_text = "Drag to reorder. The first layer covers all unpainted ground."
	_list.item_selected.connect(_on_item_selected)
	_list.set_drag_forwarding(_get_layer_drag, _can_drop_layer, _drop_layer)
	add_child(_list)
	var buttons: HBoxContainer = HBoxContainer.new()
	add_child(buttons)
	_add_button = Button.new()
	_add_button.text = "Add Layer"
	_add_button.pressed.connect(_on_add_pressed)
	buttons.add_child(_add_button)
	_remove_button = Button.new()
	_remove_button.text = "Remove"
	_remove_button.tooltip_text = "Remove the selected layer. Its ground goes to the other layers."
	_remove_button.pressed.connect(func() -> void: LandscapeLayerEdit.remove(_landscape, _selected, _undo_redo))
	buttons.add_child(_remove_button)
	_overlay = CheckBox.new()
	_overlay.text = "Show where this layer is"
	_overlay.toggled.connect(func(on: bool) -> void: overlay_toggled.emit(on))
	add_child(_overlay)
	var fold: FoldableContainer = FoldableContainer.new()
	fold.title = "Layer Settings"
	fold.folded = true
	_details = VBoxContainer.new()
	fold.add_child(_details)


## Settings of the selected layer. The dock places them below the brush, so they
## do not push the tools out of reach.
func get_settings_section() -> FoldableContainer:
	return _details.get_parent() as FoldableContainer


func show_landscape(landscape: Landscape) -> void:
	_watch(false)
	_landscape = landscape
	_watch(true)
	_overlay.button_pressed = false
	refresh()


func get_layers() -> Array[LandscapeLayer]:
	if _is_editable() and _landscape.material != null:
		return _landscape.material.layers
	return []


func show_overlay() -> void:
	_overlay.button_pressed = true


func is_overlay_on() -> bool:
	return _overlay.button_pressed


func refresh() -> void:
	var layers: Array[LandscapeLayer] = get_layers()
	_selected = clampi(_selected, 0, maxi(layers.size() - 1, 0))
	_update_list()
	_add_button.disabled = not _is_editable() or layers.size() >= LandscapeLayerEdit.MAX_LAYERS
	_remove_button.disabled = layers.is_empty()
	_overlay.disabled = layers.is_empty()
	LandscapeUI.clear(_details)
	if not layers.is_empty() and layers[_selected] != null:
		_build_details(layers[_selected])
	layer_selected.emit(_selected if not layers.is_empty() else -1)


func _is_editable() -> bool:
	return is_instance_valid(_landscape) and _landscape.data != null and _landscape.data.is_valid()


## Follows changes made elsewhere: undo, the inspector, another material.
func _watch(on: bool) -> void:
	if not is_instance_valid(_landscape):
		return
	if on and not _landscape.material_changed.is_connected(_on_material_changed):
		_landscape.material_changed.connect(_on_material_changed)
	elif not on and _landscape.material_changed.is_connected(_on_material_changed):
		_landscape.material_changed.disconnect(_on_material_changed)


func _on_material_changed() -> void:
	if _writing:
		_update_list()
	else:
		refresh()


func _update_list() -> void:
	var layers: Array[LandscapeLayer] = get_layers()
	_list.clear()
	for i: int in layers.size():
		var layer: LandscapeLayer = layers[i]
		_list.add_item(layer.layer_name if layer != null else "(empty)", _thumbnail(layer.albedo_height if layer != null else null))
		_list.set_item_icon_modulate(i, layer.tint if layer != null else Color.WHITE)
	if not layers.is_empty():
		_list.select(_selected)


func _on_item_selected(index: int) -> void:
	_selected = index
	refresh()
	layer_clicked.emit()


func _on_add_pressed() -> void:
	var layer: LandscapeLayer = LandscapeLayer.new()
	var count: int = get_layers().size()
	layer.layer_name = "Layer %d" % (count + 1)
	# Tell new layers apart before they have a texture.
	layer.tint = Color.from_hsv(fmod(0.25 + count * 0.382, 1.0), 0.35, 0.6)
	_selected = count
	# A new layer still needs its textures.
	get_settings_section().folded = false
	LandscapeLayerEdit.add(_landscape, layer, _undo_redo)


func _get_layer_drag(at: Vector2) -> Variant:
	var index: int = _list.get_item_at_position(at, true)
	if index < 0:
		return null
	var preview: Label = Label.new()
	preview.text = _list.get_item_text(index)
	_list.set_drag_preview(preview)
	return {"landscape_layer": index}


func _can_drop_layer(_at: Vector2, data: Variant) -> bool:
	return data is Dictionary and (data as Dictionary).has("landscape_layer")


func _drop_layer(at: Vector2, data: Variant) -> void:
	var from: int = (data as Dictionary)["landscape_layer"]
	var to: int = _list.get_item_at_position(at)
	if to < 0:
		to = _list.item_count - 1
	_selected = to
	LandscapeLayerEdit.move(_landscape, from, to, _undo_redo)


func _build_details(layer: LandscapeLayer) -> void:
	var title: LineEdit = LineEdit.new()
	title.text = layer.layer_name
	title.text_changed.connect(func(text: String) -> void: _write(layer, &"layer_name", text))
	LandscapeUI.add_row(_details, "Name", title, "")
	_add_texture(layer, "Colour + height", &"albedo_height", "Colour texture. Its alpha channel is the height used for blending.")
	_add_texture(layer, "Normal + roughness", &"normal_roughness", "Normal map. Its alpha channel is the roughness.")
	_add_check(layer, "Plain normal map", &"normal_is_standard", "The normal map has no roughness in its alpha channel; use the value below.")
	_add_number(layer, "Roughness", &"roughness", 0.0, 1.0, 0.01, "Used with a plain normal map or without one.")
	var tint: ColorPickerButton = ColorPickerButton.new()
	tint.edit_alpha = false
	tint.color = layer.tint
	tint.color_changed.connect(func(color: Color) -> void: _write(layer, &"tint", color))
	LandscapeUI.add_row(_details, "Tint", tint, "")
	_add_number(layer, "Tile size", &"tile_size", 0.1, 64.0, 0.1, "Metres covered by one repeat of the texture.", "m")
	_add_check(layer, "Project from the sides", &"triplanar", "Avoids stretched textures on cliffs. Costs more to draw.")
	var note: String = "Cover unpainted ground by itself inside this range. 0 to 0 turns it off."
	_add_range(layer, "Automatic slope", &"auto_slope", 0.0, 90.0, note, "°")
	_add_range(layer, "Automatic height", &"auto_height", -500.0, 500.0, note, "m")
	_add_number(layer, "Automatic blend", &"auto_blend", 0.0, 45.0, 0.1, "Width of the soft edge, in degrees or metres.")


func _add_texture(layer: LandscapeLayer, label: String, property: StringName, tooltip: String) -> void:
	var picker: EditorResourcePicker = EditorResourcePicker.new()
	picker.base_type = "Texture2D"
	picker.edited_resource = layer.get(property)
	picker.resource_changed.connect(func(texture: Resource) -> void: _write(layer, property, texture))
	LandscapeUI.add_row(_details, label, picker, tooltip)


func _add_check(layer: LandscapeLayer, label: String, property: StringName, tooltip: String) -> void:
	var check: CheckBox = CheckBox.new()
	check.button_pressed = layer.get(property)
	check.toggled.connect(func(on: bool) -> void: _write(layer, property, on))
	LandscapeUI.add_row(_details, label, check, tooltip)


func _add_number(layer: LandscapeLayer, label: String, property: StringName, low: float, high: float, step: float, tooltip: String, suffix: String = "") -> void:
	var slider: EditorSpinSlider = _slider(layer.get(property), low, high, step, suffix)
	slider.value_changed.connect(func(value: float) -> void: _write(layer, property, value))
	LandscapeUI.add_row(_details, label, slider, tooltip)


func _add_range(layer: LandscapeLayer, label: String, property: StringName, low: float, high: float, tooltip: String, suffix: String) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	for axis: int in 2:
		var slider: EditorSpinSlider = _slider((layer.get(property) as Vector2)[axis], low, high, 0.1, suffix)
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.value_changed.connect(func(value: float) -> void:
			var next: Vector2 = layer.get(property)
			next[axis] = value
			_write(layer, property, next))
		row.add_child(slider)
	LandscapeUI.add_row(_details, label, row, tooltip)


func _slider(value: float, low: float, high: float, step: float, suffix: String) -> EditorSpinSlider:
	var slider: EditorSpinSlider = EditorSpinSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.suffix = suffix
	slider.value = value
	return slider


func _write(layer: LandscapeLayer, property: StringName, value: Variant) -> void:
	_writing = true
	_undo_redo.create_action("Landscape: Change Layer %s" % String(property).capitalize(), UndoRedo.MERGE_ENDS, _landscape)
	_undo_redo.add_do_property(layer, property, value)
	_undo_redo.add_undo_property(layer, property, layer.get(property))
	_undo_redo.commit_action()
	_writing = false


## Small opaque copy: the alpha of layer textures is not transparency.
func _thumbnail(texture: Texture2D) -> ImageTexture:
	if _thumbnails.has(texture):
		return _thumbnails[texture]
	var image: Image = texture.get_image() if texture != null else null
	if image != null and image.is_compressed() and image.decompress() != OK:
		image = null
	if image == null:
		image = Image.create_empty(THUMBNAIL, THUMBNAIL, false, Image.FORMAT_RGB8)
		image.fill(Color.WHITE)
	else:
		image.clear_mipmaps()
		image.convert(Image.FORMAT_RGB8)
		image.resize(THUMBNAIL, THUMBNAIL)
	_thumbnails[texture] = ImageTexture.create_from_image(image)
	return _thumbnails[texture]

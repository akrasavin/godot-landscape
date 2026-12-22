@tool
class_name LandscapeDock
extends EditorDock
## The Landscape panel: mode tabs, tool buttons, tool options and brush settings.

signal tool_selected(tool: LandscapeTool)
signal settings_changed
signal layer_selected(index: int)
signal overlay_toggled(on: bool)
signal new_pressed

const SELECT_MESH_HINT: String = "Click a mesh piece to select it. Drag its arrows to move it, also up and down, and its green ring to turn it. Delete removes it and closes the ground."
const MODES: Array[String] = ["Manage", "Sculpt", "Paint", "Splines", "Mesh"]
const FALLOFFS: Array[String] = ["Smooth", "Linear", "Spherical", "Tip"]
const HINT_HARD: String = "Ctrl closes holes · [ ] change size · Esc puts the brush away"
const HINT: String = "Ctrl inverts · Shift smooths · [ ] change size · Esc puts the brush away"

var _settings: LandscapeBrushSettings
var _tools: Array[LandscapeTool] = []
var _tool: LandscapeTool
var _tabs: TabContainer
var _status: Label
var _tool_buttons: Dictionary[StringName, Button] = {}
var _select_buttons: Array[Button] = []
## Tool options and brush settings, per tab.
var _tool_options: Dictionary[String, VBoxContainer] = {}
var _brush_options: Dictionary[String, VBoxContainer] = {}
var _layers: LandscapeLayerPanel
var _manage: LandscapeManagePanel
var _landscape: Landscape
## The selected mesh piece, or null.
var _piece: LandscapeMeshPiece
var _undo_redo: EditorUndoRedoManager
var _landscape_usable: bool = false
var _size_slider: EditorSpinSlider


func _init() -> void:
	title = "Landscape"
	layout_key = "landscape"
	default_slot = EditorDock.DOCK_SLOT_LEFT_UR
	custom_minimum_size = Vector2(240.0, 0.0)


func setup(tools: Array[LandscapeTool], settings: LandscapeBrushSettings, undo_redo: EditorUndoRedoManager) -> void:
	_tools = tools
	_settings = settings
	_undo_redo = undo_redo
	var column: VBoxContainer = VBoxContainer.new()
	add_child(column)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# While the editor starts, the panel has no width yet. Without a minimum the text
	# wraps after every word, and the editor window keeps that height for good.
	_status.custom_minimum_size.x = 220.0
	column.add_child(_status)
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.clip_tabs = false
	column.add_child(_tabs)
	for mode: String in MODES:
		var scroll: ScrollContainer = ScrollContainer.new()
		scroll.name = mode
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_tabs.add_child(scroll)
	_layers = LandscapeLayerPanel.new()
	_layers.setup(undo_redo)
	_layers.layer_selected.connect(_on_layer_selected)
	_layers.layer_clicked.connect(_on_layer_clicked)
	_layers.overlay_toggled.connect(func(on: bool) -> void: overlay_toggled.emit(on))
	_build_tools("Manage", null)
	var manage_column: Control = _brush_options["Manage"].get_parent() as Control
	var create: Button = Button.new()
	create.text = "New Landscape…"
	create.pressed.connect(func() -> void: new_pressed.emit())
	manage_column.add_child(create)
	manage_column.move_child(create, 0)
	_manage = LandscapeManagePanel.new()
	_manage.setup(undo_redo)
	manage_column.add_child(_manage)
	_build_tools("Sculpt", null)
	_build_tools("Paint", _layers)
	var paint_column: Control = _brush_options["Paint"].get_parent() as Control
	paint_column.add_child(HSeparator.new())
	paint_column.add_child(_layers.get_settings_section())
	_build_tools("Splines", null)
	_build_tools("Mesh", null)
	_tabs.current_tab = 1
	_tabs.tab_changed.connect(_on_tab_changed)
	show_landscape(null)
	show_tool(null)


func show_landscape(landscape: Landscape) -> void:
	_watch(false)
	_landscape = landscape
	_watch(true)
	_refresh_landscape()
	_layers.show_landscape(landscape)
	_manage.show_landscape(landscape)


func show_piece(piece: LandscapeMeshPiece) -> void:
	_piece = piece
	if _tool == null:
		show_tool(null)


func show_overlay() -> void:
	_layers.show_overlay()


## Follows the grid when it is resized, also by an undo.
func _watch(on: bool) -> void:
	if not is_instance_valid(_landscape):
		return
	if _landscape.data != null and _landscape.data.changed.is_connected(_on_grid_changed) != on:
		if on:
			_landscape.data.changed.connect(_on_grid_changed)
		else:
			_landscape.data.changed.disconnect(_on_grid_changed)
	if _landscape.material_changed.is_connected(_manage.refresh) != on:
		if on:
			_landscape.material_changed.connect(_manage.refresh)
		else:
			_landscape.material_changed.disconnect(_manage.refresh)


func _on_grid_changed() -> void:
	_refresh_landscape()
	_manage.refresh()


func _refresh_landscape() -> void:
	var landscape: Landscape = _landscape if is_instance_valid(_landscape) else null
	var data: LandscapeData = landscape.data if landscape != null else null
	var usable: bool = data != null and data.is_valid()
	if landscape == null:
		_status.text = "Select a Landscape node to edit it, or create one in the Manage tab."
	elif not usable:
		_status.text = "%s has no terrain yet. Create it in the Manage tab." % landscape.name
	else:
		var size: Vector2i = data.get_vertex_count() - Vector2i.ONE
		_status.text = "%s: %d × %d m" % [landscape.name, roundi(size.x * data.vertex_spacing), roundi(size.y * data.vertex_spacing)]
	_landscape_usable = usable


## Reflects the active tool; null means the normal select mode.
func show_tool(tool: LandscapeTool) -> void:
	_tool = tool
	for button: Button in _select_buttons:
		button.set_pressed_no_signal(tool == null)
	for id: StringName in _tool_buttons:
		_tool_buttons[id].set_pressed_no_signal(tool != null and tool.get_id() == id)
	for mode: String in _tool_options:
		LandscapeUI.clear(_tool_options[mode])
		LandscapeUI.clear(_brush_options[mode])
	_size_slider = null
	var about: Label = Label.new()
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if tool == null:
		about.text = SELECT_MESH_HINT
		_tool_options["Mesh"].add_child(about)
		if is_instance_valid(_piece) and _piece.is_usable():
			var panel: LandscapePiecePanel = LandscapePiecePanel.new()
			_tool_options["Mesh"].add_child(HSeparator.new())
			_tool_options["Mesh"].add_child(panel)
			panel.setup(_piece, _undo_redo)
		return
	about.text = tool.get_description()
	var options: VBoxContainer = _tool_options[tool.get_mode()]
	if tool.get_mode() == "Paint":
		options.add_child(HSeparator.new()) # Below the layer list.
	options.add_child(about)
	_settings.get_brush(tool) # Also restores the options shown next.
	tool.build_options(options, _on_changed)
	if tool.uses_brush():
		_build_brush(_settings.get_brush(tool))


## Whether the user has this tab in front, and the panel too.
func is_mode_shown(mode: String) -> bool:
	return _tabs.is_visible_in_tree() and _tabs.current_tab == MODES.find(mode)


## Shows a tab without picking up one of its tools.
func show_mode(mode: String) -> void:
	_tabs.set_block_signals(true)
	_tabs.current_tab = MODES.find(mode)
	_tabs.set_block_signals(false)


func refresh_size() -> void:
	if _size_slider != null and _tool != null:
		_size_slider.set_value_no_signal(_settings.get_brush(_tool).radius)


## Tools come first, then what they work on, then how they work.
func _build_tools(mode: String, subject: Control) -> void:
	var column: VBoxContainer = VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.get_node(mode).add_child(column)
	var grid: HFlowContainer = HFlowContainer.new()
	column.add_child(grid)
	_select_buttons.append(_add_tool_button(grid, "Select", "Put the brush away and select nodes as usual (Esc).", null))
	for tool: LandscapeTool in _tools:
		if tool.get_mode() != mode:
			continue
		if tool is LandscapeShapeTool:
			(tool as LandscapeShapeTool).updated.connect(_on_tool_updated.bind(tool))
		_tool_buttons[tool.get_id()] = _add_tool_button(grid, tool.get_title(), tool.get_description(), tool)
	column.add_child(HSeparator.new())
	if subject != null:
		column.add_child(subject)
	_tool_options[mode] = VBoxContainer.new()
	column.add_child(_tool_options[mode])
	_brush_options[mode] = VBoxContainer.new()
	column.add_child(_brush_options[mode])


func _add_tool_button(parent: Control, text: String, tooltip: String, tool: LandscapeTool) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.tooltip_text = tooltip
	button.toggle_mode = true
	button.pressed.connect(func() -> void: tool_selected.emit(tool))
	parent.add_child(button)
	return button


func _build_brush(brush: LandscapeBrush) -> void:
	var parent: VBoxContainer = _brush_options[_tool.get_mode()]
	parent.add_child(HSeparator.new())
	_size_slider = LandscapeUI.add_slider(parent, "Brush size", brush, &"radius", 0.5, 256.0, 0.1, _on_changed, "Radius of the brush. Shortcut: [ and ]", "m", false, true)
	if _tool.is_soft():
		_build_soft_brush(parent, brush)
	var hint: Label = Label.new()
	hint.text = HINT if _tool.is_soft() else HINT_HARD
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.modulate.a = 0.6
	parent.add_child(hint)


func _build_soft_brush(parent: Control, brush: LandscapeBrush) -> void:
	LandscapeUI.add_slider(parent, "Strength", brush, &"strength", 0.01, 1.0, 0.01, _on_changed)
	LandscapeUI.add_slider(parent, "Falloff", brush, &"falloff", 0.0, 1.0, 0.01, _on_changed, "Share of the brush that fades out towards its edge.")
	if not _tool.uses_alpha():
		return
	LandscapeUI.add_choice(parent, "Falloff shape", brush, &"falloff_shape", FALLOFFS, _on_changed)
	var shapes: ItemList = ItemList.new()
	shapes.max_columns = 0
	shapes.icon_mode = ItemList.ICON_MODE_TOP
	shapes.fixed_icon_size = Vector2i(48, 48)
	shapes.fixed_column_width = 72
	shapes.auto_height = true
	shapes.add_item("Circle")
	var files: PackedStringArray = LandscapeBrushSettings.list_alphas()
	for file: String in files:
		var texture: Texture2D = load(LandscapeBrushSettings.BRUSH_DIR + file) as Texture2D
		var index: int = shapes.add_item(file.get_basename(), texture)
		shapes.set_item_tooltip(index, file)
	shapes.select(files.find(_settings.get_alpha_name(_tool)) + 1)
	shapes.item_selected.connect(func(index: int) -> void:
		_settings.set_alpha(_tool, "" if index == 0 else files[index - 1])
		_on_changed()
		# Shows or hides the rows that only matter for an image brush.
		show_tool.call_deferred(_tool))
	parent.add_child(shapes)
	if brush.alpha != null:
		LandscapeUI.add_slider(parent, "Rotation", self, &"alpha_degrees", -180.0, 180.0, 1.0, _on_changed, "", "°")
		LandscapeUI.add_check(parent, "Fixed to the ground", brush, &"alpha_tiled", _on_changed, "Repeat the image over the terrain as a pattern instead of moving it with the brush.")
		LandscapeUI.add_slider(parent, "Pattern size", brush, &"alpha_tile_size", 0.5, 256.0, 0.1, _on_changed, "", "m", false, true)


## Brush image rotation of the active tool, in degrees for the slider.
var alpha_degrees: float:
	get:
		return rad_to_deg(_settings.get_brush(_tool).alpha_rotation)
	set(value):
		_settings.get_brush(_tool).alpha_rotation = deg_to_rad(value)


## Not at once: the button that caused it may be among those replaced.
func _on_tool_updated(tool: LandscapeTool) -> void:
	if tool == _tool:
		_show_again.call_deferred()


func _show_again() -> void:
	show_tool(_tool)


func _on_changed() -> void:
	settings_changed.emit()


## Layer changes also decide whether there is anything to paint with.
func _on_layer_selected(index: int) -> void:
	for tool: LandscapeTool in _tools:
		_tool_buttons[tool.get_id()].disabled = not _landscape_usable or (tool.get_mode() == "Paint" and index < 0)
	layer_selected.emit(index)


## Painting and drawing paths start right away; elsewhere only a brush in hand is exchanged.
func _on_tab_changed(index: int) -> void:
	var mode: String = MODES[index]
	if (_tool == null and mode not in ["Paint", "Splines"]) or (_tool != null and _tool.get_mode() == mode):
		return
	_pick_first_tool(mode)


## Keeps a paint tool that is already in hand.
func _on_layer_clicked() -> void:
	if _tool == null or _tool.get_mode() != "Paint":
		_pick_first_tool("Paint")


## Chunks are only changed after a tool was picked on purpose.
func _pick_first_tool(mode: String) -> void:
	for tool: LandscapeTool in _tools:
		if tool.get_mode() == mode and mode != "Manage" and not _tool_buttons[tool.get_id()].disabled:
			tool_selected.emit(tool)
			return
	tool_selected.emit(null)

@tool
extends EditorPlugin
## Editor side of the Landscape terrain toolset: connects the dock, the brush
## tools and the 3D viewport, and saves terrain data together with the scene.

const SETTINGS_SECTION: String = "landscape"
const SETTINGS_KEY: String = "brushes"
const FOLDER_SUFFIX: String = "_landscape"
const SIZE_STEP: float = 1.1
const COLOR_NORMAL: Color = Color(0.35, 0.75, 1.0, 0.95)
const COLOR_INVERTED: Color = Color(1.0, 0.45, 0.3, 0.95)
const COLOR_UNUSABLE: Color = Color(0.7, 0.7, 0.7, 0.4)
## How close to a point of a shape a click has to be, as a share of the distance.
const GRAB_REACH: float = 0.025
## Farther than this, in pixels, a click is a drag.
const CLICK_REACH: float = 6.0
const COLOR_SMOOTH: Color = Color(0.5, 1.0, 0.55, 0.95)

var _dock: LandscapeDock
var _gizmo: LandscapeBrushGizmo
var _settings: LandscapeBrushSettings = LandscapeBrushSettings.new()
var _stroke: LandscapeStroke = LandscapeStroke.new()
var _smooth: LandscapeSmoothTool = LandscapeSmoothTool.new()
var _paint_smooth: LandscapePaintSmoothTool = LandscapePaintSmoothTool.new()
var _chunks: LandscapeChunkStroke = LandscapeChunkStroke.new()
var _new_dialog: LandscapeNewDialog
var _paths: LandscapePathTool = LandscapePathTool.new()
var _path_tools: Array[LandscapePathTool] = [_paths, LandscapeRiverTool.new(), LandscapeTunnelTool.new()]
var _mesh_place: LandscapeMeshPlaceTool = LandscapeMeshPlaceTool.new()
var _mesh_smooth: LandscapeMeshSmoothTool = LandscapeMeshSmoothTool.new()
var _mesh_paint: LandscapeMeshPaintTool = LandscapeMeshPaintTool.new()
## The mesh brush that is painting; Shift may have picked another than _tool.
var _mesh_stroke: LandscapeMeshTool
var _mesh_gizmo: LandscapeMeshPieceGizmo = LandscapeMeshPieceGizmo.new()
var _path_gizmo: LandscapeSplineGizmo = LandscapeSplineGizmo.new()
var _pressed_at: Vector2
var _tools: Array[LandscapeTool] = [
	LandscapeChunkTool.new(true), LandscapeChunkTool.new(false),
	LandscapeSculptTool.new(), _smooth, LandscapeFlattenTool.new(), LandscapeRampTool.new(),
	LandscapeNoiseTool.new(), LandscapeErosionTool.new(), LandscapeHydroTool.new(),
	LandscapeHoleTool.new(), LandscapeMirrorTool.new(), LandscapeRegionTool.new(),
	LandscapePaintTool.new(), _paint_smooth, LandscapePaintNoiseTool.new(),
	_path_tools[0], _path_tools[1], _path_tools[2],
	_mesh_place, LandscapeMeshSculptTool.new(), _mesh_smooth, LandscapeMeshFlattenTool.new(),
	LandscapeMeshNoiseTool.new(), _mesh_paint,
]
var _layer: int = -1
var _overlay: bool = false
var _tool: LandscapeTool
var _landscape: Landscape
## False while the panel shows the only landscape of the scene without it being selected.
var _is_selected: bool = false
var _search_queued: bool = false
## Whether the last copy, by shortcut, had a mesh piece in it.
var _has_copied_piece: bool = false
var _is_pasting: bool = false
var _pasted: Array[LandscapeMeshPiece] = []
## Pieces already moved out of another one, by instance id.
var _settled: Dictionary[int, bool] = {}
var _camera: Camera3D
var _mouse: Vector2
var _hovering: bool = false


func _enter_tree() -> void:
	_settings.load_from(EditorInterface.get_editor_settings().get_project_metadata(SETTINGS_SECTION, SETTINGS_KEY, {}))
	_gizmo = LandscapeBrushGizmo.new()
	_dock = LandscapeDock.new()
	_dock.setup(_tools, _settings, get_undo_redo())
	_dock.layer_selected.connect(_on_layer_selected)
	_dock.overlay_toggled.connect(_on_overlay_toggled)
	_dock.tool_selected.connect(_select_tool)
	_dock.settings_changed.connect(_store_settings)
	_dock.new_pressed.connect(_on_new_pressed)
	add_dock(_dock)
	_new_dialog = LandscapeNewDialog.new()
	_new_dialog.data_ready.connect(_on_data_ready)
	EditorInterface.get_base_control().add_child(_new_dialog)
	scene_saved.connect(_on_scene_saved)
	scene_changed.connect(_on_scene_changed)
	get_tree().node_added.connect(_on_node_changed)
	get_tree().node_removed.connect(_on_node_changed)
	_queue_search()
	add_node_3d_gizmo_plugin(_mesh_gizmo)
	add_node_3d_gizmo_plugin(_path_gizmo)
	_mesh_place.placed.connect(_select_piece, CONNECT_DEFERRED)
	for tool: LandscapePathTool in _path_tools:
		tool.picked.connect(_on_path_picked, CONNECT_DEFERRED)
		tool.notice.connect(func(text: String) -> void: LandscapeManagePanel.tell(text))
	_mesh_place.refused.connect(func(text: String) -> void: LandscapeManagePanel.tell(text, true))


func _exit_tree() -> void:
	get_tree().node_added.disconnect(_on_node_changed)
	get_tree().node_removed.disconnect(_on_node_changed)
	_end_strokes()
	remove_node_3d_gizmo_plugin(_mesh_gizmo)
	remove_node_3d_gizmo_plugin(_path_gizmo)
	_new_dialog.queue_free()
	_on_overlay_toggled(false)
	_gizmo.free_rids()
	remove_dock(_dock)
	_dock.queue_free()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		# The button release may never arrive once another window has focus.
		_end_strokes()


func _handles(object: Object) -> bool:
	return object is Landscape or object is LandscapeSpline or object is LandscapeMeshPiece


func _edit(object: Object) -> void:
	_end_strokes()
	var had_overlay: bool = _overlay
	_on_overlay_toggled(false)
	var path: LandscapeSpline = object as LandscapeSpline
	var landscape: Landscape = path.get_landscape() if path != null else object as Landscape
	if object is LandscapeMeshPiece:
		landscape = (object as LandscapeMeshPiece).get_landscape()
	_is_selected = object != null
	if not _is_selected:
		landscape = LandscapeFinder.find_only(EditorInterface.get_edited_scene_root())
	var is_same: bool = is_instance_valid(_landscape) and _landscape == landscape
	_landscape = landscape
	_gizmo.hide()
	_dock.show_landscape(_landscape)
	if had_overlay and is_same and _is_selected:
		_dock.show_overlay()
	_dock.show_piece(object as LandscapeMeshPiece)
	if path != null and _landscape != null:
		_dock.show_mode("Splines")
		_select_tool(_get_path_tool(path))
		_get_path_tool(path).select(path)
	if object is LandscapeMeshPiece and _landscape != null:
		_dock.show_mode("Mesh")
	if _landscape == null or not _is_selected:
		_select_tool(null)
	elif _tool is LandscapeShapeTool:
		(_tool as LandscapeShapeTool).setup(_landscape, get_undo_redo())


func _make_visible(visible: bool) -> void:
	if visible:
		_dock.make_visible()
	else:
		_edit(null)


func _on_scene_changed(_root: Node) -> void:
	_queue_search()


func _on_node_changed(node: Node) -> void:
	if node is Landscape:
		_queue_search()
	var piece: LandscapeMeshPiece = node as LandscapeMeshPiece
	if piece != null and piece.is_inside_tree() and (_is_pasting or piece.get_parent() is LandscapeMeshPiece):
		_settle_pasted.call_deferred(piece)


## Godot pastes into the selected node, but a piece only works directly below the
## landscape. So with a piece selected, the landscape is selected first.
func _input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var focus: Control = get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	var editor_settings: EditorSettings = EditorInterface.get_editor_settings()
	var selected: Array[Node] = EditorInterface.get_selection().get_selected_nodes()
	if editor_settings.is_shortcut("scene_tree/copy_node", event) or editor_settings.is_shortcut("scene_tree/cut_node", event):
		_has_copied_piece = selected.any(func(node: Node) -> bool: return node is LandscapeMeshPiece)
	elif _has_copied_piece and editor_settings.is_shortcut("scene_tree/paste_node", event):
		_is_pasting = true
		_end_pasting.call_deferred()
		if not selected.is_empty() and selected.all(func(node: Node) -> bool: return node is LandscapeMeshPiece):
			var landscape: Landscape = (selected[0] as LandscapeMeshPiece).get_landscape()
			if landscape != null:
				_select_node(landscape)


func _end_pasting() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	_is_pasting = false


## Puts a pasted piece below the landscape and beside its original, so that it shows.
func _settle_pasted(piece: LandscapeMeshPiece) -> void:
	if not is_instance_valid(piece) or not piece.is_inside_tree():
		return
	var holder: LandscapeMeshPiece = piece.get_parent() as LandscapeMeshPiece
	if holder != null:
		# Pasted with the menu. Only what the user just did: a scene that is being
		# opened, or an undo, must stay as it is.
		if holder.get_landscape() == null or _settled.has(piece.get_instance_id()) or not piece in EditorInterface.get_selection().get_selected_nodes():
			return
		_settled[piece.get_instance_id()] = true
		var landscape: Landscape = holder.get_landscape()
		var undo_redo: EditorUndoRedoManager = get_undo_redo()
		undo_redo.create_action("Move Mesh Piece to Landscape", UndoRedo.MERGE_DISABLE, landscape)
		undo_redo.add_do_method(piece, &"reparent", landscape, false)
		undo_redo.add_do_property(piece, &"name", _free_name(landscape, piece.name))
		undo_redo.add_undo_method(piece, &"reparent", holder, false)
		undo_redo.commit_action()
	piece.refresh()
	var offset: Vector2i = piece.find_free_offset()
	if offset != Vector2i.ZERO:
		piece.position += Vector3(offset.x, 0.0, offset.y) * piece.data.spacing
		piece.refresh()
	# Several pieces can be pasted at once.
	if _pasted.is_empty():
		_select_pasted.call_deferred()
	_pasted.append(piece)


func _select_pasted() -> void:
	var pieces: Array[LandscapeMeshPiece] = _pasted.duplicate()
	_pasted.clear()
	_select_piece(pieces[0])
	for piece: LandscapeMeshPiece in pieces.slice(1):
		EditorInterface.get_selection().add_node(piece)


func _free_name(parent: Node, wanted: String) -> String:
	var base: String = wanted.rstrip("0123456789")
	var number: int = 2
	while parent.has_node(NodePath(base + str(number))):
		number += 1
	return base + str(number)


## Not at once: a node that was just added has no owner yet.
func _queue_search() -> void:
	if not _search_queued:
		_search_queued = true
		_search.call_deferred()


## Offers the only landscape of the scene while none is selected.
func _search() -> void:
	_search_queued = false
	if not is_inside_tree() or (_is_selected and is_instance_valid(_landscape) and _landscape.is_inside_tree()):
		return
	var shown: Landscape = _landscape if is_instance_valid(_landscape) else null
	if shown == null or shown != LandscapeFinder.find_only(EditorInterface.get_edited_scene_root()):
		_edit(null)


## The 3D view only passes its input on while the node is selected.
func _select_node(node: Node) -> void:
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(node)
	EditorInterface.edit_node(node)


## When a path was selected in the scene tree, that follows a click on another one.
func _on_path_picked(path: LandscapeSpline) -> void:
	if not is_instance_valid(path) or not path.is_inside_tree():
		return
	var tool: LandscapePathTool = _get_path_tool(path)
	if tool != _tool:
		_select_tool(tool)
		tool.select(path)
	var selected: Array[Node] = EditorInterface.get_selection().get_selected_nodes()
	if selected.any(func(node: Node) -> bool: return node is LandscapeSpline):
		var point: int = tool.point
		_select_node(path)
		tool.point = point


func _get_path_tool(path: LandscapeSpline) -> LandscapePathTool:
	for tool: LandscapePathTool in _path_tools:
		if tool.handles(path):
			return tool
	return _paths


## Puts the tool away, so that the arrows of the piece can be used.
func _select_piece(piece: LandscapeMeshPiece) -> void:
	if is_instance_valid(piece) and piece.is_inside_tree():
		_select_tool(null)
		_select_node(piece)


func _process(delta: float) -> void:
	_path_gizmo.set_seen_through(_dock.is_mode_shown("Splines"))
	if _tool == null or not _can_edit():
		return
	if _tool is LandscapeShapeTool:
		_process_shape(_tool as LandscapeShapeTool)
		return
	if not _hovering:
		_gizmo.hide()
		return
	if _tool is LandscapeChunkTool:
		_process_chunks()
		return
	if _tool is LandscapeMeshTool:
		_process_mesh(delta)
		return
	var hit: Dictionary = _pick()
	if not hit["hit"]:
		_stroke.lift()
		_gizmo.hide()
		return
	var local: Vector3 = _landscape.to_local(hit["position"])
	var center: Vector2 = Vector2(local.x, local.z)
	if _stroke.is_active():
		_stroke.update(center, delta)
	var color: Color = COLOR_NORMAL
	var brush: LandscapeBrush = _settings.get_brush(_tool)
	if _tool == _smoother() or (_tool.is_soft() and Input.is_key_pressed(KEY_SHIFT)):
		color = COLOR_SMOOTH
	elif Input.is_key_pressed(KEY_CTRL):
		color = COLOR_INVERTED
	_gizmo.draw(_landscape, center, brush, color, _camera, _tool.is_soft())


func _forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> int:
	if _tool == null or not _can_edit():
		return AFTER_GUI_INPUT_PASS
	if event is InputEventMouse:
		_camera = camera
		_mouse = (event as InputEventMouse).position
		_hovering = true
	if event is InputEventMouseMotion:
		return AFTER_GUI_INPUT_STOP if _stroke.is_active() or _chunks.is_active() or _mesh_stroke != null or (_tool is LandscapeShapeTool and event.button_mask & MOUSE_BUTTON_MASK_LEFT) else AFTER_GUI_INPUT_PASS
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_pressed_at = button.position
			if _tool is LandscapeChunkTool:
				_end_strokes()
				_chunks.begin(_landscape, (_tool as LandscapeChunkTool).adding != button.ctrl_pressed, get_undo_redo())
				_process_chunks()
			elif _tool is LandscapeShapeTool:
				_press_shape(_tool as LandscapeShapeTool, button)
			elif _tool is LandscapeMeshTool:
				_begin_mesh_stroke(button)
			else:
				_begin_stroke(button)
		else:
			if _tool == _mesh_place and button.position.distance_to(_pressed_at) < CLICK_REACH:
				# Too short for a new piece: a click on one selects it.
				var hit: Dictionary = _pick_mesh()
				if hit["hit"]:
					_mesh_place.cancel()
					_select_piece.call_deferred(hit["piece"])
					return AFTER_GUI_INPUT_STOP
			if _tool is LandscapeShapeTool:
				# The pointer may have moved since the last frame.
				_process_shape(_tool as LandscapeShapeTool)
			_end_strokes()
		# Even a miss is ours: selecting something else mid-sculpt is never wanted.
		return AFTER_GUI_INPUT_STOP
	var key: InputEventKey = event as InputEventKey
	if key != null and key.pressed:
		var result: int = _on_key(key)
		if result == AFTER_GUI_INPUT_STOP:
			# The return value stops the 3D view only: Delete would still reach the
			# scene tree and offer to delete the Landscape node.
			_dock.get_viewport().set_input_as_handled()
		return result
	return AFTER_GUI_INPUT_PASS


func _get_unsaved_status(for_scene: String) -> String:
	if for_scene != "":
		return ""
	for landscape: Landscape in _open_landscapes():
		if landscape.data.is_modified() or _has_modified_piece(landscape):
			return "Landscape terrain has unsaved changes."
	return ""


## Godot calls this for every scene that is saved, without saying which. Terrain of
## scenes with unsaved changes waits for _on_scene_saved(): written now, it would no
## longer fit a scene that is closed without saving.
func _save_external_data() -> void:
	var unsaved: PackedStringArray = EditorInterface.get_unsaved_scenes()
	for root: Node in EditorInterface.get_open_scene_roots():
		if root.scene_file_path == "" or unsaved.has(root.scene_file_path):
			continue
		for landscape: Landscape in _landscapes_in(root):
			if landscape.data.is_modified() and not _needs_new_file(landscape):
				_save(landscape.data, landscape.data.resource_path)
			_save_pieces(landscape, false)


## Runs right before a scene is written. New terrain gets its file here, so that the scene
## points at it at once: when Godot closes after saving, there is no second save.
func _apply_changes() -> void:
	var unsaved: PackedStringArray = EditorInterface.get_unsaved_scenes()
	for root: Node in EditorInterface.get_open_scene_roots():
		if root.scene_file_path == "" or not (root == EditorInterface.get_edited_scene_root() or unsaved.has(root.scene_file_path)):
			continue
		for landscape: Landscape in _landscapes_in(root):
			if _needs_new_file(landscape):
				_save(landscape.data, _default_path(landscape))
			_save_new_pieces(landscape)


## Terrain that still has no file of its own gets one here: a new scene, or one after
## Save As, only has its path now. The scene is then saved once more to point at it.
func _on_scene_saved(path: String) -> void:
	if not _is_open(path):
		# Save As: the scene gets its new path right after this signal.
		await get_tree().process_frame
	var moved: bool = false
	for root: Node in EditorInterface.get_open_scene_roots():
		if root.scene_file_path != path:
			continue
		for landscape: Landscape in _landscapes_in(root):
			if not _needs_new_file(landscape):
				if landscape.data.is_modified():
					_save(landscape.data, landscape.data.resource_path)
			elif root == EditorInterface.get_edited_scene_root():
				moved = _save(landscape.data, _default_path(landscape)) or moved
			elif landscape.data.is_modified():
				LandscapeManagePanel.tell("Open %s and save it once more to store its terrain." % path.get_file(), true)
			moved = _save_pieces(landscape, root == EditorInterface.get_edited_scene_root()) or moved
	if moved:
		# Not call_deferred(): saving shows a progress dialog, which is not allowed there.
		await get_tree().process_frame
		EditorInterface.save_scene()


func _is_open(path: String) -> bool:
	for root: Node in EditorInterface.get_open_scene_roots():
		if root.scene_file_path == path:
			return true
	return false


## True for terrain inside a scene file or a .tres file, and after Save As, when it
## still is the file of the original scene.
func _needs_new_file(landscape: Landscape) -> bool:
	var path: String = landscape.data.resource_path
	if path == "" or path.contains("::") or path.get_extension() != "res":
		return true
	var home: String = _home_scene(landscape)
	return home != "" and LandscapeMeshPiece.is_of_other_scene(path, home)


## The scene file that a landscape belongs to.
func _home_scene(landscape: Landscape) -> String:
	if landscape.scene_file_path != "" or landscape.owner == null:
		return landscape.scene_file_path
	return landscape.owner.scene_file_path


func _save(data: LandscapeData, path: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var error: Error = data.save_atomic(path)
	if error != OK:
		EditorInterface.get_editor_toaster().push_toast("Landscape terrain was not saved: %s" % error_string(error), EditorToaster.SEVERITY_ERROR)
	else:
		# Writes the index of file IDs too. It still names the temporary file that was
		# renamed, and a game started now, or after closing Godot, would miss the terrain.
		EditorInterface.get_resource_filesystem().update_file(path)
	return error == OK


## <scene folder>/<scene name>_landscape/data.res, with a number for further ones.
func _default_path(landscape: Landscape) -> String:
	var home: String = _home_scene(landscape)
	if home == "":
		return ""
	var folder: String = home.get_basename() + FOLDER_SUFFIX + "/"
	var path: String = folder + "data.res"
	var number: int = 2
	while FileAccess.file_exists(path):
		path = folder + "data_%d.res" % number
		number += 1
	return path


func _pieces_in(landscape: Landscape) -> Array[LandscapeMeshPiece]:
	var out: Array[LandscapeMeshPiece] = []
	for node: Node in landscape.get_children():
		if node is LandscapeMeshPiece and (node as LandscapeMeshPiece).data != null:
			out.append(node)
	return out


func _has_modified_piece(landscape: Landscape) -> bool:
	for piece: LandscapeMeshPiece in _pieces_in(landscape):
		if piece.data.is_modified():
			return true
	return false


## Mesh pieces get files next to the terrain; inside the scene they would be huge.
## True when a piece got a new file, which the scene does not point at yet.
func _save_pieces(landscape: Landscape, may_move: bool) -> bool:
	var moved: bool = false
	var home: String = _home_scene(landscape)
	for piece: LandscapeMeshPiece in _pieces_in(landscape):
		var is_new: bool = piece.needs_file(home)
		if (is_new and (not may_move or home == "")) or not (is_new or piece.data.is_modified()):
			continue
		var error: Error = piece.save_data(home)
		if error != OK:
			EditorInterface.get_editor_toaster().push_toast("Mesh piece was not saved: %s" % error_string(error), EditorToaster.SEVERITY_ERROR)
		else:
			moved = moved or is_new
	return moved


## Leaves the files of existing pieces alone, as the scene is not written yet.
func _save_new_pieces(landscape: Landscape) -> void:
	var home: String = _home_scene(landscape)
	for piece: LandscapeMeshPiece in _pieces_in(landscape):
		if home != "" and piece.needs_file(home):
			piece.save_data(home)


func _open_landscapes() -> Array[Landscape]:
	var out: Array[Landscape] = []
	for root: Node in EditorInterface.get_open_scene_roots():
		out.append_array(_landscapes_in(root))
	return out


func _landscapes_in(root: Node) -> Array[Landscape]:
	var out: Array[Landscape] = []
	var nodes: Array[Node] = root.find_children("*", "Landscape", true, false)
	nodes.push_front(root)
	for node: Node in nodes:
		var landscape: Landscape = node as Landscape
		if landscape != null and landscape.data != null and landscape.data.is_valid():
			out.append(landscape)
	return out


func _can_edit() -> bool:
	return is_instance_valid(_landscape) and _landscape.is_inside_tree() and _landscape.data != null and _landscape.data.is_valid()


func _pick() -> Dictionary:
	if not is_instance_valid(_camera):
		return {"hit": false}
	return _landscape.raycast_terrain(_camera.project_ray_origin(_mouse), _camera.project_ray_normal(_mouse), _camera.far, true)


func _pick_mesh() -> Dictionary:
	if not is_instance_valid(_camera):
		return {"hit": false}
	return LandscapeMeshTool.pick(_landscape, _camera.project_ray_origin(_mouse), _camera.project_ray_normal(_mouse), _camera.far)


## Points of a path lie on the mesh pieces that the path will be over.
func _pick_for(shape: LandscapeShapeTool) -> Dictionary:
	if shape is LandscapePathTool:
		var hit: Dictionary = _pick_mesh()
		var path: LandscapeSpline = (shape as LandscapePathTool).get_path_node()
		var weight: float = path.weight if path != null else LandscapeSpline.DEFAULT_WEIGHT
		if hit["hit"] and weight >= (hit["piece"] as LandscapeMeshPiece).weight:
			return hit
	return _pick()


func _process_mesh(delta: float) -> void:
	var hit: Dictionary = _pick_mesh()
	var brush: LandscapeBrush = _settings.get_brush(_tool)
	if _mesh_stroke != null and hit["hit"] and hit["piece"] == _mesh_stroke.get_piece():
		_mesh_stroke.update(hit, brush, delta)
	if not is_instance_valid(_camera):
		return
	_gizmo.begin(_landscape, _camera)
	LandscapeMeshPlaceTool.draw_pieces(_landscape, _gizmo)
	if hit["hit"]:
		var color: Color = COLOR_NORMAL
		if _tool == _mesh_smooth or Input.is_key_pressed(KEY_SHIFT):
			color = COLOR_SMOOTH
		elif Input.is_key_pressed(KEY_CTRL):
			color = COLOR_INVERTED
		var to_landscape: Transform3D = _landscape.global_transform.affine_inverse()
		_gizmo.add_disc(to_landscape * (hit["position"] as Vector3), (to_landscape.basis * (hit["normal"] as Vector3)).normalized(), brush.radius, color)
	_gizmo.finish()


func _begin_mesh_stroke(event: InputEventMouseButton) -> void:
	_end_strokes()
	var hit: Dictionary = _pick_mesh()
	if not hit["hit"]:
		return
	var brush: LandscapeBrush = _settings.get_brush(_tool)
	brush.invert = event.ctrl_pressed
	_mesh_stroke = _mesh_smooth if event.shift_pressed else _tool as LandscapeMeshTool
	_mesh_stroke.begin(hit["piece"], hit, brush, get_undo_redo())


func _process_chunks() -> void:
	if not is_instance_valid(_camera):
		return
	var adding: bool = (_tool as LandscapeChunkTool).adding != Input.is_key_pressed(KEY_CTRL)
	if _chunks.is_active():
		adding = _chunks.is_adding()
	var chunk: Vector2i = _pick_chunk(adding)
	if _chunks.is_active() and chunk != LandscapeChunkTool.NONE:
		_chunks.touch(chunk)
		# Adding on the near side renumbers the chunks.
		chunk = _pick_chunk(adding)
	if chunk == LandscapeChunkTool.NONE:
		_gizmo.hide()
		return
	var color: Color = COLOR_SMOOTH if adding else COLOR_INVERTED
	if not _chunks.is_active() and not LandscapeChunkStroke.can_change(_landscape.data, chunk, adding):
		color = COLOR_UNUSABLE
	_gizmo.draw_chunk(_landscape, chunk, color, _camera)


func _pick_chunk(adding: bool) -> Vector2i:
	return LandscapeChunkTool.pick(_landscape, _camera.project_ray_origin(_mouse), _camera.project_ray_normal(_mouse), _camera.far, adding)


func _process_shape(shape: LandscapeShapeTool) -> void:
	# A shape stays visible while the pointer is elsewhere, for example over the panel.
	if not is_instance_valid(_camera):
		_camera = EditorInterface.get_editor_viewport_3d(0).get_camera_3d()
	if _hovering:
		var hit: Dictionary = _pick_for(shape)
		if hit["hit"]:
			shape.move(_landscape.to_local(hit["position"]))
			if shape is LandscapePathTool:
				_aim(shape)
				(shape as LandscapePathTool).placing = Input.is_key_pressed(KEY_CTRL)
				(shape as LandscapePathTool).hover(_landscape.to_local(hit["position"]), _reach_at(hit["position"]))
	_gizmo.begin(_landscape, _camera)
	shape.draw(_gizmo)
	_gizmo.finish()


func _press_shape(shape: LandscapeShapeTool, event: InputEventMouseButton) -> void:
	var hit: Dictionary = _pick_for(shape)
	if hit["hit"]:
		_aim(shape)
		if shape is LandscapePathTool:
			(shape as LandscapePathTool).placing = event.ctrl_pressed
		shape.press(_landscape.to_local(hit["position"]), _reach_at(hit["position"]))


func _aim(shape: LandscapeShapeTool) -> void:
	var to_landscape: Transform3D = _landscape.global_transform.affine_inverse()
	shape.aim(to_landscape * _camera.project_ray_origin(_mouse), (to_landscape.basis * _camera.project_ray_normal(_mouse)).normalized())


func _reach_at(place: Vector3) -> float:
	return place.distance_to(_camera.global_position) * GRAB_REACH


func _end_strokes() -> void:
	_stroke.end()
	_chunks.end()
	if _mesh_stroke != null:
		_mesh_stroke.end()
		_mesh_stroke = null
	if _tool is LandscapeShapeTool:
		(_tool as LandscapeShapeTool).release()


func _on_new_pressed() -> void:
	if EditorInterface.get_edited_scene_root() == null:
		LandscapeManagePanel.tell("Open or create a scene first.", true)
		return
	_new_dialog.reset_size()
	_new_dialog.popup_centered()


## Fills the selected landscape when it has no terrain yet, otherwise adds a node.
func _on_data_ready(data: LandscapeData) -> void:
	var ground: LandscapeMaterial = LandscapeNewDialog.make_ground() if _new_dialog.has_ground else null
	var undo_redo: EditorUndoRedoManager = get_undo_redo()
	if is_instance_valid(_landscape) and _landscape.is_inside_tree() and not _can_edit():
		undo_redo.create_action("Landscape: New Terrain", UndoRedo.MERGE_DISABLE, _landscape)
		undo_redo.add_do_property(_landscape, &"data", data)
		undo_redo.add_undo_property(_landscape, &"data", _landscape.data)
		if _landscape.material == null:
			undo_redo.add_do_property(_landscape, &"material", ground)
			undo_redo.add_undo_property(_landscape, &"material", null)
		undo_redo.add_do_method(self, &"_refresh_dock")
		undo_redo.add_undo_method(self, &"_refresh_dock")
		undo_redo.commit_action()
		return
	var root: Node = EditorInterface.get_edited_scene_root()
	if root == null:
		return
	var landscape: Landscape = Landscape.new()
	landscape.name = "Landscape"
	landscape.data = data
	landscape.material = ground
	# The grid starts at the node, so this puts the middle of the ground at the origin.
	var size: Vector2 = Vector2(data.get_vertex_count() - Vector2i.ONE) * data.vertex_spacing
	landscape.position = Vector3(-size.x * 0.5, 0.0, -size.y * 0.5)
	undo_redo.create_action("Landscape: New Landscape", UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(root, &"add_child", landscape, true)
	undo_redo.add_do_property(landscape, &"owner", root)
	undo_redo.add_do_reference(landscape)
	undo_redo.add_undo_method(root, &"remove_child", landscape)
	undo_redo.commit_action()
	_select_node(landscape)


func _refresh_dock() -> void:
	_edit(_landscape if _is_selected and is_instance_valid(_landscape) else null)


func _begin_stroke(event: InputEventMouseButton) -> void:
	_stroke.end()
	var hit: Dictionary = _pick()
	if not hit["hit"]:
		return
	var brush: LandscapeBrush = _settings.get_brush(_tool)
	brush.invert = event.ctrl_pressed
	var tool: LandscapeTool = _smoother() if event.shift_pressed and _tool.is_soft() else _tool
	_stroke.begin(_landscape, tool, brush, _landscape.to_local(hit["position"]), get_undo_redo())


func _on_key(key: InputEventKey) -> int:
	# Physical keys, so the shortcuts also work with a Cyrillic layout.
	var shape: LandscapeShapeTool = _tool as LandscapeShapeTool
	var plain: bool = not (key.ctrl_pressed or key.alt_pressed or key.shift_pressed or key.meta_pressed)
	match key.physical_keycode:
		KEY_ENTER, KEY_KP_ENTER when shape != null and shape.can_apply():
			shape.apply_shape()
		KEY_R when plain and shape != null and shape.rotate_shape():
			pass
		KEY_DELETE, KEY_BACKSPACE when shape != null and shape.remove_selected():
			pass
		KEY_ESCAPE when shape != null and shape.cancel():
			pass
		KEY_BRACKETLEFT when _tool.uses_brush():
			_resize(1.0 / SIZE_STEP)
		KEY_BRACKETRIGHT when _tool.uses_brush():
			_resize(SIZE_STEP)
		KEY_ESCAPE:
			_select_tool(null)
		_:
			return AFTER_GUI_INPUT_PASS
	return AFTER_GUI_INPUT_STOP


func _resize(factor: float) -> void:
	var brush: LandscapeBrush = _settings.get_brush(_tool)
	brush.radius = clampf(brush.radius * factor, 0.5, 256.0)
	_dock.refresh_size()
	_store_settings()


func _select_tool(tool: LandscapeTool) -> void:
	if tool != null and not _is_selected and _can_edit():
		_select_node(_landscape)
	_end_strokes()
	_tool = tool if _can_edit() else null
	_hovering = false
	_gizmo.hide()
	if _tool is LandscapeShapeTool:
		(_tool as LandscapeShapeTool).setup(_landscape, get_undo_redo())
	_mesh_paint.landscape = _landscape
	_dock.show_tool(_tool)


## The tool that Shift switches to.
func _smoother() -> LandscapeTool:
	return _paint_smooth if _tool.get_mode() == "Paint" else _smooth


func _on_layer_selected(index: int) -> void:
	_layer = index
	for tool: LandscapeTool in _tools:
		if tool is LandscapePaintBaseTool:
			(tool as LandscapePaintBaseTool).layer = maxi(index, 0)
	if index < 0 and _tool is LandscapePaintBaseTool:
		_select_tool(null)
	_show_overlay()


func _on_overlay_toggled(on: bool) -> void:
	_overlay = on
	_show_overlay()


func _show_overlay() -> void:
	if is_instance_valid(_landscape):
		_landscape.set_debug_weight_layer(_layer if _overlay else -1)


func _store_settings() -> void:
	EditorInterface.get_editor_settings().set_project_metadata(SETTINGS_SECTION, SETTINGS_KEY, _settings.to_dictionary(_tools))

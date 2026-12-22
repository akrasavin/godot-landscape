extends "res://tests/landscape/assert.gd"


func _layer(label: String) -> LandscapeLayer:
	var layer: LandscapeLayer = LandscapeLayer.new()
	layer.layer_name = label
	return layer


func _names(landscape: Landscape) -> String:
	var out: PackedStringArray = []
	for layer: LandscapeLayer in landscape.material.layers:
		out.append(layer.layer_name)
	return ",".join(out)


## Layers A, B, C with vertex (5, 5) fully C and (9, 9) half A, half B.
func _make() -> Landscape:
	var landscape: Landscape = Landscape.new()
	landscape.data = LandscapeData.new()
	landscape.data.create(31, Vector2i(2, 2), 1.0)
	landscape.material = LandscapeMaterial.new()
	landscape.material.layers = [_layer("A"), _layer("B"), _layer("C")]
	landscape.data.set_weights(5, 5, PackedByteArray([0, 0, 255, 0, 0, 0, 0, 0]))
	landscape.data.set_weights(9, 9, PackedByteArray([128, 127, 0, 0, 0, 0, 0, 0]))
	root.add_child(landscape)
	return landscape


func test_move_layer_carries_its_paint() -> void:
	var landscape: Landscape = _make()
	var history: UndoRedo = UndoRedo.new()
	var before: PackedByteArray = landscape.data.weights
	LandscapeLayerEdit.move(landscape, 2, 0, history)
	assert_eq(_names(landscape), "C,A,B")
	assert_eq(landscape.data.get_weight(5, 5, 0), 255)
	assert_eq(landscape.data.get_weight(9, 9, 1), 128)
	assert_eq(landscape.data.get_weight(20, 20, 1), 255, "unpainted ground stays A")
	history.undo()
	assert_eq(_names(landscape), "A,B,C")
	assert_true(landscape.data.weights == before, "undo restores the paint")
	history.redo()
	assert_eq(_names(landscape), "C,A,B")
	assert_eq(landscape.data.get_weight(5, 5, 0), 255)
	history.free()
	landscape.free()


func test_remove_layer_gives_its_ground_to_the_rest() -> void:
	var landscape: Landscape = _make()
	var history: UndoRedo = UndoRedo.new()
	LandscapeLayerEdit.remove(landscape, 1, history)
	assert_eq(_names(landscape), "A,C")
	assert_eq(landscape.data.get_weight(5, 5, 1), 255)
	assert_eq(landscape.data.get_weight(9, 9, 0), 255)
	assert_eq(landscape.data.layer_count, 2)
	history.undo()
	assert_eq(_names(landscape), "A,B,C")
	assert_eq(landscape.data.get_weight(9, 9, 1), 127)
	history.free()
	landscape.free()


func test_add_layer_creates_a_material() -> void:
	var landscape: Landscape = _make()
	landscape.material = null
	var history: UndoRedo = UndoRedo.new()
	LandscapeLayerEdit.add(landscape, _layer("First"), history)
	assert_eq(_names(landscape), "First")
	LandscapeLayerEdit.add(landscape, _layer("Second"), history)
	assert_eq(_names(landscape), "First,Second")
	history.undo()
	assert_eq(_names(landscape), "First")
	history.undo()
	assert_eq(landscape.material, null)
	history.free()
	landscape.free()


func test_ninth_layer_is_refused() -> void:
	var landscape: Landscape = _make()
	for i: int in 9:
		LandscapeLayerEdit.add(landscape, _layer(str(i)), null)
	assert_eq(landscape.material.layers.size(), 8)
	landscape.free()

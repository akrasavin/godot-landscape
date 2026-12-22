extends "res://tests/landscape/assert.gd"


func _texture(size: int, color: Color) -> ImageTexture:
	var image: Image = Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _layers(count: int) -> Array[LandscapeLayer]:
	var out: Array[LandscapeLayer] = []
	for i: int in count:
		out.append(LandscapeLayer.new())
	return out


func _make(material: LandscapeMaterial) -> Landscape:
	var landscape: Landscape = Landscape.new()
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(1, 1), 1.0)
	landscape.data = data
	landscape.material = material
	root.add_child(landscape)
	return landscape


func test_material_rejects_ninth_layer() -> void:
	var material: LandscapeMaterial = LandscapeMaterial.new()
	material.layers = _layers(9)
	assert_eq(material.layers.size(), 8)


func test_material_uses_retro_shader_when_globals_exist() -> void:
	var material: LandscapeMaterial = LandscapeMaterial.new()
	var retro: bool = ProjectSettings.has_setting("shader_globals/ps_snap_px") \
			and ResourceLoader.exists("res://addons/ps_process/shaders/ps_surface.gdshaderinc")
	assert_eq(material.get_shader().code.contains("#define LANDSCAPE_RETRO"), retro)
	if retro:
		var codes: Dictionary = {}
		for lighting: int in 3:
			for mesh_piece: bool in [false, true]:
				codes[material.get_shader(lighting, mesh_piece).code] = true
		assert_eq(codes.size(), 6, "one shader per lighting mode, for the terrain and for mesh pieces")
		assert_true(material.get_shader() == LandscapeMaterial.new().get_shader(), "shared by all materials")


func test_no_file_of_the_addon_needs_another_addon() -> void:
	var folders: Array[String] = ["res://addons/landscape/"]
	while not folders.is_empty():
		var folder: String = folders.pop_back()
		if folder.ends_with("/src/") or folder.ends_with("/bin/"):
			continue
		for inner: String in DirAccess.get_directories_at(folder):
			folders.append(folder + inner + "/")
		for file: String in DirAccess.get_files_at(folder):
			if file.get_extension() in ["gd", "gdshader", "gdshaderinc", "tscn", "tres", "cfg", "gdextension"]:
				var rest: String = FileAccess.get_file_as_string(folder + file).replace("res://addons/landscape", "")
				assert_true(not rest.contains("res://addons/"), folder + file)


func test_layer_change_reaches_the_material() -> void:
	var material: LandscapeMaterial = LandscapeMaterial.new()
	var layers: Array[LandscapeLayer] = _layers(2)
	material.layers = layers
	var count: Array[int] = [0]
	material.changed.connect(func() -> void: count[0] += 1)
	layers[1].tint = Color.RED
	assert_eq(count[0], 1)
	material.layers = _layers(1)
	count[0] = 0
	layers[1].tint = Color.BLUE
	assert_eq(count[0], 0, "a removed layer is forgotten")


func test_layer_textures_are_packed() -> void:
	var material: LandscapeMaterial = LandscapeMaterial.new()
	var layers: Array[LandscapeLayer] = _layers(3)
	layers[0].albedo_height = _texture(16, Color.RED)
	layers[2].albedo_height = _texture(64, Color.GREEN)
	material.layers = layers
	var array: Texture2DArray = material.get_albedo_array()
	assert_eq(array.get_layers(), 2, "only layers with a texture take space")
	assert_eq(Vector2i(array.get_width(), array.get_height()), Vector2i(64, 64))
	assert_true(array.has_mipmaps())
	layers[0].tint = Color.BLUE
	assert_true(material.get_albedo_array() == array, "a tint does not repack the textures")
	layers[2].albedo_height = null
	assert_eq(material.get_albedo_array().get_layers(), 1)
	assert_eq(material.get_normal_array(), null)


func test_shared_and_empty_layers_are_safe() -> void:
	var layer: LandscapeLayer = LandscapeLayer.new()
	var material: LandscapeMaterial = LandscapeMaterial.new()
	material.layers = [layer, layer, null]
	layer.tint = Color.RED
	material.layers = [null]
	material.layers = []
	assert_eq(material.layers.size(), 0)


func test_landscape_syncs_layer_count() -> void:
	var material: LandscapeMaterial = LandscapeMaterial.new()
	material.layers = _layers(3)
	var landscape: Landscape = _make(material)
	assert_eq(landscape.data.layer_count, 3)
	material.layers = _layers(5)
	assert_eq(landscape.data.layer_count, 5)
	landscape.free()


func test_get_layer_weights_sums_to_one() -> void:
	var material: LandscapeMaterial = LandscapeMaterial.new()
	var layers: Array[LandscapeLayer] = _layers(3)
	layers[1].auto_slope = Vector2(30.0, 90.0)
	material.layers = layers
	var landscape: Landscape = _make(material)
	# A 45 degree slope on the right half, painted with layer 2 in one place.
	for z: int in 32:
		for x: int in range(16, 32):
			landscape.data.set_height(x, z, x - 16.0)
	landscape.data.set_weights(25, 10, PackedByteArray([0, 0, 255, 0, 0, 0, 0, 0]))
	var flat: PackedFloat32Array = landscape.get_layer_weights(Vector3(5.0, 0.0, 5.0))
	var slope: PackedFloat32Array = landscape.get_layer_weights(Vector3(25.0, 0.0, 20.0))
	var painted: PackedFloat32Array = landscape.get_layer_weights(Vector3(25.0, 0.0, 10.0))
	for weights: PackedFloat32Array in [flat, slope, painted]:
		var sum: float = 0.0
		for weight: float in weights:
			sum += weight
		assert_near(sum, 1.0)
	assert_near(flat[0], 1.0, 0.001, "flat ground")
	assert_near(slope[1], 1.0, 0.001, "automatic layer on the slope")
	assert_near(painted[2], 1.0, 0.001, "paint wins over the automatic layer")
	landscape.free()


func test_auto_height_rule() -> void:
	var layer: LandscapeLayer = LandscapeLayer.new()
	assert_near(layer.get_auto_share(5.0, 1.0), 0.0, 0.001, "off by default")
	layer.auto_height = Vector2(10.0, 20.0)
	layer.auto_blend = 2.0
	assert_near(layer.get_auto_share(15.0, 1.0), 1.0)
	assert_near(layer.get_auto_share(9.0, 1.0), 0.5)
	assert_near(layer.get_auto_share(7.0, 1.0), 0.0)
	assert_near(layer.get_auto_share(23.0, 1.0), 0.0)

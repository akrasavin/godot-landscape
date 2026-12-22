extends "res://tests/landscape/assert.gd"


func test_the_ready_made_ground_has_its_textures_in_the_plugin() -> void:
	var ground: LandscapeMaterial = LandscapeNewDialog.make_ground()
	var names: Array = ground.layers.map(func(layer: LandscapeLayer) -> String: return layer.layer_name)
	assert_eq(names, ["Grass", "Rock", "Dry earth", "Sand", "Gravel", "Mud", "Forest floor", "Snow"])
	for layer: LandscapeLayer in ground.layers:
		for texture: Texture2D in [layer.albedo_height, layer.normal_roughness]:
			assert_true(texture != null and texture.resource_path.begins_with("res://addons/landscape/materials/textures/"), layer.layer_name)


func test_every_terrain_gets_its_own_copy_of_the_ground() -> void:
	var one: LandscapeMaterial = LandscapeNewDialog.make_ground()
	var two: LandscapeMaterial = LandscapeNewDialog.make_ground()
	assert_eq(one.resource_path, "")
	one.layers[0].tint = Color.RED
	assert_true(two.layers[0].tint != Color.RED, "the layers are shared")
	assert_true(LandscapeNewDialog.make_ground().layers[0].tint != Color.RED, "the plugin's file was changed")
	assert_true(one.layers[0].albedo_height == two.layers[0].albedo_height, "the textures are not copied")


func test_brush_images_have_plain_names() -> void:
	assert_eq(Array(LandscapeBrushSettings.list_alphas()), ["rocky.png", "streaks.png"])


## Otherwise the plugin has to unpack and convert all of them whenever a scene opens.
func test_the_ground_textures_share_one_size_and_format() -> void:
	var formats: Dictionary = {}
	for layer: LandscapeLayer in LandscapeNewDialog.make_ground().layers:
		for texture: Texture2D in [layer.albedo_height, layer.normal_roughness]:
			var image: Image = texture.get_image()
			formats["%s %d %s" % [image.get_size(), image.get_format(), image.has_mipmaps()]] = layer.layer_name
	assert_eq(formats.size(), 1)

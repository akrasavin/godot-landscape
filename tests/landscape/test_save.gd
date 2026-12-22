extends "res://tests/landscape/assert.gd"

const DIR: String = "user://landscape_test"
const PATH: String = DIR + "/land.res"


func test_save_load_roundtrip() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	for file: String in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(file))
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(2, 1), 0.5)
	data.set_height(3, 4, 12.5)
	data.set_hole(7, 7, true)
	data.set_component_active(Vector2i(1, 0), false)
	assert_eq(data.save_atomic(PATH), OK)
	assert_eq(data.resource_path, PATH)
	data.set_height(3, 5, 1.25)
	assert_eq(data.save_atomic(PATH), OK, "overwrite")
	var loaded: LandscapeData = ResourceLoader.load(PATH, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_eq(loaded.component_quads, 31)
	assert_eq(loaded.components, Vector2i(2, 1))
	assert_near(loaded.vertex_spacing, 0.5)
	assert_true(loaded.heights == data.heights, "heights differ")
	assert_true(loaded.weights == data.weights, "weights differ")
	assert_true(loaded.holes == data.holes, "holes differ")
	assert_true(loaded.component_active == data.component_active, "active mask differs")
	assert_eq(DirAccess.get_files_at(DIR), PackedStringArray(["land.res"]))


func test_save_to_missing_folder_fails() -> void:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(1, 1), 1.0)
	print("(expected error follows)")
	assert_true(data.save_atomic("user://no_such_dir/x.res") != OK)

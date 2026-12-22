extends "res://tests/landscape/assert.gd"

const DIR: String = "user://landscape_io/"
const FIXTURE: String = "res://tests/landscape/fixtures/heights_16.png"


func _make() -> LandscapeData:
	DirAccess.make_dir_recursive_absolute(DIR)
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(2, 2), 1.0)
	var heights: PackedFloat32Array = data.heights
	for i: int in heights.size():
		heights[i] = sin(i * 0.013) * 40.0 - 7.0
	data.heights = heights
	return data


func _worst(data: LandscapeData, image: Image) -> float:
	var worst: float = 0.0
	var count: Vector2i = data.get_vertex_count()
	for z: int in count.y:
		for x: int in count.x:
			worst = maxf(worst, absf(image.get_pixel(x, z).r - data.get_height(x, z)))
	return worst


func _roundtrip(file: String, tolerance: float) -> void:
	var data: LandscapeData = _make()
	var saved: Dictionary = LandscapeIO.export_heights(data, DIR + file)
	assert_eq(saved["error"], "")
	var span: Vector2 = saved["range"]
	var loaded: Dictionary = LandscapeIO.import_heights(DIR + file, span.x, span.y)
	assert_eq(loaded["error"], "")
	var image: Image = loaded["image"]
	assert_eq(image.get_size(), data.get_vertex_count())
	assert_true(_worst(data, image) < tolerance, "off by %f m" % _worst(data, image))


func test_png16_fixture_values() -> void:
	var loaded: Dictionary = LandscapeIO.import_heights(FIXTURE, 0.0, 65535.0)
	assert_eq(loaded["error"], "")
	var image: Image = loaded["image"]
	assert_eq(image.get_size(), Vector2i(64, 64))
	assert_eq(image.get_format(), Image.FORMAT_RF)
	var wrong: int = 0
	for z: int in 64:
		for x: int in 64:
			wrong += int(absf(image.get_pixel(x, z).r - (x * 1000 + z)) > 0.01)
	assert_eq(wrong, 0, "wrong pixels")


func test_png16_roundtrip() -> void:
	_roundtrip("h.png", 0.002)


func test_png16_is_a_normal_png() -> void:
	LandscapeIO.export_heights(_make(), DIR + "h.png")
	assert_eq(Image.load_from_file(DIR + "h.png").get_size(), Vector2i(63, 63))


func test_r16_roundtrip() -> void:
	_roundtrip("h.r16", 0.002)


func test_exr_roundtrip() -> void:
	_roundtrip("h.exr", 0.001)


func test_png8_import() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var image: Image = Image.create_empty(5, 3, false, Image.FORMAT_L8)
	image.fill(Color(0.2, 0.2, 0.2))
	image.save_png(DIR + "eight.png")
	var loaded: Dictionary = LandscapeIO.import_heights(DIR + "eight.png", -10.0, 40.0)
	assert_eq((loaded["image"] as Image).get_size(), Vector2i(5, 3))
	assert_near((loaded["image"] as Image).get_pixel(2, 1).r, 0.0, 0.01)


func test_bad_files_are_reported() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var odd: FileAccess = FileAccess.open(DIR + "odd.r16", FileAccess.WRITE)
	odd.store_buffer(PackedByteArray([1, 2, 3, 4, 5, 6]))
	odd.close()
	var broken: PackedByteArray = FileAccess.get_file_as_bytes(FIXTURE).slice(0, 300)
	var cut: FileAccess = FileAccess.open(DIR + "cut.png", FileAccess.WRITE)
	cut.store_buffer(broken)
	cut.close()
	for path: String in [DIR + "odd.r16", DIR + "cut.png", DIR + "missing.png", DIR + "notes.txt"]:
		var loaded: Dictionary = LandscapeIO.import_heights(path, 0.0, 1.0)
		assert_eq(loaded["image"], null, path)
		assert_true(loaded["error"] != "", "no message for " + path)


func test_flat_terrain_exports() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var data: LandscapeData = LandscapeData.new()
	data.create(31, Vector2i(1, 1), 1.0)
	var saved: Dictionary = LandscapeIO.export_heights(data, DIR + "flat.png")
	assert_eq(saved["error"], "")
	var span: Vector2 = saved["range"]
	assert_near((LandscapeIO.import_heights(DIR + "flat.png", span.x, span.y)["image"] as Image).get_pixel(3, 3).r, 0.0)


func test_weights_png_roundtrip() -> void:
	var data: LandscapeData = _make()
	data.layer_count = 3
	for i: int in 63:
		data.set_weights(i, 10, PackedByteArray([255 - i * 4, 0, i * 4, 0, 0, 0, 0, 0]))
	assert_eq(LandscapeIO.export_weights(data, 2, DIR + "w.png"), "")
	var other: LandscapeData = _make()
	other.layer_count = 3
	assert_eq(LandscapeIO.import_weights(other, 2, DIR + "w.png"), "")
	assert_true(other.weights == data.weights, "weights differ")
	assert_true(LandscapeIO.import_weights(other, 5, DIR + "w.png") != "", "a layer that does not exist")

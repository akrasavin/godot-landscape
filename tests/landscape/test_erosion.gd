extends "res://tests/landscape/assert.gd"

const STEP: float = 1.0 / 60.0


func _make(components: Vector2i = Vector2i(2, 2)) -> LandscapeData:
	var data: LandscapeData = LandscapeData.new()
	data.create(31, components, 1.0)
	return data


func _brush(radius: float, strength: float = 1.0) -> LandscapeBrush:
	var brush: LandscapeBrush = LandscapeBrush.new()
	brush.radius = radius
	brush.strength = strength
	return brush


## A tall block with vertical sides.
func _block() -> LandscapeData:
	var data: LandscapeData = _make()
	for z: int in range(25, 38):
		for x: int in range(25, 38):
			data.set_height(x, z, 10.0)
	return data


## Bumpy slope that falls towards +X.
func _slope() -> LandscapeData:
	var data: LandscapeData = _make()
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.frequency = 0.1
	for z: int in 63:
		for x: int in 63:
			data.set_height(x, z, (62 - x) * 0.4 + noise.get_noise_2d(x, z))
	return data


func _steepest(data: LandscapeData) -> float:
	var out: float = 0.0
	for z: int in 63:
		for x: int in range(1, 63):
			out = maxf(out, absf(data.get_height(x, z) - data.get_height(x - 1, z)))
	return out


func _mass(data: LandscapeData) -> float:
	var out: float = 0.0
	for h: float in data.heights:
		out += h
	return out


func test_thermal_reduces_max_slope() -> void:
	var data: LandscapeData = _block()
	for i: int in 240:
		LandscapeOps.erode_thermal(data, Vector2(31.0, 31.0), _brush(28.0), STEP, 35.0, 4)
	var steepest: float = _steepest(data)
	assert_true(steepest < 1.2, "still a step of %f m" % steepest)
	assert_true(data.get_height(31, 31) > 4.0, "the hill is gone: %f" % data.get_height(31, 31))


func test_thermal_conserves_mass() -> void:
	var data: LandscapeData = _block()
	var before: float = _mass(data)
	for i: int in 60:
		LandscapeOps.erode_thermal(data, Vector2(27.0, 31.0), _brush(12.0), STEP, 30.0, 4)
	assert_near(_mass(data) / before, 1.0, 0.00001)


func test_thermal_keeps_gentle_ground() -> void:
	var data: LandscapeData = _slope()
	var before: PackedFloat32Array = data.heights
	assert_true(not LandscapeOps.erode_thermal(data, Vector2(31.0, 31.0), _brush(20.0), STEP, 60.0, 4).has_area())
	assert_true(data.heights == before)


func test_hydraulic_deterministic_seed() -> void:
	var results: Array[PackedFloat32Array] = []
	for seed_value: int in [7, 7, 8]:
		var data: LandscapeData = _slope()
		LandscapeOps.erode_hydraulic(data, Vector2(31.0, 31.0), _brush(20.0), 1.0, {"seed": seed_value})
		results.append(data.heights)
	assert_true(results[0] == results[1], "same seed, other result")
	assert_true(results[0] != results[2], "the seed has no effect")


## Water collects in a shallow groove and digs it deeper than the ground beside it.
func test_hydraulic_carves_channel_on_slope() -> void:
	var data: LandscapeData = _make()
	for z: int in 63:
		for x: int in 63:
			data.set_height(x, z, (62 - x) * 0.4 + minf(absf(z - 31), 8.0) * 0.15)
	var before: PackedFloat32Array = data.heights
	for i: int in 5:
		LandscapeOps.erode_hydraulic(data, Vector2(31.0, 31.0), _brush(25.0), 1.0, {"seed": i})
	var line: float = 0.0
	var beside: float = 0.0
	for x: int in range(25, 45):
		line += before[31 * 63 + x] - data.get_height(x, 31)
		beside += before[45 * 63 + x] - data.get_height(x, 45)
	assert_true(line > beside + 1.0, "groove %f, beside %f" % [line, beside])


func test_hydraulic_stays_inside_the_brush() -> void:
	var data: LandscapeData = _slope()
	var before: PackedFloat32Array = data.heights
	var brush: LandscapeBrush = _brush(10.0)
	var rect: Rect2i = LandscapeOps.erode_hydraulic(data, Vector2(31.0, 31.0), brush, 1.0, {})
	assert_true(rect.has_area() and LandscapeOps.brush_rect(data, Vector2(31.0, 31.0), brush).encloses(rect))
	for z: int in 63:
		for x: int in 63:
			if Vector2(x - 31, z - 31).length() > 10.0 and data.get_height(x, z) != before[z * 63 + x]:
				assert_true(false, "changed at %d, %d" % [x, z])
				return


func test_hydraulic_stays_sane() -> void:
	var data: LandscapeData = _block()
	for i: int in 20:
		LandscapeOps.erode_hydraulic(data, Vector2(31.0, 31.0), _brush(28.0), 1.0, {"seed": i})
	for h: float in data.heights:
		if not is_finite(h) or h < -3.0 or h > 13.0:
			assert_true(false, "height %f" % h)
			return


func test_hydraulic_time_budget() -> void:
	# One second of a stroke; far below real time even with the debug build.
	var data: LandscapeData = LandscapeData.new()
	data.create(255, Vector2i(4, 4), 1.0)
	var start: int = Time.get_ticks_usec()
	LandscapeOps.erode_hydraulic(data, Vector2(500.0, 500.0), _brush(32.0), 1.0, {})
	assert_true(Time.get_ticks_usec() - start < 200000, "one second of erosion took %d us" % (Time.get_ticks_usec() - start))

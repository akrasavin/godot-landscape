extends "res://tests/landscape/assert.gd"


func test_extension_loaded() -> void:
	assert_true(ClassDB.class_exists(&"LandscapeData"), "LandscapeData is not registered")

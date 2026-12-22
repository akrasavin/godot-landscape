extends RefCounted
## Assertions for the landscape tests. A test file extends this script.

var failures: PackedStringArray = []
var root: Window


func assert_true(value: bool, message: String = "expected true") -> void:
	if not value:
		failures.append(message)


func assert_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	if actual != expected:
		failures.append("%s got %s, expected %s" % [message, str(actual).left(200), str(expected).left(200)])


func assert_near(actual: float, expected: float, eps: float = 0.001, message: String = "") -> void:
	if is_nan(actual) or absf(actual - expected) > eps:
		failures.append("%s got %f, expected %f" % [message, actual, expected])

extends SceneTree
## Runs every test_*.gd next to this file:
## godot --headless --path <project> -s res://tests/landscape/run_tests.gd [-- --only=<text>]

const DIR: String = "res://tests/landscape/"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var only: String = ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			only = arg.trim_prefix("--only=")
	var passed: int = 0
	var failed: int = 0
	for file: String in DirAccess.get_files_at(DIR):
		if not (file.begins_with("test_") and file.ends_with(".gd")):
			continue
		var script: GDScript = load(DIR + file)
		if script == null or not script.can_instantiate():
			print("FAIL %s: does not compile" % file)
			failed += 1
			continue
		for method: Dictionary in script.get_script_method_list():
			var test: String = method["name"]
			var id: String = "%s::%s" % [file.get_basename(), test]
			if not test.begins_with("test_") or (only != "" and not id.contains(only)):
				continue
			var case: RefCounted = script.new()
			case.set("root", root)
			# A script error aborts the coroutine; finished stays false then.
			var finished: Array[bool] = [false]
			_run_case(case, test, finished)
			var frames: int = 0
			while not finished[0] and frames < 600:
				await process_frame
				frames += 1
			var failures: PackedStringArray = case.get("failures")
			if not finished[0]:
				failures.append("did not finish (script error or timeout)")
			if failures.is_empty():
				print("PASS ", id)
				passed += 1
			else:
				print("FAIL %s: %s" % [id, "; ".join(failures.slice(0, 5))])
				failed += 1
	print("%d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 or passed == 0 else 0)


func _run_case(case: RefCounted, test: String, finished: Array[bool]) -> void:
	await case.call(test)
	finished[0] = true

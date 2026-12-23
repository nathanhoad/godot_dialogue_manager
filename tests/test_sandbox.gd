extends AbstractTest
## Delegate the subdirectory to the existing test scene so each case still has
## its own lifecycle, output and assertion count.


func _before_all() -> void:
	var files: PackedStringArray = []
	for file: String in DirAccess.get_files_at("res://tests/sandbox"):
		if file.begins_with("test_") and file.ends_with(".gd"):
			files.append("sandbox/" + file)
	await Engine.get_main_loop().current_scene._run_tests(files)

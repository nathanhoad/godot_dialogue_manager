extends AbstractTest
## Regression tests for dynamic goto expressions loading another DialogueResource by UID
## without going through load_from_within_dialogue.
## These cases currently fail on Dialogue Manager 4.3.0 / Godot 4.8.


var original_load: Callable
var original_ignore: bool


func _before_each() -> void:
	original_load = DialogueManager.load_from_within_dialogue
	original_ignore = DialogueManager.ignore_missing_state_values
	DialogueManager.ignore_missing_state_values = true


func _after_each() -> void:
	DialogueManager.load_from_within_dialogue = original_load
	DialogueManager.ignore_missing_state_values = original_ignore


func _uid_for(path: String) -> String:
	var uid: String = ResourceUID.path_to_uid(path)
	assert(uid.begins_with("uid://"), "Test fixture should have a resource UID.")
	return uid.trim_prefix("uid://")


func test_dynamic_goto_uid_does_not_load_when_loader_is_disabled() -> void:
	DialogueManager.load_from_within_dialogue = Callable()
	var uid: String = _uid_for("res://tests/main.dialogue")
	var text: String = """
~ start
Guide: before
=> {{ "%s@start" }}
""" % uid
	var resource: DialogueResource = create_resource(text)
	var first: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(first.text == "before", "First line should render before the dynamic goto.")
	var second: DialogueLine = await resource.get_next_dialogue_line(first.next_id)
	assert(second == null or not second.text.contains("Testing a snippet."), "Dynamic goto loaded another dialogue resource while load_from_within_dialogue was disabled.")


func test_dynamic_goto_uid_does_not_bypass_overridden_loader() -> void:
	var requested: Array[String] = []
	DialogueManager.load_from_within_dialogue = func(path: String) -> Resource:
		requested.append(path)
		return null
	var uid: String = _uid_for("res://tests/main.dialogue")
	var text: String = """
~ start
Guide: before
=> {{ "%s@start" }}
""" % uid
	var resource: DialogueResource = create_resource(text)
	var first: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(first.text == "before", "First line should render before the dynamic goto.")
	var second: DialogueLine = await resource.get_next_dialogue_line(first.next_id)
	assert(second == null or not second.text.contains("Testing a snippet."), "Dynamic goto bypassed the overridden load_from_within_dialogue.")
	assert(not requested.is_empty(), "The overridden load_from_within_dialogue was not used for the UID load.")


func test_imported_dialogue_cue_does_not_bypass_disabled_loader() -> void:
	DialogueManager.load_from_within_dialogue = Callable()
	var resource: DialogueResource = create_resource("""
import "res://tests/main.dialogue" as secret
~ start
Guide: before
=> secret/start
=> END
""")
	var first: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(first.text == "before", "First line should render before the imported goto.")
	var second: DialogueLine = await resource.get_next_dialogue_line(first.next_id)
	assert(second == null or not second.text.contains("Testing a snippet."), "Imported cue loaded another dialogue resource while load_from_within_dialogue was disabled.")


func test_response_jump_to_imported_cue_does_not_bypass_disabled_loader() -> void:
	DialogueManager.load_from_within_dialogue = Callable()
	var resource: DialogueResource = create_resource("""
import "res://tests/main.dialogue" as secret
~ start
Guide: pick
- Go => secret/start
""")
	var first: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(first.text == "pick", "Response line should render before the imported jump.")
	var second: DialogueLine = await resource.get_next_dialogue_line(first.responses[0].next_id)
	assert(second == null or not second.text.contains("Testing a snippet."), "Response jump loaded another dialogue resource while load_from_within_dialogue was disabled.")


func test_inline_jump_to_imported_cue_does_not_bypass_disabled_loader() -> void:
	DialogueManager.load_from_within_dialogue = Callable()
	var resource: DialogueResource = create_resource("""
import "res://tests/main.dialogue" as secret
~ start
Guide: before => secret/start
""")
	var first: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(first.text == "before", "Inline jump line should render before continuing.")
	var second: DialogueLine = await resource.get_next_dialogue_line(first.next_id)
	assert(second == null or not second.text.contains("Testing a snippet."), "Inline jump loaded another dialogue resource while load_from_within_dialogue was disabled.")


func test_dynamic_goto_to_imported_cue_alias_does_not_bypass_disabled_loader() -> void:
	DialogueManager.load_from_within_dialogue = Callable()
	var resource: DialogueResource = create_resource("""
import "res://tests/main.dialogue" as secret
~ start
Guide: before
=> {{ "secret/start" }}
""")
	var first: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(first.text == "before", "First line should render before the dynamic goto.")
	var second: DialogueLine = await resource.get_next_dialogue_line(first.next_id)
	assert(second == null or not second.text.contains("Testing a snippet."), "Dynamic goto to an imported cue alias loaded another dialogue resource while load_from_within_dialogue was disabled.")


func test_import_does_not_populate_external_cues_when_loader_is_disabled() -> void:
	DialogueManager.load_from_within_dialogue = Callable()
	var resource: DialogueResource = create_resource("""
import "res://tests/main.dialogue" as secret
~ start
Guide: safe
=> END
""")
	assert(not resource.cues.has("secret/start"), "import read another dialogue file's cues while load_from_within_dialogue was disabled.")


func test_import_does_not_read_non_dialogue_file_cues_when_loader_is_disabled() -> void:
	DialogueManager.load_from_within_dialogue = Callable()
	var resource: DialogueResource = create_resource("""
import "res://tests/test_basic_dialogue.gd" as secret
~ start
Guide: safe
=> END
""")
	assert(not resource.cues.has("secret/start"), "import extracted cue-like lines from a non-dialogue file while load_from_within_dialogue was disabled.")

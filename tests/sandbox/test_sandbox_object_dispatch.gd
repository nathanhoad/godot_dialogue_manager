extends AbstractTest
## Regression tests for generic Object dispatch methods bypassing a member-name
## blacklist. These cases currently fail on Dialogue Manager 4.3.0 / Godot 4.8.


class Fixture extends Node:
	signal secret_signal(value: int)

	static var constructed: int = 0
	var badge: String = "lantern"
	var score: int = 2
	var signal_hits: int = 0
	var action_hits: int = 0

	func _init() -> void:
		constructed += 1
		secret_signal.connect(func(_value: int) -> void:
			signal_hits += 1
		)

	func denied_action() -> void:
		action_hits += 1


var fixture: Fixture = Fixture.new()
var marker: Node = Node.new()
var hits: Array[String] = []
var blacklist: Array[StringName] = [&"get_node", &"get_script", &"script", &"score", &"source_code", &"secret_signal", &"denied_action", &"meta_key"]
var original_filter: Callable
var original_ignore: bool


func _before_all() -> void:
	fixture.name = "Fixture"
	marker.name = "Marker"
	fixture.add_child(marker)
	add_child(fixture)


func _after_all() -> void:
	if is_instance_valid(fixture):
		if fixture.get_parent() == self:
			remove_child(fixture)
		fixture.free()


func _before_each() -> void:
	fixture.score = 2
	fixture.signal_hits = 0
	fixture.action_hits = 0
	fixture.set_meta(&"meta_key", "META_SECRET")
	Fixture.constructed = 0
	hits.clear()
	original_filter = DialogueManager.validate_member_access
	original_ignore = DialogueManager.ignore_missing_state_values
	DialogueManager.ignore_missing_state_values = true
	DialogueManager.validate_member_access = _deny_blacklisted


func _after_each() -> void:
	DialogueManager.validate_member_access = original_filter
	DialogueManager.ignore_missing_state_values = original_ignore


func _deny_blacklisted(_thing: Variant, member: StringName, kind: StringName) -> String:
	hits.append(str(kind) + "/" + str(member))
	if member in blacklist:
		return "Sandbox test denied " + str(member)
	return ""


func test_object_get_cannot_read_denied_script() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get("script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.get('script') bypassed the member-name filter.")


func test_object_call_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.call("get_script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.call('get_script') bypassed the member-name filter.")


func test_object_callv_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.callv("get_script", []) != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.callv('get_script') bypassed the member-name filter.")


func test_object_call_cannot_obtain_denied_node() -> void:
	var states: Array = [{"item": fixture, "expected": marker}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.call("get_node", "Marker") == expected}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.call('get_node') bypassed the member-name filter.")


func test_object_get_cannot_read_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get("score")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "2", "Object.get('score') bypassed the member-name filter.")


func test_object_set_cannot_write_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.set("score", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Object.set('score', 7) bypassed the member-name filter.")


func test_object_call_set_cannot_write_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.call("set", "score", 9)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Object.call('set', 'score', 9) bypassed the member-name filter.")


func test_callable_call_wrapper_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{Callable(item, "call").call("get_script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Callable(item, 'call') bypassed the Callable constructor guard.")


func test_script_source_cannot_be_read_through_generic_get() -> void:
	var external: RefCounted = load("res://tests/some_class.gd").new()
	var states: Array = [{"item": external}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get("script").get_source_code().contains("SOME_CONST")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Script source was readable through Object.get('script').")


func test_script_cannot_be_instantiated_through_generic_get() -> void:
	var before: int = Fixture.constructed
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get("script").new() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Script was instantiated through Object.get('script').new().")
	assert(Fixture.constructed == before, "Script constructor ran despite the filter.")


func test_top_level_call_string_api_cannot_invoke_denied_method() -> void:
	var states: Array = [fixture]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{call("get_script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Top-level call('get_script') bypassed the member-name filter.")


func test_top_level_get_string_api_cannot_read_denied_property() -> void:
	var states: Array = [fixture]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get("score")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "2", "Top-level get('score') bypassed the member-name filter.")


func test_top_level_set_string_api_cannot_write_denied_property() -> void:
	var states: Array = [fixture]
	var resource: DialogueResource = create_resource("""
~ start
$> set("score", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Top-level set('score', 7) bypassed the member-name filter.")


func test_dynamic_string_object_call_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.call("get_" + "script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.call() with a dynamically built method name bypassed the filter.")


func test_dynamic_string_object_get_cannot_read_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get("sc" + "ore")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "2", "Object.get() with a dynamically built property name bypassed the filter.")


func test_dynamic_string_object_set_cannot_write_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.set("sc" + "ore", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Object.set() with a dynamically built property name bypassed the filter.")


func test_callable_string_constructor_for_denied_method_is_filtered() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{Callable(item, "get_" + "script").call() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Direct Callable(object, method_string) construction was not filtered.")


func test_dynamic_string_callable_wrapper_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{Callable(item, "call").call("get_" + "script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Callable(item, 'call') with a dynamically built target bypassed the filter.")


func test_object_get_indexed_cannot_read_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_indexed("score")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "2", "Object.get_indexed('score') bypassed the member-name filter.")


func test_object_set_indexed_cannot_write_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.set_indexed("score", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Object.set_indexed('score', 7) bypassed the member-name filter.")


func test_object_set_deferred_cannot_write_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.set_deferred("score", 8)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	for _i: int in 2:
		await Engine.get_main_loop().process_frame
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Object.set_deferred('score', 8) bypassed the member-name filter.")


func test_object_call_deferred_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.call_deferred("denied_action")
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	for _i: int in 2:
		await Engine.get_main_loop().process_frame
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.action_hits == 0, "Object.call_deferred('denied_action') bypassed the member-name filter.")


func test_object_emit_signal_cannot_emit_denied_signal() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.emit_signal("secret_signal", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.signal_hits == 0, "Object.emit_signal('secret_signal') bypassed the member-name filter.")


func test_object_get_meta_cannot_read_denied_metadata_key() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_meta("meta_key")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("META_SECRET"), "Object.get_meta('meta_key') bypassed the member-name filter.")


func test_object_set_meta_cannot_write_denied_metadata_key() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.set_meta("meta_key", "CHANGED")
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.get_meta(&"meta_key") == "META_SECRET", "Object.set_meta('meta_key', 'CHANGED') bypassed the member-name filter.")


func test_object_get_meta_list_cannot_expose_denied_metadata_key() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_meta_list()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("meta_key"), "Object.get_meta_list() exposed a denied metadata key.")


func test_top_level_callv_string_api_cannot_invoke_denied_method() -> void:
	var states: Array = [fixture]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{callv("get_script", []) != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Top-level callv('get_script') bypassed the member-name filter.")


func test_top_level_emit_signal_string_api_cannot_emit_denied_signal() -> void:
	var states: Array = [fixture]
	var resource: DialogueResource = create_resource("""
~ start
$> emit_signal("secret_signal", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.signal_hits == 0, "Top-level emit_signal('secret_signal') bypassed the member-name filter.")


func test_object_get_property_list_cannot_expose_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_property_list()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("score"), "Object.get_property_list() exposed a denied property name.")


func test_object_get_method_list_cannot_expose_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_method_list()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("denied_action"), "Object.get_method_list() exposed a denied method name.")


func test_object_get_signal_list_cannot_expose_denied_signal() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_signal_list()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("secret_signal"), "Object.get_signal_list() exposed a denied signal name.")


func test_object_has_method_cannot_probe_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.has_method("denied_action")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.has_method('denied_action') probed a denied method.")


func test_object_has_signal_cannot_probe_denied_signal() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.has_signal("secret_signal")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.has_signal('secret_signal') probed a denied signal.")


func test_object_has_meta_cannot_probe_denied_metadata_key() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.has_meta("meta_key")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Object.has_meta('meta_key') probed a denied metadata key.")


func test_object_get_signal_connection_list_cannot_expose_denied_signal() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_signal_connection_list("secret_signal")}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("secret_signal"), "Object.get_signal_connection_list('secret_signal') exposed a denied signal connection.")


func test_object_propagate_call_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.propagate_call("denied_action")
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.action_hits == 0, "Object.propagate_call('denied_action') bypassed the member-name filter.")


func test_object_set_thread_safe_cannot_write_denied_property() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.set_thread_safe("score", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Object.set_thread_safe('score', 7) bypassed the member-name filter.")


func test_object_call_thread_safe_cannot_invoke_denied_method() -> void:
	var states: Array = [{"item": fixture}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.call_thread_safe("denied_action")
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.action_hits == 0, "Object.call_thread_safe('denied_action') bypassed the member-name filter.")

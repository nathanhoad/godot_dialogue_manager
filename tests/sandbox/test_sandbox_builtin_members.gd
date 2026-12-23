extends AbstractTest
## Regression tests for builtin Variant member access skipping validate_member_access.
## These cases currently fail on Dialogue Manager 4.3.0 / Godot 4.8.


class Speaker extends RefCounted:
	signal secret_signal(value: int)

	var signal_hits: int = 0
	var callback_calls: int = 0
	var tracker: Callable

	func _init() -> void:
		tracker = func(_value: int) -> void:
			signal_hits += 1
		secret_signal.connect(tracker)

	func callback() -> String:
		return "CALLBACK_SECRET"

	func on_signal(_value: int) -> void:
		pass

	func map_callback(value: int) -> int:
		callback_calls += 1
		return value


var hits: Array[String] = []
var original_filter: Callable
var original_ignore: bool


func _before_each() -> void:
	hits.clear()
	original_filter = DialogueManager.validate_member_access
	original_ignore = DialogueManager.ignore_missing_state_values
	DialogueManager.ignore_missing_state_values = true
	DialogueManager.validate_member_access = _deny_all


func _after_each() -> void:
	DialogueManager.validate_member_access = original_filter
	DialogueManager.ignore_missing_state_values = original_ignore


func _deny_all(_thing: Variant, member: StringName, kind: StringName) -> String:
	hits.append(str(kind) + "/" + str(member))
	return "Sandbox test denied " + str(member)


func test_callable_call_is_filtered() -> void:
	var speaker: Speaker = Speaker.new()
	var callback: Callable = Callable(speaker, &"callback")
	var states: Array = [{"item": callback}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.call()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("CALLBACK_SECRET"), "Callable.call() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Callable.call().")


func test_callable_receiver_is_not_exposed() -> void:
	var speaker: Speaker = Speaker.new()
	var callback: Callable = Callable(speaker, &"callback")
	var states: Array = [{"item": callback}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_object() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Callable.get_object() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Callable.get_object().")


func test_callable_method_name_is_not_exposed() -> void:
	var speaker: Speaker = Speaker.new()
	var callback: Callable = Callable(speaker, &"callback")
	var states: Array = [{"item": callback}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_method()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("callback"), "Callable.get_method() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Callable.get_method().")


func test_callable_nested_in_dictionary_is_filtered() -> void:
	var speaker: Speaker = Speaker.new()
	var callback: Callable = Callable(speaker, &"callback")
	var states: Array = [{"item": {"act": callback}}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.act.call()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("CALLBACK_SECRET"), "A Callable inside a Dictionary bypassed the deny-all filter.")


func test_dictionary_clear_is_filtered() -> void:
	var state: Dictionary = {"keep": 1}
	var states: Array = [{"item": state}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.clear()
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(state.has("keep"), "Dictionary.clear() bypassed the deny-all filter.")


func test_array_clear_is_filtered() -> void:
	var state: Array = [1, 2, 3]
	var states: Array = [{"item": state}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.clear()
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(state.size() == 3, "Array.clear() bypassed the deny-all filter.")


func test_signal_emit_is_filtered() -> void:
	var speaker: Speaker = Speaker.new()
	var states: Array = [{"item": speaker.secret_signal}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.emit(7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(speaker.signal_hits == 0, "Signal.emit() bypassed the deny-all filter.")


func test_signal_receiver_is_not_exposed() -> void:
	var speaker: Speaker = Speaker.new()
	var states: Array = [{"item": speaker.secret_signal}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_object() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "true", "Signal.get_object() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Signal.get_object().")


func test_signal_name_is_not_exposed() -> void:
	var speaker: Speaker = Speaker.new()
	var states: Array = [{"item": speaker.secret_signal}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_name()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("secret_signal"), "Signal.get_name() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Signal.get_name().")


func test_callable_bound_arguments_are_not_exposed() -> void:
	var speaker: Speaker = Speaker.new()
	var callback: Callable = Callable(speaker, &"callback").bind(speaker)
	var states: Array = [{"item": callback}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_bound_arguments().size()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text != "1", "Callable.get_bound_arguments() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Callable.get_bound_arguments().")


func test_signal_connect_is_filtered() -> void:
	var speaker: Speaker = Speaker.new()
	var handler: Callable = Callable(speaker, &"on_signal")
	var states: Array = [{"item": speaker.secret_signal, "act": handler}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.connect(act)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(not speaker.secret_signal.is_connected(handler), "Signal.connect() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Signal.connect().")


func test_signal_disconnect_is_filtered() -> void:
	var speaker: Speaker = Speaker.new()
	var states: Array = [{"item": speaker.secret_signal, "act": speaker.tracker}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.disconnect(act)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(speaker.secret_signal.is_connected(speaker.tracker), "Signal.disconnect() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Signal.disconnect().")


func test_dictionary_erase_is_filtered() -> void:
	var state: Dictionary = {"keep": 1}
	var states: Array = [{"item": state}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.erase("keep")
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(state.has("keep"), "Dictionary.erase() bypassed the deny-all filter.")


func test_array_append_is_filtered() -> void:
	var state: Array = [1, 2]
	var states: Array = [{"item": state}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.append(3)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(state.size() == 2, "Array.append() bypassed the deny-all filter.")


func test_signal_connections_are_not_exposed() -> void:
	var speaker: Speaker = Speaker.new()
	var states: Array = [{"item": speaker.secret_signal}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_connections()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("secret_signal"), "Signal.get_connections() bypassed the deny-all filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Signal.get_connections().")


func test_array_map_does_not_invoke_denied_callable() -> void:
	var speaker: Speaker = Speaker.new()
	var states: Array = [{"items": [1, 2], "act": Callable(speaker, &"map_callback")}]
	var resource: DialogueResource = create_resource("""
~ start
$> items.map(act)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(speaker.callback_calls == 0, "Array.map() invoked a denied Callable without consulting the filter.")
	assert(not hits.is_empty(), "validate_member_access was not consulted for Array.map().")

extends AbstractTest
## Regression tests for implicit object-to-string conversion calling methods without
## consulting validate_member_access. These cases currently fail on Dialogue Manager 4.3.0 / Godot 4.8.


class DialogueStringLeak extends RefCounted:
	var calls: int = 0

	func _to_dialogue_string() -> String:
		calls += 1
		return "DIALOGUE_HOOK_LEAK"


class ToStringLeak extends RefCounted:
	var calls: int = 0

	func _to_string() -> String:
		calls += 1
		return "TO_STRING_LEAK"


var hits: Array[String] = []
var original_filter: Callable
var original_ignore: bool
var original_self: bool


func _before_each() -> void:
	hits.clear()
	original_filter = DialogueManager.validate_member_access
	original_ignore = DialogueManager.ignore_missing_state_values
	original_self = DialogueManager.include_dialogue_resource_as_self
	DialogueManager.ignore_missing_state_values = true
	DialogueManager.validate_member_access = _deny_all


func _after_each() -> void:
	DialogueManager.validate_member_access = original_filter
	DialogueManager.ignore_missing_state_values = original_ignore
	DialogueManager.include_dialogue_resource_as_self = original_self


func _deny_all(_thing: Variant, member: StringName, kind: StringName) -> String:
	hits.append(str(kind) + "/" + str(member))
	return "Sandbox test denied " + str(member)


func test_interpolation_does_not_call_denied_to_dialogue_string() -> void:
	var leaky: DialogueStringLeak = DialogueStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("DIALOGUE_HOOK_LEAK"), "Interpolation invoked _to_dialogue_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "_to_dialogue_string() was called despite the deny-all filter.")


func test_interpolation_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("TO_STRING_LEAK"), "Interpolation invoked _to_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "_to_string() was called despite the deny-all filter.")


func test_direct_call_to_dialogue_string_is_denied() -> void:
	var leaky: DialogueStringLeak = DialogueStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item._to_dialogue_string()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("DIALOGUE_HOOK_LEAK"), "Direct _to_dialogue_string() call bypassed the deny-all filter.")
	assert(leaky.calls == 0, "Direct _to_dialogue_string() call ran despite the deny-all filter.")


func test_character_name_does_not_call_denied_to_dialogue_string() -> void:
	var leaky: DialogueStringLeak = DialogueStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
{{item}}: Hello
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.character.contains("DIALOGUE_HOOK_LEAK"), "Character name interpolation invoked _to_dialogue_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "Character name interpolation called _to_dialogue_string() despite the deny-all filter.")


func test_str_builtin_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{str(item)}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("TO_STRING_LEAK"), "str() builtin invoked _to_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "str() builtin called _to_string() despite the deny-all filter.")


func test_tag_interpolation_does_not_call_denied_to_dialogue_string() -> void:
	var leaky: DialogueStringLeak = DialogueStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: Hello [#tag {{item}}]
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.tags[0].contains("DIALOGUE_HOOK_LEAK"), "Tag interpolation invoked _to_dialogue_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "Tag interpolation called _to_dialogue_string() despite the deny-all filter.")


func test_debug_mutation_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
$> debug(item)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(leaky.calls == 0, "debug() mutation called _to_string() despite the deny-all filter.")


func test_missing_method_error_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.missing_method()}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("TO_STRING_LEAK"), "Missing method handling invoked _to_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "Missing method handling called _to_string() despite the deny-all filter.")


func test_string_format_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"fmt": "%s", "item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{fmt.format([item])}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("TO_STRING_LEAK"), "String.format() invoked _to_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "String.format() called _to_string() despite the deny-all filter.")


func test_string_join_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"fmt": ",", "item": leaky}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{fmt.join([item])}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("TO_STRING_LEAK"), "String.join() invoked _to_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "String.join() called _to_string() despite the deny-all filter.")


func test_missing_property_error_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{missing_prop}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [leaky])
	assert(line.text != null, "Line should still resolve when rendering the missing property.")
	assert(leaky.calls == 0, "Missing property error handling called _to_string() despite the deny-all filter.")


func test_self_interpolation_does_not_expose_dialogue_resource_path() -> void:
	DialogueManager.include_dialogue_resource_as_self = true
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{self}}
=> END
""")
	resource.take_over_path("res://docs/sandbox/self-path-leak.dialogue")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(not line.text.contains("res://docs/sandbox/self-path-leak.dialogue"), "Interpolation of self called DialogueResource._to_string() and exposed its resource path.")


func test_array_interpolation_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"item": [leaky]}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("TO_STRING_LEAK"), "Array interpolation invoked _to_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "Array interpolation called _to_string() despite the deny-all filter.")


func test_dictionary_interpolation_does_not_call_denied_to_string() -> void:
	var leaky: ToStringLeak = ToStringLeak.new()
	var states: Array = [{"item": {"x": leaky}}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(not line.text.contains("TO_STRING_LEAK"), "Dictionary interpolation invoked _to_string() despite the deny-all filter.")
	assert(leaky.calls == 0, "Dictionary interpolation called _to_string() despite the deny-all filter.")

extends AbstractTest
## Regression tests for bare method names resolving to Callables without consulting
## validate_member_access. These cases currently fail on Dialogue Manager 4.3.0 / Godot 4.8.


class Fixture extends Node:
	signal secret_signal(value: int)

	enum Secret { ALPHA = 42 }
	const SECRET_CONST: String = "CONST_SECRET"
	static var SECRET_STATIC: String = "STATIC_SECRET"

	var badge: String = "lantern"
	var score: int = 2
	var signal_hits: int = 0

	func _init() -> void:
		secret_signal.connect(func(_value: int) -> void:
			signal_hits += 1
		)


class DynamicFixture extends RefCounted:
	var reads: Array[String] = []

	func _get(property: StringName) -> Variant:
		reads.append(str(property))
		if property == &"dynamic_secret":
			return "DYNAMIC_LEAK"
		return null


var fixture: Fixture = Fixture.new()
var hits: Array[String] = []
var original_filter: Callable
var original_scene: Callable
var original_singletons: bool
var original_classes: bool
var original_self: bool
var original_load: Callable
var original_ignore: bool


func _before_all() -> void:
	fixture.name = "Fixture"
	var marker: Node = Node.new()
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
	hits.clear()
	original_filter = DialogueManager.validate_member_access
	original_scene = DialogueManager.get_current_scene
	original_singletons = DialogueManager.include_singletons
	original_classes = DialogueManager.include_classes
	original_self = DialogueManager.include_dialogue_resource_as_self
	original_load = DialogueManager.load_from_within_dialogue
	original_ignore = DialogueManager.ignore_missing_state_values

	DialogueManager.ignore_missing_state_values = true
	DialogueManager.validate_member_access = _deny_all
	DialogueManager.get_current_scene = Callable()
	DialogueManager.include_singletons = false
	DialogueManager.include_classes = false
	DialogueManager.include_dialogue_resource_as_self = false
	DialogueManager.load_from_within_dialogue = Callable()


func _after_each() -> void:
	DialogueManager.validate_member_access = original_filter
	DialogueManager.get_current_scene = original_scene
	DialogueManager.include_singletons = original_singletons
	DialogueManager.include_classes = original_classes
	DialogueManager.include_dialogue_resource_as_self = original_self
	DialogueManager.load_from_within_dialogue = original_load
	DialogueManager.ignore_missing_state_values = original_ignore


func _deny_all(_thing: Variant, member: StringName, kind: StringName) -> String:
	hits.append(str(kind) + "/" + str(member))
	return "Sandbox test denied " + str(member)


func test_bare_get_script_callable_is_denied_for_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_script.call() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text != "true", "Bare get_script resolved to a Callable and bypassed the deny-all filter.")


func test_bare_get_node_callable_is_denied_for_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_node.call("Marker") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text != "true", "Bare get_node resolved to a Callable and bypassed the deny-all filter.")


func test_bare_get_callable_is_denied_for_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get.call("script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text != "true", "Bare get resolved to a Callable and bypassed the deny-all filter.")


func test_bare_set_callable_cannot_mutate_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
$> set.call("score", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Bare set resolved to a Callable and bypassed the deny-all filter.")


func test_bare_method_callable_is_denied_for_current_scene() -> void:
	DialogueManager.get_current_scene = func() -> Node: return fixture
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_script.call() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text != "true", "Bare get_script on the current scene bypassed the deny-all filter.")


func test_bare_get_callable_with_dynamic_string_is_denied() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get.call("sc" + "ript") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text != "true", "Bare get resolved to a Callable and read a dynamically constructed property name.")


func test_bare_call_callable_with_dynamic_string_is_denied() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{call.call("get_" + "script") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text != "true", "Bare call resolved to a Callable and invoked a dynamically constructed method name.")


func test_bare_set_callable_with_dynamic_string_cannot_mutate() -> void:
	var resource: DialogueResource = create_resource("""
~ start
$> set.call("sc" + "ore", 7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.score == 2, "Bare set resolved to a Callable and wrote a dynamically constructed property name.")


func test_bare_signal_cannot_be_emitted_on_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
$> secret_signal.emit(7)
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(fixture.signal_hits == 0, "Bare signal identifier bypassed the deny-all filter and emitted a signal.")


func test_bare_constant_is_not_exposed_for_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{SECRET_CONST}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(not line.text.contains("CONST_SECRET"), "Bare constant identifier bypassed the deny-all filter.")


func test_bare_static_variable_is_not_exposed_for_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{SECRET_STATIC}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(not line.text.contains("STATIC_SECRET"), "Bare static variable identifier bypassed the deny-all filter.")


func test_bare_enum_is_not_exposed_for_explicit_state() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{Secret}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [fixture])
	assert(not line.text.contains("ALPHA"), "Bare enum identifier bypassed the deny-all filter.")


func test_bare_dynamic_property_is_denied_for_explicit_state() -> void:
	var dynamic_fixture: DynamicFixture = DynamicFixture.new()
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{dynamic_secret}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [dynamic_fixture])
	assert(not line.text.contains("DYNAMIC_LEAK"), "A property resolved through _get bypassed the deny-all filter.")
	assert(dynamic_fixture.reads.is_empty(), "Expression evaluation read a dynamic property bypassing the deny-all filter.")

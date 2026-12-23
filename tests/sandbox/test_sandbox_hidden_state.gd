extends AbstractTest
## Regression tests for hidden state dictionaries bypassing the member filter.
## These cases currently fail on Dialogue Manager 4.3.0 / Godot 4.8.


class Fixture extends Node:
	var badge: String = "lantern"


var fixture: Fixture = Fixture.new()
var hits: Array[String] = []
var original_filter: Callable
var original_scene: Callable
var original_singletons: bool
var original_classes: bool
var original_self: bool
var original_load: Callable
var original_ignore: bool


func _before_each() -> void:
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


func test_debugger_state_is_not_exposed() -> void:
	hits.clear()
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{debugger.resource_path}}
=> END
""")
	resource.take_over_path("res://docs/sandbox/hidden-debugger.dialogue")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(not line.text.contains("res://docs/sandbox/hidden-debugger.dialogue"), "The hidden debugger state exposed the dialogue resource path.")


func test_autoload_state_is_not_exposed_by_name() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{StateForTests != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text != "true", "An autoload state was reachable by name despite the deny-all filter.")


func test_registered_context_alias_is_not_exposed_by_name() -> void:
	DialogueManager.register_state_context("sandbox_hidden_context", fixture)
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{sandbox_hidden_context != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	DialogueManager.unregister_state_context("sandbox_hidden_context")
	assert(line.text != "true", "A registered context alias was reachable by name despite the deny-all filter.")


func test_using_directive_does_not_expose_bare_autoload_method() -> void:
	var resource: DialogueResource = create_resource("""
using StateForTests
~ start
Guide: {{get_script.call() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text != "true", "using injected an autoload as a direct state and bare get_script bypassed the deny-all filter.")


func test_non_autoload_root_node_is_not_exposed_by_name() -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var root: Window = tree.root
	var secret: Node = Node.new()
	secret.name = "SandboxRootSecret"
	root.add_child(secret)
	var saved_autoloads: Dictionary = DialogueManager._autoloads.duplicate()
	var saved_game_states: Array = DialogueManager.game_states.duplicate()
	var saved_loaded: bool = DialogueManager._has_loaded_autoloads
	DialogueManager._has_loaded_autoloads = false
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{SandboxRootSecret != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	DialogueManager._autoloads.clear()
	DialogueManager._autoloads.merge(saved_autoloads)
	DialogueManager.game_states = saved_game_states
	DialogueManager._has_loaded_autoloads = saved_loaded
	root.remove_child(secret)
	secret.free()
	assert(line.text != "true", "A non-autoload root node was exposed by name through the autoload state dictionary.")


func test_autoload_state_cannot_be_overwritten_by_assignment() -> void:
	DialogueManager._load_autoloads()
	var original_autoload: Variant = DialogueManager._autoloads.get("StateForTests")
	var resource: DialogueResource = create_resource("""
~ start
$> StateForTests = null
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	var overwritten: bool = DialogueManager._autoloads.get("StateForTests") != original_autoload
	if overwritten:
		DialogueManager._autoloads["StateForTests"] = original_autoload
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(not overwritten, "Dialogue assignment overwrote the hidden autoload state dictionary.")


func test_registered_context_alias_cannot_be_overwritten_by_assignment() -> void:
	DialogueManager.register_state_context("sandbox_hidden_context", fixture)
	var resource: DialogueResource = create_resource("""
~ start
$> sandbox_hidden_context = null
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	var overwritten: bool = DialogueManager._registered_contexts.get("sandbox_hidden_context") != fixture
	if overwritten:
		DialogueManager._registered_contexts["sandbox_hidden_context"] = fixture
	DialogueManager.unregister_state_context("sandbox_hidden_context")
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(not overwritten, "Dialogue assignment overwrote the hidden registered context dictionary.")


func test_host_dictionary_is_not_polluted_by_debugger_injection() -> void:
	var host_state: Dictionary = {"self": "HOST_SELF", "visible": "ok"}
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{visible}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [host_state])
	assert(line.text == "ok", "Host state value should still be readable.")
	assert(not host_state.has("debugger"), "Hidden debugger state was injected into a host-owned dictionary.")


func test_host_dictionary_self_is_not_overwritten_by_dialogue_resource() -> void:
	DialogueManager.include_dialogue_resource_as_self = true
	var host_state: Dictionary = {"self": "HOST_SELF", "visible": "ok"}
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{visible}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [host_state])
	var self_value: Variant = host_state.get("self")
	var overwritten: bool = not (self_value is String) or (self_value as String) != "HOST_SELF"
	assert(line.text == "ok", "Host state value should still be readable.")
	assert(not overwritten, "Hidden self injection overwrote a host-owned dictionary value.")


func test_host_extra_game_states_array_is_not_mutated() -> void:
	var host_states: Array = [{"visible": "ok"}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{visible}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", host_states)
	assert(line.text == "ok", "Host state value should still be readable.")
	assert(host_states.size() == 1, "DialogueManager mutated the host-owned extra_game_states array by injecting internal states.")


func test_singleton_exposure_is_blocked_when_deny_all_filter_is_active() -> void:
	DialogueManager.include_singletons = true
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{Engine != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text != "true", "include_singletons returned a singleton object without consulting the deny-all filter.")


func test_global_class_exposure_is_blocked_when_deny_all_filter_is_active() -> void:
	DialogueManager.include_classes = true
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{SomeClass != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text != "true", "include_classes returned a global class script without consulting the deny-all filter.")

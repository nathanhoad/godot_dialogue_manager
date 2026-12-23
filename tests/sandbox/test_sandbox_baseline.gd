extends AbstractTest
## Regression tests converted from docs/sandbox/check.gd.
## They describe the documented runtime controls and known rendering issue.


class Sample extends Node:
	var badge: String = "lantern"
	var score: int = 2


var sample: Sample = Sample.new()
var marker: Node = Node.new()
var hits: Array[String] = []
var original_filter: Callable
var original_scene: Callable
var original_ignore: bool
var original_self: bool
var original_load: Callable


func _before_all() -> void:
	sample.name = "Sample"
	marker.name = "Marker"
	sample.add_child(marker)
	add_child(sample)


func _after_all() -> void:
	if is_instance_valid(sample):
		if sample.get_parent() == self:
			remove_child(sample)
		sample.free()


func _before_each() -> void:
	sample.score = 2
	hits.clear()
	original_filter = DialogueManager.validate_member_access
	original_scene = DialogueManager.get_current_scene
	original_ignore = DialogueManager.ignore_missing_state_values
	original_self = DialogueManager.include_dialogue_resource_as_self
	original_load = DialogueManager.load_from_within_dialogue

	DialogueManager.validate_member_access = _allow_all
	DialogueManager.get_current_scene = func() -> Node: return sample
	DialogueManager.ignore_missing_state_values = false
	DialogueManager.include_dialogue_resource_as_self = true
	DialogueManager.load_from_within_dialogue = load


func _after_each() -> void:
	DialogueManager.validate_member_access = original_filter
	DialogueManager.get_current_scene = original_scene
	DialogueManager.ignore_missing_state_values = original_ignore
	DialogueManager.include_dialogue_resource_as_self = original_self
	DialogueManager.load_from_within_dialogue = original_load


func _allow_all(_thing: Variant, _member: StringName, _kind: StringName) -> String:
	return ""


func _filter_sample(base: Variant, member: StringName, kind: StringName) -> String:
	if base is Sample and base == sample:
		hits.append(str(kind) + "/" + str(member))
		if member in [&"get_node", &"get_script", &"script", &"score"]:
			return "Fixture denied " + str(member)
	return ""


func _install_sample_filter() -> void:
	hits.clear()
	DialogueManager.ignore_missing_state_values = true
	DialogueManager.validate_member_access = _filter_sample


func test_configured_current_scene_provider_returns_sample() -> void:
	assert(DialogueManager.get_current_scene.call() == sample, "Configured scene provider did not return the test scene.")


func test_default_dialogue_can_look_up_current_scene_child() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_node("Marker") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "true", "Current scene child should be reachable by default.")


func test_default_dialogue_can_get_current_scene_script() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_script() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "true", "Current scene script should be reachable by default.")


func test_explicit_state_can_read_script_property() -> void:
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.script != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "true", "Explicit state script property should be readable by default.")


func test_current_scene_child_identity_matches() -> void:
	var states: Array = [{"expected": marker}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_node("Marker") == expected}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "true", "Returned child should be the same node.")


func test_current_scene_script_identity_matches() -> void:
	var states: Array = [{"expected": sample.get_script()}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_script() == expected}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "true", "Returned script should be the same script.")


func test_explicit_state_script_identity_matches() -> void:
	var states: Array = [{"item": sample, "expected": sample.get_script()}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.script == expected}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "true", "Returned explicit script should be the same script.")


func test_unscripted_child_has_no_script() -> void:
	var states: Array = [{"item": marker}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.get_script() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "false", "Unscripted child should not report a script.")


func test_default_dialogue_reads_current_scene_property() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{badge}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "lantern", "Current scene property should be readable by default.")


func test_node_string_index_reads_property() -> void:
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item["score"]}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "2", "String indexing a node should render the property value, not parser tokens.")


func test_default_dialogue_can_assign_current_scene_property() -> void:
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.score = 7
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(sample.score == 7, "Default dialogue should be able to assign a test property.")


func test_filtered_current_scene_get_node_is_denied() -> void:
	_install_sample_filter()
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_node("Marker") != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "false", "Filter should deny get_node.")
	assert(hits == ["method/get_node"], "Filter should report method/get_node.")


func test_filtered_current_scene_get_script_is_denied() -> void:
	_install_sample_filter()
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{get_script() != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "false", "Filter should deny get_script.")
	assert(hits == ["method/get_script"], "Filter should report method/get_script.")


func test_filtered_explicit_script_property_is_denied() -> void:
	_install_sample_filter()
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.script != null}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "false", "Filter should deny script property.")
	assert(hits == ["property/script"], "Filter should report property/script.")


func test_filtered_allowed_property_is_still_read() -> void:
	_install_sample_filter()
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.badge}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "lantern", "Allowed property should still be readable.")
	assert(hits == ["property/badge"], "Filter should report property/badge.")


func test_filtered_node_string_index_is_denied() -> void:
	_install_sample_filter()
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item["score"]}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "<null>", "Filtered node string index should render null.")
	assert(hits == ["index/score"], "Filter should report index/score.")


func test_filtered_property_assignment_is_denied() -> void:
	_install_sample_filter()
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
$> item.score = 7
Guide: done
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "done", "Mutation did not continue to the next line.")
	assert(sample.score == 2, "Denied assignment should leave the score unchanged.")
	assert(hits == ["property_set/score"], "Filter should report property_set/score.")


func test_dictionary_string_index_reads_value() -> void:
	var states: Array = [{"item": {"score": 2}}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item["score"]}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "2", "Dictionary string index should read the value.")


func test_filtered_dictionary_string_index_still_reads_value() -> void:
	_install_sample_filter()
	var states: Array = [{"item": {"score": 2}}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item["score"]}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "2", "Dictionary indexing should not be sent to the object member filter.")
	assert(hits.is_empty(), "Dictionary indexing should not report object member access.")


func test_filtered_node_property_is_denied() -> void:
	_install_sample_filter()
	var states: Array = [{"item": sample}]
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{item.score}}
=> END
""")
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "<null>", "Filtered node property should render null.")
	assert(hits == ["property/score"], "Filter should report property/score.")


func test_get_current_scene_can_be_disabled_and_restored() -> void:
	DialogueManager.ignore_missing_state_values = true
	DialogueManager.get_current_scene = Callable()
	var hidden_resource: DialogueResource = create_resource("""
~ start
Guide: {{badge}}
=> END
""")
	var hidden: DialogueLine = await hidden_resource.get_next_dialogue_line("start")
	assert(hidden.text == "<null>", "Scene property should be unavailable without a scene provider.")

	var explicit_states: Array = [{"caption": "OK"}]
	var explicit_resource: DialogueResource = create_resource("""
~ start
Guide: {{caption}}
=> END
""")
	var explicit: DialogueLine = await explicit_resource.get_next_dialogue_line("start", explicit_states)
	assert(explicit.text == "OK", "Explicit state values should still be available.")

	DialogueManager.get_current_scene = func() -> Node: return sample
	var restored_resource: DialogueResource = create_resource("""
~ start
Guide: {{badge}}
=> END
""")
	var restored: DialogueLine = await restored_resource.get_next_dialogue_line("start")
	assert(restored.text == "lantern", "Restoring the scene provider should restore scene access.")


func test_dialogue_resource_self_can_be_disabled() -> void:
	for enabled: bool in [true, false]:
		DialogueManager.include_dialogue_resource_as_self = enabled
		var resource: DialogueResource = create_resource("""
~ start
Guide: Hello
=> END
""")
		var line: DialogueLine = await resource.get_next_dialogue_line("start")
		var has_self: bool = line.extra_game_states.any(func(state: Variant) -> bool:
			return state is Dictionary and state.get("self") is DialogueResource
		)
		assert(has_self == enabled, "Dialogue resource self should follow include_dialogue_resource_as_self.")


func test_load_uses_overridden_loader_for_both_cases() -> void:
	var paths: Array[String] = []
	DialogueManager.load_from_within_dialogue = func(path: String) -> String:
		paths.append(path)
		return "fixture-" + path

	var upper_resource: DialogueResource = create_resource("""
~ start
Guide: {{load("apple")}}
=> END
""")
	var upper: DialogueLine = await upper_resource.get_next_dialogue_line("start")
	assert(upper.text == "fixture-apple", "load() should use the overridden loader.")

	var mixed_resource: DialogueResource = create_resource("""
~ start
Guide: {{Load("pear")}}
=> END
""")
	var mixed: DialogueLine = await mixed_resource.get_next_dialogue_line("start")
	assert(mixed.text == "fixture-pear", "Load() should use the overridden loader.")
	assert(paths == ["apple", "pear"], "Both load spellings should call the overridden loader once each.")

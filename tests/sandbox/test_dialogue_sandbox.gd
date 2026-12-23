extends AbstractTest
## The same compiler, resource and line APIs should work with and without a sandbox.


var sandbox: DialogueSandbox
var rejected: Array[String] = []
var original_loader: Callable
var original_scene: Callable
var observed: Array = []


func _before_each() -> void:
	original_loader = DialogueManager.load_from_within_dialogue
	original_scene = DialogueManager.get_current_scene
	observed.clear()
	rejected.clear()
	sandbox = DialogueSandbox.new()
	sandbox.denied.connect(_on_denied)


func _after_each() -> void:
	DialogueManager.load_from_within_dialogue = original_loader
	DialogueManager.get_current_scene = original_scene
	sandbox = null


func _on_denied(operation: StringName, key: String) -> void:
	rejected.append("%s/%s" % [operation, key])


func _record(value: Variant) -> void:
	observed.append(value)


func _delayed_label() -> String:
	await Engine.get_main_loop().process_frame
	return "Blue"


func test_optional_sandbox_preserves_ordinary_dialogue() -> void:
	var story: DialogueResource = create_resource("~ start\nGuide: {{color_name}}")
	var state: Dictionary = { color_name = "Green" }
	sandbox.allow_value("color_name", "Blue")
	var first: DialogueLine = await story.get_next_dialogue_line("start", [state], DMConstants.MutationBehaviour.Wait, sandbox)
	var second: DialogueLine = await story.get_next_dialogue_line("start", [state])
	assert(first.text == "Blue" and second.text == "Green")
	assert(first.extra_game_states.is_empty() and state in second.extra_game_states)
	assert(first.id == second.id and first.next_id == second.next_id)
	assert(rejected.is_empty())


func test_empty_sandbox_has_no_implicit_state() -> void:
	DialogueManager.get_current_scene = func() -> Node:
		observed.append("scene")
		return null
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
Guide: {{unlisted}} {{self}} {{StateForTests}} {{SomeClass}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [{ unlisted = 4 }], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "<null> <null> <null> <null>")
	assert(line.extra_game_states.is_empty() and observed.is_empty())
	assert(rejected == ["property/unlisted", "property/self", "property/StateForTests", "property/SomeClass"])


func test_inputs_are_selected_and_copied_recursively() -> void:
	sandbox.allow_input("team")
	var state: Dictionary = { team = [{ label = "Mina" }], secret = 10 }
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
set team[0].label = "Changed"
Guide: {{team[0].label}} {{secret}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [state], DMConstants.MutationBehaviour.Wait, sandbox)
	state.team[0].label = "Later"
	assert(line.text == "Mina <null>")
	assert(line.extra_game_states.size() == 1)
	assert(line.extra_game_states[0] == { team = [{ label = "Mina" }] })
	assert(line.extra_game_states[0].team[0].is_read_only())
	assert(rejected == ["property_set/label", "property/secret"])


func test_local_values_are_distinct_from_host_state() -> void:
	var state: Dictionary = { values = [1, 2] }
	sandbox.allow_value("bag", state, true).allow_value("price", 5)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
set bag.values[1] += price
set price = 17
Guide: {{bag.values[1]}} / {{price}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "7 / 5" and state.values == [1, 2])
	assert(rejected == ["property_set/price"])


func test_explicit_properties_and_functions() -> void:
	var counter: Dictionary = { value = 2 }
	sandbox.allow_property("player.points", func() -> int: return counter.value,
		func(value: int) -> void: counter.value = value)
	sandbox.allow_function("player.log", _record)
	sandbox.allow_function("label", _delayed_label)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
using player
~ start
set points += 3
do player.log(points)
{{label()}}: {{player.points}} [if points == 5]ok[else]no[/if]
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.character == "Blue" and line.text == "5 ok")
	assert(observed == [5] and counter.value == 5)
	assert(rejected.is_empty())


func test_data_only_boundary_and_refused_arguments() -> void:
	sandbox.allow_value("invalid", { nested = [self] })
	sandbox.allow_input("input")
	sandbox.allow_function("read", func() -> Array: return [_record])
	sandbox.allow_function("record", _record)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
do record(read())
do record(unknown)
do record(1, 2)
Guide: {{input}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [{ input = { nested = [self] } }], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "<null>" and observed.is_empty())
	assert(rejected == ["grant/invalid", "value/read", "property/unknown", "method/record", "value/input"])


func test_expressions_and_allowed_data_methods() -> void:
	sandbox.allow_value("words", ["sky", "sun"]).allow_value("count", 2)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
if count == words.size() and words.has("sky")
	Guide: {{words[0].to_upper()}} {{Vector2(3, 4).length()}} {{(count + 2) * 2}}
else
	Guide: no
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "SKY 5.0 8" or line.text == "SKY 5 8")
	assert(rejected.is_empty())


func test_exact_data_dependencies() -> void:
	DialogueManager.load_from_within_dialogue = _record
	var data: Dictionary = { label = "Ruby" }
	sandbox.allow_dependency("palette", data)
	data.label = "Amber"
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
Guide: {{load("palette").label}} {{Load("other")}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "Ruby <null>" and observed.is_empty())
	assert(rejected == ["load/other"])


func test_dependency_uses_callers_grants_and_returns_to_responses() -> void:
	var other: DialogueSandbox = DialogueSandbox.new().allow_value("color_name", "Red")
	var child: DialogueResource = DialogueManager.create_resource_from_text("~ intro\nGuide: {{color_name}}\n=> END", other)
	sandbox.allow_dependency("chapter", child).allow_value("color_name", "Blue")
	DialogueManager.load_from_within_dialogue = _record
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
import "chapter" as book
~ start
=>< book/intro
- Pick {{color_name}} [if color_name == "Blue" /]
	Guide: done
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "Blue" and line.responses.size() == 1)
	await line.refresh()
	assert(line.text == "Blue" and line.responses.size() == 1)
	line = await DialogueLine.new_from_serialized(line.to_serialized(), [], story, sandbox)
	assert(line.responses[0].text == "Pick Blue" and line.responses[0].is_allowed)
	line = await story.get_next_dialogue_line(line.responses[0].next_id, [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "done" and observed.is_empty())
	assert(rejected.is_empty())


func test_missing_dependency_never_consults_the_global_loader() -> void:
	DialogueManager.load_from_within_dialogue = _record
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
import "unlisted" as other
~ start
Guide: ready
=> other/intro
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "ready" and not story.cues.has("other/intro"))
	line = await story.get_next_dialogue_line(line.next_id, [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line == null and observed.is_empty())
	assert(rejected == ["import/unlisted"])


func test_precompiled_dependency_requires_a_grant() -> void:
	var story: DialogueResource = load("res://tests/main.dialogue")
	DialogueManager.load_from_within_dialogue = _record
	var line: DialogueLine = await story.get_next_dialogue_line("snippet_to_responses", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line == null and observed.is_empty() and rejected.size() == 1)
	rejected.clear()
	sandbox.allow_dependency("snippet", load("res://tests/snippets.dialogue"))
	line = await story.get_next_dialogue_line("snippet_to_responses", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line != null, "The registered snippet should be accessible by UID.")
	assert(line.text == "This is a snippet." and line.responses.size() == 2)
	assert(rejected.is_empty() and observed.is_empty())


func test_refresh_and_restore_keep_the_sandbox() -> void:
	sandbox.allow_input("label")
	var story: DialogueResource = DialogueManager.create_resource_from_text("~ start\nGuide: {{label}}", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [{ label = "A" }], DMConstants.MutationBehaviour.Wait, sandbox)
	await line.refresh()
	assert(line.text == "A")
	var serialized: String = line.to_serialized()
	DialogueManager.load_from_within_dialogue = _record
	var missing: DialogueLine = await DialogueLine.new_from_serialized(serialized, [], null, sandbox)
	assert(missing == null and observed.is_empty())
	var restored: DialogueLine = await DialogueLine.new_from_serialized(serialized, [{ label = "B" }], story, sandbox)
	assert(restored.text == "B" and observed.is_empty())


func test_step_budget_is_per_request() -> void:
	sandbox.max_steps = 8
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
=> next
~ next
=> start
~ finish
Guide: safe
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line == null and rejected == ["limit/max_steps"])
	line = await story.get_next_dialogue_line("finish", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "safe")


func test_invalid_source_reports_a_compile_error() -> void:
	var story: DialogueResource = DialogueManager.create_resource_from_text("~ start\n=> unknown", sandbox)
	assert(story == null and rejected.size() == 1 and rejected[0].begins_with("compile/"))


func test_imported_using_is_scoped_to_its_own_lines() -> void:
	sandbox.allow_value("Home.title", "Green")
	sandbox.allow_value("Away.title", "Blue")
	sandbox.allow_function("record", _record)
	var child: DialogueResource = DialogueManager.create_resource_from_text("""
using Away
~ start
Guide: {{title}}[do record(title)]
=> END
""", sandbox)
	sandbox.allow_dependency("child", child)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
import "child" as child
using Home
~ start
=>< child/start
- {{title}} [if title == "Green" /]
	Guide: {{title}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "Blue" and line.responses[0].text == "Green" and line.responses[0].is_allowed)
	var label: DialogueLabel = DialogueLabel.new()
	Engine.get_main_loop().current_scene.add_child(label)
	label.seconds_per_step = 0
	label.dialogue_line = line
	await label.type_out()
	label.queue_free()
	assert(observed == ["Blue"] and rejected.is_empty())
	line = await story.get_next_dialogue_line(line.responses[0].next_id, [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "Green")


func test_inline_mutations_keep_their_originating_bindings() -> void:
	sandbox.allow_function("record", _record)
	sandbox.allow_input("label")
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
Guide: A[do record(label)]B
""", sandbox)
	var first: DialogueLine = await story.get_next_dialogue_line("start", [{ label = "a" }], DMConstants.MutationBehaviour.Wait, sandbox)
	var second: DialogueLine = await story.get_next_dialogue_line("start", [{ label = "b" }], DMConstants.MutationBehaviour.Wait, sandbox)
	var label: DialogueLabel = DialogueLabel.new()
	Engine.get_main_loop().current_scene.add_child(label)
	label.dialogue_line = second
	label.type_out()
	await label.finished_typing
	label.dialogue_line = first
	await label.type_out()
	label.skip_typing()
	label.queue_free()
	assert(observed == ["b", "a"] and rejected.is_empty())


func test_tag_assets_are_for_the_host_ui_only() -> void:
	var stream: AudioStream = AudioStreamWAV.new()
	sandbox.allow_dependency("welcome", stream)
	DialogueManager.load_from_within_dialogue = _record
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
Guide: Hello [#voice=welcome]
Guide: {{load("welcome")}} [#voice=missing]
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.get_tag_resource("voice") == stream)
	line = await story.get_next_dialogue_line(line.next_id, [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "<null>" and line.get_tag_resource("voice") == null)
	assert(rejected == ["load/welcome", "asset/missing"] and observed.is_empty())


func test_label_keeps_formatting_and_quotes_unknown_markup() -> void:
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
Guide: [b]Welcome[/b] [color=#ffaa00]Ada[/color] [custom]ok[/custom]
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	var label: DialogueLabel = DialogueLabel.new()
	Engine.get_main_loop().current_scene.add_child(label)
	label.dialogue_line = line
	var rendered: String = label.get_parsed_text()
	label.queue_free()
	assert(rendered == "Welcome Ada [custom]ok[/custom]", rendered)
	assert(line.format_bbcode("raw [") == "raw [lb]")


func test_invalid_grants_do_not_replace_existing_bindings() -> void:
	sandbox.allow_value("score", 2).allow_value("score", 10)
	sandbox.allow_function("score.increment", _record)
	sandbox.allow_property("invalid", _record)
	sandbox.allow_property("invalid_setter", func() -> int: return 1, _delayed_label)
	var story: DialogueResource = DialogueManager.create_resource_from_text("Guide: {{score}}", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "2")
	assert(rejected == ["grant/score", "grant/score.increment", "grant/invalid", "grant/invalid_setter"])


func test_bad_arguments_end_only_the_current_expression() -> void:
	sandbox.allow_function("record", _record)
	sandbox.allow_input("bad")
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
do record(Vector2(2))
do record(bad)
do record("ok")
Guide: done
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [{ bad = [_record] }], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "done" and observed == ["ok"])
	assert(rejected == ["arguments/Vector2", "value/bad"])


func test_transitive_import_does_not_inherit_another_sandbox() -> void:
	var leaf: DialogueResource = create_resource("~ intro\nGuide: {{caption}}")
	var other: DialogueSandbox = DialogueSandbox.new().allow_dependency("part", leaf)
	var chapter: DialogueResource = DialogueManager.create_resource_from_text("""
import "part" as part
~ intro
=> part/intro
""", other)
	sandbox.allow_value("caption", "Leaf").allow_dependency("chapter", chapter)
	DialogueManager.load_from_within_dialogue = _record
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
import "chapter" as chapter
~ start
=> chapter/intro
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line == null and observed.is_empty() and rejected.size() == 1)
	rejected.clear()
	sandbox.allow_dependency("part", leaf)
	line = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "Leaf" and observed.is_empty() and rejected.is_empty())


func test_permissions_belong_to_the_call_and_never_the_resource() -> void:
	sandbox.allow_value("caption", "Blue")
	var source: DialogueResource = DialogueManager.create_resource_from_text("Guide: {{caption}}", sandbox)
	assert(not "sandbox" in source and not "_sandbox_required" in source)
	var state: Array = [{ caption = "Green" }]
	var first: DialogueLine = await source.get_next_dialogue_line("", state, DMConstants.MutationBehaviour.Wait, sandbox)
	var second: DialogueLine = await source.get_next_dialogue_line("", state)
	assert(first.text == "Blue" and second.text == "Green")
	var empty: DialogueSandbox = DialogueSandbox.new()
	var third: DialogueLine = await DialogueManager.get_next_dialogue_line(source, "", state, DMConstants.MutationBehaviour.Wait, empty)
	assert(third.text == "<null>")
	assert(first.to_serialized() == second.to_serialized() and second.to_serialized() == third.to_serialized())


func test_dynamic_response_targets_resolve_once_per_offer() -> void:
	sandbox.allow_function("pick", func() -> String:
		observed.append("pick")
		return "finish"
	)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ choose
- Continue => {{pick()}}
~ finish
Guide: Done
""", sandbox)
	var offered: DialogueLine = await story.get_next_dialogue_line("choose", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(offered.responses.size() == 1 and observed == ["pick"], str(observed))
	var chosen: DialogueLine = await story.get_next_dialogue_line(offered.responses[0].next_id, [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(chosen.text == "Done" and rejected.is_empty())


func test_compiled_dynamic_destinations_are_not_shared_between_bindings() -> void:
	var story: DialogueResource = create_resource("""
~ start
=> {{destination}}
~ blue
Guide: B
=> END
~ green
Guide: G
""")
	var original: Dictionary = story.lines.duplicate(true)
	sandbox.allow_value("destination", "blue")
	var other: DialogueSandbox = DialogueSandbox.new().allow_value("destination", "green")
	var first: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	var second: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, other)
	assert(first.text == "B" and second.text == "G")
	assert(story.lines == original)


func test_example_balloon_keeps_the_selected_sandbox() -> void:
	var resource: DialogueResource = create_resource("""
~ start
Guide: {{label}}
Guide: {{label}}!
""")
	sandbox.allow_value("label", "Blue")
	var balloon: DialogueManagerExampleBalloon = DialogueManager.show_dialogue_balloon_scene(
		"res://addons/dialogue_manager/example_balloon/example_balloon.tscn",
		resource, "start", [{ label = "Green" }], sandbox
	)
	await Engine.get_main_loop().process_frame
	assert(balloon.dialogue_line.text == "Blue")
	balloon.dialogue_label.skip_typing()
	balloon.next(balloon.dialogue_line.next_id)
	assert(balloon.dialogue_line.text == "Blue!" and rejected.is_empty())
	balloon.dialogue_label.skip_typing()
	await balloon.start(resource, "start", [{ label = "Green" }])
	assert(balloon.dialogue_line.text == "Green", "Reusing a balloon should reset its optional sandbox.")
	balloon.dialogue_label.skip_typing()
	balloon.queue_free()
	await Engine.get_main_loop().process_frame


func test_incompatible_custom_balloon_is_not_started() -> void:
	var balloon: Node = Node.new()
	var resource: DialogueResource = create_resource("Guide: Plain")
	var result: Node = DialogueManager.show_dialogue_balloon_scene(balloon, resource, "", [], sandbox)
	assert(result == null and rejected == ["balloon/start"])
	assert(not balloon.is_inside_tree())
	balloon.free()


func test_imports_and_using_are_resolved_by_the_current_sandbox() -> void:
	var source: String = """
import "chapter" as book
using team
~ start
Guide: {{title}}
=> book/intro
"""
	var compiled: DialogueResource = DialogueManager.create_resource_from_text(source, sandbox)
	assert(rejected.is_empty(), "Compiling source should not consult grants or load imports.")
	var original: Dictionary = compiled.lines.duplicate(true)
	var line: DialogueLine = await compiled.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "<null>" and rejected == ["using/team", "property/title"])
	line = await compiled.get_next_dialogue_line(line.next_id, [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line == null and "import/chapter" in rejected)
	var other: DialogueSandbox = DialogueSandbox.new().allow_value("team.title", "Visitor")
	other.allow_dependency("chapter", create_resource("~ intro\nGuide: Hello"))
	line = await compiled.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, other)
	assert(line.text == "Visitor")
	line = await compiled.get_next_dialogue_line(line.next_id, [], DMConstants.MutationBehaviour.Wait, other)
	assert(line.text == "Hello")
	assert(compiled.lines == original and compiled.imports == { book = "chapter" })


func test_low_level_entry_points_accept_the_same_policy() -> void:
	sandbox.allow_value("guide", "Ada")
	var result: DMCompilerResult = DMCompiler.compile_string("{{guide}}: Hello {{guide}}", "", sandbox)
	assert(result.errors.is_empty())
	var data: Dictionary = result.lines["0"].duplicate()
	data.tags = PackedStringArray(["name={{guide}}"])
	var supplied: Array = [{ guide = "Other" }]
	var text: DMResolvedLineData = await DialogueManager.get_resolved_line_data(data, supplied, sandbox)
	var character: String = await DialogueManager.get_resolved_character(data, supplied, sandbox)
	assert(text.text == "Hello Ada" and character == "Ada")
	assert(data.tags[0] == "name={{guide}}")
	var resource: DialogueResource = DialogueResource.new()
	resource.lines = result.lines
	var line: DialogueLine = await DialogueManager.get_line(resource, "0", supplied, sandbox)
	assert(line.text == text.text and line.character == character)
	data.resource = resource
	line = await DialogueManager.create_dialogue_line(data, supplied, sandbox)
	assert(line.get_tag_value("name") == "Ada" and data.tags[0] == "name={{guide}}")
	assert(line.text == text.text and line.character == character)
	assert(rejected.is_empty())


func _take_delayed_line(source: DialogueResource, policy: DialogueSandbox) -> void:
	var line: DialogueLine = await source.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, policy)
	observed.append(line.text)


func test_interleaved_requests_on_one_resource_do_not_share_permissions() -> void:
	var source: DialogueResource = create_resource("~ start\nGuide: {{label()}} {{number}}")
	sandbox.allow_function("label", _delayed_label).allow_value("number", 1)
	var other: DialogueSandbox = DialogueSandbox.new()
	other.allow_function("label", func() -> String: return "Green").allow_value("number", 2)
	_take_delayed_line(source, sandbox)
	var line: DialogueLine = await source.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, other)
	assert(line.text == "Green 2" and observed.is_empty())
	await Engine.get_main_loop().process_frame
	assert(observed == ["Blue 1"] and rejected.is_empty())


func test_callback_uses_copies_for_arguments_and_results() -> void:
	var original: Array = [{ label = "A" }]
	sandbox.allow_value("letters", original, true)
	sandbox.allow_function("change", func(items: Array) -> Array:
		items[0].label = "B"
		observed.append(items)
		return items
	)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
Guide: {{change(letters).front().label}} {{letters[0].label}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "B A" and observed == [[{ label = "B" }]])
	assert(original == [{ label = "A" }] and rejected.is_empty())


func test_conditions_preserve_collection_truth_and_short_circuiting() -> void:
	sandbox.allow_value("empty", []).allow_value("full", { value = 1 })
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
if empty
	Guide: wrong
elif full
	Guide: {{true or missing}} {{false and missing}}
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line != null and line.text == "true false" and rejected.is_empty())


func test_failed_getter_cannot_supply_a_compound_write() -> void:
	sandbox.allow_property("points", func() -> Variant: return self, _record)
	var story: DialogueResource = DialogueManager.create_resource_from_text("""
~ start
set points += 1
set points = 8
Guide: done
""", sandbox)
	var line: DialogueLine = await story.get_next_dialogue_line("start", [], DMConstants.MutationBehaviour.Wait, sandbox)
	assert(line.text == "done" and observed == [8])
	assert(rejected == ["value/points"])

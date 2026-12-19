extends AbstractTest


var dialogue_label: DialogueLabel = DialogueLabel.new()


func _before_all() -> void:
	Engine.get_main_loop().current_scene.add_child(dialogue_label)


func _after_all() -> void:
	dialogue_label.queue_free()


func test_can_parse_conditions() -> void:
	var output: DMCompilerResult = compile("
if StateForTests.some_property == 0:
	Nathan: It is 0.
elif StateForTests.some_property == 10:
	Nathan: It is 10.
else:
	Nathan: It is something else.
Nathan: After.")

	assert(output.errors.is_empty(), "Should have no errors.")

	# if
	var condition: Dictionary = output.lines["1"]
	assert(condition.type == DMConstants.TYPE_CONDITION, "Should be a condition.")
	assert(condition.next_id == "2", "Should point to next line.")
	assert(condition.next_sibling_id == "3", "Should reference elif.")
	assert(condition.next_id_after == "7", "Should reference after conditions.")

	# elif
	condition = output.lines["3"]
	assert(condition.type == DMConstants.TYPE_CONDITION, "Should be a condition.")
	assert(condition.next_id == "4", "Should point to next line.")
	assert(condition.next_sibling_id == "5", "Should reference else.")
	assert(condition.next_id_after == "7", "Should reference after conditions.")

	# else
	condition = output.lines["5"]
	assert(condition.type == DMConstants.TYPE_CONDITION, "Should be a condition.")
	assert(condition.next_id == "6", "Should point to next line.")
	assert(condition.has("next_sibling_id") == false, "Should not reference further conditions.")
	assert(condition.next_id_after == "7", "Should reference after conditions.")

	output = compile("
if StateForTests.some_property == 1
	Nathan: True
Nathan: After")

	assert(output.errors.is_empty(), "Should have no errors.")
	assert(output.lines["1"].type == DMConstants.TYPE_CONDITION, "Condition should be condition.")
	assert(output.lines["1"].has("next_sibling_id") == false, "Condition should have no sibling.")


func test_can_group_conditions() -> void:
	var output: DMCompilerResult = compile("
~ start
if false
	Nathan: False
if true
	Nathan: True
else
	Nathan: Else
=> END")

	assert(output.errors.is_empty(), "Should have no errors.")
	assert(not output.lines["2"].has("next_sibling_id"), "Should not have a sibling.")
	assert(output.lines["4"].has("next_sibling_id"), "Should have no sibling.")
	assert(output.lines["4"].next_sibling_id == "6", "Should have else as sibling.")


func test_ignore_escaped_conditions() -> void:
	var output: DMCompilerResult = compile("
\\if this is dialogue.
\\elif this too.
\\else and this one.")

	assert(output.errors.is_empty(), "Should have no errors.")

	assert(output.lines["1"].type == DMConstants.TYPE_DIALOGUE, "Should be dialogue.")
	assert(output.lines["1"].text == "if this is dialogue.", "Should escape slash.")

	assert(output.lines["2"].type == DMConstants.TYPE_DIALOGUE, "Should be dialogue.")
	assert(output.lines["2"].text == "elif this too.", "Should escape slash.")

	assert(output.lines["3"].type == DMConstants.TYPE_DIALOGUE, "Should be dialogue.")
	assert(output.lines["3"].text == "else and this one.", "Should escape slash.")


func test_can_run_conditions() -> void:
	var resource: DialogueResource = create_resource("
~ start
if StateForTests.some_property == 0:
	Nathan: It is 0.
elif StateForTests.some_property > 10:
	Nathan: It is more than 10.
else:
	Nathan: It is something else.")

	StateForTests.some_property = 0
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "It is 0.", "Should match if condition.")

	StateForTests.some_property = 11
	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "It is more than 10.", "Should match elif condition.")

	StateForTests.some_property = 5
	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "It is something else.", "Should match else.")


func test_can_parse_random_conditional_lines() -> void:
	var output: DMCompilerResult = compile("
using StateForTests
~ start
Nathan: Before.
% [if seen(\"first\") /] First. [$>> see(\"first\")]
% [if seen(\"second\") /] Second. [$>> see(\"second\")]
Nathan: After.")

	assert(output.errors.size() == 0, "Should have no errors.")
	assert(output.lines["4"].siblings.size() == 2, "Should have two random lines.")
	assert(output.lines["4"].siblings[0].condition.expression != null, "Should have condition.")
	assert(output.lines["4"].siblings[1].condition.expression != null, "Should have condition.")


func test_can_run_random_conditional_lines() -> void:
	var resource: DialogueResource = create_resource("
using StateForTests
~ start
Nathan: Before.
% [if seen(\"first\") /] First. [$>> see(\"first\")]
% [if seen(\"second\") /] Second.[if false]conditional?[/if] [$>> see(\"second\")]
Nathan: After.")

	StateForTests._counters = {}

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before.", "Should match initial text.")

	line = await resource.get_next_dialogue_line(line.next_id)

	var label: DialogueLabel = DialogueLabel.new()
	label.dialogue_line = line
	label.skip_typing()
	label.free()

	assert(line.text == "First. " or line.text == "Second. ", "Should be one or the other.")
	if line.text == "First. ":
		assert(StateForTests._counters.get("first", 0) == 1, "Should be more than 0.")
	elif line.text == "Second. ":
		assert(StateForTests._counters.get("second", 0) == 1, "Should be more than 0.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "After.", "Should match after text.")

	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before.", "Should match initial text.")

	line = await resource.get_next_dialogue_line(line.next_id)

	label = DialogueLabel.new()
	label.dialogue_line = line
	label.skip_typing()
	label.free()

	assert(line.text == "First. " or line.text == "Second. ", "Should be one or the other.")
	if line.text == "First. ":
		assert(StateForTests._counters.get("first", 0) == 1, "Should be more than 0.")
	elif line.text == "Second. ":
		assert(StateForTests._counters.get("second", 0) == 1, "Should be more than 0.")

	line = await resource.get_next_dialogue_line("start")
	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "After.", "Should go straight to after text.")


func test_can_parse_while_loops() -> void:
	var output: DMCompilerResult = compile("
Before
while true
	During 1
	During 2
After")

	assert(output.errors.is_empty(), "Should have no errors.")

	assert(output.lines["2"].type == DMConstants.TYPE_WHILE, "While should be while.")
	assert(output.lines["2"].next_id == "3", "While should point to first child.")
	assert("expression" in output.lines["2"].condition, "While should have a condition.")
	assert(output.lines["4"].next_id == "2", "Last child should loop back to while.")


func test_can_run_while_loops() -> void:
	var resource: DialogueResource = create_resource("
~ start
Before
while StateForTests.some_property < 2
	Value is {{StateForTests.some_property}}
	$> StateForTests.some_property += 1
After")

	StateForTests.some_property = 0
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before", "Should be before while loop.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Value is 0", "Value should be 0.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Value is 1", "Value should be 1.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "After", "Should be after the while loop.")


func test_can_parse_match_statements() -> void:
	var output: DMCompilerResult = compile("
Before
match StateForTests.some_property
	when 1
		It was 1!
	when < 5
		It was less than 5
	else
		It was neither of those!
After")

	assert(output.errors.is_empty(), "Should have no errors.")

	assert(output.lines["2"].type == DMConstants.TYPE_MATCH, "Match should be match.")
	assert(output.lines["2"].next_id_after == "9", "Should go to After next.")
	assert(output.lines["2"].cases.size() == 3, "Should have 3 cases.")
	assert("expression" in output.lines["2"].cases[0].condition, "Case should have expression.")
	assert(output.lines["2"].cases[0].next_id == "4", "Case should point to first child.")
	assert(not "expression" in output.lines["2"].cases[2], "Else case should have no condition.")
	assert(output.lines["2"].cases[2].next_id == "8", "Else case points to After.")
	assert(output.lines["4"].next_id == "9", "End of body should point to after match.")
	assert(output.lines["8"].next_id == "9", "End of body should point to after match.")


func test_can_run_match_cases() -> void:
	var resource: DialogueResource = create_resource("
~ start
Before
match StateForTests.some_property + 1
	when 0
		It's zero.
	when 1 + 1, 3
		It's two or three.
	when 42
		It's 42.
	else
		I don't know.
After")

	StateForTests.some_property = 1
	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before", "Should be before match.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "It's two or three.", "Should match two case.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "After", "Should be after match.")

	StateForTests.some_property = 100
	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before", "Should be before match.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "I don't know.", "Should match else.")

	resource = create_resource("
~ start
Before
match StateForTests.some_property + 1
	when 1
		It's one.
	when < 5
		It's less than 5 but not one.
	else
		It's something else.
After")

	StateForTests.some_property = 3
	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before", "Should be before match.")
	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "It's less than 5 but not one.", "Should match comparison.")

	resource = create_resource("
~ start
Before
match StateForTests.some_property
	when < 2
		Less than 2.
	when 2
		Exactly 2.
After")

	StateForTests.some_property = 2
	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before", "Should be before match.")
	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Exactly 2.", "Should match comparison.")

	resource = create_resource("
~ start
Before
match StateForTests.some_property + 1
	when 0
		It's zero.
	when 1 + 1
		It's two.
	when 42
		It's 42.
After")

	StateForTests.some_property = 100
	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "Before", "Should be before match.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "After", "Should go to After if nothing matches and no else.")


func test_can_parse_mutations() -> void:
	var output: DMCompilerResult = compile("
$> StateForTests.some_property = StateForTests.some_method(-10, \"something\")
$> long_mutation()")

	assert(output.errors.is_empty(), "Should have no errors.")

	var mutation: Dictionary = output.lines["1"]
	assert(mutation.type == DMConstants.TYPE_MUTATION, "Should be a mutation.")

	mutation = output.lines["2"]
	assert(mutation.type == DMConstants.TYPE_MUTATION, "Should be a mutation.")


func test_can_run_mutations() -> void:
	var resource: DialogueResource = create_resource("
~ start
$> StateForTests.some_property = StateForTests.some_method(-10, \"something\")
$> StateForTests.some_property += 5-10
$> StateForTests.some_property *= 2
$> StateForTests.some_property /= 2
Nathan: Pause the test.
$> StateForTests.long_mutation()
Nathan: Done.")

	StateForTests.some_property = 0

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(StateForTests.some_property == StateForTests.some_method(-10, "something") + 5-10, "Should have updated the property.")

	var started_at: float = Time.get_unix_time_from_system()
	line = await resource.get_next_dialogue_line(line.next_id)
	var duration: float = Time.get_unix_time_from_system() - started_at
	assert(duration > 0.2, "Mutation should take some time.")


func test_can_run_non_blocking_mutations() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: This mutation should not wait.
$>> StateForTests.long_mutation()
Nathan: Done.")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")

	var started_at: float = Time.get_unix_time_from_system()
	line = await resource.get_next_dialogue_line(line.next_id)
	var duration: float = Time.get_unix_time_from_system() - started_at
	assert(duration < 0.1, "Mutation should not take any time.")


func test_can_run_non_blocking_inline_mutations() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: This mutation[$> StateForTests.long_mutation()] should wait.
Nathan: This one [$>> StateForTests.long_mutation()]won't.")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	dialogue_label.dialogue_line = line
	var started_at: float = Time.get_unix_time_from_system()
	dialogue_label.type_out()
	await dialogue_label.finished_typing
	var duration: float = Time.get_unix_time_from_system() - started_at
	assert(line.text == "This mutation should wait.", "Should match text.")
	assert(duration >= 0.6, "Mutation should take some time.")

	line = await resource.get_next_dialogue_line(line.next_id)
	dialogue_label.dialogue_line = line
	started_at = Time.get_unix_time_from_system()
	dialogue_label.type_out()
	await dialogue_label.finished_typing
	duration = Time.get_unix_time_from_system() - started_at
	assert(line.text == "This one won't.", "Should match text.")
	assert(duration <= 0.4, "Mutation should not take any time.")


func test_can_run_mutations_with_typed_arrays() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: {{StateForTests.typed_array_method([-1, 27], [\"something\"], [{ \"key\": \"value\" }])}}")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "[-1, 27][\"something\"][{ \"key\": \"value\" }]", "Should match output.")


func test_can_run_expressions() -> void:
	var resource: DialogueResource = create_resource("
~ start
$> StateForTests.some_property = 10 * 2-1.5 / 2 + (5 * 5)
Nathan: Done.")

	StateForTests.some_property = 0

	await resource.get_next_dialogue_line("start")
	assert(StateForTests.some_property == int(10 * 2-1.5 / 2 + (5 * 5)), "Should have updated the property.")



func test_can_use_extra_state() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: {{extra_value}}
$> extra_value = 10")

	var extra_state: Dictionary = { extra_value = 5 }

	var line: DialogueLine = await resource.get_next_dialogue_line("start", [extra_state])
	assert(line.text == "5", "Should have initial value.")

	line = await  resource.get_next_dialogue_line(line.next_id, [extra_state])
	assert(extra_state.extra_value == 10, "Should have updated value.")


func test_can_use_using_clause() -> void:
	var resource: DialogueResource = create_resource("
using StateForTests
~ start
Nathan: {{some_property}}")

	StateForTests.some_property = 27

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "27", "Should match property.")


func test_can_use_color_constants() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: {{Color.BLUE}} == {{Color(0,0,1)}}")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "%s == %s" % [Color.BLUE, Color(0, 0, 1)], "Should match blue.")


func test_can_use_vector_constants() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: {{Vector2.UP}} == {{Vector2(0, -1)}}")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "%s == %s" % [str(Vector2.UP), str(Vector2(0, -1))], "Should match up.")


func test_can_use_deep_values() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: The value is {{StateForTests.dictionary[\"array\"][1]}}")

	StateForTests.dictionary = { array = ["first", "second"] }

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "The value is second", "Should match second array value.")


func test_can_use_lua_dictionary_syntax() -> void:
	var resource: DialogueResource = create_resource("
~ start
$> StateForTests.dictionary = { key = \"value\" }
Nathan: Stop!
$> StateForTests.dictionary = { \"key2\": \"value2\" }
Nathan: Stop!
$> StateForTests.dictionary.key3 = \"value3\"")

	StateForTests.dictionary = {}

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(StateForTests.dictionary.size() == 1, "Dictionary has one entry")
	assert(StateForTests.dictionary.has("key") and StateForTests.dictionary.get("key") == "value", "Dictionary should be updated.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(StateForTests.dictionary.size() == 1, "Dictionary has one entry")
	assert(StateForTests.dictionary.has("key2") and StateForTests.dictionary.get("key2") == "value2", "Dictionary should be updated.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(StateForTests.dictionary.size() == 2, "Dictionary has two entries")
	assert(StateForTests.dictionary.has("key3") and StateForTests.dictionary.get("key3") == "value3", "Dictionary should be updated.")


func test_can_use_callable() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: The number is {{Callable(StateForTests, \"some_method\").bind(\"blah\").call(10)}}.")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "The number is 40.", "Should resolve callable.")


func test_can_warn_about_conflicts() -> void:
	var resource: DialogueResource = create_resource("
using StateForTests
~ start
$> some_property = 1
Value is {{some_property}}")

	ProjectSettings.set_setting("dialogue_manager/runtime/warn_about_method_property_or_signal_name_conflicts", true)

	var line: DialogueLine = await resource.get_next_dialogue_line("start", [{ some_property = 1000 }])
	assert(line.text == "Value is 1", "Should process first occurance of property.")


func test_can_use_self() -> void:
	var resource: DialogueResource = create_resource("
~ start
$> what_is_self = self
Nathan: That should not be null.
=> END")

	var extra_state: Dictionary = {
		what_is_self = null
	}

	await resource.get_next_dialogue_line("start", [extra_state])
	assert(extra_state.what_is_self == resource, "Self should be the given DialogueResource.")


func test_can_parse_null_coalesce() -> void:
	var output: DMCompilerResult = compile("
~ start
if StateForTests.something_null?.begins_with(\"value\") == true:
	Nathan: Should not be here.
else:
	Nathan: Should be here.
=> END")

	assert(output.errors.size() == 0, "Should have no errors.")


func test_can_handle_null_coalesce() -> void:
	var resource: DialogueResource = create_resource("
~ start
if StateForTests.something_null?.begins_with(\"value\") == true:
	Nathan: Should not be here.
else:
	Nathan: Should be here.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Should be here.", "Should coalesce to null and not pass condition.")

	StateForTests.something_null = "value is not null"
	line = await resource.get_next_dialogue_line("start")
	assert(line.text == "Should not be here.", "Should now pass condition.")


func test_can_handle_classes() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: Is it?
if StateForTests.is_something(StateForTests.thing, SomeClass)
	Nathan: It is!
else
	Nathan: Nope!

if StateForTests.some_static_function()
	Nathan: Static functions work.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Is it?", "Should match start.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "It is!", "Should pass check.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Static functions work.", "Should handle static functions.")


func test_can_handle_class_properties() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: The constant is {{SomeClass.SOME_CONST}}.
Nathan: The static property is {{SomeClass.some_static_property}}.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "The constant is constant.", "Should read constant value.")
	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "The static property is 27.", "Should read static value.")


func test_can_use_csharp_state() -> void:
	var resource: DialogueResource = create_resource("
using CSharpState

~ start
if SomeValue < SOME_CONSTANT:
	Here first.
	$> SomeValue = SOME_CONSTANT + 1
	=> start
else:
	Then here.
if Things.FirstThing == ThingsProperty
	The enum value matches.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Here first.", "Should be less than constant value first.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Then here.", "Should now be greater than constant value.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "The enum value matches.", "Should match enum value.")


func test_can_use_csharp_mutations() -> void:
	var resource: DialogueResource = create_resource("
using CSharpState

~ start
Nathan: Hello.
$> SomeValue = GetAsyncValue()
Nathan: Value is {{SomeValue}}.
$> LongMutation()
Nathan: Done!
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Hello.", "Should be first line.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Value is 100.", "Should have new value.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Done!", "Should finish.")


func test_handles_csharp_overloads() -> void:
	var resource: DialogueResource = create_resource("
using CSharpState

~ start
Nathan: Value is {{OverloadedMethod(2)}}.
Nathan: Value is {{OverloadedMethod(\"test\")}}
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Value is 4.", "Should use int method.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Value is test!", "Should use string method.")


func test_handles_csharp_overload_with_inherited_type() -> void:
	var resource: DialogueResource = create_resource("
using CSharpState

~ start
Nathan: Value is {{OverloadedMethod(some_node)}}.
Nathan: Value is {{OverloadedMethod(some_node, 3)}}.
=> END")

	var some_node: Node2D = Node2D.new()
	some_node.name = "SomeNode"
	var states: Array = [{ "some_node": some_node }]
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "Value is Node:SomeNode.", "Should use the Node method for a Node2D.")

	line = await resource.get_next_dialogue_line(line.next_id, states)
	assert(line.text == "Value is Node:SomeNodex3.", "Should use the Node and int method for a Node2D and an int.")
	some_node.free()


func test_handles_csharp_static_members_by_class_name() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: Field is {{CSharpStaticState.StaticField}}, property is {{CSharpStaticState.StaticProperty}}, constant is {{CSharpStaticState.STATIC_CONSTANT}}, method is {{CSharpStaticState.StaticMethod()}}.
$> CSharpStaticState.StaticField = 100
$> CSharpStaticState.StaticProperty = \"changed\"
Nathan: Field is now {{CSharpStaticState.StaticField}} and property is now {{CSharpStaticState.StaticProperty}}.
$> CSharpStaticState.StaticField += 1
Nathan: Field is now {{CSharpStaticState.StaticField}}.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Field is 42, property is static, constant is 3, method is 7.", "Should read static members by class name.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Field is now 100 and property is now changed.", "Should assign static members by class name.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Field is now 101.", "Should apply operators to static members by class name.")


func test_handles_csharp_static_members_via_instance() -> void:
	var resource: DialogueResource = create_resource("
~ start
$> StaticField = 5
Nathan: Field is {{StaticField}} and instance value is {{InstanceValue}}.
$> state.StaticField = 6
Nathan: Field is {{state.StaticField}}.
=> END")

	var state: Object = load("res://tests/CSharpStaticState.cs").new()
	var states: Array = [state, { "state": state }]
	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "Field is 5 and instance value is 1.", "Should read and write static members via an instance.")

	line = await resource.get_next_dialogue_line(line.next_id, states)
	assert(line.text == "Field is 6.", "Should read and write static members via a dotted instance.")


func test_handles_csharp_static_members_with_inherited_script_classes() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: Base constant is {{CSharpBaseState.BASE_CONSTANT}} and base field is {{CSharpBaseState.BaseStaticField}}.
Nathan: Derived constant is {{CSharpDerivedState.DERIVED_CONSTANT}}, field is {{CSharpDerivedState.DerivedStaticField}}, property is {{CSharpDerivedState.DerivedStaticProperty}}, method is {{CSharpDerivedState.DerivedStaticMethod()}}.
$> CSharpDerivedState.DerivedStaticField = 20
Nathan: Derived field is now {{CSharpDerivedState.DerivedStaticField}}.
Nathan: Unrelated constant is {{CSharpStaticState.STATIC_CONSTANT}}.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Base constant is 5 and base field is 10.", "Should read static members of a class that other script classes derive from.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Derived constant is 6, field is 11, property is derived, method is 12.", "Should read static members of a class that derives from another script class.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Derived field is now 20.", "Should assign static members of a class that derives from another script class.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Unrelated constant is 3.", "Should read static members of other classes when derived script classes exist.")


func test_handles_csharp_static_members_on_class_split_across_files() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: Constant is {{CSharpSplitState.SPLIT_CONSTANT}} and field is {{CSharpSplitState.SplitStaticField}}.
Nathan: Unrelated constant is {{CSharpStaticState.STATIC_CONSTANT}}.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Constant is 8 and field is 9.", "Should read static members of a class that has more than one script path.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Unrelated constant is 3.", "Should read static members of other classes when a class has more than one script path.")


func test_handles_csharp_static_members_inherited_from_base_class() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: Constant is {{CSharpDerivedState.BASE_CONSTANT}}, field is {{CSharpDerivedState.BaseStaticField}}, property is {{CSharpDerivedState.BaseStaticProperty}}, method is {{CSharpDerivedState.BaseStaticMethod()}}, enum is {{CSharpDerivedState.BaseThings.SecondBaseThing}}.
$> CSharpDerivedState.BaseStaticField = 30
$> CSharpDerivedState.BaseStaticProperty = \"changed\"
Nathan: Field is now {{CSharpBaseState.BaseStaticField}} and property is now {{CSharpBaseState.BaseStaticProperty}}.
=> END")

	var line: DialogueLine = await resource.get_next_dialogue_line("start")
	assert(line.text == "Constant is 5, field is 10, property is base, method is 13, enum is 1.", "Should read inherited static members by derived class name.")

	line = await resource.get_next_dialogue_line(line.next_id)
	assert(line.text == "Field is now 30 and property is now changed.", "Should assign inherited static members by derived class name.")


func test_handles_csharp_static_members_inherited_from_base_class_via_instance() -> void:
	var resource: DialogueResource = create_resource("
~ start
$> BaseStaticField = 40
$> BaseStaticProperty = \"instance\"
Nathan: Constant is {{BASE_CONSTANT}}, field is {{BaseStaticField}}, property is {{BaseStaticProperty}}, method is {{BaseStaticMethod()}}, enum is {{BaseThings.SecondBaseThing}}.
$> state.BaseStaticField = 41
Nathan: Constant is {{state.BASE_CONSTANT}}, field is {{state.BaseStaticField}}, property is {{state.BaseStaticProperty}}, method is {{state.BaseStaticMethod()}}, enum is {{state.BaseThings.SecondBaseThing}}.
=> END")

	var state: Object = load("res://tests/CSharpDerivedState.cs").new()
	var states: Array = [state, { "state": state }]

	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "Constant is 5, field is 40, property is instance, method is 13, enum is 1.", "Should read and write inherited static members via an instance.")

	line = await resource.get_next_dialogue_line(line.next_id, states)
	assert(line.text == "Constant is 5, field is 41, property is instance, method is 13, enum is 1.", "Should read and write inherited static members via a dotted instance.")


func test_handles_csharp_nested_types() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: Constant is {{CSharpStaticState.Nested.NESTED_CONSTANT}}, field is {{CSharpStaticState.Nested.NestedField}}, property is {{CSharpStaticState.Nested.NestedProperty}}, method is {{CSharpStaticState.Nested.NestedMethod(4)}}.
Nathan: Deeper constant is {{CSharpStaticState.Nested.Deeper.DEEPER_CONSTANT}} and deeper method is {{CSharpStaticState.Nested.Deeper.DeeperMethod()}}.
$> CSharpStaticState.Nested.NestedField = 20
$> CSharpStaticState.Nested.NestedProperty = \"changed\"
$> CSharpStaticState.Nested.NestedField += 1
Nathan: Field is now {{CSharpStaticState.Nested.NestedField}} and property is now {{CSharpStaticState.Nested.NestedProperty}}.
if CSharpStaticState.Nested.NestedMethod(2) == 4
	Nathan: Via an instance is {{Nested.NESTED_CONSTANT}} and {{state.Nested.Deeper.DeeperMethod()}}.
=> END")

	var state: Object = load("res://tests/CSharpStaticState.cs").new()
	var states: Array = [state, { "state": state }]

	var line: DialogueLine = await resource.get_next_dialogue_line("start", states)
	assert(line.text == "Constant is 11, field is 12, property is nested, method is 8.", "Should read static members of a nested type.")

	line = await resource.get_next_dialogue_line(line.next_id, states)
	assert(line.text == "Deeper constant is deeper and deeper method is deepest.", "Should read static members of a deeply nested type.")

	line = await resource.get_next_dialogue_line(line.next_id, states)
	assert(line.text == "Field is now 21 and property is now changed.", "Should assign static members of a nested type.")

	line = await resource.get_next_dialogue_line(line.next_id, states)
	assert(line.text == "Via an instance is 11 and deepest.", "Should reach nested types via an instance.")


func test_ignores_missing_state() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: This has {{missing_state}}.
=> END")

	DialogueManager.ignore_missing_state_values = true

	var line: DialogueLine = await resource.get_next_dialogue_line("start")

	assert(line.text == "This has <null>.", "Should render the line and not halt.")

	DialogueManager.ignore_missing_state_values = false

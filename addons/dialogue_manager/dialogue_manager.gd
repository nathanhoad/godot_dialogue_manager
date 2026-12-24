extends Node


## Emitted when a dialogue balloon is created and dialogue starts.
## This is not emitted when lines are requested directly (eg. with [method get_next_dialogue_line].
signal dialogue_started(resource: DialogueResource)

## Emitted when a cue is passed while traversing dialogue, usually when jumping from a
## goto line
signal passed_cue(cue: String)

## Emitted when a line of dialogue is encountered. Mutation lines don't emit this.
signal got_dialogue(line: DialogueLine)

## Emitted when a mutation is encountered, before it is run. Mutations that are for value assignment don't emit.
signal mutated(mutation: Dictionary)

## Emitted when waiting for input.
signal waiting_for_input()

## Emitted when waiting for input received input. This is not emitted if the wait is skipped by
## [method skip_mutations] (listen for [signal skipped_waiting_for_input] instead).
signal waited_for_input()

## Emitted when something that was waiting for input stops waiting without receiving any input (eg. the
## wait was skipped by [method skip_mutations]). Every [signal waiting_for_input] is followed by either
## this or [signal waited_for_input].
signal skipped_waiting_for_input()

## Emitted when [method skip_mutations] is called, before the dialogue stops waiting for any running mutations.
## This is emitted for every skip, whether or not anything was running. Anything that was waiting for input
## stops waiting and emits [signal skipped_waiting_for_input] instead of [signal waited_for_input].
signal mutations_skipped()

## Emitted when some dialogue has reached the end.
signal dialogue_ended(resource: DialogueResource)

## Used internally.
signal bridge_get_next_dialogue_line_completed(call_index: int, line: DialogueLine)

## Used internally.
signal bridge_get_line_completed(call_index: int, line: DialogueLine)

## Used internally
signal bridge_mutated(call_index: int)


## The list of globals that dialogue can query
var game_states: Array = []

# Any known state contexts in the current tree.
var _registered_contexts: Dictionary[String, Node] = {}

## Allow dialogue to call singletons
var include_singletons: bool = true

## Allow dialogue to call static methods/properties on classes
var include_classes: bool = true

## Allow dialogue to call methods on [code]DialogueResource[/code]
var include_dialogue_resource_as_self: bool = true

## A runtime override for the project setting to ignore missing state values.
var ignore_missing_state_values: bool = false

## Used to resolve the current scene. Override if your game manages the current scene itself.
var get_current_scene: Callable = func() -> Node:
	var current_scene: Node = Engine.get_main_loop().current_scene
	if not is_instance_valid(current_scene):
		var root: Node = (Engine.get_main_loop() as SceneTree).root
		current_scene = root.get_child(root.get_child_count() - 1)
	return current_scene

## Used to resolve the load function used in [code]*.dialogue[/code] files. It is also used
## to load other dialogue resources when dialogue jumps into them.
## Override this if you need safer loading or custom loading logic.
var load_from_within_dialogue: Callable = load

## A filter hook: assign a [Callable] to restrict member access on objects at runtime.
## [br][br]
## The Callable is invoked whenever a thing's property, method, or string-keyed index is
## about to be accessed. It should return [code]""[/code] to allow, or a non-empty error
## string to deny. The error string is surfaced via [code]assert(false, err)[/code] (in
## inner resolvers) or [code]show_error_for_missing_state_value(err, extra_game_states)[/code]
## (where the game states are available).
## [br][br]
## It blocks 4 cases of code: [br]
## 1. [code]thing.property[/code] [br]
## 2. [code]thing.method()[/code] [br]
## 3. assignment which is supported by DialogueManager (including to a key or an index) [br]
## 4. [code](thing as Variant)[lb]'property_name'[rb][/code] for non dictionary values, not only for [code]Object.get[/code] [br]
##     - This is the equivalent to cpp's [code]Variant::get[/code] in gdscript. [br]
## Methods on built-in values (eg. [code]array.clear()[/code]) are checked as well so
## [code]thing[/code] is not always an [Object]. [br]
## The default Callable allows everything.
var validate_member_access: Callable = func(_thing: Variant, _member: StringName, _member_kind: StringName) -> String:
	return ""

var _sandbox_members_cache: Dictionary = {}

var _has_loaded_autoloads: bool = false
var _autoloads: Dictionary = {}

var _node_properties: Array = []
var _method_info_cache: Dictionary = {}

var _dotnet_dialogue_manager: RefCounted

var _expression_parser: DMExpressionParser = DMExpressionParser.new()

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	reseed_randomizer(int(Time.get_unix_time_from_system()))

	# Cache the known Node2D properties
	_node_properties = ["Script Variables"]
	var temp_node: Node2D = Node2D.new()
	for property: Dictionary in temp_node.get_property_list():
		_node_properties.append(property.name)
	temp_node.free()

	# Make the dialogue manager available as a singleton
	if not Engine.has_singleton("DialogueManager"):
		Engine.register_singleton("DialogueManager", self)

	ignore_missing_state_values = DMSettings.get_setting(DMSettings.IGNORE_MISSING_STATE_VALUES, false)

	if EngineDebugger.is_active():
		EngineDebugger.register_message_capture("dm", _capture)
		# If this is a debug build we can preload autoloads (otherwise this is
		# done on the first state request.
		_load_autoloads()
		# If this is a debug build then we need to know when the scene changes.
		get_tree().scene_changed.connect(func() -> void:
			_send_current_scene_to_debugger()
		)
		_send_current_scene_to_debugger()


## Set a random seed.
func reseed_randomizer(next_seed: int) -> void:
	_rng.seed = next_seed


# Receive messages from the debugger
func _capture(message: String, data: Array) -> bool:
	match message:
		"select_node":
			var payload: Array = [
				data[0],
				instance_from_id(data[0]).get_class(),
				[]
			]
			EngineDebugger.send_message("remote_objects_selected", [payload])
			return true
	return false


## Step through lines and run any mutations until we either hit some dialogue or the end of the conversation
func get_next_dialogue_line(resource: DialogueResource, key: String = "", extra_game_states: Array = [], mutation_behaviour: DMConstants.MutationBehaviour = DMConstants.MutationBehaviour.Wait) -> DialogueLine:
	var line: DialogueLine = await _get_next_dialogue_line(resource, key, extra_game_states, mutation_behaviour)
	if line == null:
		# End the conversation
		dialogue_ended.emit(resource)
	return line


# Internal line getter.
func _get_next_dialogue_line(resource: DialogueResource, key: String = "", extra_game_states: Array = [], mutation_behaviour: DMConstants.MutationBehaviour = DMConstants.MutationBehaviour.Wait) -> DialogueLine:
	# You have to provide a valid dialogue resource
	if resource == null:
		assert(false, DMConstants.translate(&"runtime.no_resource"))
	if resource.lines.size() == 0:
		assert(false, DMConstants.translate(&"runtime.no_content").format({ file_path = resource.resource_path }))

	extra_game_states = _get_states_for_resource(resource, extra_game_states)

	if not _is_sandboxed(extra_game_states):
		# Inject any "using" states into the game_states
		for state_name: String in resource.using_states:
			var autoload: Node = (Engine.get_main_loop() as SceneTree).root.get_node_or_null(state_name)
			if autoload == null:
				printerr(DMConstants.translate(&"runtime.unknown_autoload").format({ autoload = state_name }))
			else:
				extra_game_states = [autoload] + extra_game_states

		# Inject "self" into the extra game states.
		if include_dialogue_resource_as_self:
			_inject_state("self", resource, extra_game_states)

	# Get the line data
	var dialogue_line: DialogueLine = await get_line(resource, key, extra_game_states)

	# If our dialogue is nothing then we hit the end
	if not _is_valid(dialogue_line):
		return null

	# Run the mutation if it is one
	if dialogue_line.type == DMConstants.TYPE_MUTATION:
		var actual_next_id: String = dialogue_line.next_id.split("|")[0]
		match mutation_behaviour:
			DMConstants.MutationBehaviour.Wait:
				await _mutate(dialogue_line.mutation, dialogue_line.extra_game_states)
			DMConstants.MutationBehaviour.DoNotWait:
				# Nothing is waiting for this so there is nothing to skip
				_run_mutation(dialogue_line.mutation, dialogue_line.extra_game_states)
			DMConstants.MutationBehaviour.Skip:
				pass
		if actual_next_id in [DMConstants.ID_END_CONVERSATION, DMConstants.ID_NULL, null]:
			return null
		else:
			return await _get_next_dialogue_line(resource, dialogue_line.next_id, dialogue_line.extra_game_states, mutation_behaviour)
	else:
		got_dialogue.emit.call_deferred(dialogue_line)
		return dialogue_line


## Get a line by its ID
func get_line(resource: DialogueResource, key: String, extra_game_states: Array) -> DialogueLine:
	extra_game_states = _get_states_for_resource(resource, extra_game_states)
	key = key.strip_edges()

	# See if we were given a stack instead of just the one key
	var stack: Array = key.split("|")
	key = stack.pop_front()
	var id_trail: String = "" if stack.size() == 0 else "|" + "|".join(stack)

	# Resolve this line reference to use the correct resource
	var previous_resource: DialogueResource = resource
	if "@" in key:
		var bits: PackedStringArray = key.split("@")
		if bits[0] != _get_resource_uid(resource):
			resource = _load_dialogue_resource(bits[0], extra_game_states)
			if resource == null: return null
		key = bits[1]

	# Key is blank so just use the first cue (or start of file)
	if key == null or key == "":
		if resource.first_cue.is_empty():
			key = resource.lines.keys()[0]
		else:
			key = resource.first_cue

	# See if we just ended the conversation
	if key in [DMConstants.ID_END, DMConstants.ID_NULL, null]:
		if stack.size() > 0:
			return await get_line(resource, "|".join(stack), extra_game_states)
		else:
			return null
	elif key == DMConstants.ID_END_CONVERSATION:
		return null

	# See if it is a cue
	if key.begins_with("~ "):
		key = key.substr(2)
	if resource.cues.has(key):
		key = resource.cues.get(key)
		# Handle the resource reference if the cue had one
		if "@" in key:
			var bits: PackedStringArray = key.split("@")
			if bits[0] != _get_resource_uid(resource):
				resource = _load_dialogue_resource(bits[0], extra_game_states)
				if resource == null: return null
			key = bits[1]

	if key in resource.cues.values():
		passed_cue.emit(resource.cues.find_key(key))

	if not resource.lines.has(key):
		assert(false, DMConstants.translate(&"errors.key_not_found").format({ key = key }))

	var data: Dictionary = resource.lines.get(key)

	# Inject some debugger information into the game states.
	_inject_state("debugger", {
		resource_path = resource.resource_path,
		line_number = int(key)
	}, extra_game_states)

	# If next_id is an expression we need to resolve it.
	if data.has(&"next_id_expression"):
		data.next_id = await _resolve(data.next_id_expression.duplicate(true), extra_game_states)

	# This cue key points to another cue key so we should jump there instead
	if data.type == DMConstants.TYPE_CUE and data.next_id in resource.cues.values():
		return await get_line(resource, data.next_id + id_trail, extra_game_states)

	# Handle match statements
	if data.type == DMConstants.TYPE_MATCH:
		var value: Variant = await _resolve_condition_value(data, extra_game_states)
		var else_cases: Array[Dictionary] = data.cases.filter(func(s: Dictionary) -> bool: return s.has("is_else"))
		var else_case: Dictionary = {} if else_cases.size() == 0 else else_cases.front()
		var next_id: String = ""
		for case: Dictionary in data.cases:
			if case == else_case:
				continue
			elif await _check_case_value(value, case, extra_game_states):
				next_id = case.next_id
				break
		# Nothing matched so check for else case
		if next_id == "":
			if not else_case.is_empty():
				next_id = else_case.next_id
			else:
				next_id = data.next_id_after
		return await get_line(resource, next_id + id_trail, extra_game_states)

	# Check for weighted random lines.
	if data.has(&"siblings"):
		# Only count siblings that pass their condition (if they have one).
		var successful_siblings: Array = data.siblings.filter(func(sibling: Dictionary) -> bool: return not sibling.has("condition") or await _check_condition(sibling, extra_game_states))
		# If there are no siblings that pass their conditions then just skip over them all.
		if successful_siblings.size() == 0:
			return await get_line(resource, data.next_id + id_trail, extra_game_states)
		# Otherwise, pick a random one.
		var target_weight: float = _rng.randf_range(0, successful_siblings.reduce(func(total: float, sibling: Dictionary) -> float: return total + sibling.weight, 0))
		var cummulative_weight: float = 0
		for sibling: Dictionary in successful_siblings:
			if target_weight < cummulative_weight + sibling.weight:
				data = resource.lines.get(sibling.id)
				break
			else:
				cummulative_weight += sibling.weight

	# If this line is blank and it's the last line then check for returning snippets.
	if data.type in [DMConstants.TYPE_COMMENT, DMConstants.TYPE_UNKNOWN]:
		if data.next_id in [DMConstants.ID_END, DMConstants.ID_NULL, null]:
			if stack.size() > 0:
				return await get_line(resource, "|".join(stack), extra_game_states)
			else:
				return null
		else:
			return await get_line(resource, data.next_id + id_trail, extra_game_states)

	# If the line is a random block then go to the start of the block.
	elif data.type == DMConstants.TYPE_RANDOM:
		return await get_line(resource, data.next_id + id_trail, extra_game_states)

	# Check conditions.
	elif data.type in [DMConstants.TYPE_CONDITION, DMConstants.TYPE_WHILE]:
		# "else" will have no actual condition.
		if await _check_condition(data, extra_game_states):
			return await get_line(resource, data.next_id + id_trail, extra_game_states)
		elif data.has("next_sibling_id") and not data.next_sibling_id.is_empty():
			return await get_line(resource, data.next_sibling_id + id_trail, extra_game_states)
		else:
			return await get_line(resource, data.next_id_after + id_trail, extra_game_states)

	# Evaluate jumps.
	elif data.type == DMConstants.TYPE_GOTO:
		if data.is_snippet:
			# Point the return address at this resource
			var next_id_after: String = _get_id_with_resource(resource, data.next_id_after)
			if not id_trail.begins_with("|" + next_id_after):
				id_trail = "|" + next_id_after + id_trail

		# If next_id has a UID reference then split it to find where to actually go next
		var next_id: String = data.next_id
		if "@" in next_id:
			var bits: PackedStringArray = data.next_id.split("@")
			resource = _load_dialogue_resource(bits[0], extra_game_states)
			if resource == null: return null
			next_id = bits[1]

		# If the cue isn't in this resource it might be back in the original one
		if not resource.lines.has(next_id) and not resource.cues.has(next_id):
			resource = previous_resource

		return await get_line(resource, next_id + id_trail, extra_game_states)

	elif data.type == DMConstants.TYPE_DIALOGUE:
		if not data.has(&"id"):
			data.id = key

	# Set up a line object.
	data = data.duplicate() # avoid circular reference
	data.resource = resource
	var line: DialogueLine = await create_dialogue_line(data, extra_game_states)

	# If the jump point somehow has no content then just end.
	if not line: return null

	# Find any simultaneously said lines.
	if data.has(&"concurrent_lines"):
		# If the list includes this line then it isn't the origin line so ignore it.
		if not data.concurrent_lines.has(data.id):
			# Resolve IDs to their actual lines.
			for line_id: String in data.concurrent_lines:
				line.concurrent_lines.append(await get_line(resource, line_id, extra_game_states))

	# If we are the first of a list of responses then get the other ones.
	if data.type == DMConstants.TYPE_RESPONSE:
		# Note: For some reason C# has occasional issues with using the responses property directly
		# so instead we use set and get here.
		line.set(&"responses", await _get_responses(data.get(&"responses", []), resource, id_trail, extra_game_states))
		return line

	# Inject the next node's responses if they have any.
	if resource.lines.has(line.next_id):
		var next_line: Dictionary = resource.lines.get(line.next_id)

		# If the next line is an end and we have an ID trail then see if it points to responses
		var peeked_at_stack: bool = false
		# The resource that next_line belongs to (which might be a different file if we peeked at the stack).
		var next_line_resource: DialogueResource = resource
		if next_line.next_id == DMConstants.ID_END and stack.size() > 0:
			peeked_at_stack = true
			var return_to_id: String = stack.front()
			if "@" in return_to_id:
				var bits: PackedStringArray = return_to_id.split("@")
				if bits[0] != _get_resource_uid(resource):
					next_line_resource = _load_dialogue_resource(bits[0], extra_game_states)
					if next_line_resource == null: return null
				return_to_id = bits[1]
			next_line = next_line_resource.lines.get(return_to_id)

		# If the response line is marked as a cue then make sure to emit the passed_cue signal.
		if line.next_id in resource.cues.values():
			passed_cue.emit(resource.cues.find_key(line.next_id))

		# If the responses come from a snippet then we need to come back here afterwards.
		if not peeked_at_stack and next_line.type == DMConstants.TYPE_GOTO and next_line.is_snippet and not id_trail.begins_with("|" + _get_id_with_resource(resource, next_line.next_id_after)):
			id_trail = "|" + _get_id_with_resource(resource, next_line.next_id_after) + id_trail

		# If the next line is a cue then check where it points to see if that is a set of responses.
		while [DMConstants.TYPE_CUE, DMConstants.TYPE_GOTO].has(next_line.type) and next_line_resource.lines.has(next_line.next_id):
			next_line = next_line_resource.lines.get(next_line.next_id)

		if next_line != null and next_line.type == DMConstants.TYPE_RESPONSE:
			# If we peeked the stack and it goes directly to a response type then we've consumed the front
			# of the stack so drop just that return address from the trail and keep the rest.
			if peeked_at_stack:
				id_trail = "" if stack.size() <= 1 else "|" + "|".join(stack.slice(1))
			# Note: For some reason C# has occasional issues with using the responses property directly
			# so instead we use set and get here.
			line.set(&"responses", await _get_responses(next_line.get(&"responses", []), next_line_resource, id_trail, extra_game_states))

	line.next_id = "|".join(stack) if line.next_id == DMConstants.ID_NULL else _get_id_with_resource(resource, line.next_id) + id_trail

	if EngineDebugger.is_active():
		EngineDebugger.send_message("dm:get_line", [line.id])

	return line


# Load another dialogue resource that is being jumped to.
func _load_dialogue_resource(uid: String, extra_game_states: Array) -> DialogueResource:
	if _is_sandboxed(extra_game_states):
		show_error_for_missing_state_value(DMConstants.translate(&"runtime.sandbox_denied").format({ member = "uid://" + uid }), extra_game_states)
		return null

	# Jumping into another dialogue file is a load like any other.
	var resource: Variant = load_from_within_dialogue.call("uid://" + uid) if load_from_within_dialogue.is_valid() else load("uid://" + uid)
	if not resource is DialogueResource:
		push_error(DMConstants.translate(&"runtime.dialogue_resource_not_loaded").format({ uid = "uid://" + uid }))
		return null
	return resource


# Inject a value into the current states.
func _inject_state(key: String, value: Variant, extra_game_states: Array) -> void:
	if extra_game_states.size() > 0 and typeof(extra_game_states[0]) == TYPE_DICTIONARY and extra_game_states[0].has("self"):
		extra_game_states[0][key] = value
	else:
		extra_game_states.insert(0, { key: value })


## Replace any variables, etc in the text.
func get_resolved_line_data(data: Dictionary, extra_game_states: Array = []) -> DMResolvedLineData:
	var text: String = translate(data)

	# Resolve variables in the text
	var text_replacements: Array[Dictionary] = data.get(&"text_replacements", [] as Array[Dictionary])
	text = await _resolve_variables_in_text(text, text_replacements, extra_game_states)

	# Resolve variables in tags
	if data.has("tags"):
		for i: int in data.tags.size():
			data.tags[i] = await _resolve_variables_in_text(data.tags[i], [] , extra_game_states)

	var compilation: DMCompilation = DMCompilation.new()

	# Resolve random groups
	for found: RegExMatch in compilation.regex.INLINE_RANDOM_REGEX.search_all(text):
		var options: PackedStringArray = found.get_string(&"options").split(&"|")
		text = text.replace(&"[[%s]]" % found.get_string(&"options"), options[_rng.randi_range(0, options.size() - 1)])

	# Do a pass on the markers to find any conditionals
	var markers: DMResolvedLineData = DMResolvedLineData.new(text)

	# Resolve any conditionals and update marker positions as needed
	if data.type in [DMConstants.TYPE_DIALOGUE, DMConstants.TYPE_RESPONSE]:
		var resolved_text: String = markers.text
		var conditionals: Array[RegExMatch] = compilation.regex.INLINE_CONDITIONALS_REGEX.search_all(resolved_text)
		var replacements: Array = []
		for conditional: RegExMatch in conditionals:
			var condition_raw: String = conditional.strings[conditional.names.condition]
			var body: String = conditional.strings[conditional.names.body]
			var body_else: String = ""
			if &"[else]" in body:
				var bits: PackedStringArray = body.split(&"[else]")
				body = bits[0]
				body_else = bits[1]
			var condition: Dictionary = compilation.extract_condition("if " + condition_raw, false, 0)
			var condition_passed: bool = await _check_condition({ condition = condition }, extra_game_states)
			# If the condition fails then use the else of ""
			if not condition_passed:
				body = body_else
			replacements.append({
				start = conditional.get_start(),
				end = conditional.get_end(),
				string = conditional.get_string(),
				body = body,
				condition_passed = condition_passed
			})

		for i: int in range(replacements.size() - 1, -1, -1):
			var r: Dictionary = replacements[i]
			resolved_text = resolved_text.substr(0, r.start) + r.body + resolved_text.substr(r.end, 9999)
			# Move any other markers now that the text has changed
			_shift_markers(markers, r.start, r.end, r.body.length(), r.condition_passed)

		var image_tags: Array[RegExMatch] = compilation.regex.IMAGE_TAGS_REGEX.search_all(resolved_text)
		for image_tag: RegExMatch in image_tags:
			# The [img] and [/img] tags have already been accounted for so now we just need to
			# adjust for the path length.
			var path_length: int = image_tag.get_string(image_tag.names.path).length()
			_shift_markers(markers, image_tag.get_start(), image_tag.get_start() + path_length, 0)

		markers.text = resolved_text

	return markers


# Resolve any variables found in a string.
func _resolve_variables_in_text(text: String, text_replacements: Array[Dictionary], extra_game_states: Array = []) -> String:
	if text_replacements.size() == 0 and "{{" in text:
		text_replacements = _expression_parser.extract_replacements(text, 0)

	for replacement: Dictionary in text_replacements:
		if replacement.has("error"):
			assert(false, "%s \"%s\"" % [DMConstants.get_error_message(replacement.get("error")), text])

		var value: Variant = await _resolve(replacement.expression.duplicate(true), extra_game_states)
		var index: int = text.find(replacement.value_in_text)
		if index == -1:
			# The replacement wasn't found but maybe the regular quotes have been replaced
			# by special quotes while translating.
			index = text.replace("“", "\"").replace("”", "\"").find(replacement.value_in_text)
		if index > -1:
			if value is Object and "_to_dialogue_string" in value:
				value = value._to_dialogue_string()
			text = text.substr(0, index) + str(value) + text.substr(index + replacement.value_in_text.length())

	return text


func _shift_markers(markers: DMResolvedLineData, removed_start: int, removed_end: int, body_length: int, keep_inner: bool = true) -> void:
	# Calculate the offset for markers after the removed range
	var after_offset: int = removed_end - removed_start - body_length

	var next_speeds: Dictionary = {}
	for index: int in markers.speeds:
		if index < removed_start:
			next_speeds[index] = markers.speeds[index]
		elif index >= removed_end:
			next_speeds[index - after_offset] = markers.speeds[index]
		elif keep_inner:
			# Marker is inside the conditional range and should be kept
			# Shift it to account for the [if] tag being removed
			next_speeds[removed_start] = markers.speeds[index]
		else:
			# marker is inside a failed conditional, remove it
			continue
	markers.speeds = next_speeds

	var next_mutations: Array[Array] = []
	for mutation: Array in markers.mutations:
		var index: int = mutation[0]
		if index < removed_start:
			next_mutations.append(mutation)
		elif index >= removed_end:
			next_mutations.append([index - after_offset, mutation[1]])
		elif keep_inner:
			# Mutation is inside the conditional range and should be kept
			# Shift it to account for the [if] tag being removed
			next_mutations.append([removed_start, mutation[1]])
		else:
			# mutation is inside a failed conditional, remove it
			continue
	markers.mutations = next_mutations


## Replace any variables, etc in the character name
func get_resolved_character(data: Dictionary, extra_game_states: Array = []) -> String:
	var character: String = data.get(&"character", "")

	# Resolve variables
	for replacement: Dictionary in data.get(&"character_replacements", []):
		var value: Variant = await _resolve(replacement.expression.duplicate(true), extra_game_states)
		var index: int = character.find(replacement.value_in_text)
		if index > -1:
			if value is Object and "_to_dialogue_string" in value:
				value = value._to_dialogue_string()
			character = character.substr(0, index) + str(value) + character.substr(index + replacement.value_in_text.length())

	# Resolve random groups
	var random_regex: RegEx = RegEx.new()
	random_regex.compile("\\[\\[(?<options>.*?)\\]\\]")
	for found: RegExMatch in random_regex.search_all(character):
		var options: PackedStringArray = found.get_string(&"options").split("|")
		character = character.replace("[[%s]]" % found.get_string(&"options"), options[_rng.randi_range(0, options.size() - 1)])

	return character


## Generate a dialogue resource on the fly from some text.
## [br][br]
## Give an array of [code]sandbox_states[/code] if the text isn't from your game (eg. it's from a mod).
## Sandboxed dialogue can only use the public properties, constants, and methods that are defined
## in the scripts of those states (or the keys of any dictionaries). It can't see the current scene,
## autoloads, extra game states, singletons, or classes, it can't load anything, and it can't jump
## into other dialogue resources. Arrays and dictionaries are given to it as copies.
func create_resource_from_text(text: String, sandbox_states: Variant = null) -> Resource:
	var result: DMCompilerResult = DMCompiler.compile_string(text, "")

	if result.errors.size() > 0:
		printerr(DMConstants.translate(&"runtime.errors").format({ count = result.errors.size() }))
		for error: DMError in result.errors:
			printerr(DMConstants.translate(&"runtime.error_detail").format({
				line = error.line_number + 1,
				message = DMConstants.get_error_message(error.error)
			}))
		assert(false, DMConstants.translate(&"runtime.errors_see_details").format({ count = result.errors.size() }))

	var resource: DialogueResource = DialogueResource.new()
	resource.using_states = result.using_states
	resource.cues = result.cues
	resource.first_cue = result.first_cue
	resource.character_names = result.character_names
	resource.lines = result.lines
	if sandbox_states is Array:
		resource.is_sandboxed = true
		resource.sandbox_states = sandbox_states

	return resource


#region Balloon helpers


## Set the default balloon to use at runtime.
func set_default_balloon(balloon_scene: Variant) -> Error:
	var balloon_scene_path: String = ""

	if balloon_scene is String:
		balloon_scene_path = balloon_scene
	elif balloon_scene is PackedScene:
		balloon_scene_path = balloon_scene.resource_path

	if not ["tscn", "scn"].has(balloon_scene_path.get_extension()):
		return ERR_INVALID_DATA

	ProjectSettings.set_setting(DMSettings.BALLOON_PATH, balloon_scene_path)

	return OK


## Show the example balloon
func show_example_dialogue_balloon(resource: DialogueResource, cue: String = "", extra_game_states: Array = []) -> CanvasLayer:
	var balloon: Node = load(_get_example_balloon_path()).instantiate()
	_start_balloon.call_deferred(balloon, resource, cue, extra_game_states)
	return balloon


## Show the configured dialogue balloon
func show_dialogue_balloon(resource: DialogueResource, cue: String = "", extra_game_states: Array = []) -> Node:
	var balloon_path: String = DMSettings.get_setting(DMSettings.BALLOON_PATH, _get_example_balloon_path())
	if not ResourceLoader.exists(balloon_path):
		balloon_path = _get_example_balloon_path()
	return show_dialogue_balloon_scene(balloon_path, resource, cue, extra_game_states)


## Show a given balloon scene
func show_dialogue_balloon_scene(balloon_scene: Variant, resource: DialogueResource, cue: String = "", extra_game_states: Array = []) -> Node:
	if balloon_scene is String:
		balloon_scene = load(balloon_scene)
	if balloon_scene is PackedScene:
		balloon_scene = balloon_scene.instantiate()

	var balloon: Node = balloon_scene
	_start_balloon.call_deferred(balloon, resource, cue, extra_game_states)
	return balloon


## Resolve a static line ID to an actual line ID
func static_id_to_line_id(resource: DialogueResource, static_id: String) -> String:
	var ids: PackedStringArray = static_id_to_line_ids(resource, static_id)
	if ids.size() == 0: return ""
	return ids[0]


## Resolve a static line ID to any actual line IDs that match
func static_id_to_line_ids(resource: DialogueResource, static_id: String) -> PackedStringArray:
	return resource.lines.values().filter(func(l: Dictionary) -> bool:
		return l.get(&"static_id", "") == static_id
	).map(func(l: Dictionary) -> String:
		return l.id
	)


# Call "start" on the given balloon.
func _start_balloon(balloon: Node, resource: DialogueResource, cue: String, extra_game_states: Array) -> void:
	dialogue_started.emit(resource)

	assert(get_current_scene.is_valid())

	var current_scene: Node = get_current_scene.call()

	assert(is_instance_valid(current_scene))

	current_scene.add_child(balloon)

	if balloon.has_method(&"start"):
		balloon.start(resource, cue, extra_game_states)
	elif balloon.has_method(&"Start"):
		balloon.Start(resource, cue, extra_game_states)
	else:
		assert(false, DMConstants.translate(&"runtime.dialogue_balloon_missing_start_method"))


# Get the path to the example balloon
func _get_example_balloon_path() -> String:
	var is_small_window: bool = ProjectSettings.get_setting("display/window/size/viewport_width") < 400
	var balloon_path: String
	if DMSettings.check_for_dotnet_solution():
		balloon_path = "/example_balloon/SmallExampleBalloon.tscn" if is_small_window else "/example_balloon/ExampleBalloon.tscn"
	else:
		balloon_path = "/example_balloon/small_example_balloon.tscn" if is_small_window else "/example_balloon/example_balloon.tscn"
	return get_script().resource_path.get_base_dir() + balloon_path


#endregion

#region dotnet bridge


func _get_dotnet_dialogue_manager() -> RefCounted:
	if not is_instance_valid(_dotnet_dialogue_manager):
		_dotnet_dialogue_manager = load(get_script().resource_path.get_base_dir() + "/DialogueManager.cs").new()
	return _dotnet_dialogue_manager


func _bridge_get_next_dialogue_line(call_id: int, resource: DialogueResource, key: String, extra_game_states: Array = [], mutation_behaviour: int = DMConstants.MutationBehaviour.Wait) -> void:
	# dotnet needs at least one await tick of the signal gets called too quickly
	await Engine.get_main_loop().process_frame
	var line: DialogueLine = await _get_next_dialogue_line(resource, key, extra_game_states, mutation_behaviour)
	bridge_get_next_dialogue_line_completed.emit(call_id, line)
	if line == null:
		# End the conversation
		dialogue_ended.emit(resource)


func _bridge_get_line(call_id: int, resource: DialogueResource, key: String, extra_game_states: Array = []) -> void:
	# dotnet needs at least one await tick of the signal gets called too quickly
	await Engine.get_main_loop().process_frame
	var line: DialogueLine = await get_line(resource, key, extra_game_states)
	bridge_get_line_completed.emit(call_id, line)


func _bridge_mutate(call_id: int, mutation: Dictionary, extra_game_states: Array, is_inline_mutation: bool = false) -> void:
	await _mutate(mutation, extra_game_states, is_inline_mutation)
	bridge_mutated.emit(call_id)


func _bridge_get_error_message(error: int) -> String:
	return DMConstants.get_error_message(error)


func _bridge_translate(string: String) -> String:
	return DMConstants.translate(string)


#endregion

#region Internal helpers


# Show a message or crash with error
func show_error_for_missing_state_value(message: String, extra_game_states: Array, will_show: bool = true) -> void:
	if not will_show: return

	if ignore_missing_state_values or _is_sandboxed(extra_game_states):
		push_error(message)
	elif will_show:
		# Let the debugger know before we break
		if EngineDebugger.is_active() and extra_game_states.size() > 0:
			EngineDebugger.send_message("dm:debug", [extra_game_states[0].debugger])

		# If you're here then you're missing a method or property in your game state. The error
		# message down in the debugger will give you some more information.
		assert(false, message)


# Translate a string
func translate(data: Dictionary) -> String:
	if TranslationServer.get_loaded_locales().size() == 0:
		return data.text

	var static_id: String = data.get(&"static_id", data.text)
	if DMSettings.get_setting(DMSettings.USE_STATIC_IDS_AS_TRANSLATION_KEYS, true):
		if static_id.is_empty() or static_id == data.text:
			return tr(data.text, "dialogue")
		else:
			return tr(static_id, "dialogue")
	else:
		if static_id.is_empty() or static_id == data.text:
			return tr(data.text)
		else:
			return tr(data.text, static_id)


# Create a line of dialogue
func create_dialogue_line(data: Dictionary, extra_game_states: Array) -> DialogueLine:
	match data.type:
		DMConstants.TYPE_DIALOGUE:
			var resolved_data: DMResolvedLineData = await get_resolved_line_data(data, extra_game_states)
			return DialogueLine.new({
				id = _get_id_with_resource(data.resource, data.get(&"id", "")),
				type = DMConstants.TYPE_DIALOGUE,
				next_id = data.next_id,
				character = await get_resolved_character(data, extra_game_states),
				character_replacements = data.get(&"character_replacements", [] as Array[Dictionary]),
				text = resolved_data.text,
				text_replacements = data.get(&"text_replacements", [] as Array[Dictionary]),
				static_id = data.get(&"static_id", data.text),
				speeds = resolved_data.speeds,
				inline_mutations = resolved_data.mutations,
				time = resolved_data.time,
				tags = data.get(&"tags", []),
				extra_game_states = extra_game_states
			})

		DMConstants.TYPE_RESPONSE:
			return DialogueLine.new({
				id = _get_id_with_resource(data.resource, data.get(&"id", "")),
				type = DMConstants.TYPE_RESPONSE,
				next_id = data.next_id,
				tags = data.get(&"tags", []),
				extra_game_states = extra_game_states
			})

		DMConstants.TYPE_MUTATION:
			return DialogueLine.new({
				id = _get_id_with_resource(data.resource, data.get(&"id", "")),
				type = DMConstants.TYPE_MUTATION,
				next_id = data.next_id,
				mutation = data.mutation,
				extra_game_states = extra_game_states
			})

	return null


# Create a response
func create_response(data: Dictionary, extra_game_states: Array) -> DialogueResponse:
	var resolved_data: DMResolvedLineData = await get_resolved_line_data(data, extra_game_states)
	return DialogueResponse.new({
		id = data.get(&"id", ""),
		type = DMConstants.TYPE_RESPONSE,
		next_id = data.next_id,
		is_allowed = data.is_allowed,
		condition_as_text = data.get(&"condition_as_text", ""),
		character = await get_resolved_character(data, extra_game_states),
		character_replacements = data.get(&"character_replacements", [] as Array[Dictionary]),
		text = resolved_data.text,
		text_replacements = data.get(&"text_replacements", [] as Array[Dictionary]),
		tags = data.get(&"tags", []),
		static_id = data.get(&"static_id", data.text),
	})


## Register a state context. This is handled automatically by [DialogueStateContext] nodes.
func register_state_context(alias: String, target: Node) -> void:
	if _registered_contexts.has(alias) and DMSettings.get_setting(DMSettings.WARN_ABOUT_CONTEXT_ALIAS_ALREADY_REGISTERED, true):
		push_warning(DMConstants.translate("\"{alias}\" will overwrite already registered context alias.").format({ alias = alias }))
	_registered_contexts[alias] = target
	_send_state_to_debugger()


## Unregister a state context. This is handled automatically by [DialogueStateContext] nodes.
func unregister_state_context(alias: String) -> void:
	_registered_contexts.erase(alias)
	_send_state_to_debugger()


# Let the debugger know about the current scene
func _send_current_scene_to_debugger(current_scene: Node = null) -> void:
	if not EngineDebugger.is_active(): return

	if not is_instance_valid(current_scene):
		current_scene = get_current_scene.call() if get_current_scene.is_valid() else null

	var serialized_current_scene: Dictionary = {}
	if is_instance_valid(current_scene):
		serialized_current_scene[current_scene.name] = _get_serialised_state_node(
			current_scene.name,
			current_scene
		)

	EngineDebugger.send_message("dm:current_scene", [serialized_current_scene])


# Let the debugger know about the latest state
func _send_state_to_debugger() -> void:
	if not EngineDebugger.is_active(): return

	var serialised_context: Dictionary = {}
	for key: String in _registered_contexts.keys():
		if is_instance_valid(_registered_contexts.get(key)):
			serialised_context[key] = _get_serialised_state_node(
				key,
				_registered_contexts.get(key)
			)
	var serialised_autoloads: Dictionary = {}
	for key: String in _autoloads.keys():
		if is_instance_valid(_autoloads.get(key)):
			serialised_autoloads[key] = _get_serialised_state_node(
				key,
				_autoloads.get(key)
			)
	EngineDebugger.send_message("dm:state", [serialised_context, serialised_autoloads])


func _get_serialised_state_node(key: String, node: Node) -> Dictionary:
	var script: Script = node.get_script()
	@warning_ignore("incompatible_ternary")
	return {
		instance_id = node.get_instance_id(),
		alias = key,
		path = node.get_path(),
		script = script.resource_path if script else "",
		base_type = node.get_class(),
		type = script.get_global_name() if node.get_script() else node.get_class(),
	}


# Get the current game states
func _get_game_states(extra_game_states: Array) -> Array:
	if _is_sandboxed(extra_game_states):
		return _get_sandbox_states(extra_game_states).duplicate()

	_load_autoloads()

	var current_scene: Node = get_current_scene.call() if get_current_scene.is_valid() else null
	_send_current_scene_to_debugger(current_scene)

	var possible_states: Array = extra_game_states
	possible_states += [_registered_contexts]
	if is_instance_valid(current_scene):
		possible_states += [current_scene]
	possible_states += game_states

	var unique_states: Array = []
	for state: Variant in possible_states:
		if state != null and not unique_states.has(state):
			unique_states.append(state)
	return unique_states


# Add any autoloads to known state.
func _load_autoloads() -> void:
	if not _has_loaded_autoloads:
		_has_loaded_autoloads = true
		# Add any autoloads to a generic state so we can refer to them by name
		for child: Node in (Engine.get_main_loop() as SceneTree).root.get_children():
			# Ignore invalid nodes
			if child is not Node: continue
			# Ignore the dialogue manager
			if child.name == &"DialogueManager": continue
			# Ignore the current main scene
			if Engine.get_main_loop().current_scene and child.name == Engine.get_main_loop().current_scene.name: continue
			# Add the node to our known autoloads
			_autoloads[child.name] = child
		game_states = [_autoloads]

		_send_state_to_debugger()

		# Add any other state shortcuts from settings
		for node_name: String in DMSettings.get_setting(DMSettings.STATE_AUTOLOAD_SHORTCUTS, ""):
			var state: Node = Engine.get_main_loop().root.get_node_or_null(NodePath(node_name))
			if state:
				game_states.append(state)


# Check if a condition is met
func _check_condition(data: Dictionary, extra_game_states: Array) -> bool:
	var result: Variant = await _resolve_condition_value(data, extra_game_states)
	if typeof(result) in [
		TYPE_STRING, TYPE_STRING_NAME, \
		TYPE_DICTIONARY, \
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_COLOR_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, \
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_STRING_ARRAY, \
		TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_VECTOR4_ARRAY]:
			return not (result as String).is_empty()

	if result is Node or result is Resource:
		return is_instance_valid(result)

	return true if result else false


# Resolve a condition's expression value
func _resolve_condition_value(data: Dictionary, extra_game_states: Array) -> Variant:
	if data.get(&"condition", null) == null: return true
	if data.condition.is_empty(): return true

	return await _resolve(data.condition.expression.duplicate(true), extra_game_states)


# Check if a match value matches a case value
func _check_case_value(match_value: Variant, data: Dictionary, extra_game_states: Array) -> bool:
	if data.get(&"condition", null) == null: return true
	if data.condition.is_empty(): return true

	var expression: Array[Dictionary] = data.condition.expression.duplicate(true)

	# Check for multiple values
	var expressions_to_check: Array = []
	var previous_comma_index: int = 0
	for i: int in range(0, expression.size()):
		if expression[i].type == DMConstants.TOKEN_COMMA:
			expressions_to_check.append(expression.slice(previous_comma_index, i))
			previous_comma_index = i + 1
		elif i == expression.size() - 1:
			expressions_to_check.append(expression.slice(previous_comma_index))

	for expression_to_check: Array in expressions_to_check:
		# If the when is a comparison when insert the match value as the first value to compare to
		var already_compared: bool = false
		if expression_to_check[0].type == DMConstants.TOKEN_COMPARISON:
			expression_to_check.insert(0, {
				type = DMConstants.TOKEN_VALUE,
				value = match_value
			})
			already_compared = true

		var resolved_value: Variant = await _resolve(expression_to_check, extra_game_states)
		if already_compared:
			if resolved_value:
				return true
		else:
			if match_value == resolved_value:
				return true

	return false


## Stop waiting for any mutations that are currently running. Mutation methods that wait for things
## using [method start_mutation_batch] will skip to their end. This applies to every dialogue that
## is running at the time.
func skip_mutations() -> void:
	# Only skip what is running right now (and not anything that starts as a result of skipping)
	var waiters: Array[DMWaiter] = DMWaiter.all_waiters.duplicate()

	# Batches are skipped straight away and then anything that is waiting for a mutation is released
	# afterwards (see _mutate) so that skipped mutation methods finish before the dialogue moves on.
	mutations_skipped.emit()

	DMWaiter.clear(waiters)


## Start a batch of things to wait for that will be skipped by [method skip_mutations]. Use
## [method DMMutationBatch.wait_for_signal] in a mutation method to wait for things in a way that can be skipped.
func start_mutation_batch() -> DMMutationBatch:
	return DMMutationBatch.new()


# Make a change to game state or run a method.
func _mutate(mutation: Dictionary, extra_game_states: Array, is_inline_mutation: bool = false) -> void:
	var pending: DMPendingMutation = DMPendingMutation.new()

	# Not awaited because skipping the mutation needs to be able to stop waiting for it
	_mutate_pending_mutation(pending, mutation, extra_game_states, is_inline_mutation)

	# Most mutations finish straight away so there is nothing to skip
	if pending.is_finished: return

	# Deferred so that any batches get skipped before the dialogue stops waiting
	mutations_skipped.connect(pending.finish, CONNECT_DEFERRED)
	await pending.finished
	mutations_skipped.disconnect(pending.finish)


# A helper method for [method _mutate]. Runs a mutation and then mark it as finished.
func _mutate_pending_mutation(pending: DMPendingMutation, mutation: Dictionary, extra_game_states: Array, is_inline_mutation: bool) -> void:
	await _run_mutation(mutation, extra_game_states, is_inline_mutation)
	pending.finish()


# Make a change to game state or run a method
func _run_mutation(mutation: Dictionary, extra_game_states: Array, is_inline_mutation: bool = false) -> void:
	var expression: Array[Dictionary] = mutation.expression

	# Handle built in mutations
	if expression[0].type == DMConstants.TOKEN_FUNCTION and expression[0].function in [&"wait", &"Wait", &"debug", &"Debug"]:
		var args: Array = await _resolve_each(expression[0].value, extra_game_states)
		match expression[0].function:
			&"wait", &"Wait":
				mutated.emit(mutation.merged({ is_inline = is_inline_mutation }))
				if [TYPE_FLOAT, TYPE_INT].has(typeof(args[0])):
					await Engine.get_main_loop().create_timer(float(args[0])).timeout
				else:
					var actions: PackedStringArray = PackedStringArray(args[0] if typeof(args[0]) == TYPE_ARRAY else [args[0]])
					await _wait_for(actions)
				return

			&"debug", &"Debug":
				prints("Debug:", args)
				await Engine.get_main_loop().process_frame

	# Or pass through to the resolver
	else:
		if not _mutation_contains_assignment(mutation.expression):
			mutated.emit(mutation.merged({ is_inline = is_inline_mutation }))

		if mutation.get("is_blocking", true):
			await _resolve(mutation.expression.duplicate(true), extra_game_states)
			return
		else:
			_resolve(mutation.expression.duplicate(true), extra_game_states)

	# Wait one frame to give the dialogue handler a chance to yield
	await Engine.get_main_loop().process_frame


# Wait for a given action
func _wait_for(actions: PackedStringArray) -> void:
	var waiter: DMWaiter = DMWaiter.new(actions)
	add_child(waiter)

	waiting_for_input.emit()
	var action: Variant = await waiter.waited
	if action != null:
		waited_for_input.emit()
	else:
		skipped_waiting_for_input.emit()

	waiter.queue_free()


# Check if a mutation contains an assignment token.
func _mutation_contains_assignment(mutation: Array) -> bool:
	for token: Dictionary in mutation:
		if token.type == DMConstants.TOKEN_ASSIGNMENT:
			return true
	return false


# Replace an array of line IDs with their response prompts
func _get_responses(ids: Array, resource: DialogueResource, id_trail: String, extra_game_states: Array) -> Array[DialogueResponse]:
	var responses: Array[DialogueResponse] = []
	for id: String in ids:
		var data: Dictionary = resource.lines.get(id).duplicate(true)
		data.is_allowed = await _check_condition(data, extra_game_states)
		var response: DialogueResponse = await create_response(data, extra_game_states)
		response.next_id = _get_id_with_resource(resource, response.next_id) + id_trail
		responses.append(response)

	return responses


# Get a value on the current scene or game state
func _get_state_value(property: String, extra_game_states: Array) -> Variant:
	# Special case for static primitive calls
	if property == "Color":
		return Color()
	elif property == "Vector2":
		return Vector2.ZERO
	elif property == "Vector3":
		return Vector3.ZERO
	elif property == "Vector4":
		return Vector4.ZERO
	elif property == "Quaternion":
		return Quaternion()

	var expression: Expression = Expression.new()
	if expression.parse(property) != OK:
		assert(false, DMConstants.translate(&"runtime.invalid_expression").format({ expression = property, error = expression.get_error_text() }))

	# Warn about possible name collisions
	_warn_about_state_name_collisions(property, extra_game_states)

	var is_sandboxed: bool = _is_sandboxed(extra_game_states)

	for state: Variant in _get_game_states(extra_game_states):
		if typeof(state) == TYPE_DICTIONARY:
			if state.has(property):
				return _get_value_for_sandbox(state.get(property), extra_game_states)
		else:
			# Sandboxed dialogue can only see what the state's script defines.
			if is_sandboxed and not _is_allowed_in_sandbox(state, property, &"property", extra_game_states):
				continue

			var is_dotnet_constant: bool = false
			if state.get_script() and state.get_script().resource_path.ends_with(".cs"):
				is_dotnet_constant = _get_dotnet_dialogue_manager().ThingHasConstant(state, property)

			# Only consult the access filter if this identifier is actually a member of this state.
			if is_dotnet_constant or _thing_has_property(state, property, false):
				var access_err: Variant = validate_member_access.call(state, StringName(property), &"property")
				if access_err is String and access_err != "":
					show_error_for_missing_state_value(access_err as String, extra_game_states)
					return null

			# Try for a C# constant first
			if is_dotnet_constant:
				return _get_value_for_sandbox(_get_dotnet_dialogue_manager().ResolveThingConstant(state, property), extra_game_states)

			# Otherwise just let Godot try and resolve it.
			var result: Variant = expression.execute([], state, false)
			if not expression.has_execute_failed():
				return _get_value_for_sandbox(result, extra_game_states)

	if include_singletons and not is_sandboxed and Engine.has_singleton(property):
		return Engine.get_singleton(property)

	if include_classes and not is_sandboxed:
		for class_data: Dictionary in ProjectSettings.get_global_class_list():
			if class_data.get(&"class") == property:
				return load(class_data.path)

	show_error_for_missing_state_value(
		DMConstants.translate(&"runtime.property_not_found").format({ property = property, states = _get_state_shortcut_names(extra_game_states) }),
		extra_game_states
	)
	return null


# Print warnings for top-level state name collisions.
func _warn_about_state_name_collisions(target_key: String, extra_game_states: Array) -> void:
	# Don't run the check if this is a release build
	if not EngineDebugger.is_active(): return
	# Also don't run if the setting is off
	if not DMSettings.get_setting(DMSettings.WARN_ABOUT_METHOD_PROPERTY_OR_SIGNAL_NAME_CONFLICTS, false): return

	# Get the list of state shortcuts.
	var state_shortcuts: Array = []
	for node_name: String in DMSettings.get_setting(DMSettings.STATE_AUTOLOAD_SHORTCUTS, ""):
		var state: Node = (Engine.get_main_loop() as SceneTree).root.get_node_or_null(NodePath(node_name))
		if state:
			state_shortcuts.append(state)

	var current_scene: Node = get_current_scene.call() if get_current_scene.is_valid() else null
	var possible_states: Array = extra_game_states
	if is_instance_valid(current_scene):
		possible_states += [current_scene]
	possible_states += state_shortcuts

	# Check any top level names for a collision
	var states_with_key: Array = []
	for state: Variant in possible_states:
		if typeof(state) == TYPE_DICTIONARY:
			if state.keys().has(target_key):
				states_with_key.append("Dictionary")
		else:
			var script: Script = (state as Object).get_script()
			if script == null:
				continue

			# Only nodes have a name so anything else is described by its class (or script).
			var state_name: String
			if state is Node:
				state_name = state.name
			elif not script.get_global_name().is_empty():
				state_name = script.get_global_name()
			else:
				state_name = script.resource_path.get_file()

			for method: Dictionary in script.get_script_method_list():
				if method.name == target_key and not states_with_key.has(state_name):
					states_with_key.append(state_name)
					break

			for property: Dictionary in script.get_script_property_list():
				if property.name == target_key and not states_with_key.has(state_name):
					states_with_key.append(state_name)
					break

			for signal_info: Dictionary in script.get_script_signal_list():
				if signal_info.name == target_key and not states_with_key.has(state_name):
					states_with_key.append(state_name)
					break

	if states_with_key.size() > 1:
		push_warning(DMConstants.translate(&"runtime.top_level_states_share_name").format({ states = ", ".join(states_with_key), key = target_key }))


# Set a value on the current scene or game state
func _set_state_value(property: String, value: Variant, extra_game_states: Array) -> void:
	for state: Variant in _get_game_states(extra_game_states):
		if typeof(state) == TYPE_DICTIONARY:
			if state.has(property):
				state[property] = value
				return
		elif _thing_has_property(state, property):
			var access_err: Variant = _validate_member_access(state, property, &"property_set", extra_game_states)
			if access_err is String and access_err != "":
				show_error_for_missing_state_value(access_err as String, extra_game_states)
				return
			_set_thing_property(state, property, value)
			return

	if property.to_snake_case() != property:
		show_error_for_missing_state_value(
			DMConstants.translate(&"runtime.property_not_found_missing_export").format({ property = property, states = _get_state_shortcut_names(extra_game_states) }),
			extra_game_states
		)
	else:
		show_error_for_missing_state_value(
			DMConstants.translate(&"runtime.property_not_found").format({ property = property, states = _get_state_shortcut_names(extra_game_states) }),
			extra_game_states
		)


# Get the list of state shortcut names
func _get_state_shortcut_names(extra_game_states: Array) -> String:
	var states: Array = _get_game_states(extra_game_states)
	states.erase(_autoloads)
	states.remove_at(0)
	return ", ".join(states.map(func(s: Variant) -> String: return "\"%s\"" % (s.name if "name" in s else s)))


# Resolve an array of expressions.
func _resolve_each(array: Array, extra_game_states: Array) -> Array:
	var results: Array = []
	for item: Array in array:
		if not item[0].type in [DMConstants.TOKEN_BRACE_CLOSE, DMConstants.TOKEN_BRACKET_CLOSE, DMConstants.TOKEN_PARENS_CLOSE]:
			results.append(await _resolve(item.duplicate(true), extra_game_states))
	return results


# Collapse any expressions
func _resolve(tokens: Array, extra_game_states: Array) -> Variant:
	# Short-circuit evaluation for and/or
	var has_assignment: bool = false
	var last_and_or_index: int = -1
	for j: int in range(0, tokens.size()):
		if tokens[j].type == DMConstants.TOKEN_ASSIGNMENT:
			has_assignment = true
			break
		if tokens[j].type == DMConstants.TOKEN_AND_OR:
			last_and_or_index = j
	if not has_assignment and last_and_or_index > 0 and last_and_or_index < tokens.size() - 1:
		var left_tokens: Array = tokens.slice(0, last_and_or_index)
		var operator: String = tokens[last_and_or_index].value
		var right_tokens: Array = tokens.slice(last_and_or_index + 1)

		var left_value: Variant = await _resolve(left_tokens, extra_game_states)

		if operator == "and" and not left_value:
			return false
		if operator == "or" and left_value:
			return true

		var right_value: Variant = await _resolve(right_tokens, extra_game_states)
		return _apply_operation(operator, left_value, right_value)

	var i: int = 0
	var limit: int = 0

	# Handle groups first
	for token: Dictionary in tokens:
		if token.type == DMConstants.TOKEN_GROUP:
			token.type = DMConstants.TOKEN_VALUE
			token.value = await _resolve(token.value, extra_game_states)

	# Then variables/methods
	i = 0
	limit = 0
	while i < tokens.size() and limit < 1000:
		limit += 1
		var token: Dictionary = tokens[i]

		if token.type == DMConstants.TOKEN_NULL_COALESCE:
			var caller: Dictionary = tokens[i - 1]
			if caller.value == null:
				# If the caller is null then the method/property is also null
				caller.type = DMConstants.TOKEN_VALUE
				caller.value = null
				tokens.remove_at(i + 1)
				tokens.remove_at(i)
			else:
				token.type = DMConstants.TOKEN_DOT

		elif token.type == DMConstants.TOKEN_FUNCTION:
			var function_name: String = token.function
			var args: Array = await _resolve_each(token.value, extra_game_states)
			if tokens[i - 1].type == DMConstants.TOKEN_DOT:
				# If we are calling a deeper function then we need to collapse the
				# value into the thing we are calling the function on
				var caller: Dictionary = tokens[i - 2]
				if DMBuiltins.is_supported(caller.value):
					caller.type = DMConstants.TOKEN_VALUE
					var access_err: String = _validate_member_access(caller.value, function_name, &"method", extra_game_states)
					if access_err != "":
						show_error_for_missing_state_value(access_err, extra_game_states)
						caller.value = null
					else:
						caller.value = await DMBuiltins.resolve_method(caller.value, function_name, args)
					tokens.remove_at(i)
					tokens.remove_at(i - 1)
					i -= 2
				elif _thing_has_method(caller.value, function_name, args):
					caller.type = DMConstants.TOKEN_VALUE
					caller.value = _get_value_for_sandbox(await _resolve_thing_method(caller.value, function_name, args, extra_game_states), extra_game_states)
					tokens.remove_at(i)
					tokens.remove_at(i - 1)
					i -= 2
				else:
					show_error_for_missing_state_value(
						DMConstants.translate(&"runtime.method_not_callable").format({ method = function_name, object = str(caller.value) }),
						extra_game_states
					)
			else:
				var found: bool = false
				match function_name:
					&"str":
						token.type = DMConstants.TOKEN_VALUE
						token.value = str(args[0])
						found = true
					&"Vector2":
						token.type = DMConstants.TOKEN_VALUE
						token.value = Vector2(args[0], args[1])
						found = true
					&"Vector2i":
						token.type = DMConstants.TOKEN_VALUE
						token.value = Vector2i(args[0], args[1])
						found = true
					&"Vector3":
						token.type = DMConstants.TOKEN_VALUE
						token.value = Vector3(args[0], args[1], args[2])
						found = true
					&"Vector3i":
						token.type = DMConstants.TOKEN_VALUE
						token.value = Vector3i(args[0], args[1], args[2])
						found = true
					&"Vector4":
						token.type = DMConstants.TOKEN_VALUE
						token.value = Vector4(args[0], args[1], args[2], args[3])
						found = true
					&"Vector4i":
						token.type = DMConstants.TOKEN_VALUE
						token.value = Vector4i(args[0], args[1], args[2], args[3])
						found = true
					&"Quaternion":
						token.type = DMConstants.TOKEN_VALUE
						token.value = Quaternion(args[0], args[1], args[2], args[3])
						found = true
					&"Callable", &"load", &"Load" when _is_sandboxed(extra_game_states):
						show_error_for_missing_state_value(DMConstants.translate(&"runtime.sandbox_denied").format({ member = function_name }), extra_game_states)
						token.type = DMConstants.TOKEN_VALUE
						token.value = null
						found = true
					&"Callable":
						token.type = DMConstants.TOKEN_VALUE
						match args.size():
							0:
								token.value = Callable()
							1:
								token.value = Callable(args[0])
							2:
								# Building a Callable to a method is method access by another name so it goes through the filter (otherwise
								# something like `Callable(thing, "denied").call()` would sidestep it entirely.
								var access_err: Variant = ""
								if is_instance_valid(args[0]) and (args[1] is String or args[1] is StringName):
									access_err = _validate_member_access(args[0], args[1], &"method", extra_game_states)
								if access_err is String and access_err != "":
									show_error_for_missing_state_value(access_err as String, extra_game_states)
									token.value = Callable()
								else:
									token.value = Callable(args[0], args[1])
						found = true
					&"Color":
						token.type = DMConstants.TOKEN_VALUE
						match args.size():
							0:
								token.value = Color()
							1:
								token.value = Color(args[0])
							2:
								token.value = Color(args[0], args[1])
							3:
								token.value = Color(args[0], args[1], args[2])
							4:
								token.value = Color(args[0], args[1], args[2], args[3])
						found = true
					&"load", &"Load" when load_from_within_dialogue.is_valid():
						token.type = DMConstants.TOKEN_VALUE
						token.value = load_from_within_dialogue.call(args[0])
						found = true
					&"roll_dice", &"RollDice":
						token.type = DMConstants.TOKEN_VALUE
						token.value = _rng.randi_range(1, args[0])
						found = true
					_:
						# Check for top level name conflicts
						_warn_about_state_name_collisions(function_name, extra_game_states)

						for state: Variant in _get_game_states(extra_game_states):
							if _thing_has_method(state, function_name, args):
								token.type = DMConstants.TOKEN_VALUE
								token.value = _get_value_for_sandbox(await _resolve_thing_method(state, function_name, args, extra_game_states), extra_game_states)
								found = true
								break

				show_error_for_missing_state_value(DMConstants.translate(&"runtime.method_not_found").format({
					method = args[0] if function_name in ["call", "call_deferred"] else function_name,
					states = _get_state_shortcut_names(extra_game_states)
				}), extra_game_states, not found)
				if not found:
					token.type = DMConstants.TOKEN_VALUE
					token.value = null

		elif token.type == DMConstants.TOKEN_DICTIONARY_REFERENCE:
			var value: Variant
			var was_denied: bool = false
			if i > 0 and tokens[i - 1].type == DMConstants.TOKEN_DOT:
				# If we are deep referencing then we need to get the parent object.
				# `parent.value` is the actual object and `token.variable` is the name of
				# the property within it.
				var parent_value: Variant = tokens[i - 2].value
				# Only treat `parent[key]` as member access when `parent` is not a Dictionary
				# AND `key` is a String/StringName (not an int index).
				var access_err: Variant = null
				if typeof(parent_value) != TYPE_DICTIONARY \
						and (token.variable is String or token.variable is StringName):
					access_err = _validate_member_access(parent_value, token.variable, &"index", extra_game_states)
				if access_err is String and access_err != "":
					show_error_for_missing_state_value(access_err as String, extra_game_states)
					was_denied = true
					value = null
				else:
					value = _get_value_for_sandbox(parent_value[token.variable], extra_game_states)
				# Clean up the previous tokens
				token.erase("variable")
				tokens.remove_at(i - 1)
				tokens.remove_at(i - 2)
				i -= 2
			else:
				# Otherwise we can just get this variable as a normal state reference
				value = _get_state_value(token.variable, extra_game_states)

			var index: Variant = await _resolve(token.value, extra_game_states)
			if was_denied:
				# Access to the parent was denied so collapse to null.
				token.type = DMConstants.TOKEN_VALUE
				token.value = null
			elif typeof(value) == TYPE_DICTIONARY:
				if tokens.size() > i + 1 and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
					# If the next token is an assignment then we need to leave this as a reference
					# so that it can be resolved once everything ahead of it has been resolved
					token.type = "dictionary"
					token.value = value
					token.key = index
				else:
					if value.has(index):
						token.type = DMConstants.TOKEN_VALUE
						token.value = value[index]
					else:
						show_error_for_missing_state_value(
							DMConstants.translate(&"runtime.key_not_found").format({ key = str(index), dictionary = token.variable }),
							extra_game_states
						)
			elif typeof(value) in [TYPE_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_COLOR_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY]:
				if tokens.size() > i + 1 and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
					# If the next token is an assignment then we need to leave this as a reference
					# so that it can be resolved once everything ahead of it has been resolved
					token.type = "array"
					token.value = value
					token.key = index
				else:
					if index >= 0 and index < value.size():
						token.type = DMConstants.TOKEN_VALUE
						token.value = value[index]
					else:
						show_error_for_missing_state_value(
							DMConstants.translate(&"runtime.array_index_out_of_bounds").format({ index = index, array = token.variable }),
							extra_game_states
						)

		elif token.type == DMConstants.TOKEN_DICTIONARY_NESTED_REFERENCE:
			var dictionary: Dictionary = tokens[i - 1]
			var index: Variant = await _resolve(token.value, extra_game_states)
			var value: Variant = dictionary.value
			if typeof(value) == TYPE_DICTIONARY:
				if tokens.size() > i + 1 and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
					# If the next token is an assignment then we need to leave this as a reference
					# so that it can be resolved once everything ahead of it has been resolved
					dictionary.type = "dictionary"
					dictionary.key = index
					dictionary.value = value
					tokens.remove_at(i)
					i -= 1
				else:
					if dictionary.value.has(index):
						dictionary.value = value.get(index)
						tokens.remove_at(i)
						i -= 1
					else:
						show_error_for_missing_state_value(
							DMConstants.translate(&"runtime.key_not_found").format({ key = str(index), dictionary = value }),
							extra_game_states
						)
			elif typeof(value) == TYPE_ARRAY:
				if tokens.size() > i + 1 and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
					# If the next token is an assignment then we need to leave this as a reference
					# so that it can be resolved once everything ahead of it has been resolved
					dictionary.type = "array"
					dictionary.value = value
					dictionary.key = index
					tokens.remove_at(i)
					i -= 1
				else:
					if index >= 0 and index < value.size():
						dictionary.value = value[index]
						tokens.remove_at(i)
						i -= 1
					else:
						show_error_for_missing_state_value(
							DMConstants.translate(&"runtime.array_index_out_of_bounds").format({ index = index, array = value }),
							extra_game_states
						)
			elif (index is String or index is StringName) and is_instance_valid(value):
				var access_err: Variant = _validate_member_access(value, index, &"index", extra_game_states)
				if access_err is String and access_err != "":
					show_error_for_missing_state_value(access_err as String, extra_game_states)
					dictionary.value = null
				else:
					dictionary.value = _get_value_for_sandbox(value.get(index), extra_game_states)
				tokens.remove_at(i)
				i -= 1

		elif token.type == DMConstants.TOKEN_ARRAY:
			token.type = DMConstants.TOKEN_VALUE
			token.value = await _resolve_each(token.value, extra_game_states)

		elif token.type == DMConstants.TOKEN_DICTIONARY:
			token.type = DMConstants.TOKEN_VALUE
			var dictionary: Dictionary = {}
			for key: Variant in token.value.keys():
				var resolved_key: Variant = await _resolve([key], extra_game_states)
				var preresolved_value: Variant = token.value.get(key)
				if typeof(preresolved_value) != TYPE_ARRAY:
					preresolved_value = [preresolved_value]
				var resolved_value: Variant = await _resolve(preresolved_value, extra_game_states)
				dictionary[resolved_key] = resolved_value
			token.value = dictionary

		elif token.type == DMConstants.TOKEN_VARIABLE or token.type == DMConstants.TOKEN_NUMBER:
			if str(token.value) == "null":
				token.type = DMConstants.TOKEN_VALUE
				token.value = null
			elif str(token.value) == "self" and extra_game_states.size() > 0 and typeof(extra_game_states[0]) == TYPE_DICTIONARY and extra_game_states[0].has("self"):
				token.type = DMConstants.TOKEN_VALUE
				token.value = extra_game_states[0].self
			elif tokens[i - 1].type == DMConstants.TOKEN_DOT:
				var caller: Dictionary = tokens[i - 2]
				var property: Variant = token.value
				if tokens.size() > i + 1 and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
					# If the next token is an assignment then we need to leave this as a reference
					# so that it can be resolved once everything ahead of it has been resolved
					caller.type = "property"
					caller.property = property
				else:
					# If we are requesting a deeper property then we need to collapse the
					# value into the thing we are referencing from
					caller.type = DMConstants.TOKEN_VALUE
					if DMBuiltins.is_supported(caller.value):
						caller.value = DMBuiltins.resolve_property(caller.value, property)
					else:
						caller.value = _resolve_thing_property(caller.value, property, extra_game_states)
				tokens.remove_at(i)
				tokens.remove_at(i - 1)
				i -= 2
			elif tokens.size() > i + 1 and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
				# It's a normal variable but we will be assigning to it so don't resolve
				# it until everything after it has been resolved
				token.type = "variable"
			else:
				if token.type == DMConstants.TOKEN_NUMBER:
					token.type = DMConstants.TOKEN_VALUE
					token.value = token.value
				else:
					token.type = DMConstants.TOKEN_VALUE
					token.value = _get_state_value(str(token.value), extra_game_states)

		i += 1

	# Then multiply and divide
	i = 0
	limit = 0
	while i < tokens.size() and limit < 1000:
		limit += 1
		var token: Dictionary = tokens[i]
		if token.type == DMConstants.TOKEN_OPERATOR and token.value in ["*", "/", "%"]:
			token.type = DMConstants.TOKEN_VALUE
			token.value = _apply_operation(token.value, tokens[i - 1].value, tokens[i + 1].value)
			tokens.remove_at(i + 1)
			tokens.remove_at(i - 1)
			i -= 1
		i += 1

	if limit >= 1000:
		assert(false, DMConstants.translate(&"runtime.something_went_wrong"))

	# Then addition and subtraction
	i = 0
	limit = 0
	while i < tokens.size() and limit < 1000:
		limit += 1
		var token: Dictionary = tokens[i]
		if token.type == DMConstants.TOKEN_OPERATOR and token.value in ["+", "-"]:
			token.type = DMConstants.TOKEN_VALUE
			token.value = _apply_operation(token.value, tokens[i - 1].value, tokens[i + 1].value)
			tokens.remove_at(i + 1)
			tokens.remove_at(i - 1)
			i -= 1
		i += 1

	if limit >= 1000:
		assert(false, DMConstants.translate(&"runtime.something_went_wrong"))

	# Then negations
	i = 0
	limit = 0
	while i < tokens.size() and limit < 1000:
		limit += 1
		var token: Dictionary = tokens[i]
		if token.type == DMConstants.TOKEN_NOT:
			token.type = DMConstants.TOKEN_VALUE
			token.value = not tokens[i + 1].value
			tokens.remove_at(i + 1)
			i -= 1
		i += 1

	if limit >= 1000:
		assert(false, DMConstants.translate(&"runtime.something_went_wrong"))

	# Then comparisons
	i = 0
	limit = 0
	while i < tokens.size() and limit < 1000:
		limit += 1
		var token: Dictionary = tokens[i]
		if token.type == DMConstants.TOKEN_COMPARISON:
			token.type = DMConstants.TOKEN_VALUE
			token.value = _compare(token.value, tokens[i - 1].value, tokens[i + 1].value)
			tokens.remove_at(i + 1)
			tokens.remove_at(i - 1)
			i -= 1
		i += 1

	if limit >= 1000:
		assert(false, DMConstants.translate(&"runtime.something_went_wrong"))

	# Then and/or
	i = 0
	limit = 0
	while i < tokens.size() and limit < 1000:
		limit += 1
		var token: Dictionary = tokens[i]
		if token.type == DMConstants.TOKEN_AND_OR:
			token.type = DMConstants.TOKEN_VALUE
			token.value = _apply_operation(token.value, tokens[i - 1].value, tokens[i + 1].value)
			tokens.remove_at(i + 1)
			tokens.remove_at(i - 1)
			i -= 1
		i += 1

	if limit >= 1000:
		assert(false, DMConstants.translate(&"runtime.something_went_wrong"))

	# Lastly, resolve any assignments
	i = 0
	limit = 0
	while i < tokens.size() and limit < 1000:
		limit += 1
		var token: Dictionary = tokens[i]
		if token.type == DMConstants.TOKEN_ASSIGNMENT:
			var lhs: Dictionary = tokens[i - 1]
			var value: Variant

			match lhs.type:
				&"variable":
					value = _apply_operation(token.value, _get_state_value(lhs.value, extra_game_states), tokens[i + 1].value)
					_set_state_value(lhs.value, value, extra_game_states)
				&"property":
					var access_err: Variant = _validate_member_access(lhs.value, lhs.property, &"property_set", extra_game_states)
					if access_err is String and access_err != "":
						show_error_for_missing_state_value(access_err as String, extra_game_states)
						value = null
					else:
						if typeof(lhs.value) == TYPE_DICTIONARY:
							value = _apply_operation(token.value, lhs.value.get(lhs.property), tokens[i + 1].value)
							lhs.value[lhs.property] = value
						else:
							value = _apply_operation(token.value, _get_thing_property(lhs.value, lhs.property), tokens[i + 1].value)
							_set_thing_property(lhs.value, lhs.property, value)
				&"dictionary", &"array":
					# Assigning to a key or an index goes through the filter as well.
					var access_err: String = _validate_member_access(lhs.value, lhs.key, &"property_set", extra_game_states)
					if access_err != "":
						show_error_for_missing_state_value(access_err, extra_game_states)
						value = null
					elif lhs.type == &"dictionary":
						value = _apply_operation(token.value, lhs.value.get(lhs.key, null), tokens[i + 1].value)
						lhs.value[lhs.key] = value
					else:
						show_error_for_missing_state_value(
							DMConstants.translate(&"runtime.array_index_out_of_bounds").format({ index = lhs.key, array = lhs.value }),
							extra_game_states,
							lhs.key >= lhs.value.size()
						)
						value = _apply_operation(token.value, lhs.value[lhs.key], tokens[i + 1].value)
						lhs.value[lhs.key] = value
				_:
					show_error_for_missing_state_value(
						DMConstants.translate(&"runtime.left_hand_size_cannot_be_assigned_to"),
						extra_game_states
					)

			token.type = DMConstants.TOKEN_VALUE
			token.value = value
			tokens.remove_at(i + 1)
			tokens.remove_at(i - 1)
			i -= 1
		i += 1

	if limit >= 1000:
		assert(false, DMConstants.translate(&"runtime.something_went_wrong"))

	return tokens[0].value


# Compare two values.
func _compare(operator: String, first_value: Variant, second_value: Variant) -> bool:
	match operator:
		&"in":
			if first_value == null or second_value == null:
				return false
			else:
				return first_value in second_value
		&"<":
			if first_value == null:
				return true
			elif second_value == null:
				return false
			else:
				return first_value < second_value
		&">":
			if first_value == null:
				return false
			elif second_value == null:
				return true
			else:
				return first_value > second_value
		&"<=":
			if first_value == null:
				return true
			elif second_value == null:
				return false
			else:
				return first_value <= second_value
		&">=":
			if first_value == null:
				return false
			elif second_value == null:
				return true
			else:
				return first_value >= second_value
		&"==":
			if first_value == null:
				if typeof(second_value) == TYPE_BOOL:
					return second_value == false
				else:
					return second_value == null
			else:
				return first_value == second_value
		&"!=":
			if first_value == null:
				if typeof(second_value) == TYPE_BOOL:
					return second_value == true
				else:
					return second_value != null
			else:
				return first_value != second_value

	return false


# Apply an operation from one value to another.
func _apply_operation(operator: String, first_value: Variant, second_value: Variant) -> Variant:
	match operator:
		&"=":
			return second_value
		&"+", &"+=":
			return first_value + second_value
		&"-", &"-=":
			return first_value - second_value
		&"/", &"/=":
			return first_value / second_value
		&"*", &"*=":
			return first_value * second_value
		&"%":
			return first_value % second_value
		&"and":
			return first_value and second_value
		&"or":
			return first_value or second_value

	assert(false, DMConstants.translate(&"runtime.unknown_operator"))
	return null


# Check if a dialogue line contains meaningful information.
func _is_valid(line: DialogueLine) -> bool:
	if line == null:
		return false
	if line.type == DMConstants.TYPE_MUTATION and line.mutation == null:
		return false
	if line.type == DMConstants.TYPE_RESPONSE and line.get(&"responses").size() == 0:
		return false
	return true


# Check that a thing has a given method.
func _thing_has_method(thing: Variant, method: String, args: Array) -> bool:
	if not is_instance_valid(thing):
		return false

	if DMBuiltins.is_supported(thing, method):
		return thing != _autoloads
	elif typeof(thing) == TYPE_DICTIONARY:
		return false

	if method in [&"call", &"call_deferred"]:
		return thing.has_method(args[0])

	if method == &"emit_signal":
		return thing.has_signal(args[0])

	if thing.has_method(method):
		return true

	if thing is Script:
		thing = thing.new()
	if _is_dotnet_thing(thing):
		# If we get this far then the method might be a C# method with a Task return type (or a static method on a nested type)
		return _get_dotnet_dialogue_manager().ThingHasMethod(thing, method, args)

	return false


# Check if a given property exists
func _thing_has_property(thing: Object, property: String, ignore_node_properties: bool = true) -> bool:
	if thing == null:
		return false

	for p: Dictionary in thing.get_property_list():
		if ignore_node_properties and _node_properties.has(p.name):
			# Ignore any properties on the base Node
			continue
		if p.name == property:
			return true

	if thing.get_script() and thing.get_script().resource_path.ends_with(".cs"):
		# If we get this far then the property might be a C# constant.
		return _get_dotnet_dialogue_manager().ThingHasConstant(thing, property)

	return false


func _get_method_info_for(thing: Variant, method: String, args: Array) -> Dictionary:
	# Resolved methods are cached by the thing's instance id and then by the method name and the types of the args.
	var thing_instance_id: int = thing.get_instance_id()
	if not _method_info_cache.has(thing_instance_id):
		_method_info_cache[thing_instance_id] = {}
	var methods: Dictionary = _method_info_cache.get(thing_instance_id)

	var method_key: String = _get_method_info_key(method, args)
	if methods.has(method_key):
		return methods.get(method_key)

	var method_info: Dictionary = {}
	if thing.get_script() and thing.get_script().resource_path.ends_with(".cs"):
		# C# methods can be overloaded so let dotnet pick the overload that fits the args (including inherited types).
		method_info = _get_dotnet_dialogue_manager().GetMethodInfo(thing, method, args)
	else:
		for m: Dictionary in thing.get_method_list():
			if m.name == method:
				method_info = m
				break

	if method_info.is_empty() and thing is Script:
		method_info = _get_method_info_for(thing.new(), method, args)

	methods[method_key] = method_info
	return method_info


# Build a cache key from a method name and the types of the args that are being passed to it.
func _get_method_info_key(method: String, args: Array) -> String:
	return "%s:%s" % [method, ",".join(args.map(func (arg: Variant) -> String:
		if typeof(arg) == TYPE_OBJECT and is_instance_valid(arg):
			var script: Script = arg.get_script()
			if is_instance_valid(script):
				var global_name: String = script.get_global_name()
				return global_name if not global_name.is_empty() else script.resource_path
			return arg.get_class()
		return str(typeof(arg))
	))]


func _resolve_thing_method(thing: Variant, method: String, args: Array, extra_game_states: Array = []) -> Variant:
	if is_instance_valid(thing):
		var access_err: Variant = _validate_member_access(thing, method, &"method", extra_game_states)
		if access_err is String and access_err != "":
			show_error_for_missing_state_value(access_err as String, extra_game_states)
			return null

	if DMBuiltins.is_supported(thing):
		var result: Variant = await DMBuiltins.resolve_method(thing, method, args)
		if not DMBuiltins.has_resolve_method_failed():
			return result

	if thing.has_method(method):
		# Try to convert any literals to the right type
		var method_info: Dictionary = _get_method_info_for(thing, method, args)
		var method_args: Array = method_info.args
		if method_info.flags & METHOD_FLAG_VARARG == 0 and method_args.size() < args.size():
			assert(false, DMConstants.translate(&"runtime.expected_n_got_n_args").format({ expected = method_args.size(), method = method, received = args.size()}))
		for i: int in range(0, min(method_args.size(), args.size())):
			var m: Dictionary = method_args[i]
			var to_type: int = typeof(args[i])

			if m.type == TYPE_ARRAY:
				match m.hint_string:
					&"String":
						to_type = TYPE_PACKED_STRING_ARRAY
					&"int":
						to_type = TYPE_PACKED_INT64_ARRAY
					&"float":
						to_type = TYPE_PACKED_FLOAT64_ARRAY
					&"Vector2":
						to_type = TYPE_PACKED_VECTOR2_ARRAY
					&"Vector3":
						to_type = TYPE_PACKED_VECTOR3_ARRAY
					_:
						if m.hint_string != "":
							assert(false, DMConstants.translate(&"runtime.unsupported_array_type").format({ type = m.hint_string}))
			if typeof(args[i]) != to_type:
				args[i] = type_convert(args[i], to_type)

		if method_info.has("dotnet"):
			return await callv_dotnet(thing, method, args)
		else:
			return await thing.callv(method, args)

	# If we get here then it's probably a C# method with a Task return type
	if thing is Script:
		thing = thing.new()

	return await callv_dotnet(thing, method, args)


func callv_dotnet(thing: Variant, method: String, args: Array) -> Variant:
	var dotnet_dialogue_manager: RefCounted = _get_dotnet_dialogue_manager()
	var id: float = _rng.randf()
	dotnet_dialogue_manager.ResolveThingMethod(id, thing, method, args)
	var x: int = 0
	while x < 1000:
		var result: Array = await dotnet_dialogue_manager.Resolved
		if result[0] == id:
			return result[1]
		x += 1

	return null


func _resolve_thing_property(thing: Object, property: String, extra_game_states: Array = []) -> Variant:
	if thing == null:
		return false

	var access_err: Variant = _validate_member_access(thing, property, &"property", extra_game_states)
	if access_err is String and access_err != "":
		show_error_for_missing_state_value(access_err as String, extra_game_states)
		return null

	return _get_value_for_sandbox(_get_thing_property(thing, property), extra_game_states)


# Get a property value from a thing. C# things (including classes referenced by name) may have constants or static members
# that Godot doesn't know about so those go via the dotnet bridge.
func _get_thing_property(thing: Object, property: String) -> Variant:
	if _is_dotnet_thing(thing) and _get_dotnet_dialogue_manager().ThingHasConstant(thing, property):
		return _get_dotnet_dialogue_manager().ResolveThingConstant(thing, property)

	return thing.get(property)


# Set a property value on a thing. C# things (including classes referenced by name) may have static members
# that Godot doesn't know about so those go via the dotnet bridge.
func _set_thing_property(thing: Object, property: String, value: Variant) -> void:
	if _is_dotnet_thing(thing) and _get_dotnet_dialogue_manager().SetThingConstant(thing, property, value):
		return

	thing.set(property, value)


# Check if a thing is a C# script, an instance of one, or a reference to a nested C# type.
func _is_dotnet_thing(thing: Variant) -> bool:
	if thing is Script:
		return thing.resource_path.ends_with(".cs")
	elif is_instance_valid(thing) and thing.has_meta(&"dialogue_manager_dotnet_type"):
		# Nested C# types have no script so the dotnet bridge hands back a "dialogue_manager_dotnet_type" tagged reference.
		return true
	elif is_instance_valid(thing) and thing.get_script() != null:
		return thing.get_script().resource_path.ends_with(".cs")
	return false


func _get_resource_uid(resource: DialogueResource) -> String:
	return ResourceUID.path_to_uid(resource.resource_path).replace("uid://", "")


func _get_id_with_resource(resource: DialogueResource, id: String) -> String:
	return id if "@" in id else "%s@%s" % [_get_resource_uid(resource), id]


#region Sandbox


# Takes the place of the extra game states for sandboxed dialogue.
class SandboxedStates extends RefCounted:
	var states: Array = []


# Sandboxed dialogue only gets its sandbox states.
func _get_states_for_resource(resource: DialogueResource, extra_game_states: Array) -> Array:
	if resource != null and resource.is_sandboxed and not _is_sandboxed(extra_game_states):
		var sandboxed_states: SandboxedStates = SandboxedStates.new()
		sandboxed_states.states = resource.sandbox_states
		return [sandboxed_states]
	return extra_game_states


func _is_sandboxed(extra_game_states: Array) -> bool:
	return _get_sandbox_states(extra_game_states) != null


# Get the states that sandboxed dialogue is allowed to use (or null if the dialogue isn't sandboxed).
func _get_sandbox_states(extra_game_states: Array) -> Variant:
	for state: Variant in extra_game_states:
		if state is SandboxedStates:
			return state.states
	return null


# Check with the sandbox (if there is one) and then the member access filter. Returns an error message if denied.
func _validate_member_access(thing: Variant, member: Variant, kind: StringName, extra_game_states: Array) -> String:
	if _is_sandboxed(extra_game_states) and not _is_allowed_in_sandbox(thing, str(member), kind, extra_game_states):
		return DMConstants.translate(&"runtime.sandbox_denied").format({ member = member })

	var error: Variant = validate_member_access.call(thing, StringName(str(member)), kind)
	return error if error is String else ""


# Sandboxed dialogue can use plain values and the public members that a listed state's script defines.
func _is_allowed_in_sandbox(thing: Variant, member: String, kind: StringName, extra_game_states: Array) -> bool:
	if not thing is Object:
		return not typeof(thing) in [TYPE_NIL, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID]

	if not is_instance_valid(thing) or not _is_sandbox_state(thing, extra_game_states) or member.begins_with("_"):
		return false

	var script: Script = thing.get_script()
	if script == null:
		return false

	if not _sandbox_members_cache.has(script):
		var methods: Array = script.get_script_method_list().map(func(info: Dictionary) -> String: return info.name)
		var properties: Array = []
		for info: Dictionary in script.get_script_property_list():
			if info.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
				properties.append(info.name)
		var base_script: Script = script
		while base_script != null:
			properties.append_array(base_script.get_script_constant_map().keys())
			base_script = base_script.get_base_script()
		_sandbox_members_cache[script] = { methods = methods, properties = properties }

	if kind == &"method":
		return member in _sandbox_members_cache[script].methods
	elif member in _sandbox_members_cache[script].properties:
		return true
	else:
		return _is_dotnet_thing(thing) and _get_dotnet_dialogue_manager().ThingHasConstant(thing, member)


func _is_sandbox_state(thing: Variant, extra_game_states: Array) -> bool:
	var sandbox_states: Variant = _get_sandbox_states(extra_game_states)
	if sandbox_states is Array:
		for state: Variant in sandbox_states:
			if is_same(state, thing):
				return true
	return false


# Values from a state are given to sandboxed dialogue as copies with anything that could reach outside of the sandbox removed.
func _get_value_for_sandbox(value: Variant, extra_game_states: Array, depth: int = 0) -> Variant:
	if not _is_sandboxed(extra_game_states):
		return value

	match typeof(value):
		TYPE_OBJECT:
			return value if is_instance_valid(value) and _is_sandbox_state(value, extra_game_states) else null
		TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			return null
		TYPE_ARRAY:
			var array: Array = []
			if depth < 32:
				for item: Variant in value:
					array.append(_get_value_for_sandbox(item, extra_game_states, depth + 1))
			return array
		TYPE_DICTIONARY:
			var dictionary: Dictionary = {}
			if depth < 32:
				for key: Variant in value:
					dictionary[_get_value_for_sandbox(key, extra_game_states, depth + 1)] = _get_value_for_sandbox(value[key], extra_game_states, depth + 1)
			return dictionary

	if typeof(value) >= TYPE_PACKED_BYTE_ARRAY:
		return value.duplicate()

	return value


#endregion

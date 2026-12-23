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

## Used to resolve the load function used in [code]*.dialogue[/code] files.
## Override this if you need safer loading or custom loading logic.
var load_from_within_dialogue: Callable = load

## Optional member filter for trusted dialogue. The callback receives a receiver
## (Variant), a name and one of method, property, property_set or index.
## Return an empty string to permit access or an error message to deny it.
## For untrusted source, pass a [DialogueSandbox] when compiling and requesting lines.
var validate_member_access: Callable = DMDialogueAccess.allow_all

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
func get_next_dialogue_line(resource: DialogueResource, key: String = "", extra_game_states: Array = [], mutation_behaviour: DMConstants.MutationBehaviour = DMConstants.MutationBehaviour.Wait, sandbox: DialogueSandbox = null) -> DialogueLine:
	var access: DMDialogueAccess = _create_access(resource, extra_game_states, sandbox)
	var line: DialogueLine = await _get_next_dialogue_line(resource, key, mutation_behaviour, access)
	if line == null:
		# End the conversation
		dialogue_ended.emit(resource)
	return line


# One context follows a request through jumps, mutations and responses. Never
# modify the caller's state array or store internal fields in a host dictionary.
func _create_access(resource: DialogueResource, supplied: Array, policy: DialogueSandbox = null) -> DMDialogueAccess:
	var access: DMDialogueAccess = DMDialogueAccess.new(policy, load_from_within_dialogue, validate_member_access, show_error_for_missing_state_value)
	access.start(resource, supplied)
	if resource == null or policy != null:
		return access
	for state_name: String in resource.using_states:
		var autoload: Node = get_tree().root.get_node_or_null(state_name)
		if autoload == null:
			printerr(DMConstants.translate(&"runtime.unknown_autoload").format({ autoload = state_name }))
		else:
			access.states.push_front(autoload)
	if include_dialogue_resource_as_self:
		access.internal.self = resource
	if include_dialogue_resource_as_self or EngineDebugger.is_active():
		access.states.push_front(access.internal)
	return access


# Internal line getter.
func _get_next_dialogue_line(resource: DialogueResource, key: String, mutation_behaviour: DMConstants.MutationBehaviour, access: DMDialogueAccess) -> DialogueLine:
	# You have to provide a valid dialogue resource
	if resource == null:
		assert(false, DMConstants.translate(&"runtime.no_resource"))
	if resource.lines.is_empty():
		if access.sandbox != null:
			return access.deny(&"resource", "empty")
		assert(false, DMConstants.translate(&"runtime.no_content").format({ file_path = resource.resource_path }))

	var dialogue_line: DialogueLine = await _get_line(resource, key, access)

	# If our dialogue is nothing then we hit the end
	if not _is_valid(dialogue_line):
		return null

	# Run the mutation if it is one
	if dialogue_line.type == DMConstants.TYPE_MUTATION:
		var actual_next_id: String = dialogue_line.next_id.split("|")[0]
		match mutation_behaviour:
			DMConstants.MutationBehaviour.Wait:
				await _mutate(dialogue_line.mutation, dialogue_line.extra_game_states, false, dialogue_line._access)
			DMConstants.MutationBehaviour.DoNotWait:
				# Nothing is waiting for this so there is nothing to skip
				_run_mutation(dialogue_line.mutation, dialogue_line.extra_game_states, false, dialogue_line._access)
			DMConstants.MutationBehaviour.Skip:
				pass
		if actual_next_id in [DMConstants.ID_END_CONVERSATION, DMConstants.ID_NULL, null]:
			return null
		else:
			return await _get_next_dialogue_line(resource, dialogue_line.next_id, mutation_behaviour, access)
	else:
		got_dialogue.emit.call_deferred(dialogue_line)
		return dialogue_line


## Get a line by its ID
func get_line(resource: DialogueResource, key: String, extra_game_states: Array, sandbox: DialogueSandbox = null) -> DialogueLine:
	return await _get_line(resource, key, _create_access(resource, extra_game_states, sandbox))


func _get_line(resource: DialogueResource, key: String, access: DMDialogueAccess) -> DialogueLine:
	if not access.step():
		return null
	key = key.strip_edges()

	# See if we were given a stack instead of just the one key
	var stack: Array = key.split("|")
	key = stack.pop_front()
	var id_trail: String = "" if stack.size() == 0 else "|" + "|".join(stack)

	# Resolve this line reference to use the correct resource
	var previous_resource: DialogueResource = resource
	if "@" in key:
		var bits: PackedStringArray = key.split("@")
		if bits[0] != access.uid_of(resource):
			resource = access.resolve_dialogue(bits[0], resource)
			if resource == null:
				return null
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
			return await _get_line(resource, "|".join(stack), access)
		else:
			return null
	elif key == DMConstants.ID_END_CONVERSATION:
		return null

	# See if it is a cue
	if key.begins_with("~ "):
		key = key.substr(2)
	# A deferred import names a dependency, never a cached authorization.
	if "/" in key and resource.imports.has(key.get_slice("/", 0)):
		resource = access.import_dialogue(resource.imports[key.get_slice("/", 0)])
		if resource == null:
			return null
		key = key.substr(key.find("/") + 1)
		if "/" in key or not resource.cues.has(key):
			return access.deny(&"goto", key)

	if resource.cues.has(key):
		key = resource.cues.get(key)
		# Handle the resource reference if the cue had one
		if "@" in key:
			var bits: PackedStringArray = key.split("@")
			if bits[0] != access.uid_of(resource):
				resource = access.resolve_dialogue(bits[0], resource)
				if resource == null:
					return null
			key = bits[1]

	if key in resource.cues.values():
		passed_cue.emit(resource.cues.find_key(key))

	if not resource.lines.has(key):
		if access.sandbox != null:
			access.deny(&"goto", key)
		elif not ignore_missing_state_values:
			assert(false, DMConstants.translate(&"errors.key_not_found").format({ key = key }))
		return null

	var data: Dictionary = resource.lines.get(key).duplicate()
	access = access.for_resource(resource)
	if EngineDebugger.is_active() and access.sandbox == null:
		access.internal.debugger = { resource_path = resource.resource_path, line_number = int(key) }

	# Dynamic jumps belong to this request, never the shared compiled resource.
	# Each response resolves its own destination when the choices are assembled.
	if data.type != DMConstants.TYPE_RESPONSE and data.has(&"next_id_expression"):
		data.next_id = await _resolve_destination(data, access)

	# This cue key points to another cue key so we should jump there instead
	if data.type == DMConstants.TYPE_CUE and data.next_id in resource.cues.values():
		return await _get_line(resource, data.next_id + id_trail, access)

	# Handle match statements
	if data.type == DMConstants.TYPE_MATCH:
		var value: Variant = await _resolve_condition_value(data, access)
		var else_cases: Array[Dictionary] = data.cases.filter(func(s: Dictionary) -> bool: return s.has("is_else"))
		var else_case: Dictionary = {} if else_cases.size() == 0 else else_cases.front()
		var next_id: String = ""
		for case: Dictionary in data.cases:
			if case == else_case:
				continue
			elif await _check_case_value(value, case, access):
				next_id = case.next_id
				break
		# Nothing matched so check for else case
		if next_id == "":
			if not else_case.is_empty():
				next_id = else_case.next_id
			else:
				next_id = data.next_id_after
		return await _get_line(resource, next_id + id_trail, access)

	# Check for weighted random lines.
	if data.has(&"siblings"):
		# Only count siblings that pass their condition (if they have one).
		var successful_siblings: Array = data.siblings.filter(func(sibling: Dictionary) -> bool: return not sibling.has("condition") or await _check_condition(sibling, access))
		# If there are no siblings that pass their conditions then just skip over them all.
		if successful_siblings.size() == 0:
			return await _get_line(resource, data.next_id + id_trail, access)
		# Otherwise, pick a random one.
		var target_weight: float = _rng.randf_range(0, successful_siblings.reduce(func(total: float, sibling: Dictionary) -> float: return total + sibling.weight, 0))
		var cummulative_weight: float = 0
		for sibling: Dictionary in successful_siblings:
			if target_weight < cummulative_weight + sibling.weight:
				data = resource.lines.get(sibling.id).duplicate()
				break
			else:
				cummulative_weight += sibling.weight

	# If this line is blank and it's the last line then check for returning snippets.
	if data.type in [DMConstants.TYPE_COMMENT, DMConstants.TYPE_UNKNOWN]:
		if data.next_id in [DMConstants.ID_END, DMConstants.ID_NULL, null]:
			if stack.size() > 0:
				return await _get_line(resource, "|".join(stack), access)
			else:
				return null
		else:
			return await _get_line(resource, data.next_id + id_trail, access)

	# If the line is a random block then go to the start of the block.
	elif data.type == DMConstants.TYPE_RANDOM:
		return await _get_line(resource, data.next_id + id_trail, access)

	# Check conditions.
	elif data.type in [DMConstants.TYPE_CONDITION, DMConstants.TYPE_WHILE]:
		# "else" will have no actual condition.
		if await _check_condition(data, access):
			return await _get_line(resource, data.next_id + id_trail, access)
		elif data.has("next_sibling_id") and not data.next_sibling_id.is_empty():
			return await _get_line(resource, data.next_sibling_id + id_trail, access)
		else:
			return await _get_line(resource, data.next_id_after + id_trail, access)

	# Evaluate jumps.
	elif data.type == DMConstants.TYPE_GOTO:
		if data.is_snippet:
			# Point the return address at this resource
			var next_id_after: String = access.line_id(resource, data.next_id_after)
			if not id_trail.begins_with("|" + next_id_after):
				id_trail = "|" + next_id_after + id_trail

		# If next_id has a UID reference then split it to find where to actually go next
		var next_id: String = data.next_id
		if "@" in next_id:
			var bits: PackedStringArray = data.next_id.split("@")
			resource = access.resolve_dialogue(bits[0], resource)
			if resource == null:
				return null
			next_id = bits[1]

		# If the cue isn't in this resource it might be back in the original one
		if not resource.lines.has(next_id) and not resource.cues.has(next_id) and not resource.imports.has(next_id.get_slice("/", 0)):
			resource = previous_resource

		return await _get_line(resource, next_id + id_trail, access)

	elif data.type == DMConstants.TYPE_DIALOGUE:
		if not data.has(&"id"):
			data.id = key

	# Set up a line object.
	data.resource = resource
	var line: DialogueLine = await _create_dialogue_line(data, access)

	# If the jump point somehow has no content then just end.
	if not line: return null
	line._return_trail = id_trail

	# Find any simultaneously said lines.
	if data.has(&"concurrent_lines"):
		# If the list includes this line then it isn't the origin line so ignore it.
		if not data.concurrent_lines.has(data.id):
			# Resolve IDs to their actual lines.
			for line_id: String in data.concurrent_lines:
				var concurrent: DialogueLine = await _get_line(resource, line_id, access)
				if concurrent != null:
					line.concurrent_lines.append(concurrent)

	# If we are the first of a list of responses then get the other ones.
	if data.type == DMConstants.TYPE_RESPONSE:
		# Note: For some reason C# has occasional issues with using the responses property directly
		# so instead we use set and get here.
		line.set(&"responses", await _get_responses(data.get(&"responses", []), resource, id_trail, access))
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
				if bits[0] != access.uid_of(resource):
					next_line_resource = access.resolve_dialogue(bits[0], resource)
					if next_line_resource == null:
						return null
				return_to_id = bits[1]
			if not next_line_resource.lines.has(return_to_id):
				return null
			next_line = next_line_resource.lines.get(return_to_id)

		# If the response line is marked as a cue then make sure to emit the passed_cue signal.
		if line.next_id in resource.cues.values():
			passed_cue.emit(resource.cues.find_key(line.next_id))

		# If the responses come from a snippet then we need to come back here afterwards.
		if not peeked_at_stack and next_line.type == DMConstants.TYPE_GOTO and next_line.is_snippet and not id_trail.begins_with("|" + access.line_id(resource, next_line.next_id_after)):
			id_trail = "|" + access.line_id(resource, next_line.next_id_after) + id_trail

		# If the next line is a cue then check where it points to see if that is a set of responses.
		while [DMConstants.TYPE_CUE, DMConstants.TYPE_GOTO].has(next_line.type) and next_line_resource.lines.has(next_line.next_id):
			if not access.step():
				return null
			next_line = next_line_resource.lines.get(next_line.next_id)

		if next_line != null and next_line.type == DMConstants.TYPE_RESPONSE:
			# If we peeked the stack and it goes directly to a response type then we've consumed the front
			# of the stack so drop just that return address from the trail and keep the rest.
			if peeked_at_stack:
				id_trail = "" if stack.size() <= 1 else "|" + "|".join(stack.slice(1))
			# Note: For some reason C# has occasional issues with using the responses property directly
			# so instead we use set and get here.
			line.set(&"responses", await _get_responses(next_line.get(&"responses", []), next_line_resource, id_trail, access))

	line.next_id = "|".join(stack) if line.next_id == DMConstants.ID_NULL else access.line_id(resource, line.next_id) + id_trail

	if EngineDebugger.is_active():
		EngineDebugger.send_message("dm:get_line", [line.id])

	return line


## Replace any variables, etc in the text.
func get_resolved_line_data(data: Dictionary, extra_game_states: Array = [], sandbox: DialogueSandbox = null) -> DMResolvedLineData:
	return await _get_resolved_line_data(data.duplicate(), _create_access(data.get("resource"), extra_game_states, sandbox))


func _get_resolved_line_data(data: Dictionary, access: DMDialogueAccess) -> DMResolvedLineData:
	var text: String = translate(data)

	# Resolve variables in the text
	var text_replacements: Array[Dictionary] = data.get(&"text_replacements", [] as Array[Dictionary])
	text = await _resolve_variables_in_text(text, text_replacements, access)

	# Resolve variables in tags
	if data.has("tags"):
		data.tags = data.tags.duplicate()
		for i: int in data.tags.size():
			data.tags[i] = await _resolve_variables_in_text(data.tags[i], [], access)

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
			var condition_passed: bool = await _check_condition({ condition = condition }, access)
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
func _resolve_variables_in_text(text: String, text_replacements: Array[Dictionary], access: DMDialogueAccess) -> String:
	if text_replacements.size() == 0 and "{{" in text:
		text_replacements = _expression_parser.extract_replacements(text, 0)

	for replacement: Dictionary in text_replacements:
		if replacement.has("error"):
			if access.sandbox != null:
				access.deny(&"expression", "replacement")
				continue
			assert(false, "%s \"%s\"" % [DMConstants.get_error_message(replacement.get("error")), text])

		var value: Variant = await _resolve(replacement.expression.duplicate(true), access)
		var index: int = text.find(replacement.value_in_text)
		if index == -1:
			# The replacement wasn't found but maybe the regular quotes have been replaced
			# by special quotes while translating.
			index = text.replace("“", "\"").replace("”", "\"").find(replacement.value_in_text)
		if index > -1:
			text = text.substr(0, index) + access.stringify(value, true) + text.substr(index + replacement.value_in_text.length())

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
func get_resolved_character(data: Dictionary, extra_game_states: Array = [], sandbox: DialogueSandbox = null) -> String:
	return await _get_resolved_character(data, _create_access(data.get("resource"), extra_game_states, sandbox))


func _get_resolved_character(data: Dictionary, access: DMDialogueAccess) -> String:
	var character: String = data.get(&"character", "")

	# Resolve variables
	for replacement: Dictionary in data.get(&"character_replacements", []):
		var value: Variant = await _resolve(replacement.expression.duplicate(true), access)
		var index: int = character.find(replacement.value_in_text)
		if index > -1:
			character = character.substr(0, index) + access.stringify(value, true) + character.substr(index + replacement.value_in_text.length())

	# Resolve random groups
	var random_regex: RegEx = RegEx.new()
	random_regex.compile("\\[\\[(?<options>.*?)\\]\\]")
	for found: RegExMatch in random_regex.search_all(character):
		var options: PackedStringArray = found.get_string(&"options").split("|")
		character = character.replace("[[%s]]" % found.get_string(&"options"), options[_rng.randi_range(0, options.size() - 1)])

	return character


## Compile dialogue source. The returned resource stores only content.
## Pass the sandbox again when requesting a line or showing a balloon.
func create_resource_from_text(text: String, sandbox: DialogueSandbox = null) -> DialogueResource:
	var access: DMDialogueAccess = DMDialogueAccess.new(sandbox, load_from_within_dialogue, validate_member_access, show_error_for_missing_state_value)
	var result: DMCompilerResult = DMCompiler._compile_string(text, "", access)

	if result.errors.size() > 0:
		if sandbox != null:
			access.deny(&"compile", str(result.errors[0].line_number + 1))
			return null
		printerr(DMConstants.translate(&"runtime.errors").format({ count = result.errors.size() }))
		for error: DMError in result.errors:
			printerr(DMConstants.translate(&"runtime.error_detail").format({
				line = error.line_number + 1,
				message = DMConstants.get_error_message(error.error)
			}))
		assert(false, DMConstants.translate(&"runtime.errors_see_details").format({ count = result.errors.size() }))

	var resource: DialogueResource = DialogueResource.new()
	resource.using_states = result.using_states
	resource.imports = result.imports
	resource.cues = result.cues
	resource.first_cue = result.first_cue
	resource.character_names = result.character_names
	resource.lines = result.lines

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
func show_example_dialogue_balloon(resource: DialogueResource, cue: String = "", extra_game_states: Array = [], sandbox: DialogueSandbox = null) -> CanvasLayer:
	return show_dialogue_balloon_scene(_get_example_balloon_path(), resource, cue, extra_game_states, sandbox) as CanvasLayer


## Show the configured dialogue balloon
func show_dialogue_balloon(resource: DialogueResource, cue: String = "", extra_game_states: Array = [], sandbox: DialogueSandbox = null) -> Node:
	var balloon_path: String = DMSettings.get_setting(DMSettings.BALLOON_PATH, _get_example_balloon_path())
	if not ResourceLoader.exists(balloon_path):
		balloon_path = _get_example_balloon_path()
	return show_dialogue_balloon_scene(balloon_path, resource, cue, extra_game_states, sandbox)


## Show a given balloon scene
func show_dialogue_balloon_scene(balloon_scene: Variant, resource: DialogueResource, cue: String = "", extra_game_states: Array = [], sandbox: DialogueSandbox = null) -> Node:
	if balloon_scene is String:
		balloon_scene = load(balloon_scene)
	var balloon: Node = balloon_scene.instantiate() if balloon_scene is PackedScene else balloon_scene
	var start: Callable = Callable(balloon, &"start" if balloon.has_method(&"start") else &"Start")
	# Never fall back to a legacy start method that would discard the policy.
	if sandbox != null and (not start.is_valid() or start.get_argument_count() < 4):
		sandbox.denied.emit(&"balloon", "start")
		if balloon_scene is PackedScene:
			balloon.free()
		return null
	_start_balloon.call_deferred(balloon, start, resource, cue, extra_game_states, sandbox)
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
func _start_balloon(balloon: Node, start: Callable, resource: DialogueResource, cue: String, extra_game_states: Array, sandbox: DialogueSandbox) -> void:
	dialogue_started.emit(resource)

	assert(get_current_scene.is_valid())

	var current_scene: Node = get_current_scene.call()

	assert(is_instance_valid(current_scene))

	current_scene.add_child(balloon)

	if not start.is_valid():
		assert(false, DMConstants.translate(&"runtime.dialogue_balloon_missing_start_method"))
	# Godot calls C# methods with their full argument list, including a null policy.
	elif sandbox != null or (start.get_method() == &"Start" and start.get_argument_count() >= 4):
		start.call(resource, cue, extra_game_states, sandbox)
	else:
		start.call(resource, cue, extra_game_states)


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


func _bridge_create_sandbox() -> DialogueSandbox:
	return DialogueSandbox.new()


func _bridge_is_sandbox(value: RefCounted) -> bool:
	return value is DialogueSandbox


func _bridge_get_next_dialogue_line(call_id: int, resource: DialogueResource, key: String, extra_game_states: Array = [], mutation_behaviour: int = DMConstants.MutationBehaviour.Wait, sandbox: DialogueSandbox = null) -> void:
	await Engine.get_main_loop().process_frame
	var access: DMDialogueAccess = _create_access(resource, extra_game_states, sandbox)
	var line: DialogueLine = await _get_next_dialogue_line(resource, key, mutation_behaviour, access)
	bridge_get_next_dialogue_line_completed.emit(call_id, line)
	if line == null:
		# End the conversation
		dialogue_ended.emit(resource)


func _bridge_get_line(call_id: int, resource: DialogueResource, key: String, extra_game_states: Array = [], sandbox: DialogueSandbox = null) -> void:
	await Engine.get_main_loop().process_frame
	var line: DialogueLine = await get_line(resource, key, extra_game_states, sandbox)
	bridge_get_line_completed.emit(call_id, line)


func _bridge_restore_line(call_id: int, saved: String, extra_game_states: Array, root: DialogueResource, sandbox: DialogueSandbox) -> void:
	var line: DialogueLine = await DialogueLine.new_from_serialized(saved, extra_game_states, root, sandbox)
	bridge_get_line_completed.emit(call_id, line)


func _bridge_refresh_line(call_id: int, line: DialogueLine) -> void:
	await line.refresh()
	bridge_get_line_completed.emit(call_id, line)


func _bridge_mutate(call_id: int, mutation: Dictionary, extra_game_states: Array, is_inline_mutation: bool = false, sandbox: DialogueSandbox = null) -> void:
	await _mutate(mutation, extra_game_states, is_inline_mutation, _create_access(null, extra_game_states, sandbox))
	bridge_mutated.emit(call_id)


func _bridge_mutate_inline(call_id: int, line: DialogueLine, mutation: Dictionary, skip: bool) -> void:
	await _mutate_inline(line, mutation, skip)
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

	if ignore_missing_state_values:
		push_error(message)
	elif will_show:
		# Let the debugger know before we break
		if EngineDebugger.is_active() and not extra_game_states.is_empty() and extra_game_states[0] is Dictionary and extra_game_states[0].has("debugger"):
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
func create_dialogue_line(data: Dictionary, extra_game_states: Array, sandbox: DialogueSandbox = null) -> DialogueLine:
	return await _create_dialogue_line(data.duplicate(), _create_access(data.get("resource"), extra_game_states, sandbox))


func _create_dialogue_line(data: Dictionary, access: DMDialogueAccess) -> DialogueLine:
	var line: DialogueLine
	match data.type:
		DMConstants.TYPE_DIALOGUE:
			var resolved_data: DMResolvedLineData = await _get_resolved_line_data(data, access)
			line = DialogueLine.new({
				id = access.line_id(data.resource, data.get(&"id", "")),
				type = DMConstants.TYPE_DIALOGUE,
				next_id = data.next_id,
				character = await _get_resolved_character(data, access),
				character_replacements = data.get(&"character_replacements", [] as Array[Dictionary]),
				text = resolved_data.text,
				text_replacements = data.get(&"text_replacements", [] as Array[Dictionary]),
				static_id = data.get(&"static_id", data.text),
				speeds = resolved_data.speeds,
				inline_mutations = resolved_data.mutations,
				time = resolved_data.time,
				tags = data.get(&"tags", []),
				extra_game_states = access.states
			})

		DMConstants.TYPE_RESPONSE:
			line = DialogueLine.new({
				id = access.line_id(data.resource, data.get(&"id", "")),
				type = DMConstants.TYPE_RESPONSE,
				next_id = data.next_id,
				tags = data.get(&"tags", []),
				extra_game_states = access.states
			})

		DMConstants.TYPE_MUTATION:
			line = DialogueLine.new({
				id = access.line_id(data.resource, data.get(&"id", "")),
				type = DMConstants.TYPE_MUTATION,
				next_id = data.next_id,
				mutation = data.mutation,
				extra_game_states = access.states
			})

	if line != null:
		line._access = access
	return line


# Create a response
func create_response(data: Dictionary, extra_game_states: Array, sandbox: DialogueSandbox = null) -> DialogueResponse:
	return await _create_response(data.duplicate(), _create_access(data.get("resource"), extra_game_states, sandbox))


func _create_response(data: Dictionary, access: DMDialogueAccess) -> DialogueResponse:
	var resolved_data: DMResolvedLineData = await _get_resolved_line_data(data, access)
	return DialogueResponse.new({
		id = data.get(&"id", ""),
		type = DMConstants.TYPE_RESPONSE,
		next_id = data.next_id,
		is_allowed = data.is_allowed,
		condition_as_text = data.get(&"condition_as_text", ""),
		character = await _get_resolved_character(data, access),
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
func _check_condition(data: Dictionary, access: DMDialogueAccess) -> bool:
	var result: Variant = await _resolve_condition_value(data, access)
	if typeof(result) in [
		TYPE_STRING, TYPE_STRING_NAME, \
		TYPE_DICTIONARY, \
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_COLOR_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, \
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_STRING_ARRAY, \
		TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_VECTOR4_ARRAY]:
			return not result.is_empty()

	if result is Node or result is Resource:
		return is_instance_valid(result)

	return true if result else false


# Resolve a condition's expression value
func _resolve_condition_value(data: Dictionary, access: DMDialogueAccess) -> Variant:
	if data.get(&"condition", null) == null: return true
	if data.condition.is_empty(): return true
	if not data.condition.has("expression"):
		return access.deny(&"expression", "condition")

	return await _resolve(data.condition.expression.duplicate(true), access)


# Check if a match value matches a case value
func _check_case_value(match_value: Variant, data: Dictionary, access: DMDialogueAccess) -> bool:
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

		var resolved_value: Variant = await _resolve(expression_to_check, access)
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


# Both labels use the line's original scope, including its imported names.
func _mutate_inline(line: Variant, mutation: Dictionary, skip: bool) -> void:
	var access: DMDialogueAccess = line._access if line is DialogueLine else null
	if skip:
		_run_mutation(mutation, line.extra_game_states, true, access)
	else:
		await _mutate(mutation, line.extra_game_states, true, access)


# Make a change to game state or run a method.
func _mutate(mutation: Dictionary, extra_game_states: Array, is_inline_mutation: bool = false, access: DMDialogueAccess = null) -> void:
	if access == null:
		access = _create_access(null, extra_game_states)
	var pending: DMPendingMutation = DMPendingMutation.new()

	# Not awaited because skipping the mutation needs to be able to stop waiting for it
	_mutate_pending_mutation(pending, mutation, access, is_inline_mutation)

	# Most mutations finish straight away so there is nothing to skip
	if pending.is_finished: return

	# Deferred so that any batches get skipped before the dialogue stops waiting
	mutations_skipped.connect(pending.finish, CONNECT_DEFERRED)
	await pending.finished
	mutations_skipped.disconnect(pending.finish)


# A helper method for [method _mutate]. Runs a mutation and then mark it as finished.
func _mutate_pending_mutation(pending: DMPendingMutation, mutation: Dictionary, access: DMDialogueAccess, is_inline_mutation: bool) -> void:
	await _run_mutation(mutation, access.states, is_inline_mutation, access)
	pending.finish()


# Make a change to game state or run a method
func _run_mutation(mutation: Dictionary, extra_game_states: Array, is_inline_mutation: bool = false, access: DMDialogueAccess = null) -> void:
	if access == null:
		access = _create_access(null, extra_game_states)
	access = access.fork()
	if not mutation.has("expression") or mutation.expression.is_empty():
		access.deny(&"expression", "mutation")
		return
	var expression: Array[Dictionary] = mutation.expression

	# Handle built in mutations
	if expression[0].type == DMConstants.TOKEN_FUNCTION and expression[0].function in [&"wait", &"Wait", &"debug", &"Debug"]:
		if access.sandbox != null and expression[0].function in [&"debug", &"Debug"]:
			access.deny(&"method", "debug")
			return
		var before: int = access.denials
		var args: Array = await _resolve_each(expression[0].value, access)
		if access.denials != before or args.is_empty():
			return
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
				prints("Debug:", access.stringify(args))
				await Engine.get_main_loop().process_frame

	# Or pass through to the resolver
	else:
		if not _mutation_contains_assignment(mutation.expression):
			mutated.emit(mutation.merged({ is_inline = is_inline_mutation }))

		if mutation.get("is_blocking", true):
			await _resolve(mutation.expression.duplicate(true), access)
			return
		else:
			_resolve(mutation.expression.duplicate(true), access)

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


func _resolve_destination(data: Dictionary, access: DMDialogueAccess) -> String:
	var destination: Variant = await _resolve(data.next_id_expression.duplicate(true), access)
	return str(destination) if destination is String or destination is StringName else DMConstants.ID_END_CONVERSATION


# Replace an array of line IDs with their response prompts
func _get_responses(ids: Array, resource: DialogueResource, id_trail: String, access: DMDialogueAccess) -> Array[DialogueResponse]:
	access = access.for_resource(resource)
	var responses: Array[DialogueResponse] = []
	for id: String in ids:
		var data: Dictionary = resource.lines.get(id).duplicate(true)
		if data.has("next_id_expression"):
			data.next_id = await _resolve_destination(data, access)
		data.is_allowed = await _check_condition(data, access)
		var response: DialogueResponse = await _create_response(data, access)
		response.next_id = access.line_id(resource, response.next_id) + id_trail
		responses.append(response)

	return responses


# Get a value on the current scene or game state
func _get_state_value(property: String, access: DMDialogueAccess) -> Variant:
	# Existing compiled resources can encode boolean literals as variables.
	if property in ["true", "false"]:
		return property == "true"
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

	if access.sandbox != null:
		return access.read(property)

	var expression: Expression = Expression.new()
	if expression.parse(property) != OK:
		assert(false, DMConstants.translate(&"runtime.invalid_expression").format({ expression = property, error = expression.get_error_text() }))

	# Warn about possible name collisions
	_warn_about_state_name_collisions(property, access.states)

	for state: Variant in _get_game_states(access.states):
		if typeof(state) == TYPE_DICTIONARY:
			if state.has(property):
				if _is_internal_state(state, access) and not access.permits(state, property, &"property"):
					return null
				return state.get(property)
		else:
			# Check before Expression.execute, including dynamic properties, constants,
			# signals and method references which have no property descriptor.
			if not access.permits(state, property, &"property"):
				return null
			if _is_dotnet_thing(state) and _get_dotnet_dialogue_manager().ThingHasConstant(state, property):
				return _get_dotnet_dialogue_manager().ResolveThingConstant(state, property)

			# Otherwise just let Godot try and resolve it.
			var result: Variant = expression.execute([], state, false)
			if not expression.has_execute_failed():
				return result

	if include_singletons and Engine.has_singleton(property):
		return Engine.get_singleton(property) if access.permits(null, property, &"property") else null

	if include_classes:
		for class_data: Dictionary in ProjectSettings.get_global_class_list():
			if class_data.get(&"class") == property:
				return load(class_data.path) if access.permits(null, property, &"property") else null

	show_error_for_missing_state_value(
		DMConstants.translate(&"runtime.property_not_found").format({ property = property, states = _get_state_shortcut_names(access.states) }),
		access.states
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


# Keep manager-owned state separate from the caller's dictionaries.
func _is_internal_state(state: Dictionary, access: DMDialogueAccess) -> bool:
	return is_same(state, _autoloads) or is_same(state, _registered_contexts) or is_same(state, access.internal)


func _set_state_value(property: String, value: Variant, access: DMDialogueAccess) -> void:
	if access.sandbox != null:
		access.write(property, value)
		return
	for state: Variant in _get_game_states(access.states):
		if typeof(state) == TYPE_DICTIONARY:
			if state.has(property):
				if _is_internal_state(state, access) or not access.permits(state, property, &"property_set"):
					return
				state[property] = value
				return
		elif _thing_has_property(state, property):
			if not access.permits(state, property, &"property_set"):
				return
			_set_thing_property(state, property, value)
			return

	if property.to_snake_case() != property:
		show_error_for_missing_state_value(
			DMConstants.translate(&"runtime.property_not_found_missing_export").format({ property = property, states = _get_state_shortcut_names(access.states) }),
			access.states
		)
	else:
		show_error_for_missing_state_value(
			DMConstants.translate(&"runtime.property_not_found").format({ property = property, states = _get_state_shortcut_names(access.states) }),
			access.states
		)


# Get the list of state shortcut names
func _get_state_shortcut_names(extra_game_states: Array) -> String:
	var names: PackedStringArray = []
	for state: Variant in _get_game_states(extra_game_states):
		if state is Node:
			names.append(state.name)
		elif state is Object:
			names.append(state.get_class())
	return ", ".join(names)


# Resolve an array of expressions.
func _resolve_each(array: Array, access: DMDialogueAccess) -> Array:
	var results: Array = []
	var before: int = access.denials
	for item: Array in array:
		if not item[0].type in [DMConstants.TOKEN_BRACE_CLOSE, DMConstants.TOKEN_BRACKET_CLOSE, DMConstants.TOKEN_PARENS_CLOSE]:
			results.append(await _resolve(item.duplicate(true), access))
			if access.denials != before:
				break
	return results


# Resolve built-in functions before looking up a function in the current state.
func _resolve_function(function_name: String, args: Array, access: DMDialogueAccess) -> Variant:
	if not access.accepts_arguments(function_name, args):
		return access.deny(&"arguments", function_name)
	match function_name:
		&"str":
			return access.stringify(args[0]) if not args.is_empty() else ""
		&"Vector2":
			return Vector2(args[0], args[1])
		&"Vector2i":
			return Vector2i(args[0], args[1])
		&"Vector3":
			return Vector3(args[0], args[1], args[2])
		&"Vector3i":
			return Vector3i(args[0], args[1], args[2])
		&"Vector4":
			return Vector4(args[0], args[1], args[2], args[3])
		&"Vector4i":
			return Vector4i(args[0], args[1], args[2], args[3])
		&"Quaternion":
			return Quaternion(args[0], args[1], args[2], args[3])
		&"Callable":
			if access.sandbox != null:
				return access.deny(&"method", function_name)
			match args.size():
				1:
					if args[0] is Callable:
						return args[0]
				2:
					if args[0] is Object and is_instance_valid(args[0]) and (args[1] is String or args[1] is StringName):
						if access.permits(args[0], args[1], &"method"):
							return Callable(args[0], args[1])
			return Callable()
		&"Color":
			match args.size():
				0:
					return Color()
				1:
					return Color(args[0])
				2:
					return Color(args[0], args[1])
				3:
					return Color(args[0], args[1], args[2])
				4:
					return Color(args[0], args[1], args[2], args[3])
		&"load", &"Load":
			return access.load_value(args[0] if args.size() == 1 else null)
		&"roll_dice", &"RollDice":
			return _rng.randi_range(1, args[0])

	if access.sandbox != null:
		return await access.invoke(function_name, args)

	_warn_about_state_name_collisions(function_name, access.states)
	for state: Variant in _get_game_states(access.states):
		if _thing_has_method(state, function_name, args):
			return await _resolve_thing_method(state, function_name, args, access)

	show_error_for_missing_state_value(DMConstants.translate(&"runtime.method_not_found").format({
		method = function_name, states = _get_state_shortcut_names(access.states)
	}), access.states)
	return null


# Both the first index and subsequent indices use the same lookup and lvalue rules.
func _resolve_index(target: Dictionary, base: Variant, index: Variant, assignment: bool, access: DMDialogueAccess) -> void:
	target.type = DMConstants.TOKEN_VALUE
	target.value = null
	if base == null:
		return
	if base is Dictionary:
		if not access.valid_key(index):
			return
		if assignment:
			target.type = "dictionary"
			target.value = base
			target.key = index
		elif base.has(index):
			target.value = base[index]
		elif access.sandbox != null:
			access.deny(&"index", "Dictionary")
		else:
			show_error_for_missing_state_value(DMConstants.translate(&"runtime.key_not_found").format({
				key = access.stringify(index), dictionary = target.get("variable", "Dictionary")
			}), access.states)
	elif base is Array or typeof(base) >= TYPE_PACKED_BYTE_ARRAY:
		if not index is int or index < 0 or index >= base.size():
			if access.sandbox != null:
				access.deny(&"index", "Array")
			else:
				show_error_for_missing_state_value(DMConstants.translate(&"runtime.array_index_out_of_bounds").format({
					index = access.stringify(index), array = target.get("variable", "Array")
				}), access.states)
		elif assignment:
			target.type = "array"
			target.value = base
			target.key = index
		else:
			target.value = base[index]
	elif index is String or index is StringName:
		if assignment:
			target.type = "property"
			target.value = base
			target.key = index
		else:
			target.value = _resolve_thing_property(base, index, access, &"index")
	else:
		access.deny(&"index", type_string(typeof(base)))


func _assign(lhs: Dictionary, operator: String, rhs: Variant, access: DMDialogueAccess) -> Variant:
	var value: Variant = rhs
	if lhs.type == &"variable" or (lhs.type == &"property" and access.is_namespace(lhs.value)):
		var name: String = lhs.value if lhs.type == &"variable" else lhs.value.name + "." + lhs.key
		if not access.can_write(name):
			return null
		if operator != "=":
			var before: int = access.denials
			var current: Variant = _get_state_value(name, access)
			if access.denials != before:
				return null
			value = _apply_operation(operator, current, rhs)
		_set_state_value(name, value, access)
		return value

	if not lhs.type in [&"property", &"dictionary", &"array"]:
		if access.sandbox != null:
			return access.deny(&"property_set", "")
		show_error_for_missing_state_value(DMConstants.translate(&"runtime.left_hand_size_cannot_be_assigned_to"), access.states)
		return null

	var base: Variant = lhs.value
	var key: Variant = lhs.key
	if base == null or not access.permits(base, access.stringify(key), &"property_set"):
		return null
	if base is Dictionary or base is Array or lhs.type == &"array":
		if operator != "=":
			value = _apply_operation(operator, base.get(key) if base is Dictionary else base[key], rhs)
		access.write_index(base, key, value)
	elif base is Object and is_instance_valid(base):
		if operator != "=":
			if not access.permits(base, key, &"property"):
				return null
			value = _apply_operation(operator, _get_thing_property(base, key), rhs)
		_set_thing_property(base, key, value)
	return value


# Collapse any expressions
func _resolve(tokens: Array, access: DMDialogueAccess) -> Variant:
	if tokens.is_empty():
		return access.deny(&"expression", "empty")
	if access.sandbox != null and tokens.size() >= 1000:
		return access.deny(&"limit", "expression")
	var before: int = access.denials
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

		var left_value: Variant = await _resolve(left_tokens, access)
		if access.denials != before:
			return null

		if operator == "and" and not left_value:
			return false
		if operator == "or" and left_value:
			return true

		var right_value: Variant = await _resolve(right_tokens, access)
		if access.denials != before:
			return null
		return _apply_operation(operator, left_value, right_value)

	var i: int = 0
	var limit: int = 0

	# Handle groups first
	for token: Dictionary in tokens:
		if token.type == DMConstants.TOKEN_GROUP:
			token.type = DMConstants.TOKEN_VALUE
			token.value = await _resolve(token.value, access)
			if access.denials != before:
				return null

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
			var args: Array = await _resolve_each(token.value, access)
			if access.denials != before:
				return null
			if i >= 2 and tokens[i - 1].type == DMConstants.TOKEN_DOT:
				var caller: Dictionary = tokens[i - 2]
				caller.type = DMConstants.TOKEN_VALUE
				caller.value = await _resolve_thing_method(caller.value, token.function, args, access)
				tokens.remove_at(i)
				tokens.remove_at(i - 1)
				i -= 2
			else:
				token.type = DMConstants.TOKEN_VALUE
				token.value = await _resolve_function(token.function, args, access)

		elif token.type in [DMConstants.TOKEN_DICTIONARY_REFERENCE, DMConstants.TOKEN_DICTIONARY_NESTED_REFERENCE]:
			var base: Variant
			var target: Dictionary = token
			if token.type == DMConstants.TOKEN_DICTIONARY_NESTED_REFERENCE:
				target = tokens[i - 1]
				base = target.value
				tokens.remove_at(i)
				i -= 1
			elif i >= 2 and tokens[i - 1].type == DMConstants.TOKEN_DOT:
				base = _resolve_thing_property(tokens[i - 2].value, token.variable, access, &"index")
				tokens.remove_at(i - 1)
				tokens.remove_at(i - 2)
				i -= 2
			else:
				base = _get_state_value(token.variable, access)
			if access.denials != before:
				return null
			var index: Variant = await _resolve(token.value, access)
			if access.denials != before:
				return null
			var assignment: bool = i + 1 < tokens.size() and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT
			_resolve_index(target, base, index, assignment, access)

		elif token.type == DMConstants.TOKEN_ARRAY:
			token.type = DMConstants.TOKEN_VALUE
			token.value = await _resolve_each(token.value, access)

		elif token.type == DMConstants.TOKEN_DICTIONARY:
			token.type = DMConstants.TOKEN_VALUE
			var dictionary: Dictionary = {}
			for key: Variant in token.value.keys():
				var resolved_key: Variant = await _resolve([key], access)
				if access.denials != before:
					return null
				if not access.valid_key(resolved_key):
					return null
				var preresolved_value: Variant = token.value.get(key)
				if typeof(preresolved_value) != TYPE_ARRAY:
					preresolved_value = [preresolved_value]
				var resolved_value: Variant = await _resolve(preresolved_value, access)
				if access.denials != before:
					return null
				dictionary[resolved_key] = resolved_value
			token.value = dictionary

		elif token.type == DMConstants.TOKEN_VARIABLE or token.type == DMConstants.TOKEN_NUMBER:
			if str(token.value) == "null":
				token.type = DMConstants.TOKEN_VALUE
				token.value = null
			elif i >= 2 and tokens[i - 1].type == DMConstants.TOKEN_DOT:
				var caller: Dictionary = tokens[i - 2]
				if i + 1 < tokens.size() and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
					caller.type = "property"
					caller.key = token.value
				else:
					caller.type = DMConstants.TOKEN_VALUE
					caller.value = _resolve_thing_property(caller.value, token.value, access)
				tokens.remove_at(i)
				tokens.remove_at(i - 1)
				i -= 2
			elif tokens.size() > i + 1 and tokens[i + 1].type == DMConstants.TOKEN_ASSIGNMENT:
				# It's a normal variable but we will be assigning to it so don't resolve
				# it until everything after it has been resolved
				token.type = "variable"
			else:
				if token.type == DMConstants.TOKEN_VARIABLE:
					token.value = _get_state_value(str(token.value), access)
				token.type = DMConstants.TOKEN_VALUE

		if access.denials != before:
			return null
		# A namespace is an intermediate name, never a value in its own right.
		if tokens[i].type == DMConstants.TOKEN_VALUE and access.is_namespace(tokens[i].value):
			if i + 1 >= tokens.size() or not tokens[i + 1].type in [DMConstants.TOKEN_DOT, DMConstants.TOKEN_NULL_COALESCE, DMConstants.TOKEN_DICTIONARY_NESTED_REFERENCE]:
				return access.deny(&"value", tokens[i].value.name)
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
			token.value = _assign(tokens[i - 1], token.value, tokens[i + 1].value, access)
			if access.denials != before:
				return null
			token.type = DMConstants.TOKEN_VALUE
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
	if not thing is Object or not is_instance_valid(thing):
		return false

	if method in [&"call", &"call_deferred"]:
		return not args.is_empty() and (args[0] is String or args[0] is StringName) and thing.has_method(args[0])

	if method == &"emit_signal":
		return not args.is_empty() and (args[0] is String or args[0] is StringName) and thing.has_signal(args[0])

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


func _resolve_thing_method(thing: Variant, method: String, args: Array, access: DMDialogueAccess) -> Variant:
	if thing == null:
		return null
	if access.is_namespace(thing):
		return await access.invoke(thing.name + "." + method, args)
	if not access.permits(thing, method, &"method", args):
		return null

	if DMBuiltins.is_supported(thing):
		if thing is Callable and method in ["call", "callv", "call_deferred"] and not thing.is_valid():
			return null
		var result: Variant = await DMBuiltins.resolve_method(thing, method, args)
		if DMBuiltins.has_resolve_method_failed():
			return access.deny(&"method", method)
		return result

	if not _thing_has_method(thing, method, args):
		show_error_for_missing_state_value(DMConstants.translate(&"runtime.method_not_callable").format({
			method = method, object = type_string(typeof(thing))
		}), access.states)
		return null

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
			var result: Variant = await thing.callv(method, args)
			return access.visible_members(thing, method, result)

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


func _resolve_thing_property(thing: Variant, property: String, access: DMDialogueAccess, kind: StringName = &"property") -> Variant:
	if thing == null:
		return null
	if access.is_namespace(thing):
		return access.read(thing.name + "." + property)
	if thing is Dictionary:
		return DMBuiltins.resolve_property(thing, property)
	if not access.permits(thing, property, kind):
		return null
	if DMBuiltins.is_supported(thing):
		return DMBuiltins.resolve_property(thing, property)
	if thing is Object and is_instance_valid(thing):
		return _get_thing_property(thing, property)
	return null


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

## Access decisions for one request, including any awaited or inline mutations.
## Never installed as a singleton and never added to the dialogue's state.
class_name DMDialogueAccess extends RefCounted


class StepBudget:
	var remaining: int

	func _init(steps: int) -> void:
		remaining = steps


var root: DialogueResource
var sandbox: DialogueSandbox
var states: Array = []
var internal: Dictionary = {}
var using_states: PackedStringArray = []
var denials: int = 0

var _supplied_count: int
var _inputs: Dictionary = {}
var _invalid_inputs: Dictionary = {}
var _budget: StepBudget
var _loader: Callable
var _filter: Callable
var _error: Callable


func _init(policy: DialogueSandbox, loader: Callable = Callable(), member_filter: Callable = Callable(), report: Callable = Callable(), budget: StepBudget = null) -> void:
	sandbox = policy
	if sandbox != null:
		_budget = budget if budget != null else StepBudget.new(sandbox.max_steps)
	else:
		_loader = loader
		_filter = member_filter
		_error = report


func start(resource: DialogueResource, supplied: Array) -> void:
	root = resource
	if sandbox == null:
		states.assign(supplied)
		_supplied_count = supplied.size()
		return

	if resource != null:
		_select_namespaces(resource.using_states)
	# Input values are selected from dictionaries only, in the usual state order.
	for key: String in sandbox._inputs:
		for state: Variant in supplied:
			if state is Dictionary and state.has(key):
				if DialogueSandbox._is_data(state[key]):
					_inputs[key] = DialogueSandbox._copy(state[key], true)
				else:
					_invalid_inputs[key] = true
				break
	if not _inputs.is_empty():
		_inputs.make_read_only()
		states.append(_inputs)


# A refresh adds its own using/self entries. Pass only the caller's original
# state, or the data snapshot that was admitted for a sandboxed line.
func refresh_states() -> Array:
	return states if sandbox != null else states.slice(states.size() - _supplied_count)


# An imported line can use different shorthand names from its caller. The
# original environment and transition budget follow it across the entire stack.
func for_resource(resource: DialogueResource) -> DMDialogueAccess:
	if sandbox == null or resource.using_states == using_states:
		return self
	var scoped: DMDialogueAccess = fork()
	scoped._select_namespaces(resource.using_states)
	return scoped


func _select_namespaces(names: PackedStringArray) -> void:
	using_states = names
	for key: String in names:
		if not sandbox._namespaces.has(key):
			deny(&"using", key)


# A pending mutation can resume after another expression has been rejected.
# Give it its own error state so it cannot cancel an unrelated expression.
func fork() -> DMDialogueAccess:
	if sandbox == null:
		return self
	var scoped: DMDialogueAccess = DMDialogueAccess.new(sandbox, _loader, _filter, _error, _budget)
	scoped.root = root
	scoped._inputs = _inputs
	scoped._invalid_inputs = _invalid_inputs
	scoped.states = states
	scoped.using_states = using_states
	return scoped


func step() -> bool:
	if sandbox == null:
		return true
	_budget.remaining -= 1
	if _budget.remaining < 0:
		deny(&"limit", "max_steps")
		return false
	return true


func deny(operation: StringName, name: String) -> Variant:
	if sandbox != null:
		denials += 1
		sandbox.denied.emit(operation, name)
	return null


# Only the selected namespace's own grants participate in a using directive.
func _qualify(key: String) -> String:
	if "." in key:
		return key
	for i: int in range(using_states.size() - 1, -1, -1):
		var qualified: String = using_states[i] + "." + key
		if sandbox._has_binding(qualified):
			return qualified
	return key


func is_namespace(value: Variant) -> bool:
	return sandbox != null and value is DialogueSandbox.Namespace


func valid_key(key: Variant) -> bool:
	if sandbox == null or DialogueSandbox._is_key(key):
		return true
	deny(&"index", "Dictionary")
	return false


func read(key: String) -> Variant:
	key = _qualify(key)
	if sandbox._namespaces.has(key):
		return sandbox._namespaces[key]
	if _invalid_inputs.has(key):
		return deny(&"value", key)
	if _inputs.has(key):
		return _inputs[key]
	if sandbox._values.has(key):
		return sandbox._values[key]
	if sandbox._getters.has(key):
		var getter: Callable = sandbox._getters[key]
		if getter.is_valid():
			return copy_result(getter.call(), key)
	return deny(&"property", key)


func can_write(key: String) -> bool:
	if sandbox == null:
		return true
	key = _qualify(key)
	if sandbox._writable.has(key) or sandbox._setters.has(key):
		return true
	deny(&"property_set", key)
	return false


func write(key: String, value: Variant) -> void:
	key = _qualify(key)
	if not DialogueSandbox._is_data(value):
		deny(&"value", key)
		return
	if sandbox._writable.has(key):
		sandbox._values[key] = DialogueSandbox._copy(value, false)
	else:
		var setter: Callable = sandbox._setters.get(key, Callable())
		if setter.is_valid():
			setter.call(DialogueSandbox._copy(value, false))
		else:
			deny(&"property_set", key)


func write_index(base: Variant, key: Variant, value: Variant) -> void:
	if sandbox != null:
		if not DialogueSandbox._is_data(value):
			deny(&"value", "")
			return
		# A local assignment must not alias a read-only input or create cycles.
		value = DialogueSandbox._copy(value, false)
	base[key] = value


func invoke(key: String, args: Array) -> Variant:
	key = _qualify(key)
	var fn: Callable = sandbox._functions.get(key, Callable())
	if not fn.is_valid() or fn.get_argument_count() != args.size() or not DialogueSandbox._is_data(args):
		return deny(&"method", key)
	var result: Variant = await fn.callv(DialogueSandbox._copy(args, false))
	return copy_result(result, key)


func copy_result(value: Variant, key: String) -> Variant:
	if not DialogueSandbox._is_data(value):
		return deny(&"value", key)
	return DialogueSandbox._copy(value, true)


# Dependencies are resolved by identity. Sandboxed requests never fall back to
# a resource cache, a path search or the project's loader.
func import_dialogue(path: String) -> DialogueResource:
	if sandbox != null:
		if sandbox._dialogues.has(path):
			return sandbox._dialogues[path]
		return deny(&"import", path)
	if not path.begins_with("uid://") and path.get_extension() != "dialogue":
		return null
	return _load_dialogue(path)


static func resource_uid(resource: DialogueResource) -> String:
	if resource.resource_path.is_empty():
		return ""
	var uid: String = ResourceUID.path_to_uid(resource.resource_path)
	return uid.trim_prefix("uid://") if uid.begins_with("uid://") else ""


func uid_of(resource: DialogueResource) -> String:
	if sandbox != null and sandbox._resource_ids.has(resource):
		return sandbox._resource_ids[resource]
	return resource_uid(resource)


func line_id(resource: DialogueResource, id: String) -> String:
	return id if "@" in id else "%s@%s" % [uid_of(resource), id]


func resolve_dialogue(uid: String, current: DialogueResource) -> DialogueResource:
	if current != null and uid_of(current) == uid:
		return current
	if root != null and uid_of(root) == uid:
		return root
	if sandbox != null:
		if sandbox._ids.has(uid):
			return sandbox._ids[uid]
		return deny(&"goto", uid)
	return _load_dialogue("uid://" + uid)


func _load_dialogue(path: String) -> DialogueResource:
	if not _loader.is_valid():
		return null
	var result: Variant = _loader.call(path)
	return result if result is DialogueResource else null


func load_value(key: Variant) -> Variant:
	if not (key is String or key is StringName):
		return deny(&"load", "")
	if sandbox != null:
		if sandbox._data.has(key):
			return sandbox._data[key]
		return deny(&"load", key)
	return _loader.call(key) if _loader.is_valid() else null


# Only the host UI can request assets. No Resource is returned to the DSL.
func tag_resource(key: String) -> Resource:
	if sandbox != null:
		if sandbox._assets.has(key):
			return sandbox._assets[key]
		return deny(&"asset", key)
	var asset: Variant = load_value(key)
	return asset if asset is Resource else null


# Preserve simple formatting while displaying other tags literally. This runs
# after interpolation and translation, immediately before a rich text sink.
const FORMATTING: Array[String] = [
	"b", "/b", "i", "/i", "u", "/u", "s", "/s", "code", "/code",
	"center", "/center", "left", "/left", "right", "/right", "fill", "/fill",
	"lb", "rb", "br", "/color"
]


func format_bbcode(text: String) -> String:
	if sandbox == null or not "[" in text:
		return text
	var parts: PackedStringArray = text.split("[")
	for i: int in range(1, parts.size()):
		var tag: String = parts[i].get_slice("]", 0)
		var allowed: bool = tag in FORMATTING or (tag.begins_with("color=") and tag.substr(6).is_valid_html_color())
		parts[i] = ("[" if allowed and "]" in parts[i] else "[lb]") + parts[i]
	return "".join(parts)


# Built-in operations available on data. No callback-taking methods, implicit
# dispatch to an Object or dynamically selected code.
const DATA_METHODS: Dictionary = {
	TYPE_STRING: ["length", "is_empty", "contains", "begins_with", "ends_with", "find", "substr",
		"to_lower", "to_upper", "to_int", "to_float", "strip_edges", "replace", "format", "join"],
	TYPE_STRING_NAME: ["length", "is_empty", "contains", "begins_with", "ends_with"],
	TYPE_DICTIONARY: ["size", "is_empty", "has", "get", "keys", "values"],
	TYPE_ARRAY: ["size", "is_empty", "has", "find", "count", "front", "back"],
	TYPE_VECTOR2: ["length", "normalized", "distance_to", "dot", "from_angle"],
	TYPE_VECTOR3: ["length", "normalized", "distance_to", "dot", "cross"],
	TYPE_VECTOR4: ["length", "normalized", "distance_to", "dot"],
	TYPE_QUATERNION: ["from_euler", "normalized", "length", "dot"],
	TYPE_COLOR: ["from_hsv", "from_ok_hsl", "from_rgbe9995", "from_string", "to_html", "lerp"]
}


# Only the constructors implemented directly by the resolver need an argument
# check here. Other built-in methods use Godot's checked Expression.execute().
func accepts_arguments(name: String, args: Array) -> bool:
	if sandbox == null:
		return true
	var count: int = args.size()
	match name:
		"Vector2", "Vector2i":
			return count == 2 and _all_numbers(args)
		"Vector3", "Vector3i":
			return count == 3 and _all_numbers(args)
		"Vector4", "Vector4i", "Quaternion":
			return count == 4 and _all_numbers(args)
		"Color":
			match count:
				0:
					return true
				1:
					return args[0] is Color or args[0] is String or args[0] is int
				2:
					return (args[0] is Color or args[0] is String) and (args[1] is int or args[1] is float)
				_:
					return count in [3, 4] and _all_numbers(args)
		"roll_dice", "RollDice":
			return count == 1 and args[0] is int and args[0] > 0
		"str", "load", "Load":
			return count == 1
	return true


static func _all_numbers(args: Array) -> bool:
	for arg: Variant in args:
		if not (arg is float or arg is int):
			return false
	return true


func _accepts_data_method(base: Variant, method: StringName, args: Array) -> bool:
	if not method in DATA_METHODS.get(typeof(base), []) or not DialogueSandbox._is_data(args):
		return false
	match method:
		&"front", &"back":
			return not base.is_empty()
		&"from_angle":
			return args.size() == 1 and _all_numbers(args)
		&"from_hsv", &"from_ok_hsl":
			return args.size() in [3, 4] and _all_numbers(args)
		&"from_rgbe9995":
			return args.size() == 1 and args[0] is int
		&"from_string":
			return args.size() == 2 and args[0] is String and args[1] is Color
		&"from_euler":
			return args.size() == 1 and args[0] is Vector3
	return true


func permits(base: Variant, member: StringName, kind: StringName, args: Array = []) -> bool:
	if sandbox == null:
		if _filter == allow_all:
			return true
		var message: String = DMMemberFilter.check(_filter, base, member, kind, args)
		if message.is_empty():
			return true
		_error.call(message, states)
		return false

	# Namespaces are resolved separately against their exact registered name.
	match kind:
		&"method":
			if _accepts_data_method(base, member, args):
				return true
		&"property", &"index":
			if base is String or base is Array:
				if member in [&"Length", &"Count", &"IsEmpty"]:
					return true
			elif base is Quaternion:
				if member in [&"x", &"y", &"z", &"w"]:
					return true
			elif base is Vector2 or base is Vector3 or base is Vector4 or base is Color:
				return true
		&"property_set":
			if (base is Array or base is Dictionary) and not base.is_read_only():
				return true
	deny(kind, member)
	return false


func visible_members(receiver: Object, method: String, result: Variant) -> Variant:
	if _filter == allow_all:
		return result
	return DMMemberFilter.visible_members(_filter, receiver, method, result)


static func allow_all(_base: Variant, _member: StringName, _kind: StringName) -> String:
	return ""


func stringify(value: Variant, dialogue: bool = false) -> String:
	if sandbox != null:
		if not DialogueSandbox._is_data(value):
			deny(&"conversion", "str")
			return str(null)
	elif dialogue and value is Object and is_instance_valid(value) and value.has_method(&"_to_dialogue_string"):
		if not permits(value, &"_to_dialogue_string", &"method"):
			return str(null)
		value = value._to_dialogue_string()
	if sandbox == null and _filter != allow_all and not DMMemberFilter.can_stringify(_filter, value):
		return str(null)
	return str(value)

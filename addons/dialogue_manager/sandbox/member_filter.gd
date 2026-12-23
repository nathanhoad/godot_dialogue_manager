## Compatibility adapter for projects using validate_member_access.
## This hook customizes member dispatch in trusted dialogue. Explicit sandboxes
## keep live Objects and Callables outside the expression evaluator.
class_name DMMemberFilter extends RefCounted


static func _validate(filter: Callable, receiver: Variant, name: StringName, kind: StringName) -> String:
	if filter.is_valid():
		var message: Variant = filter.call(receiver, name, kind)
		if message is String:
			return message
	return "Invalid dialogue member filter."


# A named dispatch must authorize both the API call and its effective target.
static func check(filter: Callable, receiver: Variant, name: StringName, kind: StringName, args: Array, depth: int = 0) -> String:
	if depth > 16:
		return "Too many levels of indirect dispatch."
	var error: String = _validate(filter, receiver, name, kind)
	if not error.is_empty() or kind != &"method":
		return error

	if receiver is Callable and name in [&"call", &"callv", &"call_deferred"]:
		var callback: Callable = receiver
		if not callback.is_valid():
			return "Invalid dialogue callback."
		var target: Object = callback.get_object()
		if target == null:
			return ""
		var actual: Array = args[0] if name == &"callv" and not args.is_empty() and args[0] is Array else args
		actual = actual.slice(0, maxi(0, actual.size() - callback.get_unbound_arguments_count()))
		return check(filter, target, callback.get_method(), kind, actual + callback.get_bound_arguments(), depth + 1)

	if receiver is String and name in [&"format", &"join"]:
		if not can_stringify(filter, args):
			return "String conversion denied."
	if not receiver is Object or args.is_empty():
		return ""
	if not (args[0] is String or args[0] is StringName or args[0] is NodePath):
		return ""

	var key: String = str(args[0])
	match name:
		&"call", &"call_deferred", &"call_thread_safe", &"propagate_call":
			return check(filter, receiver, key, &"method", args.slice(1), depth + 1)
		&"callv":
			return check(filter, receiver, key, &"method", args[1] if args.size() > 1 and args[1] is Array else [], depth + 1)
		&"get", &"get_meta", &"has_meta", &"has_signal", &"get_signal_connection_list", &"emit_signal":
			return _validate(filter, receiver, key, &"property")
		&"set", &"set_meta", &"set_deferred", &"set_thread_safe":
			return _validate(filter, receiver, key, &"property_set")
		&"has_method":
			return _validate(filter, receiver, key, &"method")
		&"get_indexed", &"set_indexed":
			for part: String in key.split(":"):
				error = _validate(filter, receiver, part, &"index" if name == &"get_indexed" else &"property_set")
				if not error.is_empty():
					return error
	return ""


# Only return descriptors whose members were also accepted by the host.
static func visible_members(filter: Callable, receiver: Object, method: String, result: Variant) -> Variant:
	if not result is Array or not method in ["get_meta_list", "get_property_list", "get_method_list", "get_signal_list"]:
		return result
	var kind: StringName = &"method" if method == "get_method_list" else &"property"
	return result.filter(func(entry: Variant) -> bool:
		var key: StringName = entry.name if entry is Dictionary else entry
		return _validate(filter, receiver, key, kind).is_empty()
	)


static func can_stringify(filter: Callable, value: Variant, depth: int = 0) -> bool:
	if depth > 32:
		return false
	if value is Object:
		return is_instance_valid(value) and _validate(filter, value, &"_to_string", &"method").is_empty()
	if value is Array or value is Dictionary:
		for item: Variant in value:
			if not can_stringify(filter, item, depth + 1):
				return false
			if value is Dictionary and not can_stringify(filter, value[item], depth + 1):
				return false
	return true

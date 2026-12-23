## Explicit grants for dialogue execution. A fresh environment has no game bindings.
## The host owns the callbacks. Dialogue sees their names and data results only.
class_name DialogueSandbox extends RefCounted


## Emitted for a rejected operation. Values and receivers are never formatted here.
signal denied(operation: StringName, member: String)

## Bound the number of line transitions made while finding one printable line.
var max_steps: int = 128

# A namespace carries only the prefix of the exported names.
class Namespace extends RefCounted:
	var name: String

	func _init(key: String) -> void:
		name = key


var _namespaces: Dictionary = {}
var _values: Dictionary = {}
var _writable: Dictionary = {}
var _inputs: Dictionary = {}
var _getters: Dictionary = {}
var _setters: Dictionary = {}
var _functions: Dictionary = {}
var _data: Dictionary = {}
var _assets: Dictionary = {}
var _dialogues: Dictionary = {}
var _ids: Dictionary = {}
var _resource_ids: Dictionary = {}


## Export a data snapshot. Writable values are local to this environment.
func allow_value(key: String, value: Variant, writable: bool = false) -> DialogueSandbox:
	if not _is_data(value) or not _declare(key):
		return _reject_grant(key)
	_values[key] = _copy(value, not writable)
	if writable:
		_writable[key] = true
	return self


## Accept only this top-level key from the caller's extra state dictionaries.
func allow_input(key: String) -> DialogueSandbox:
	if "." in key or not _declare(key):
		return _reject_grant(key)
	_inputs[key] = true
	return self


## Export a synchronous getter and, optionally, a setter. A dotted name creates
## a namespace, e.g. "player.health". No other members of the owner are visible.
func allow_property(key: String, getter: Callable, setter: Callable = Callable()) -> DialogueSandbox:
	if not getter.is_valid() or getter.get_argument_count() != 0:
		return _reject_grant(key)
	if not setter.is_null() and (not setter.is_valid() or setter.get_argument_count() != 1):
		return _reject_grant(key)
	if not _declare(key):
		return _reject_grant(key)
	_getters[key] = getter
	if setter.is_valid():
		_setters[key] = setter
	return self


## Export one function, optionally asynchronous. The Callable itself stays private.
func allow_function(key: String, handler: Callable) -> DialogueSandbox:
	if not handler.is_valid() or not _declare(key):
		return _reject_grant(key)
	_functions[key] = handler
	return self


## Register an exact name for an import, a data lookup or a host-side tag asset.
## A Resource can only be resolved by the host, never by the expression evaluator.
func allow_dependency(key: String, value: Variant) -> DialogueSandbox:
	if key.is_empty() or _data.has(key) or _dialogues.has(key) or _assets.has(key):
		return _reject_grant(key)
	if value is DialogueResource:
		# Keep identities in the environment. The resource itself is just content.
		var uid: String = DMDialogueAccess.resource_uid(value)
		if uid.is_empty():
			uid = "~" + key.uri_encode()
		if _ids.has(uid) or _resource_ids.has(value):
			return _reject_grant(key)
		_dialogues[key] = value
		_ids[uid] = value
		_resource_ids[value] = uid
	elif value is Resource:
		_assets[key] = value
	elif _is_data(value):
		_data[key] = _copy(value, true)
	else:
		return _reject_grant(key)
	return self


func _declare(key: String) -> bool:
	var parts: PackedStringArray = key.split(".")
	if parts.size() > 2 or _has_binding(key) or _namespaces.has(key):
		return false
	for part: String in parts:
		if part.is_empty() or not part.is_valid_unicode_identifier():
			return false
	if parts.size() == 2:
		if _has_binding(parts[0]):
			return false
		if not _namespaces.has(parts[0]):
			_namespaces[parts[0]] = Namespace.new(parts[0])
	return true


func _has_binding(key: String) -> bool:
	return _values.has(key) or _inputs.has(key) or _getters.has(key) or _functions.has(key)


func _reject_grant(key: String) -> DialogueSandbox:
	denied.emit(&"grant", key)
	return self


static func _is_key(key: Variant) -> bool:
	return typeof(key) in [TYPE_STRING, TYPE_STRING_NAME, TYPE_INT, TYPE_FLOAT, TYPE_BOOL]


# Check each key and value before copying. Nested objects, callbacks,
# signals and RIDs are rejected at any depth.
static func _is_data(value: Variant, depth: int = 0) -> bool:
	if depth > 32:
		return false
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME, \
		TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_COLOR, TYPE_QUATERNION:
			return true
		TYPE_ARRAY:
			for element: Variant in value:
				if not _is_data(element, depth + 1):
					return false
			return true
		TYPE_DICTIONARY:
			for key: Variant in value:
				if not _is_key(key) or not _is_data(value[key], depth + 1):
					return false
			return true
	return false


# Rebuild containers so typed array/dictionary metadata and mutable child
# references never cross the boundary.
static func _copy(value: Variant, read_only: bool) -> Variant:
	if value is Dictionary:
		var copy: Dictionary = {}
		for key: Variant in value:
			copy[key] = _copy(value[key], read_only)
		if read_only:
			copy.make_read_only()
		return copy
	if value is Array:
		var copy: Array = []
		for item: Variant in value:
			copy.append(_copy(item, read_only))
		if read_only:
			copy.make_read_only()
		return copy
	return value

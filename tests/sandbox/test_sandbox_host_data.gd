extends AbstractTest
## Host-side GDScript checks converted from docs/sandbox/host.gd.
## No dialogue is compiled here; these document reference and container behavior
## used to justify passing only plain values to dialogue.


class Speaker extends RefCounted:
	signal renamed

	var label: String = "Ada"

	func caption(_icon: Resource) -> String:
		return label

	func reader() -> Callable:
		return func() -> String: return label

	static func greeting() -> String:
		return "Hello"


func _matches_story_fields(state: Dictionary) -> bool:
	if state.size() != 1 or not state.get("cast") is Array:
		return false
	for row: Variant in state.cast:
		if not row is Dictionary or row.size() != 1 or not row.get("name") is String:
			return false
	return true


func test_callable_receiver_survives_bind_and_unbind() -> void:
	var speaker: Speaker = Speaker.new()
	var icon: Resource = Resource.new()
	var method: Callable = speaker.caption
	var bound: Callable = method.bind(icon)
	var adapted: Callable = bound.unbind(1)
	var id: int = speaker.get_instance_id()

	assert(method.get_object_id() == id, "Method callable should keep its receiver.")
	assert(bound.get_object_id() == id, "bind() should preserve the receiver.")
	assert(adapted.get_object_id() == id, "unbind() should preserve the receiver.")
	assert(bound.get_bound_arguments() == [icon], "bind() should keep the bound resource.")
	assert(adapted.get_bound_arguments() == [icon], "unbind(1) should still keep the bound resource.")


func test_static_signal_and_lambda_receivers() -> void:
	var speaker: Speaker = Speaker.new()
	var reader: Callable = speaker.reader()
	var greeting: Callable = Speaker.greeting

	assert(greeting.get_object_id() == speaker.get_script().get_instance_id(), "Static method callable should belong to the script.")
	assert(speaker.renamed.get_object_id() == speaker.get_instance_id(), "Signal should belong to its emitter.")
	assert(reader.call() == "Ada", "Lambda should read the current label.")
	speaker.label = "Lin"
	assert(reader.call() == "Lin", "Lambda should observe label changes.")


func test_deep_copy_isolates_text_but_shares_resources_and_callbacks() -> void:
	var speaker: Speaker = Speaker.new()
	var icon: Resource = Resource.new()
	var callback: Callable = speaker.caption.bind(icon)
	speaker.label = "Lin"
	var original: Dictionary = {"cast": [{"icon": icon, "caption": callback, "name": speaker.label}]}
	var copy: Dictionary = original.duplicate(true)

	assert(not is_same(original.cast[0], copy.cast[0]), "Deep copy should create independent nested dictionaries.")
	assert(is_same(copy.cast[0].icon, icon), "Deep copy should still share resources.")
	assert(copy.cast[0].caption.get_object_id() == speaker.get_instance_id(), "Deep copy should keep the callback receiver.")

	copy.make_read_only()
	assert(copy.is_read_only(), "Outer dictionary should be read-only.")
	assert(not copy.cast.is_read_only() and not copy.cast[0].is_read_only(), "make_read_only() should only affect the outer dictionary.")

	speaker.label = "Mo"
	assert(copy.cast[0].name == "Lin", "Copied text should stay as the earlier snapshot.")
	assert(copy.cast[0].caption.call() == "Mo", "Copied callback should observe current state.")


func test_story_field_validation_rejects_non_data_states() -> void:
	var speaker: Speaker = Speaker.new()
	var icon: Resource = Resource.new()
	var method: Callable = speaker.caption
	var bound: Callable = method.bind(icon)
	var original: Dictionary = {"cast": [{"icon": icon, "caption": bound, "name": speaker.label}]}
	var copy: Dictionary = original.duplicate(true)
	copy.make_read_only()

	assert(not _matches_story_fields(original), "Mixed original state should be rejected.")
	assert(not _matches_story_fields(copy), "Mixed read-only copy should be rejected.")
	assert(not _matches_story_fields({"cast": [{"name": bound}]}), "Callback in a text field should be rejected.")
	assert(not _matches_story_fields({"cast": [{"name": speaker.renamed}]}), "Signal in a text field should be rejected.")
	assert(not _matches_story_fields({"cast": [{"name": speaker.get_script()}]}), "Script in a text field should be rejected.")
	assert(not _matches_story_fields({"cast": [{"name": "Ada", "icon": icon}]}), "Unexpected fields should be rejected.")

	var story: Dictionary = {"cast": [{"name": speaker.label}]}
	assert(_matches_story_fields(story), "Selected text fields should be accepted.")
	speaker.label = "Kit"
	assert(story.cast[0].name == "Ada", "Selected text snapshot should remain independent.")

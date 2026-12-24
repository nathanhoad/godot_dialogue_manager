extends AbstractTest


class Shop extends RefCounted:
	const GREETING: String = "Welcome"

	@warning_ignore("unused_signal")
	signal restocked()

	var coins: int = 5
	var stock: Array = ["apple", "pear"]
	var owner: Node = Node.new()
	var _secret: String = "hidden"

	func has_item(item: String) -> bool:
		return stock.has(item)

	func buy(item: String) -> void:
		stock.erase(item)
		coins += 1

	func get_owner() -> Node:
		return owner

	func get_callback() -> Callable:
		return buy

	func _hidden() -> String:
		return _secret


var shop: Shop
var outsider: Dictionary
var sandbox_states: Variant


func _before_each() -> void:
	shop = Shop.new()
	outsider = { coins = 99, items = [1, 2, 3] }
	DialogueManager.ignore_missing_state_values = true
	sandbox_states = [shop]


func _after_each() -> void:
	DialogueManager.ignore_missing_state_values = false
	shop.owner.free()


func _get_text(text: String, extra_game_states: Array = []) -> String:
	var resource: DialogueResource = DialogueManager.create_resource_from_text("~ start\n%s\n=> END" % text, sandbox_states)
	var line: DialogueLine = await resource.get_next_dialogue_line("start", extra_game_states)
	return line.text if line != null else "<no line>"


func test_has_no_sandbox_by_default() -> void:
	sandbox_states = null
	var text: String = await _get_text("
$> items.clear()
Nathan: {{coins}} {{StateForTests.name}}
", [outsider])

	assert(text == "99 StateForTests", "Dialogue should use game states as normal.")
	assert(outsider.items.is_empty(), "Dialogue should be able to mutate game states as normal.")


func test_can_use_script_members_of_sandbox_states() -> void:
	var text: String = await _get_text("
$> buy(\"apple\")
$> coins += 1
Nathan: {{GREETING}} {{coins}} {{has_item(\"apple\")}} {{has_item(\"pear\")}}
")

	assert(text == "Welcome 7 false true", "Dialogue should be able to use the listed state.")
	assert(shop.coins == 7, "Dialogue should be able to set a public property.")


func test_can_use_dictionary_sandbox_states() -> void:
	var bag: Dictionary = { gold = 1 }
	sandbox_states = [bag]
	var text: String = await _get_text("
$> gold += 1
Nathan: {{gold}}
")

	assert(text == "2" and bag.gold == 2, "Dialogue should be able to use the keys of a listed dictionary.")


func test_cannot_see_other_states() -> void:
	var text: String = await _get_text("
$> coins = 0
Nathan: {{some_property}} {{StateForTests}} {{Engine}} {{SomeClass}} {{self}} {{get_tree()}}
", [outsider])

	assert(text == "<null> <null> <null> <null> <null> <null>", "Dialogue should not see anything outside of the sandbox.")
	assert(outsider.coins == 99 and shop.coins == 0, "Extra game states should be ignored.")


func test_cannot_use_inherited_or_private_members() -> void:
	var text: String = await _get_text("
$> free()
$> call(\"buy\", \"apple\")
$> set(\"coins\", 0)
$> restocked.emit()
Nathan: {{_secret}} {{_hidden()}} {{get_script()}} {{get_instance_id()}} {{restocked}} {{buy}} {{get(\"_secret\")}}
")

	assert(text == "<null> <null> <null> <null> <null> <null> <null>", "Dialogue should only see public script members.")
	assert(is_instance_valid(shop) and shop.coins == 5 and shop.stock.size() == 2, "Inherited methods should not be callable.")


func test_cannot_reach_objects_or_callables_through_values() -> void:
	var text: String = await _get_text("
$> owner.free()
$> get_owner().free()
$> get_callback().call(\"apple\")
Nathan: {{owner}} {{get_owner()}} {{get_callback()}} {{Callable(owner, \"free\")}}
")

	assert(text == "<null> <null> <null> <null>", "Objects and callables from outside of the sandbox should be removed.")
	assert(is_instance_valid(shop.owner) and shop.stock.size() == 2, "Outside objects should not be reachable.")


func test_listed_states_can_be_reached_through_values() -> void:
	var other: Shop = Shop.new()
	other.coins = 3
	var states: Dictionary = { other = other }
	sandbox_states = [shop, states, other]
	var text: String = await _get_text("Nathan: {{other.coins}}")
	other.owner.free()

	assert(text == "3", "A value that is itself a listed state should be usable.")


func test_arrays_and_dictionaries_are_copies() -> void:
	var text: String = await _get_text("
$> stock.clear()
$> stock.append(\"plum\")
$> stock[0] = \"plum\"\nNathan: {{stock.size()}} {{stock[0]}}
")

	assert(text == "2 apple", "Dialogue should be able to read arrays.")
	assert(shop.stock == ["apple", "pear"], "Dialogue should not be able to change the original array.")


func test_cannot_load() -> void:
	var paths: Array = []

	var original_loader: Callable = DialogueManager.load_from_within_dialogue
	DialogueManager.load_from_within_dialogue = func(path: String) -> Resource:
		paths.append(path)
		return null

	var text: String = await _get_text("Nathan: {{load(\"res://tests/some_class.gd\")}} {{Load(\"res://tests/some_class.gd\")}}")
	DialogueManager.load_from_within_dialogue = original_loader

	assert(text == "<null> <null>" and paths.is_empty(), "Dialogue should not be able to load anything.")


func test_cannot_jump_to_other_resources() -> void:
	var uid: String = ResourceUID.path_to_uid("res://tests/snippets.dialogue").replace("uid://", "")
	var bag: Dictionary = { target = uid + "@0" }
	sandbox_states = [bag]
	var text: String = await _get_text("=> {{target}}")

	assert(text == "<no line>", "Dialogue should not be able to jump into another resource.")


func test_only_applies_to_resources_given_sandbox_states() -> void:
	var sandboxed: DialogueResource = DialogueManager.create_resource_from_text("~ start\nNathan: {{coins}}", [shop])
	var unsandboxed: DialogueResource = create_resource("~ start\nNathan: {{coins}}")
	var sandboxed_line: DialogueLine = await sandboxed.get_next_dialogue_line("start", [outsider])
	var unsandboxed_line: DialogueLine = await unsandboxed.get_next_dialogue_line("start", [outsider])

	assert(sandboxed.is_sandboxed and not unsandboxed.is_sandboxed, "Only resources given sandbox states should be sandboxed.")
	assert(sandboxed_line.text == "5" and unsandboxed_line.text == "99", "Each resource should use its own states.")


func test_duplicated_sandboxed_resource_has_no_states() -> void:
	var resource: DialogueResource = DialogueManager.create_resource_from_text("~ start\nset coins = 0\nNathan: {{coins}}", [shop]).duplicate()
	var line: DialogueLine = await resource.get_next_dialogue_line("start", [outsider])

	assert(resource.is_sandboxed and resource.sandbox_states.is_empty(), "The states should not be copied.")
	assert(line.text == "<null>" and shop.coins == 5 and outsider.coins == 99, "A sandboxed resource without states should not be able to use anything.")


func test_inline_mutations_are_sandboxed() -> void:
	var resource: DialogueResource = DialogueManager.create_resource_from_text("
~ start
Nathan: Hi[$> buy(\"apple\")][$> get_owner().free()][$> items.clear()]
=> END
", sandbox_states)

	var line: DialogueLine = await resource.get_next_dialogue_line("start", [outsider])
	for mutation: Array in line.inline_mutations:
		await DialogueManager._mutate(mutation[1], line.extra_game_states, true)

	assert(shop.stock == ["pear"], "Allowed inline mutations should run.")
	assert(is_instance_valid(shop.owner) and outsider.items.size() == 3, "Inline mutations should stay inside the sandbox.")


func test_member_access_filter_can_see_builtin_methods() -> void:
	sandbox_states = null
	var seen: Array = []

	var original_filter: Callable = DialogueManager.validate_member_access
	DialogueManager.validate_member_access = func(thing: Variant, member: StringName, kind: StringName) -> String:
		seen.append("%s:%s" % [member, kind])
		return "denied" if thing is Array else ""

	var text: String = await _get_text("
$> items.clear()
Nathan: {{items.size()}}
", [outsider])

	DialogueManager.validate_member_access = original_filter

	assert(outsider.items.size() == 3, "The filter should be able to deny methods on arrays.")
	assert(seen == ["clear:method", "size:method"] and text == "<null>", "The filter should be asked about built-in methods.")


func test_member_access_filter_can_see_index_assignment() -> void:
	sandbox_states = null
	var seen: Array = []
	var original_filter: Callable = DialogueManager.validate_member_access
	DialogueManager.validate_member_access = func(_thing: Variant, member: StringName, kind: StringName) -> String:
		seen.append("%s:%s" % [member, kind])
		return "denied"

	var state: Dictionary = { items = [1, 2, 3], stats = { hp = 1 } }
	await _get_text("
$> items[0] = 9
$> stats[\"hp\"] = 9
Nathan: Hi
", [state])

	DialogueManager.validate_member_access = original_filter

	assert(state.items == [1, 2, 3] and state.stats.hp == 1, "The filter should be able to deny assigning to an index or a key.")
	assert(seen == ["0:property_set", "hp:property_set"], "The filter should be asked about index and key assignment.")


func test_loader_can_see_jumps_to_other_resources() -> void:
	sandbox_states = null
	var uid: String = ResourceUID.path_to_uid("res://tests/snippets.dialogue")
	var paths: Array = []
	var is_denying: Array = [true]

	var original_loader: Callable = DialogueManager.load_from_within_dialogue
	DialogueManager.load_from_within_dialogue = func(path: String) -> Resource:
		paths.append(path)
		return null if is_denying[0] else load(path)

	var state: Dictionary = {
		target = uid.replace("uid://", "") + "@0"
	}
	var denied_text: String = await _get_text("=> {{target}}", [state])
	is_denying[0] = false
	var allowed_text: String = await _get_text("=> {{target}}", [state])
	DialogueManager.load_from_within_dialogue = original_loader

	assert(paths == [uid, uid], "The loader should be asked about jumps into other resources.")
	assert(denied_text == "<no line>" and allowed_text != "<no line>", "The loader should decide whether the jump happens.")

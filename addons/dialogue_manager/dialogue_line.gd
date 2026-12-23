## A line of dialogue returned from [code]DialogueManager[/code].
class_name DialogueLine extends RefCounted


## The ID of this line
var id: String

## The internal type of this dialogue object. One of [code]TYPE_DIALOGUE[/code] or [code]TYPE_MUTATION[/code]
var type: String = DMConstants.TYPE_DIALOGUE

## The next line ID after this line.
var next_id: String = ""

## The character name that is saying this line.
var character: String = ""

## A dictionary of variable replacements fo the character name. Generally for internal use only.
var character_replacements: Array[Dictionary] = []

## The dialogue being spoken.
var text: String = ""

## A dictionary of replacements for the text. Generally for internal use only.
var text_replacements: Array[Dictionary] = []

## The key to use for translating this line.
var static_id: String = ""

## A map for speed changes when typing out the dialogue text.
var speeds: Dictionary = {}

## A map of any mutations to run while typing out the dialogue text.
var inline_mutations: Array[Array] = []

## A list of responses attached to this line of dialogue.
var responses: Array = []

## A list of lines that are spoken simultaneously with this one.
var concurrent_lines: Array[DialogueLine] = []

## A list of any extra game states to check when resolving variables and mutations.
var extra_game_states: Array = []

# Inline mutations and refreshes must retain the originating story's authority.
var _access: DMDialogueAccess
var _return_trail: String = ""

## How long to show this line before advancing to the next. Either a float of seconds (as a string), [code]"auto"[/code], or empty string.
var time: String = ""

## Any #tags that were included in the line
var tags: PackedStringArray = []

## The mutation details if this is a mutation line (where [code]type == TYPE_MUTATION[/code]).
var mutation: Dictionary = {}


func _init(data: Dictionary = {}) -> void:
	if data.size() > 0:
		id = data.id
		next_id = data.next_id
		type = data.type
		extra_game_states = data.get("extra_game_states", [])

		match type:
			DMConstants.TYPE_DIALOGUE:
				character = data.character
				character_replacements = data.get("character_replacements", [] as Array[Dictionary])
				text = data.text
				text_replacements = data.get("text_replacements", [] as Array[Dictionary])
				static_id = data.get("static_id", data.text)
				speeds = data.get("speeds", {})
				inline_mutations = data.get("inline_mutations", [] as Array[Array])
				time = data.get("time", "")
				tags = data.get("tags", [])
				concurrent_lines = data.get("concurrent_lines", [] as Array[DialogueLine])

			DMConstants.TYPE_MUTATION:
				mutation = data.mutation


## Reload this line from it's resource.
func refresh() -> void:
	if not "@" in id:
		push_warning(DMConstants.translate("Cannot refresh dialogue line because its ID is missing a resource UID."))
		return

	var resource: DialogueResource = _access.root if _access != null else _load_serialized_resource(id)
	if resource == null: return
	var supplied: Array = _access.refresh_states() if _access != null else extra_game_states
	var policy: DialogueSandbox = _access.sandbox if _access != null else null
	var next_dialogue_line: DialogueLine = await resource.get_next_dialogue_line(id + _return_trail, supplied, DMConstants.MutationBehaviour.Wait, policy)
	if next_dialogue_line == null: return
	_access = next_dialogue_line._access
	_return_trail = next_dialogue_line._return_trail
	type = next_dialogue_line.type
	next_id = next_dialogue_line.next_id
	character = next_dialogue_line.character
	character_replacements = next_dialogue_line.character_replacements
	text = next_dialogue_line.text
	text_replacements = next_dialogue_line.text_replacements
	static_id = next_dialogue_line.static_id
	speeds = next_dialogue_line.speeds
	inline_mutations = next_dialogue_line.inline_mutations
	responses = next_dialogue_line.responses
	concurrent_lines = next_dialogue_line.concurrent_lines
	extra_game_states = next_dialogue_line.extra_game_states
	time = next_dialogue_line.time
	tags = next_dialogue_line.tags
	mutation = next_dialogue_line.mutation


## Restore a [DialogueLine] from a [code]to_serialized[/code] string, providing any extra
## game states that would have been used fetch the line in the first place.
static func new_from_serialized(serialized_data: String, extra_game_states_: Array = [], root: DialogueResource = null, sandbox: DialogueSandbox = null) -> DialogueLine:
	# The host chooses the authority when resuming. An ID never grants access.
	if sandbox != null and root == null: return null
	var bits: PackedStringArray = serialized_data.split("=>", true, 1)
	if bits.size() != 2 or not "@" in bits[0]: return null
	var resource: DialogueResource = root if root != null else _load_serialized_resource(bits[0])
	if resource == null: return null
	var line: DialogueLine = await resource.get_next_dialogue_line(bits[0], extra_game_states_, DMConstants.MutationBehaviour.Wait, sandbox)
	if line == null: return null
	line.next_id = bits[1]
	return line


static func _load_serialized_resource(line_id: String) -> DialogueResource:
	if line_id.begins_with("@") or line_id.begins_with("~"): return null
	var manager: Node = Engine.get_singleton("DialogueManager")
	var loader: Callable = manager.load_from_within_dialogue
	if not loader.is_valid(): return null
	var loaded: Variant = loader.call("uid://" + line_id.get_slice("@", 0))
	return loaded if loaded is DialogueResource else null


## Serialize this [DialogueLine] to a string. Restore with
## [code]DialogueLine.new_from_serialized(...)[/code].
func to_serialized() -> String:
	return _serialize_position(id, next_id)


# The C# wrapper can have its own edited copy of the two IDs.
func _serialize_position(line_id: String, following_id: String) -> String:
	# A return address consumed while attaching responses is needed to restore them.
	var origin: String = line_id if following_id.ends_with(_return_trail) else line_id + _return_trail
	return "=>".join([origin, following_id])


func _to_string() -> String:
	match type:
		DMConstants.TYPE_DIALOGUE:
			return "<DialogueLine character=\"%s\" text=\"%s\">" % [character, text]
		DMConstants.TYPE_MUTATION:
			return "<DialogueLine mutation>"
	return ""


## Check if a dialogue line has a given tag.
func has_tag(tag_name: String) -> bool:
	if tags.has(tag_name):
		return true
	else:
		var wrapped: String = "%s=" % tag_name
		for t: String in tags:
			if t.begins_with(wrapped):
				return true
	return false


## Get the value of a tag if the tag is in the form of [code]tag=value[/code]
func get_tag_value(tag_name: String) -> String:
	var wrapped: String = "%s=" % tag_name
	for t: String in tags:
		if t.begins_with(wrapped):
			return t.replace(wrapped, "").strip_edges()
	return ""


## Resolve a resource tag for the host UI, respecting the originating loader.
func get_tag_resource(tag_name: String) -> Resource:
	var key: String = get_tag_value(tag_name)
	if key.is_empty():
		return null
	if _access != null:
		return _access.tag_resource(key)
	return load(key)


## Prepare a line or translated character name for a RichTextLabel.
func format_bbcode(value: String) -> String:
	return _access.format_bbcode(value) if _access != null else value

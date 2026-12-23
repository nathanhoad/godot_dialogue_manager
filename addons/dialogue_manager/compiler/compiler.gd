## A compiler of Dialogue Manager dialogue.
class_name DMCompiler extends RefCounted


## Compile a dialogue script.
static func compile_string(text: String, path: String, sandbox: DialogueSandbox = null) -> DMCompilerResult:
	var access: DMDialogueAccess = DMDialogueAccess.new(sandbox) if sandbox != null else null
	return _compile_string(text, path, access)


static func _compile_string(text: String, path: String, access: DMDialogueAccess) -> DMCompilerResult:
	var compilation: DMCompilation = DMCompilation.new()
	compilation.access = access
	compilation.compile(text, path)

	var result: DMCompilerResult = DMCompilerResult.new()
	result.imported_paths = compilation.imported_paths
	result.imports = compilation.imports
	result.using_states = compilation.using_states
	result.character_names = compilation.character_names
	result.cues = compilation.cues
	result.first_cue = compilation.first_cue
	result.errors = compilation.errors
	result.lines = compilation.data

	return result


## Get the line type of a string. The returned string will match one of the [code]TYPE_[/code] constants of [DMConstants].
static func get_line_type(text: String) -> String:
	var compilation: DMCompilation = DMCompilation.new()
	return compilation.get_line_type(text)


## Get the static line ID (eg. [code][ID:SOMETHING][/code]) of some text.
static func get_static_line_id(text: String) -> String:
	var compilation: DMCompilation = DMCompilation.new()
	return compilation.extract_static_line_id(text)


## Get the translatable part of a line.
static func extract_translatable_string(text: String) -> String:
	var compilation: DMCompilation = DMCompilation.new()

	var tree_line: DMTreeLine = DMTreeLine.new("")
	tree_line.text = text
	var line: DMCompiledLine = DMCompiledLine.new("", compilation.get_line_type(text))
	compilation.parse_character_and_dialogue(tree_line, line, [tree_line], 0, null)

	return line.text


## Extract a mutation from a string.
static func extract_mutation(text: String) -> Dictionary:
	var compilation: DMCompilation = DMCompilation.new()
	return compilation.extract_mutation(text)


## Get the known cues in a dialogue script.
static func get_cues_in_text(text: String, path: String) -> Dictionary:
	var compilation: DMCompilation = DMCompilation.new()
	compilation.find_imported_cues(text, path)
	compilation.build_line_tree(text.split("\n"))
	return compilation.cues

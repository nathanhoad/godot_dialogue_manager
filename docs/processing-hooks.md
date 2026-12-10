# Processing hooks

It is possible to hook into the compilation process in order to modify raw line strings before they are compiled and then also modify compiled lines after they are compiled.

To do so, create a script in your project that extends `DMDialogueProcessor` and then, in **Project Settings > Dialogue Manager > Editor**, point "dialogue processor path" at your script file (make sure Advanced is enabled in order to see the setting).

```gdscript
extends DMDialogueProcessor

func _preprocess_line(raw_string: String) -> String:
  # Replace all apples with oranges.
  return raw_string.replace("apples", "oranges")


func _process_line(line: DMCompiledLine) -> void:
  # Make all dialogue to be spoken by Coco.
  line.character = "Coco"
```

## \_preprocess_line

```gdscript
func _preprocess_line(raw_string: String) -> String:
```

Given the raw dialogue line (as a `String`) before any compiliation has happened and expects a valid dialogue line to be returned (which will then be compiled).

## \_process_line

```gdscript
func _process_line(line: DMCompiledLine) -> void:
```

Given each compiled line (as a `DMCompiledLine`) after it has been compiled.

### `DMCompiledLine` properties

- `id: String` - The ID of the line
- `static_id: String = ""` - The static line ID (or translation key).
- `translation_context: String = ""` - A custom translation context (msgctxt) for the line. Leave empty to use the default one.
- `type: String = ""` - The type of line.
- `character: String = ""` - The character name.
- `character_replacements: Array[Dictionary] = []` - Any interpolation expressions for the character name.
- `text: String = ""` - The text of the line.
- `text_replacements: Array[Dictionary] = []` - Any interpolation expressions for the text.
- `responses: PackedStringArray = []` - Any response siblings associated with this line.
- `siblings: Array[Dictionary] = []` - Any randomise or case siblings for this line.
- `concurrent_lines: PackedStringArray = []` - Any lines said simultaneously.
- `tags: PackedStringArray = []` - Any tags on this line.
- `expression: Dictionary = {}` - The condition or mutation expression for this line.
- `expression_text: String = ""` - The express as the raw text that was given.
- `next_id: String = ""` - The next sequential line to go to after this line.
- `next_id_expression: Array[Dictionary] = []` - The next line to go to after this line if it is unknown and compile time.
- `is_snippet: bool = false` - Whether this jump line should return after the jump target sequence has ended.
- `next_sibling_id: String = ""` - The ID of the next sibling line.
- `next_id_after: String = ""` - The ID after this line if it belongs to a block (eg. conditions).
- `notes: String = ""` - Any doc comments attached to this line.

## Custom translation contexts

By default a line is translated with the `"dialogue"` context (or with its static ID as the context when **use static IDs as translation keys** is disabled). A processor can override that per line with `translation_context`:

```gdscript
extends DMDialogueProcessor

const PHRASE_CONTEXT := "shared phrases"


func _process_line(line: DMCompiledLine) -> void:
  # Turn "$CANT_AFFORD" into the shared "cantAfford" key.
  if line.text.begins_with("$"):
    line.text = _to_camel_case(line.text.substr(1))
    line.translation_context = PHRASE_CONTEXT


func _to_camel_case(screaming_snake_case: String) -> String:
  var parts: PackedStringArray = screaming_snake_case.to_lower().split("_")
  var result: String = parts[0]
  for i: int in range(1, parts.size()):
    result += parts[i].capitalize()
  return result
```

When a custom context is set:

- the runtime calls `tr(line.text, line.translation_context)` and ignores the static ID;
- the POT extractor uses the line text as `msgid` and the custom context as `msgctxt`, regardless of the **use static IDs as translation keys** setting;
- the CSV export keeps the key but does not replace the source text of the line with it, since the key is usually a semantic identifier rather than authored text.


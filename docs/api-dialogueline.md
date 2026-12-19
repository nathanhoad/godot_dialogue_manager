# DialogueLine

A line of dialogue.

## Properties

### character

```gdscript
var character: String
```

```csharp
public string Character
```

The name of the character speaking (or `""`).

### concurrent_lines

```gdscript
var concurrent_lines: Array[DialogueLine]
```

```csharp
public Array<DialogueLine> ConcurrentLines
```

A list of lines that are to be spoken at the same time as this one.

### id

```gdscript
var id: String
```

```csharp
public string Id
```

The ID of the line.

### next_id

```gdscript
var next_id: String
```

```csharp
public string NextId
```

The ID of the next line of dialogue after this one.

### responses

```gdscript
var responses: Array[DialogueResponse]
```

```csharp
public Array<DialogueResponse> Responses
```

The list of responses to this line (if any).

### static_id

```gdscript
var static_id: String
```

```csharp
public string StaticId
```

The key used to translate the text (or the whole text again if no ID was specified on the line).

### tags

```gdscript
var tags: PackedStringArray
```

```csharp
public Array<string> Tags
```

A list of tags.

### text

```gdscript
var text: String
```

```csharp
public string Text
```

The text that the character is saying.

### time

```gdscript
var time: string
```

```csharp
public string Time
```

## Methods

### to_serialized

```gdscript
func to_serialized() -> String
```

```csharp
public string ToSerialized()
```

Convert a line of dialogue to a string that can be used to restore it later.

### new_from_serialized

```gdscript
static func new_from_serialized(serialized_string: String, extra_game_states: Array = []) -> DialogueLine
```

```csharp
public static async Task<DialogueLine?> NewFromSerialized(string serializedData, Array<Variant>? extraGameStates = null)
```

Restore a serialized line of dialogue. Pass in an array of game states if needed.

> [!WARNING]
> Serializing only works with persisted resources, not resources that have been created with `DialogueManager.create_resource_from_text()`.

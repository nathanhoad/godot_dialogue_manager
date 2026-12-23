# DialogueLine

A line of dialogue.

## Properties

### Character

```gdscript
var character: String
```

```csharp
public string Character
```

The name of the character speaking (or `""`).

### Concurrent Lines

```gdscript
var concurrent_lines: Array[DialogueLine]
```

```csharp
public Array<DialogueLine> ConcurrentLines
```

A list of lines that are to be spoken at the same time as this one.

### ID

```gdscript
var id: String
```

```csharp
public string Id
```

The ID of the line.

### Next ID

```gdscript
var next_id: String
```

```csharp
public string NextId
```

The ID of the next line of dialogue after this one.

### Responses

```gdscript
var responses: Array[DialogueResponse]
```

```csharp
public Array<DialogueResponse> Responses
```

The list of responses to this line (if any).

### Static ID

```gdscript
var static_id: String
```

```csharp
public string StaticId
```

The key used to translate the text (or the whole text again if no ID was specified on the line).

### Tags

```gdscript
var tags: PackedStringArray
```

```csharp
public Array<string> Tags
```

A list of tags.

### Text

```gdscript
var text: String
```

```csharp
public string Text
```

The text that the character is saying.

### Time

```gdscript
var time: string
```

```csharp
public string Time
```

## Methods

### Refresh

```gdscript
func refresh() -> void
```

```csharp
public Task Refresh()
```

Await this method to refresh a line in place, for example after a language change. The original story, sandbox and return addresses are retained.

### To Serialized

```gdscript
func to_serialized() -> String
```

```csharp
public string ToSerialized()
```

Convert a line of dialogue to a string that can be used to restore it later.

### New From Serialized

```gdscript
static func new_from_serialized(serialized_data: String, extra_game_states: Array = [], root: DialogueResource = null, sandbox: DialogueSandbox = null) -> DialogueLine
```

```csharp
public static Task<DialogueLine?> NewFromSerialized(string serializedData, Array<Variant>? extraGameStates = null, Resource? root = null, DialogueSandbox? sandbox = null)
```

Restore a serialized line of dialogue. Pass in an array of game states if needed.

> [!WARNING]
> Automatic lookup without a root requires a trusted, persisted resource. For runtime text or sandboxed dialogue use [`DialogueLine.new_from_serialized(saved, states, resource, sandbox)`](./api-dialoguesandbox.md#rendering-and-restoring-lines). The host supplies the resource and permissions again.

### Get Tag Resource

```gdscript
func get_tag_resource(tag_name: String) -> Resource
```

```csharp
public Resource? GetTagResource(string tagName)
```

Resolve the value of a tag as a host asset using the line's original access rules. Returns `null` when unavailable.

### Format BBCode

```gdscript
func format_bbcode(value: String) -> String
```

```csharp
public string FormatBbcode(string value)
```

Prepare translated text for a rich text label. A sandbox quotes markup outside the supported formatting subset.

### Mutate Inline

```csharp
public Task MutateInline(Dictionary mutation, bool skip = false)
```

Run an inline action with the line's original permissions. Pass `skip: true` to start the action without waiting for it. The bundled C# label handles this automatically.

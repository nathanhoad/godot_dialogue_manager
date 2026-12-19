# DialogueLabel

Use this in your custom balloon to display the dialogue text. It handles typing out the text, pauses, speeds, inline mutations, etc.

> [!NOTE]
> When adding nodes from the "Add Child Node" button Godot will attach the GDScript version of the node which is fine for most cases.
> If you specifically need the C# version then you'll have to attach the script manually.

## Signals

### Spoke

```gdscript
signal spoke(letter: String, letter_index: int, speed: float)
```

```csharp
[Signal] public delegate void SpokeEventHandler(string letter, int letterIndex, float speed)
```

Emitted each step while typing out.

### Started Typing

```gdscript
signal started_typing()
```

```csharp
[Signal] public delegate void StartedTypingEventHandler()
```

Emitted when the label starts typing.

### Skipped Typing

```gdscript
signal skipped_typing()
```

```csharp
[Signal] public delegate void SkippedTypingEventHandler()
```

Emitted when the player skips the label typing out.

### Finished Typing

```gdscript
signal finished_typing()
```

```csharp
[Signal] public delegate void FinishedTypingEventHandler()
```

Emitted when the label finishes typing.

## Properties

### Seconds Per Step

```gdscript
@export var seconds_per_step: float = 0.02
```

```csharp
[Export] public float SecondsPerStep = 0.02f
```

The speed at which the text types out.

### Pause At Characters

```gdscript
@export var pause_at_characters: String = ".?!"
```

```csharp
[Export] public string PauseAtCharacters = ".?!"
```

Automatically have a brief pause when these characters are encountered.

### Skip Pause At Character If Followed By

```gdscript
@export var skip_pause_at_character_if_followed_by: String = ")\""
```

```csharp
[Export] public string SkipPauseAtCharacterIfFollowedBy = ")\""
```

Ignore automatic pausing if the pause character is followed by one of these.

### Skip Pause At Abbreviations

```gdscript
@export var skip_pause_at_abbreviations: Array = ["Mr", "Mrs", "Ms", "Dr", "etc", "ex"]
```

```csharp
[Export] public string[] SkipPauseAtAbbreviations = ["Mr", "Mrs", "Ms", "Dr", "etc", "eg", "ex"]
```

Don't auto pause after these abbreviations (only if "." is in `pause_at_characters`).

### Seconds Per Pause Step

```gdscript
@export var seconds_per_pause_step: float = 0.3
```

```csharp
[Export] public float SecondsPerPauseStep = 0.3f
```

The amount of time to pause when exposing a character present in pause_at_characters.

### Is Typing

```gdscript
var is_typing: bool
```

```csharp
public bool IsTyping
```

Whether the label is currently typing itself out.

### Dialogue Line

```gdscript
var dialogue_line: DialogueLine
```

```csharp
public DialogueLine DialogueLine
```

## Methods

### Type Out

```gdscript
func type_out() -> void
```

```csharp
public async void TypeOut()
```

Starts typing out the text of the label.

### Skip Typing

```gdscript
func skip_typing() -> void
```

```csharp
public void SkipTyping()
```

Stop typing out the text and jump right to the end. This will emit `skipped_typing`.

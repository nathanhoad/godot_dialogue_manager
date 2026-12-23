# DialogueResource

Compiled dialogue ready to use in your game. The resource stores content. Choose an optional [sandbox](./api-dialoguesandbox.md) when requesting a line or showing a balloon.

> [!NOTE]
> There is no direct C# version of a `DialogueResource`. In C# you have to use `Resource` as the type and use `Get()`, `Set()`, and `Call()` to interact with it.

## Properties

### Using States

```gdscript
@export var using_states: PackedStringArray = []
```

A list of state shortcuts.

### Imports

```gdscript
@export var imports: Dictionary = {}
```

Maps unresolved import aliases to the names declared in dialogue source. The sandbox supplied by the caller resolves these names when a jump needs them.

### Cues

```gdscript
@export var cues: Dictionary = {}
```

A map of cues and the lines they point to.

### Character Names

```gdscript
@export var character_names: PackedStringArray = []
```

A list of character names.

### First Cue

```gdscript
@export var first_cue: String = ""
```

The first cue in the file.

### Lines

```gdscript
@export var lines: Dictionary = {}
```

A map of the encoded lines of dialogue.

## Methods

### Get Next Dialogue Line

```gdscript
func get_next_dialogue_line(cue: String = "", extra_game_states: Array = [], mutation_behaviour: DMConstants.MutationBehaviour = DMConstants.MutationBehaviour.Wait, sandbox: DialogueSandbox = null) -> DialogueLine
```

Get the next printable line of dialogue, starting from a referenced line ([code]cue[/code] can be a cues string or a stringified line number). Runs any mutations along the way and then returns the first dialogue line encountered.

### Get Cues

```gdscript
func get_cues() -> PackedStringArray
```

Get the list of any cues found in the file.

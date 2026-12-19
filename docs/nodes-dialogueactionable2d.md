# DialogueActionable2D

An extension of `Area2D` that can help initiate dialogue.

> [!NOTE]
> When adding nodes from the "Add Child Node" button Godot will attach the GDScript version of the node which is fine for most cases.
> If you specifically need the C# version then you'll have to attach the script manually.

## Signals

### Actioned

```gdscript
signal actioned()
```

```csharp
[Signal] public delegate void ActionedEventHandler()
```

Emitted when this actionable has `action()` called on it.

### Dialogue Ended

```gdscript
signal dialogue_ended()
```

```csharp
[Signal] public delegate void DialogueEndedEventHandler()
```

Emitted when the [DialogueResource](./api-dialogueresource.md) associated with this actionable ends.

> [!WARNING]
> The signal is also emitted if the same resource is used for multiple actionable nodes in the tree.

## Properties

### Dialogue Resource

```gdscript
@export var dialogue_resource: DialogueResource = null
```

```csharp
[Export] public Resource DialogueResource
```

The [DialogueResource](./api-dialogueresource.md) to use when starting dialogue.

> [!NOTE]
> In C#, Dialogue Resources use the plain `Resource` type.

### Dialogue Cue

```gdscript
@export var dialogue_cue: String = ""
```

```csharp
[Export] public string DialogueCue = ""
```

The target cue to start dialogue from.

### Dialogue Balloon

```gdscript
@export var dialogue_balloon: Node
```

```csharp
[Export] public PackedScene DialogueBalloon
```

The dialogue balloon that was last used by calling `action()` (if there was one).

### Action When Scene Starts

```gdscript
@export var action_when_scene_starts: bool = false
```

```csharp
[Export] public bool ActionWhenSceneStarts = false
```

Automatically action this node when the scene starts. Used in conjunction with setting the dialogue resource and cue.

### Action When Body Entered

```gdscript
@export var action_when_body_enters: bool = false
```

```csharp
[Export] public bool ActionWhenBodyEnters = false
```

Automatically action this node when a body enters. Used in conjunction with setting the dialogue resource and cue.

### Last Used Dialogue Balloon

```gdscript
var last_used_dialogue_balloon: Node
```

```csharp
public Node LastUsedDialogueBalloon
```

## Methods

### Action

```gdscript
func action() -> void
```

```csharp
public void Action()
```

Action this actionable. If a [DialogueResource](./api-dialogueresource.md) and cue have been set on this node then it will start dialogue.

### Get Nearest Actionable To 

```gdscript
static func get_nearest_actionable_to(target_position: Vector2) -> Actionable2D
```

```csharp
public static DialogueActionable2D GetNearestActionableTo(Vector2 targetPosition)
```

Find the nearest actionable to a given position.
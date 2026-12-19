# DialogueMarker3D

These are used in your character scenes to help mark a character's position relative to the viewport. You can also use them as an origin point for a speech balloon style dialogue balloon.

> [!NOTE]
> When adding nodes from the "Add Child Node" button Godot will attach the GDScript version of the node which is fine for most cases.
> If you specifically need the C# version then you'll have to attach the script manually.

## Properties

### Character Name

```gdscript
@export var character_name: String = ""
```

```csharp
[Export] public string CharacterName = ""
```

The name of the character this marker points to.

## Methods

### All

```gdscript
static func all() -> Array[DialogueMarker3D]
```

```csharp
public static Array<DialogueMarker3D> All()
```

Get all `DialogueMarker3D` nodes in the current scene tree.

### Find For Character

```gdscript
static func find_for_character(target_character_name: String) -> DialogueMarker3D
```

```csharp
public static DialogueMarker3D FindForCharacter(string targetCharacterName)
```

Find a marker in the current scene tree that has a given character name.

### Get Position In Viewport

```gdscript
func get_position_in_viewport() -> Vector3
```

```csharp
public Vector3 GetPositionInViewport()
```

Get the marker's position relative to the viewport.
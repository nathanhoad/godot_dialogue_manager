# DialogueStateContext

Use these in scenes where you want to make a given node available to dialogue whenever it exists in the running scene tree.

> [!NOTE]
> When adding nodes from the "Add Child Node" button Godot will attach the GDScript version of the node which is fine for most cases.
> If you specifically need the C# version then you'll have to attach the script manually.

## Properties

### Alias

```gdscript
@export var alias: String = ""
```

```csharp
[Export] public string Alias
```

The name used in dialogue to refer to the exposed target node.

### Target

```gdscript
@export var target: Node
```

```csharp
[Export] public Node Target
```

The target who's values are exposed to dialogue.
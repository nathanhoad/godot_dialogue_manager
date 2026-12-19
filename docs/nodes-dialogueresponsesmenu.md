# DialogueResponsesMenu

Use this in your custom balloon for a simple dialogue responses menu for when dialogue has responses to choose from. The example dialogue balloon already uses it.

> [!NOTE]
> When adding nodes from the "Add Child Node" button Godot will attach the GDScript version of the node which is fine for most cases.
> If you specifically need the C# version then you'll have to attach the script manually.

## Signals

### Response Focused

```gdscript
signal response_focused(response: Variant)
```

```csharp
[Signal] public delegate void ResponseFocusedEventHandler(Variant response);
```

Emitted when a response is focused.

### Response Selected

```gdscript
signal response_selected(response: Variant)
```

```csharp
[Signal] public delegate void ResponseSelectedEventHandler(DialogueResponse response);
```

Emitted when a response is selected.

## Properties

### Response Template

```gdscript
var response_template: Control
```

```csharp
[Export] public Control ResponseTemplate;
```

Optionally specify a control to duplicate for each response.

### Next Action

```gdscript
var next_action: StringName = &""
```

```csharp
[Export] public StringName NextAction = "";
```

The action for accepting a response (is possibly overridden by parent dialogue balloon).

### Auto Configure Focus

```gdscript
@export var auto_configure_focus: bool = true
```

```csharp
[Export] public bool AutoConfigureFocus = true
```

Automatically set up focus neighbours when the responses list changes.

### Auto Focus First Item

```gdscript
@export var auto_focus_first_item: bool = true
```

```csharp
[Export] public bool AutoFocusFirstItem = true
```

Automatically focus the first item when showing.

### Hide Failed Responses

```gdscript
@export var hide_failed_responses: bool = false
```

```csharp
[Export] public bool HideFailedResponses = false
```

Hide any responses where a response's `is_allowed` is false.

### Responses

```gdscript
var responses: Array = []
```

```csharp
public Godot.Collections.Array<DialogueResponse> Responses
```

The list of dialogue responses.

## Methods

### Get Menu Items

```gdscript
func get_menu_items() -> Array
```

```csharp
public Array<Control> GetMenuItems()
```

Get the selectable items in the menu.

### Configure Focus

```gdscript
func configure_focus() -> void
```

```csharp
public void ConfigureFocus()
```

Prepare the menu for keyboard and mouse navigation.
# Using dialogue in your game

The simplest way to show dialogue in your game is to call [`DialogueManager.show_dialogue_balloon(resource, cue)`](./api-dialoguemanager.md#show-dialogue-balloon) with a dialogue resource and a cue to start from. This will show the example balloon by default but you can configure it in [Settings](./settings.md) to show your custom balloon.

It's up to you to implement/customise any dialogue rendering and input control to match your game. There are a few example projects available on [my Itch.io page](https://nathanhoad.itch.io) to get you started though.

Once you get to the stage of building your own balloon, you'll need to know how to get a line of dialogue and how to use the dialogue cue node.

## Getting a line of dialogue

A global called `DialogueManager` is available to provide lines of dialogue.

To request a line, call `await DialogueManager.get_next_dialogue_line(resource, cue)` with a dialogue resource (\*.dialogue file) and a starting cue (you can also call `get_next_dialogue_line` on the resource directly, see below). This will traverse each line (running mutations along the way) and returning the first printable line of dialogue.

For example, if you have some dialogue like:

```dialogue
~ start

Nathan: Hi! I'm Nathan.
Nathan: Here are some options.
- First one
	Nathan: You picked the first one.
- Second one
	Nathan: You picked the second one.
```

And then in your game:

```gdscript
var resource = load("res://some_dialogue.dialogue")
# then
var dialogue_line = await DialogueManager.get_next_dialogue_line(resource, "start")
# or
var dialogue_line = await resource.get_next_dialogue_line("start")
```

```csharp
var resource = GD.Load<Resource>("res://some_dialogue.dialogue");
// then
var dialogueLine = await DialogueManager.GetNextDialogueLine(resource, "start");
```

Then `dialogue_line` would now hold a `DialogueLine` containing information for the line `Nathan: Hi! I'm Nathan`.

To get the next line of dialogue, you can call `get_next_dialogue_line` again with `dialogue_line.next_id` as the cue:

```
dialogue_line = await DialogueManager.get_next_dialogue_line(resource, dialogue_line.next_id)
# or
dialogue_line = await resource.get_next_dialogue_line(dialogue_line.next_id)
```

Now `dialogue_line` holds a `DialogueLine` containing the information for the line `Nathan: Here are some options.`. This object also contains the list of response options.

Each option also contains a `next_id` property that can be used to continue along that branch.

For more information about `DialogueLine`s, see the [DialogueLine documentation](./api-dialogueline.md).

## DialogueLabel node

The addon provides a [DialogueLabel](./nodes-dialoguelabel.md) node (an extension of the RichTextLabel node) which helps with rendering a line of dialogue text.

## Using a custom `current_scene` implementation

If your game has its own method of managing what the "current scene" is, you might want to pass an overridden `Callable` to `DialogueManager.get_current_scene`. The built-in implementation looks at `get_tree().current_scene` before assuming the last child of `get_tree().root` is the current scene. If that doesn't work for your game, you can pass in a `Callable` that returns a `Node` that represents what the current scene is.

## Generating Dialogue Resources at runtime

If you need to construct a [dialogue resource](./api-dialogueresource.md) at runtime, you can use `create_resource_from_text(string)`:

```gdscript
var resource = DialogueManager.create_resource_from_text("~ cue\nCharacter: Hello!")
```

```csharp
var resource = DialogueManager.CreateResourceFromText("~ cue\nCharacter: Hello!");
```

This will run the given text through the dialogue compiler.

If there were syntax errors, the method will fail.

### Sandboxing dialogue from players

If the text comes from players and not from your game (eg. mods), give `create_resource_from_text` a list of the only states that the dialogue is allowed to use:

```gdscript
var resource = DialogueManager.create_resource_from_text(text_from_a_mod, [shop_state])
```

```csharp
var resource = DialogueManager.CreateResourceFromText(textFromAMod, new Godot.Collections.Array { shopState });
```

The resource remembers its sandbox so you use it like any other dialogue resource. 

> [!NOTE]
> Sandboxed dialogue:
> 
> - Can only use the properties, constants, and methods that are defined in the scripts of the listed states (or the keys of listed dictionaries). Inherited members like `free()`, `call()`, and `get_tree()` are not available, and neither is anything that starts with an underscore.
> - Can't see the current scene, autoloads, `using` states, extra game states, state contexts, singletons, classes, or `self`.
> - Is given arrays and dictionaries as copies so it can't change the originals. Objects that aren't in the list, callables, and signals are given to it as `null`.
> - Can't use `load()` or `Callable()`, and can't jump into other dialogue resources.

Anything that is denied logs an error and resolves to `null`.

To give sandboxed dialogue read-only access to something, list a state that only has methods for reading it:

```gdscript
class_name ShopState extends RefCounted

var _inventory: Inventory

func has_item(item_name: String) -> bool:
    return _inventory.has(item_name)
```

```csharp
public partial class ShopState : RefCounted
{
    private Inventory _inventory;

    public bool HasItem(string itemName)
    {
        return _inventory.Has(itemName);
    }
}
```

> [!IMPORTANT]
> The list of states is not saved with the resource. A sandboxed resource that is saved or duplicated stays sandboxed but can't use any states.

If there were no errors, you can use this ephemeral resource like normal:

```gdscript
var dialogue_line = await resource.get_next_dialogue_line("cue")
```

```csharp
var dialogueLine = await resource.Call("get_next_dialogue_line", "cue");
```
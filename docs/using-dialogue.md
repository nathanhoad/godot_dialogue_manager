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

If there were no errors, you can use this ephemeral resource like normal:

```gdscript
var dialogue_line = await resource.get_next_dialogue_line("cue")
```

```csharp
var dialogueLine = await resource.Call("get_next_dialogue_line", "cue");
```
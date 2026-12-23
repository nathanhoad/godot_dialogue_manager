# C# wrapper

If you are using C# for your project, there is a small convenience wrapper around the Dialogue Manager.

First, add the namespace:

```cs
using DialogueManagerRuntime;
```

Then you can load a dialogue resource and show the example balloon:

```cs
var dialogue = GD.Load<Resource>("res://example.dialogue");
DialogueManager.ShowExampleDialogueBalloon(dialogue, "start");
```

Or show your custom balloon (if configured):

```cs
var dialogue = GD.Load<Resource>("res://example.dialogue");
DialogueManager.ShowDialogueBalloon(dialogue, "start");
```

Or manually traverse dialogue:

```cs
var line = await DialogueManager.GetNextDialogueLine(dialogue, "start");
```

The returned [`DialogueLine`](./api-dialogueline.md) wraps the original GDScript line.

## Sandbox

Pass a [`DialogueSandbox`](./api-dialoguesandbox.md) to choose exactly which names and dependencies a story can use. The wrapper shares the GDScript sandbox and its state. The resource only contains the story.

```csharp
var sandbox = new DialogueSandbox { MaxSteps = 128 };
sandbox.Denied += (operation, member) => GD.Print(operation, " ", member);
sandbox.AllowInput("guest")
    .AllowValue("coins", 10, writable: true)
    .AllowProperty("shop.price", Callable.From(() => 3))
    .AllowFunction("shop.open", Callable.From(() => true))
    .AllowDependency("greeting", "Welcome");

var story = DialogueManager.CreateResourceFromText("""
    ~ start
    if shop.open()
        set coins -= shop.price
    Guide: {{load("greeting")}}, {{guest}}. You have {{coins}} coins.
    => END
    """, sandbox);
if (story == null) return;

var states = new Godot.Collections.Array<Variant> {
    new Godot.Collections.Dictionary { ["guest"] = "Ada" }
};
var line = await DialogueManager.GetNextDialogueLine(story, "start", states, sandbox: sandbox);
if (line == null) return;
GD.Print(line.Text); // Welcome, Ada. You have 7 coins.

var saved = line.ToSerialized();
var restored = await DialogueLine.NewFromSerialized(saved, states, story, sandbox);
```

Pass `sandbox: sandbox` on **every** request, including the next line after a choice. Omitting it enables normal game state access. For a balloon, call `DialogueManager.ShowDialogueBalloon(story, "start", states, sandbox)` and the bundled balloon forwards the sandbox on each request.

Use `Callable.From` for synchronous C# callbacks. Validate inputs in the callback and return only supported data. The sandbox calls the registered Godot callable directly. It does not use the C# reflection path for methods returning `Task`.

Custom C# balloons receive the GDScript instance as the fourth parameter of `Start(Resource resource, string cue, Godot.Collections.Array<Variant> states, RefCounted sandbox = null)`. Wrap a non-null instance with `new DialogueSandbox(sandbox)` and forward it to every line request. For a custom UI, use `line.FormatBbcode(text)`, `line.GetTagResource(name)` and `line.MutateInline(mutation)` to retain that line's permissions.

## State

Without a sandbox, the Dialogue Manager will search in the current scene (i.e. the scene returned from `GetTree().CurrentScene`), any autoloads, as well as anything passed in to the `extraGameStates` array in `GetNextDialogueLine(resource, key, extraGameStates)`. In order for a property to be visible to the Dialogue Manager, it needs to have the `[Export]` decorator applied.

Static members can also be referenced by class name as long as the class is registered with Godot via the `[GlobalClass]` attribute (so it needs to extend a Godot type like `Node`, `Resource`, or `RefCounted` rather than being a `static class`). Static fields, properties, constants, and methods are all available this way:

```csharp
[GlobalClass]
public partial class GameSettings : RefCounted
{
  public const int MAX_LIVES = 3;
  public static int Difficulty = 1;
  public static bool IsHardMode() => Difficulty > 1;
}
```

...and then in dialogue:

```
if GameSettings.IsHardMode()
  Nathan: You only get {{GameSettings.MAX_LIVES}} lives.
$> GameSettings.Difficulty = 2
```

This relies on `DialogueManager.IncludeClasses` being enabled (which it is by default).

## Mutations

When writing mutations in C#, you'll generally want an `async` method that returns a `Task`. Here is an example method for asking for a player's name and storing it in a property called `PlayerName`:

```csharp
public async Task AskForName()
{
  var nameInputDialogue = GD.Load<PackedScene>("res://path/to/some/name_input_dialog.tscn").Instantiate() as AcceptDialog;
  GetTree().Root.AddChild(nameInputDialogue);
  nameInputDialogue.PopupCentered();
  await ToSignal(nameInputDialogue, "confirmed");
  PlayerName = nameInputDialogue.GetNode<LineEdit>("NameEdit").Text;
  nameInputDialogue.QueueFree();
}
```

You would need to declare that `PlayerName` property like this:

```csharp
[Export] string PlayerName = "Player";
```

Then, in your dialogue you would call the mutation like this:

```
$> $AskForName()
Nathan: Hello {{PlayerName}}!
```

If you wanted to do the same thing but instead of storing it in the same property each time you can return the value as a `Variant`:

```csharp
public async Task<Variant> AskForName()
{
  var nameInputDialogue = GD.Load<PackedScene>("res://path/to/some/name_input_dialog.tscn").Instantiate() as AcceptDialog;
  GetTree().Root.AddChild(nameInputDialogue);
  nameInputDialogue.PopupCentered();\
  await ToSignal(nameInputDialogue, "confirmed");
  nameInputDialogue.QueueFree();
  return nameInputDialogue.GetNode<LineEdit>("NameEdit").Text;
}
```

### Skippable mutations

Calling `DialogueManager.SkipMutations()` will stop waiting for any mutations that are currently running and continue on with the dialogue (see [Skippable mutations](./conditions-and-mutations.md#skippable-mutations)).

To have a say in what happens when a mutation gets skipped, start a mutation batch in the method and use it to wait for things instead of using `ToSignal`:

```csharp
public async Task WalkToAndPause(Vector2 target)
{
  using var batch = DialogueManager.StartMutationBatch();

  navigationAgent.TargetPosition = target;
  await batch.WaitForSignal(navigationAgent, NavigationAgent2D.SignalName.NavigationFinished);
  await batch.WaitForSeconds(1);

  if (batch.IsSkipped)
  {
    GlobalPosition = target;
  }
}
```

Both `WaitForSignal` and `WaitForSeconds` return `false` if the batch was skipped.

Declaring the batch with `using` means it stops listening for skips when the method ends. Without it (or a call to `Dispose()`), the batch keeps listening until it is garbage collected, and a later `SkipMutations()` could emit `Skipped` after you have finished with it.

A batch (see the [DMMutationBatch documentation](./api-dmmutationbatch.md)) also has:

- `IsSkipped` - whether the batch was skipped.
- `Skip()` - skips just this batch (without skipping any other mutations). Any current or future waits return straight away.
- `Skipped` - an event that is emitted when the batch is skipped.
- `Dispose()` - marks the batch as done so that it can no longer be skipped (called for you at the end of the method when the batch is declared with `using`).

```csharp
batch.Skipped += () =>
{
  // ...
};
```

## Signals

There are two ways you can connect to the Dialogue Manager signals - using `Connect` + `Callable` or by attaching event handlers.

Using event handlers is the simpler method (but only works on the Dialogue Manager itself):

```csharp
DialogueManager.DialogueStarted += (Resource dialogueResource) =>
{
  // ...
};

DialogueManager.DialogueEnded += (Resource dialogueResource) =>
{
  // ...
};

DialogueManager.PassedCue += (string cue) =>
{
  // ...
};

DialogueManager.GotDialogue += (DialogueLine line) =>
{
  // ...
};

DialogueManager.Mutated += (Godot.Collections.Dictionary mutation) =>
{
  // ...
};

DialogueManager.MutationsSkipped += () =>
{
  // ...
};
```

## Nodes

There are native C# versions of `Actionable2D`, `Actionable3D`, `DialogueStateContext`, `DialogueLabel` (`DialogueLabel.tscn` + `DialogueLabel.cs`), `DialogueMarker2D`, `DialogueMarker3D`, and `DialogueResponsesMenu`. The nodes that show up in the "Create New Node" picker are the GDScript ones (to avoid class name clashes) so if you need the native C# ones you'll have to attach the scripts manually to nodes in your tree (other than DialogueLabel which can be added to a scene via its scene file).

## Generating Dialogue Resources at runtime

Use `CreateResourceFromText` to compile dialogue at runtime. For third-party text, follow the [sandbox example](#sandbox).

```csharp
var resource = DialogueManager.CreateResourceFromText("~ start\nCharacter: Hello!");
```

This will run the given text through the parser.

If there were syntax errors, the method will fail.

If there were no errors, you can use this ephemeral resource like normal:

```csharp
if (resource != null) DialogueManager.ShowExampleDialogueBalloon(resource, "start");
```

## Examples

There are a few example projects available on [my Itch.io](https://nathanhoad.itch.io) page, all of which include C# versions of the entire project.

# Conditions & Mutations

In order to use conditions and mutations you'll need to have an understanding of how Dialogue Manager uses [State](./variables-and-state.md).

## Conditions

### If/else

You can use conditional blocks to further branch your dialogue. Start a condition line with "if" and then provide an expression. You can compare variables or function results.

Additional conditions use "elif" and you can use "else" to catch any other cases.

```dialogue
if SomeGlobal.some_property >= 10
    Nathan: That property is greater than or equal to 10
elif SomeGlobal.some_other_property == "some value"
    Nathan: Or we might be in here.
else
    Nathan: If neither are true, I'll say this.
```

> [!NOTE]
> To escape a condition line (i.e. if you wanted to start a dialogue line with "if"), you can prefix the condition keyword with a `\` (for example, `\if`).

Conditions can be joined with `and`/`or` and grouped with `(`,`)`. For example:

```dialogue
if something == "a value" and (score < 0 or score > 100)
    Nathan: That condition was true!
```

Responses can also have "if" conditions. Wrap these in `[` and `/]` (sometimes referred to as "self-closing").

```dialogue
Nathan: What would you like?
- This one [if SomeGlobal.some_property == 0 or some_node_in_scope.some_other_property == false /]
    Nathan: Ah, so you want this one?
- Another one [if SomeGlobal.some_method() /] => another_cue
- Nothing => END
```

If using a condition and a goto on a response line, make sure the goto is provided last.

Conditions can also be used inline in a dialogue line when wrapped with "[if condition]" and "[/if]".

```dialogue
Nathan: I have done this [if already_done]once again[/if]
```

For simple this-or-that conditions, you can write them like this:

```dialogue
Nathan: You have {{num_apples}} [if num_apples == 1]apple[else]apples[/if], nice!
```

Randomised lines and randomised jump lines can also have conditions. Conditions for randomised lines go in square brackets after the `%` and before the line's content:

```dialogue
% => some_cue
%2 => some_other_cue
% [if SomeGlobal.some_condition] => another_cue
```

### Match

To shortcut some if/elif/elif/elif chains you use a `match` line:

```dialogue
match SomeGlobal.some_property
    when 1
        Nathan: It is 1.
    when > 5
        Nathan: It is less than 5 (but not 1).
    else
        Nathan: It was something else.
```

### While

You can also start a conditional block with "while". These blocks will loop as long as the condition is true.

```dialogue
while SomeGlobal.some_property < 10
    Nathan: The property is still less than 10 - specifically, it is {{SomeGlobal.some_property}}.
    $> SomeGlobal.some_property += 1
Nathan: Now, we can move on.
```

## Mutations

You can affect state with a line starting with `$>` (`set` and `do` are also supported but are considered deprecated).

```dialogue
if SomeGlobal.has_met_nathan == false
    $> SomeGlobal.animate("Nathan", "Wave")
    Nathan: Hi, I'm Nathan.
    $> SomeGlobal.has_met_nathan = true
Nathan: What can I do for you?
- Tell me more about this dialogue editor
```

In the example above, the dialogue manager would expect a global called `SomeGlobal` to implement a method with the signature `func animate(string, string) -> void`.

Mutations can also be used inline. Inline mutations will be called as the typed out dialogue reaches that point in the text.

```dialogue
Nathan: I'm not sure we've met before [$> wave()]I'm Nathan.
Nathan: I can also emit signals[$> SomeGlobal.some_signal.emit()] inline.
```

Inline mutations that use `await` in their implementation will pause typing of dialogue until they resolve. To ignore awaiting, add a ">" after the "$>" directive - e.g. "[\$>> something()]".

### Skippable mutations

Calling `DialogueManager.skip_mutations()` (for example, when the player presses a "skip" button) will stop waiting for any mutations that are currently running and continue on with the dialogue.

By default, mutation methods that are skipped mid-flight will keep running in the background. To have specific behaviour when a mutation is skipped, start a mutation batch in the method and use it to wait for things:

```gdscript
func walk_to_and_pause(target: Vector2) -> void:
    var batch: DMMutationBatch = DialogueManager.start_mutation_batch()

    navigation_agent.target_position = target
    await batch.wait_for_signal(navigation_agent.navigation_finished)
    await batch.wait_for_seconds(1)

    if batch.is_skipped:
        global_position = target
```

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

> [!IMPORTANT]
> In C#, declare the batch with `using` so that it stops listening for skips when the method ends (see [Skippable mutations in the C# wrapper](./csharp.md#skippable-mutations)).

When mutations are skipped, the current wait and any waits after it return straight away, so the method runs through to its end before the dialogue continues.

> [!WARNING]
> A skipped method that doesn't use a batch is still running when the dialogue moves on, so anything that depends on it finishing happens late. For example, skipping `set name = await_some_name()` continues the dialogue straight away but `name` isn't set until `await_some_name()` eventually returns, and any lines before then will see the old value. Use a batch in methods like that so they can return a value as soon as they are skipped.

> [!NOTE]
> Dialogue Manager doesn't keep track of which mutation a batch belongs to, so `skip_mutations()` skips every batch that is running at the time, including any started from outside of dialogue. If you have more than one dialogue running at the same time then it stops all of them from waiting for their mutations.
>
> That includes dialogue that you have stopped showing while it was still waiting for a mutation (eg. its balloon was freed part way through). That dialogue is still waiting in the background, so a later `skip_mutations()` lets it carry on, running any mutations that come next and emitting `got_dialogue` or `dialogue_ended`.
>
> To close dialogue early without leaving anything waiting, only free the balloon once it isn't waiting for its next line. If it is in the middle of `await get_next_dialogue_line()`, let that call return first (call `skip_mutations()` if you don't want to wait for it) and then free the balloon instead of showing the line.

A batch can also be skipped by itself by calling `batch.skip()`, and it emits `skipped` when it gets skipped.

A batch stops listening for skips once the mutation method that started it has ended. If you keep a batch around for longer than that (eg. in a property), call `batch.finish()` when the mutation is done so that a later skip doesn't affect it.

For everything a batch can do, see the [DMMutationBatch documentation](./api-dmmutationbatch.md).

Skipping a built-in `wait` for input emits `skipped_waiting_for_input` instead of `waited_for_input`, so anything that you show on `waiting_for_input` should be hidden on either of them.

## Extra Game States

You can pass an array of nodes/objects/dictionaries as the `extra_game_states` parameter when [requesting a line of dialogue](./api-dialoguemanager.md#get-next-dialogue-line) which will also be checked for possible mutation methods. Classes should be instantiated, even if their contents are static. Objects are iterated through in the order provided looking for a matching property. Here is an example:

```gdscript
func pirate():
    print("yarrr")

class GameStateClass:
    var pirate_name = "phil"
    func hello():
        print("ahoy")

func _ready() -> void:
    # GameStateClass.new(), not GameStateClass!
    DialogueManager.show_example_dialogue_balloon(load("res://main.dialogue"), "start", [self, { "game" = GameStateClass.new() }]) 
```

```csharp
public void Pirate()
{
    GD.Print("yarrr");
}

public partial class GameStateClass : GodotObject
{
    public string PirateName { get; set; } = "phil";

    public void Hello()
    {
        GD.Print("ahoy");
    }
}

public override void _Ready()
{
    var extraStates = new Godot.Collections.Array<Variant>
    {
        this,
        new Godot.Collections.Dictionary { { "game", new GameStateClass() } }
    };
    DialogueManager.ShowExampleDialogueBalloon(GD.Load<Resource>("res://main.dialogue"), "start", extraStates);
}

```

On the dialogue end, you can call functions directly from objects passed in (for example: `self.pirate()` can be called as `$> pirate()`) or through dereference of member variables or dictionary keys (for example: `$> game.hello()`):

```dialogue
~ start
$> game.hello()
$> pirate()
$> game.pirate_name = "delilah"
$> debug(game.pirate_name)
=> END
```

Extra game states provide references to objects, nodes, or dictionaries that exist outside the dialogue system. Changes made to their properties will persist after the conversation ends. The main difference from locals is that extra game states are accessed directly by name (e.g., `level`), while variables created with `$> locals.variable_name = value` must always be prefixed with `locals.` (e.g., `locals.counter`).

## Signals

Signals can be emitted similarly to how they are emitted in GDScript - by calling `emit` on them.

For example, if `SomeGlobal` has a signal called `some_signal` that has a single string parameter, you can emit it from dialogue like this:

```dialogue
$> SomeGlobal.some_signal.emit("some argument")
```

## Null coalescing

In some cases you might want to refer to properties of an object that may or may not be defined. This is where you can make use of null coalescing:

```dialogue
if some_node_reference?.name == "SomeNode"
    Nathan: Notice the "?." syntax?
```

If `some_node_reference` is null then the whole left side of the comparison will be null and, therefore, not be equal to "SomeNode" and fail. If the null coalescing isn't used here and `some_node_reference` is null then the game will crash.

## State shortcuts

If you want to shorten your references to state from something like `SomeGlobal.some_property` to just `some_property`, there are two ways you can do this.

1. If you use the same state in all of your dialogue, you can set up global state shortcuts in [Settings](./settings.md).
2. Or, if you want different shortcuts per dialogue file, you can add a `using SomeGlobal` clause (for whatever autoload you're using) at the top of your dialogue file.

## Special variables/mutations

There are a couple of special built-in mutations you can use:

- `$> wait(float)` - wait for `float` seconds (this has no effect when used inline).
- `$> debug(...)` - print something to the Output window.

There is also a special property `self` that you can use in dialogue to refer to the `DialogueResource` that is currently being run.

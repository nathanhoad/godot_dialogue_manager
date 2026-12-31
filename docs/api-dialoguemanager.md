# DialogueManager

The main global interface to the Dialogue Manager.

> [!NOTE]
> If you're using C# for your project then have a look at the [C# wrapper](./csharp.md).

## Signals

### Dialogue Ended

```gdscript
signal dialogue_ended(resource: DialogueResource)
```

```csharp
public static event DialogueEndedEventHandler? DialogueEnded;
```

Emitted when the next line of dialogue is empty and provides the calling resource.

### Dialogue Started

```gdscript
signal dialogue_started(resource: DialogueResource)
```

```csharp
public static event DialogueStartedEventHandler? DialogueStarted;
```

Emitted when a dialogue balloon is created by `DialogueManager` and dialogue begins.

### Got Dialogue

```gdscript
signal got_dialogue(line: DialogueLine)
```

```csharp
public static event GotDialogueEventHandler? GotDialogue;
```

Emitted when a dialogue line is found.

### Mutated

```gdscript
signal mutated(mutation: Dictionary)
```

```csharp
public static event MutatedEventHandler? Mutated;
```

Emitted when a mutation line is about to be run (not including `set` lines).

### Mutations Skipped

```gdscript
signal mutations_skipped
```

```csharp
public static event MutationsSkippedEventHandler? MutationsSkipped;
```

Emitted when `skip_mutations()` is called (whether or not anything was running).

### Passed Cue

```gdscript
signal passed_cue(cue: String)
```

```csharp
public static event PassedCueEventHandler? PassedCue;
```

Emitted when a cue marker is passed through.

### Waiting For Input

```gdscript
signal waiting_for_input
```

```csharp
public static event WaitingForInputEventHandler? WaitingForInput;
```

Emitted when waiting for input.

### Waited For Input

```gdscript
signal waited_for_input
```

```csharp
public static event WaitedForInputEventHandler? WaitedForInput;
```

Emitted when waiting for input received input. This is not emitted if the wait is skipped by `skip_mutations()` (listen for `skipped_waiting_for_input` instead).

### Skipped Waiting For Input

```gdscript
signal skipped_waiting_for_input
```

```csharp
public static event SkippedWaitingForInputEventHandler? SkippedWaitingForInput;
```

Emitted when something that was waiting for input stops waiting without receiving any input (eg. it was skipped by `skip_mutations()`). Every `waiting_for_input` is followed by either this or `waited_for_input`.

## Properties

### Get Current Scene

```gdscript
var get_current_scene: Callable = func() -> Node:
```

```csharp
public static Func<Node> GetCurrentScene
```

Tell Dialogue Manager how to resolve what the "current scene" is. If you're using a scene manager then you'll want to override this to pass the scene manager's current scene through.

## Methods

### Show Dialogue Balloon

```gdscript
func show_dialogue_balloon(resource: DialogueResource, cue: String = "", extra_game_states: Array = []) -> Node
```

```csharp
public static Node ShowDialogueBalloon(Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
```

Opens the dialogue balloon configured in settings (or the example balloon if none has been set).

Returns the balloon's base node in case you want to `queue_free()` it yourself.

### Show Dialogue Balloon Scene

```gdscript
func show_dialogue_balloon_scene(balloon_scene: Node | String, resource: DialogueResource, cue: String = "", extra_game_states: Array = []) -> Node
```

```csharp
public static Node ShowDialogueBalloonScene(string balloonScene, Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
```

Opens a dialogue balloon given in `balloon_scene`.

Returns the balloon's base node in case you want to `queue_free()` it yourself.

### Get Next Dialogue Line

```gdscript
func get_next_dialogue_line(resource: DialogueResource, key: String = "", extra_game_states: Array = [], mutation_behaviour: MutationBehaviour = MutationBehaviour.Wait) -> DialogueLine
```

```csharp
public static async Task<DialogueLine?> GetNextDialogueLine(Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null, MutationBehaviour mutation_behaviour = MutationBehaviour.Wait)
```

> [!IMPORTANT]
> Must be used with `await`.

Given a resource and cue/key, it will find the next printable line of dialogue (running mutations along the way unless `mutation_behaviour` is overriden).

Returns a `DialogueLine` or `null`.

Pass an array of nodes/dictionaries as `extra_game_states` in order to temporarily add to the game state shortcuts that are available to conditions and mutations.

You can specify `mutation_behaviour` to be one of the values provided in the `DialogueManager.MutationBehaviour` enum. `Wait` is the default and will `await` any mutation lines. `DoNotWait` will run the mutations but not wait for them before moving to the next line. `Skip` will skip mutations entirely. In most cases, you should leave this as the default.

> [!NOTE]
> The example balloon only supports `Wait`.

### Skip Mutations

```gdscript
func skip_mutations() -> void
```

```csharp
public static void SkipMutations()
```

Stops waiting for any mutations that are currently running (including any built-in `wait` mutations) so that dialogue can continue. This applies to every dialogue that is running at the time, not just one of them.

A skipped mutation method keeps running in the background unless it waits for things using a batch from `start_mutation_batch()`, in which case it runs straight through to its end. See [Skippable mutations](./conditions-and-mutations.md#skippable-mutations).

### Start Mutation Batch

```gdscript
func start_mutation_batch() -> DMMutationBatch
```

```csharp
public static DMMutationBatch StartMutationBatch()
```

Starts a batch of things to wait for that will be skipped the next time `skip_mutations()` is called. Use it inside a mutation method in place of plain `await`s.

Returns a [`DMMutationBatch`](./api-dmmutationbatch.md).

### Show Example Dialogue Balloon

```gdscript
func show_example_dialogue_balloon(resource: DialogueResource, cue: String = "", extra_game_states: Array = []) -> CanvasLayer
```

```csharp
public static CanvasLayer ShowExampleDialogueBalloon(Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
```

Opens the example balloon.

If your game viewport is less than 400, it will open the low res balloon. Otherwise, it will open the usual balloon.

It will close once dialogue runs out.

Returns the example balloon's base CanvasLayer in case you want to free it yourself.

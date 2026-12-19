# DMMutationBatch

A batch of things that a mutation method waits for that can be skipped.

Start one with [`DialogueManager.start_mutation_batch()`](./api-dialoguemanager.md#start-mutation-batch) and use it in place of plain `await`s to make each step of the mutation skippable. See [Skippable mutations](./conditions-and-mutations.md#skippable-mutations) for how they fit together.

> [!NOTE]
> In C#, declare the batch with `using` so that it stops listening for skips when the mutation method ends (see [Skippable mutations in the C# wrapper](./csharp.md#skippable-mutations)).

## Signals

### Skipped

```gdscript
signal skipped
```

```csharp
public event Action? Skipped;
```

Emitted when the batch is skipped.

## Properties

### Is Skipped

```gdscript
var is_skipped: bool
```

```csharp
public bool IsSkipped
```

Whether the batch was skipped.

### Is Finished

```gdscript
var is_finished: bool
```

Whether the batch has been finished (see [`finish`](#finish)). There is no C# equivalent.

## Methods

### Wait For Signal

```gdscript
func wait_for_signal(until: Signal) -> bool
```

```csharp
public Task<bool> WaitForSignal(GodotObject source, StringName signal)
```

> [!IMPORTANT]
> Must be used with `await`.

Waits for a signal, or returns straight away if the batch has been (or gets) skipped.

Returns `false` if the batch was skipped.

### Wait For Seconds

```gdscript
func wait_for_seconds(seconds: float) -> bool
```

```csharp
public Task<bool> WaitForSeconds(double seconds)
```

> [!IMPORTANT]
> Must be used with `await`.

Waits for a number of seconds, or returns straight away if the batch has been (or gets) skipped.

Returns `false` if the batch was skipped.

### Skip

```gdscript
func skip() -> void
```

```csharp
public void Skip()
```

Skips just this batch (without skipping any other mutations). Any current or future waits return straight away.

Does nothing if the batch has already been finished.

### Finish

```gdscript
func finish() -> void
```

```csharp
public void Dispose()
```

Marks the batch as done so that it can't be skipped.

In GDScript, a batch stops listening for skips by itself once nothing referencing it, so this is only needed if the batch is manually kept in a variable somewhere else.

In C#, `Dispose()` is called for you at the end of the method when the batch is declared with `using`. A batch that is never disposed keeps listening for skips (and can emit `Skipped`) until it is garbage collected.

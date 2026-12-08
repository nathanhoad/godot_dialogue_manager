class_name DMMutationBatch extends RefCounted
## A batch of things that a mutation method waits for that can be skipped. Start one with
## [code]DialogueManager.start_mutation_batch()[/code] and use [method wait_for_signal] or
## [method wait_for_seconds] with a regular [code]await[/code] to make each step of the mutation skippable.


## Emitted when the batch is skipped.
signal skipped()


## Whether the batch was skipped.
var is_skipped: bool = false

## Whether the batch has been finished (see [method finish]).
var is_finished: bool = false


func _init() -> void:
	if Engine.has_singleton("DialogueManager"):
		Engine.get_singleton("DialogueManager").mutations_skipped.connect(skip)


## Wait for a signal, or return straight away if this batch has been (or gets) skipped. Returns
## [code]false[/code] if the batch was skipped.
func wait_for_signal(until: Signal) -> bool:
	if is_skipped: return false

	# Each wait gets its own step so that a batch can safely wait for more than one thing at a time
	var step: Step = Step.new()
	# Any arguments that the signal emits are passed along and then discarded by the await
	var on_finish: Callable = step.finished.emit
	until.connect(on_finish)
	skipped.connect(on_finish)
	await step.finished
	skipped.disconnect(on_finish)
	if is_instance_valid(until.get_object()) and until.is_connected(on_finish):
		until.disconnect(on_finish)

	return not is_skipped


## Wait for a number of seconds, or return straight away if this batch has been (or gets) skipped.
## Returns [code]false[/code] if the batch was skipped.
func wait_for_seconds(seconds: float) -> bool:
	if is_skipped: return false

	return await wait_for_signal((Engine.get_main_loop() as SceneTree).create_timer(seconds).timeout)


## Skip the batch. Any current or future calls to [method wait_for_signal] will return straight away.
func skip() -> void:
	if is_skipped or is_finished: return

	is_skipped = true
	skipped.emit()


## Mark the batch as done so that it can no longer be skipped. A batch stops listening for skips by itself
## once nothing is holding on to it, so this is only needed if the batch has been referenced externally.
func finish() -> void:
	is_finished = true


# A single thing that is being waited for.
class Step extends RefCounted:
	# Emitted when the signal being waited for fires or when the batch is skipped.
	signal finished()

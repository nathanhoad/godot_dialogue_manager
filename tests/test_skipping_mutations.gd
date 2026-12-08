extends AbstractTest


signal thing_happened(what: String, how_many: int)
signal other_thing_happened()


var lines: Array[DialogueLine] = []
var steps: PackedStringArray = []
var skipped_count: int = 0
var waited_count: int = 0
var skipped_waiting_count: int = 0


func _before_each() -> void:
	lines.clear()
	steps.clear()
	skipped_count = 0
	waited_count = 0
	skipped_waiting_count = 0
	DialogueManager.mutations_skipped.connect(_on_mutations_skipped)
	DialogueManager.waited_for_input.connect(_on_waited_for_input)
	DialogueManager.skipped_waiting_for_input.connect(_on_skipped_waiting_for_input)


func _after_each() -> void:
	DialogueManager.mutations_skipped.disconnect(_on_mutations_skipped)
	DialogueManager.waited_for_input.disconnect(_on_waited_for_input)
	DialogueManager.skipped_waiting_for_input.disconnect(_on_skipped_waiting_for_input)


func _on_mutations_skipped() -> void:
	skipped_count += 1


func _on_waited_for_input() -> void:
	waited_count += 1


func _on_skipped_waiting_for_input() -> void:
	skipped_waiting_count += 1


func _get_line(resource: DialogueResource) -> void:
	lines.append(await resource.get_next_dialogue_line("start", [self]))


# Count the mutations that the dialogue manager is currently waiting for.
func _get_pending_mutation_count() -> int:
	var count: int = 0
	for connection: Dictionary in DialogueManager.mutations_skipped.get_connections():
		if (connection.callable as Callable).get_object() is DMPendingMutation:
			count += 1
	return count


# Count the batches that are listening for skips (other things can be connected to the signal too).
func _get_listening_batch_count() -> int:
	var count: int = 0
	for connection: Dictionary in DialogueManager.mutations_skipped.get_connections():
		if (connection.callable as Callable).get_object() is DMMutationBatch:
			count += 1
	return count


func _wait_frames(count: int) -> void:
	for i: int in range(count):
		await Engine.get_main_loop().process_frame


func plain_mutation() -> void:
	steps.append("started")
	await other_thing_happened
	steps.append("finished")


func skippable_mutation() -> void:
	var batch: DMMutationBatch = DialogueManager.start_mutation_batch()
	steps.append("started")
	if await batch.wait_for_signal(thing_happened):
		steps.append("first")
	if await batch.wait_for_signal(other_thing_happened):
		steps.append("second")
	if await batch.wait_for_seconds(60):
		steps.append("third")
	steps.append("skipped" if batch.is_skipped else "finished")


func test_can_skip_a_plain_mutation() -> void:
	var resource: DialogueResource = create_resource("
~ start
do plain_mutation()
Nathan: After mutation.
=> END")

	_get_line(resource)
	await _wait_frames(2)

	assert(lines.size() == 0, "Should be waiting for the mutation.")

	DialogueManager.skip_mutations()
	await _wait_frames(3)

	assert(skipped_count == 1, "Should emit mutations_skipped.")
	assert(lines.size() == 1 and lines[0].text == "After mutation.", "Should continue to the next line.")
	assert(steps == PackedStringArray(["started"]), "Mutation should still be running in the background.")

	other_thing_happened.emit()

	assert(steps == PackedStringArray(["started", "finished"]), "Mutation should finish in the background.")
	assert(_get_pending_mutation_count() == 0, "Should have no pending mutations.")


func test_can_skip_through_remaining_waits() -> void:
	var resource: DialogueResource = create_resource("
~ start
do skippable_mutation()
Nathan: After mutation.
=> END")

	_get_line(resource)
	await _wait_frames(2)

	thing_happened.emit("something", 2)
	await _wait_frames(2)

	assert(steps == PackedStringArray(["started", "first"]), "Should have passed the first wait.")
	assert(lines.size() == 0, "Should still be waiting for the mutation.")

	DialogueManager.skip_mutations()

	assert(steps == PackedStringArray(["started", "first", "skipped"]), "Should run straight through to the end.")
	assert(not other_thing_happened.has_connections(), "Should have stopped listening to the signal.")

	await _wait_frames(3)

	assert(lines.size() == 1 and lines[0].text == "After mutation.", "Should continue to the next line.")
	assert(_get_listening_batch_count() == 0, "Should have cleaned up the batch.")
	assert(_get_pending_mutation_count() == 0, "Should have no pending mutations.")


func test_waits_normally_when_not_skipped() -> void:
	var resource: DialogueResource = create_resource("
~ start
do skippable_mutation()
Nathan: After mutation.
=> END")

	_get_line(resource)
	await _wait_frames(2)

	thing_happened.emit("something", 2)
	await _wait_frames(2)
	other_thing_happened.emit()
	await _wait_frames(2)

	assert(steps == PackedStringArray(["started", "first", "second"]), "Should have passed both signals.")
	assert(lines.size() == 0, "Should still be waiting for the timer.")
	assert(not thing_happened.has_connections(), "Should have stopped listening to the first signal.")

	DialogueManager.skip_mutations()
	await _wait_frames(3)

	assert(lines.size() == 1, "Should continue to the next line.")


func test_can_skip_built_in_waits() -> void:
	var resource: DialogueResource = create_resource("
~ start
do wait(60)
do wait(\"ui_accept\")
Nathan: After waiting.
=> END")

	_get_line(resource)
	await _wait_frames(2)

	DialogueManager.skip_mutations()
	await _wait_frames(3)

	assert(lines.size() == 0, "Should only skip the mutation that was running.")
	assert(_get_pending_mutation_count() == 1, "Should only be waiting for the second mutation.")
	assert(DMWaiter.all_waiters.size() == 1, "Should now be waiting for input.")

	DialogueManager.skip_mutations()
	await _wait_frames(3)

	assert(lines.size() == 1 and lines[0].text == "After waiting.", "Should continue to the next line.")
	assert(DMWaiter.all_waiters.size() == 0, "Should have no waiters left.")
	assert(waited_count == 0, "Should not emit waited_for_input for a skipped wait.")
	assert(skipped_waiting_count == 1, "Should emit skipped_waiting_for_input for the skipped wait for input (and not the timer).")
	assert(skipped_count == 2, "Should emit mutations_skipped for each skip.")


func test_only_skips_mutations_that_are_running() -> void:
	var resource: DialogueResource = create_resource("
~ start
do skippable_mutation()
do skippable_mutation()
Nathan: After mutations.
=> END")

	_get_line(resource)
	await _wait_frames(2)

	DialogueManager.skip_mutations()
	await _wait_frames(3)

	assert(steps == PackedStringArray(["started", "skipped", "started"]), "Should only skip the first mutation.")
	assert(lines.size() == 0, "Should be waiting for the second mutation.")

	DialogueManager.skip_mutations()
	await _wait_frames(3)

	assert(steps == PackedStringArray(["started", "skipped", "started", "skipped"]), "Should skip the second mutation.")
	assert(lines.size() == 1 and lines[0].text == "After mutations.", "Should continue to the next line.")


func test_can_use_batches_outside_of_dialogue() -> void:
	skippable_mutation()
	thing_happened.emit("something", 2)

	assert(steps == PackedStringArray(["started", "first"]), "Should wait for signals as normal.")

	DialogueManager.skip_mutations()

	assert(steps == PackedStringArray(["started", "first", "skipped"]), "Should be skipped along with everything else.")
	assert(_get_listening_batch_count() == 0, "Should have cleaned up the batch.")


func test_can_skip_a_manually_created_batch() -> void:
	var batch: DMMutationBatch = DMMutationBatch.new()

	DialogueManager.skip_mutations()

	assert(batch.is_skipped, "Should be skipped without needing to be connected.")


func test_can_skip_a_single_batch() -> void:
	skippable_mutation()

	var other_batch: DMMutationBatch = DialogueManager.start_mutation_batch()
	other_batch.skip()

	assert(other_batch.is_skipped, "Should skip the batch.")
	assert(not await other_batch.wait_for_seconds(60), "Should not wait for anything once skipped.")
	assert(steps == PackedStringArray(["started"]), "Should not skip any other batches.")

	DialogueManager.skip_mutations()


func test_finished_batches_are_not_skipped() -> void:
	var batch: DMMutationBatch = DialogueManager.start_mutation_batch()
	var batch_skipped_count: Array[int] = [0]
	batch.skipped.connect(func() -> void: batch_skipped_count[0] += 1)

	batch.finish()

	assert(batch.is_finished, "Should be finished.")

	DialogueManager.skip_mutations()
	batch.skip()

	assert(not batch.is_skipped, "Should not be skipped once finished.")
	assert(batch_skipped_count[0] == 0, "Should not emit skipped once finished.")


func test_can_skip_inline_mutations() -> void:
	var resource: DialogueResource = create_resource("
~ start
Nathan: Before[do plain_mutation()] after.
=> END")

	var label: DialogueLabel = load("res://addons/dialogue_manager/nodes/dialogue_label/dialogue_label.tscn").instantiate()
	Engine.get_main_loop().current_scene.add_child(label)
	label.seconds_per_step = 0.001
	label.dialogue_line = await resource.get_next_dialogue_line("start", [self])

	label.type_out()
	await _wait_frames(30)

	assert(steps == PackedStringArray(["started"]), "Should have started the inline mutation.")
	assert(label.visible_characters == 6, "Should be waiting for the inline mutation.")

	DialogueManager.skip_mutations()
	await _wait_frames(30)

	assert(label.visible_characters == label.get_total_character_count(), "Should type the rest of the line once the mutation is skipped.")
	assert(_get_pending_mutation_count() == 0, "Should have no pending mutations.")

	other_thing_happened.emit()
	label.queue_free()


func test_non_blocking_mutations_have_nothing_to_skip() -> void:
	var resource: DialogueResource = create_resource("
~ start
do! plain_mutation()
Nathan: After mutation.
=> END")

	_get_line(resource)
	await _wait_frames(5)

	assert(lines.size() == 1 and lines[0].text == "After mutation.", "Should not wait for the mutation.")
	assert(steps == PackedStringArray(["started"]), "Mutation should be running in the background.")
	assert(_get_pending_mutation_count() == 0, "Should have nothing to stop waiting for.")

	other_thing_happened.emit()


func test_can_wait_for_things_in_parallel() -> void:
	var batch: DMMutationBatch = DialogueManager.start_mutation_batch()
	var results: Dictionary[String, bool] = {}
	var wait: Callable = func(key: String, until: Signal) -> void:
		results[key] = await batch.wait_for_signal(until)

	wait.call("first", thing_happened)
	wait.call("same", thing_happened)
	wait.call("other", other_thing_happened)

	thing_happened.emit("something", 2)

	assert(results == { "first": true, "same": true }, "Should only finish the waits for that signal.")

	batch.skip()

	assert(results == { "first": true, "same": true, "other": false }, "Should skip the remaining wait.")
	assert(not thing_happened.has_connections() and not other_thing_happened.has_connections(), "Should have stopped listening to the signals.")
	assert(not batch.skipped.has_connections(), "Should have cleaned up every wait.")


func test_mutations_that_do_not_wait_are_not_pending() -> void:
	var resource: DialogueResource = create_resource("
~ start
do plain_mutation()
Nathan: After mutation.
=> END")

	lines.append(await resource.get_next_dialogue_line("start", [self], DMConstants.MutationBehaviour.DoNotWait))

	assert(lines[0].text == "After mutation.", "Should not wait for the mutation.")
	assert(steps == PackedStringArray(["started"]), "Mutation should be running in the background.")
	assert(_get_pending_mutation_count() == 0, "Should have nothing to stop waiting for.")

	other_thing_happened.emit()


func test_can_skip_through_csharp_waits() -> void:
	var resource: DialogueResource = create_resource("
~ start
do CSharpState.SkippableMutation()
Nathan: After mutation.
=> END")

	_get_line(resource)
	await _wait_frames(5)

	assert(CSharpState.SkippableSteps == "started", "Should be waiting for the signal.")
	var skipped_event_count: int = CSharpState.SkippedEventCount
	var mutations_skipped_event_count: int = CSharpState.MutationsSkippedEventCount

	CSharpState.emit_signal("ThingHappened", "something")
	await _wait_frames(2)

	assert(CSharpState.SkippableSteps == "started,first", "Should have passed the first wait.")
	assert(lines.size() == 0, "Should still be waiting for the mutation.")

	DialogueManager.skip_mutations()

	assert(CSharpState.SkippableSteps == "started,first,skipped", "Should run straight through to the end.")
	assert(CSharpState.SkippedEventCount == skipped_event_count + 1, "Should emit the Skipped event.")
	assert(CSharpState.MutationsSkippedEventCount == mutations_skipped_event_count + 1, "Should emit the MutationsSkipped event.")

	await _wait_frames(3)

	assert(lines.size() == 1 and lines[0].text == "After mutation.", "Should continue to the next line.")
	assert(_get_pending_mutation_count() == 0, "Should have no pending mutations.")


func test_finished_csharp_batches_are_not_skipped() -> void:
	var resource: DialogueResource = create_resource("
~ start
do CSharpState.ShortSkippableMutation()
Nathan: After mutation.
=> END")

	_get_line(resource)
	await _wait_frames(5)

	var skipped_event_count: int = CSharpState.SkippedEventCount

	CSharpState.emit_signal("ThingHappened", "something")
	await _wait_frames(5)

	assert(lines.size() == 1 and lines[0].text == "After mutation.", "Should finish the mutation without skipping.")

	DialogueManager.skip_mutations()

	assert(CSharpState.SkippedEventCount == skipped_event_count, "Should not emit the Skipped event once the mutation has finished.")


func test_csharp_events_do_not_need_a_batch() -> void:
	var mutations_skipped_event_count: int = CSharpState.MutationsSkippedEventCount

	DialogueManager.skip_mutations()

	assert(CSharpState.MutationsSkippedEventCount == mutations_skipped_event_count + 1, "Should emit the MutationsSkipped event without anything else having used the C# dialogue manager.")

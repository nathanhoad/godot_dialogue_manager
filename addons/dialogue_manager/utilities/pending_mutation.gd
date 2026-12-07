class_name DMPendingMutation extends RefCounted
## Used internally to stop waiting for a mutation that gets skipped.


## Emitted when the dialogue has stopped waiting for the mutation (it either finished or was skipped).
signal finished()


## Whether the dialogue has stopped waiting for the mutation.
var is_finished: bool = false


## Mark the mutation as no longer being waited for.
func finish() -> void:
	if is_finished: return

	is_finished = true
	finished.emit()

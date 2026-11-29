@tool

@icon("uid://dppsuhlvbcbjc")

## A special [Area3D] node to hold information about starting dialogue.
##
## Assuming [code]dialogue_resource[/code] and [code]cue[/code] have been configured you can
## call [method action] on this node at runtime to start dialogue.
class_name DialogueActionable3D extends Area3D


## Emitted when this [DialogueActionable3D] has [method action] called on it.
signal actioned()

## Emitted when the [DialogueResource] associated with this [DialogueActionable2D] ends. [b]NOTE:[/b] The
## signal is also emitted if the same resource is used for multiple [DialogueActionable2D] nodes in the tree.
signal dialogue_ended()


## The [DialogueResource] to use when starting dialogue.
@export var dialogue_resource: DialogueResource = null:
	set(value):
		dialogue_resource = value
		if dialogue_resource == null:
			dialogue_cue = ""
		notify_property_list_changed()
	get:
		return dialogue_resource

## The target cue to start dialogue from.
@export var dialogue_cue: String = ""
## The dialogue balloon to instantiate when actioning. Uses the default one if none specified.
@export var dialogue_balloon: PackedScene
## Auto start the dialogue when the scene starts.
@export var action_when_scene_starts: bool = false
## Auto start when a body enters.
@export var action_when_body_enters: bool = false

## The dialogue balloon that was last used by calling [method action] (if there was one).
var last_used_dialogue_balloon: Node


func _ready() -> void:
	if not Engine.is_editor_hint():
		add_to_group("dialogue_actionables")
		Engine.get_singleton("DialogueManager").dialogue_ended.connect(_on_dialogue_ended)

		if action_when_scene_starts:
			action()

		if action_when_body_enters:
			body_entered.connect(func(_body: Node) -> void: action())


## Called by [method action] to (generally) start dialogue. Override this if you need to do something
## different.
func _action() -> void:
	if is_instance_valid(dialogue_resource) and not dialogue_cue.is_empty():
		var dm: Node = Engine.get_singleton("DialogueManager")
		var extra_game_states: Array = [{ actionable = self }, owner]
		if is_instance_valid(dialogue_balloon):
			last_used_dialogue_balloon = dm.show_dialogue_balloon_scene(dialogue_balloon, dialogue_resource, dialogue_cue, extra_game_states)
		else:
			last_used_dialogue_balloon = dm.show_dialogue_balloon(dialogue_resource, dialogue_cue, extra_game_states)


#region Public


## Action this [DialogueActionable3D]. If a [DialogueResource] and cue have been set on this node then
## it will start dialogue.
func action() -> void:
	_action()
	actioned.emit()


## Find the nearest [DialogueActionable3D] to a given position.
static func get_nearest_actionable_to(target_position: Vector3) -> DialogueActionable3D:
	var nearest_distance: float = INF
	var nearest_actionable: DialogueActionable3D = null
	var actionables: Array[Node] = (Engine.get_main_loop() as SceneTree).get_nodes_in_group("dialogue_actionables")
	for actionable: DialogueActionable3D in actionables:
		var distance: float = actionable.global_position.distance_squared_to(target_position)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest_actionable = actionable

	return nearest_actionable


#endregion

#region Signals


func _on_dialogue_ended(ending_dialogue_resource: DialogueResource) -> void:
	if ending_dialogue_resource == dialogue_resource:
		dialogue_ended.emit()


#endregion

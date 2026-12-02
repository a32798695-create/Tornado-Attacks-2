class_name BasementHatch
extends Node3D
## Interactable storm-cellar hatch (group `interactable`). Two instances per basement:
## the floor hatch upstairs (going_down = true) and the ladder in the basement (going_down = false).
## interact() teleports the actor between the door area and the basement hide point.

## true: upstairs hatch that leads down; false: ladder in the basement that leads up.
var going_down := true
## World-space destination of the teleport.
var target := Vector3.ZERO
## Owning Building (may be null).
var building: Node3D = null


func _ready() -> void:
	add_to_group(GameConst.GROUP_INTERACTABLE)


func get_interaction_text(_actor: Node3D) -> String:
	return "Спуститься в подвал" if going_down else "Подняться наверх"


func interact(actor: Node3D) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	if actor.has_method(&"teleport_to"):
		actor.call(&"teleport_to", target)
	else:
		actor.global_position = target
		if actor is CharacterBody3D:
			(actor as CharacterBody3D).velocity = Vector3.ZERO
		elif actor is RigidBody3D:
			(actor as RigidBody3D).linear_velocity = Vector3.ZERO
	Audio.play_3d(&"wood_impact", global_position, -6.0)
	if actor.is_in_group(GameConst.GROUP_PLAYER):
		Events.hud_message.emit("Вы в подвале — здесь безопасно" if going_down else "Вы поднялись наверх", 2.0)

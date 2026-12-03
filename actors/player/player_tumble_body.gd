class_name PlayerTumbleBody
extends RigidBody3D
## Physical stand-in for the player's body while knocked down, tumbling or dead (Agent 6).
## A 75 kg capsule on LAYER_PLAYER that inherits the player's velocity; the Player pushes it every
## tick with Aero.apply_wind (incl. the tornado updraft) and measures impacts from its velocity change.
## Pools hits it with debris like any body: the hit is forwarded to the owning player.

const RADIUS := 0.28
const HEIGHT := 1.75
const BODY_MASS := 75.0

## The owning Player (duck-typed: needs apply_debris_hit()).
var player: Node = null


func _init() -> void:
	mass = BODY_MASS
	collision_layer = GameConst.LAYER_PLAYER
	collision_mask = GameConst.MASK_CHARACTER
	continuous_cd = true
	can_sleep = false
	linear_damp = 0.05
	angular_damp = 0.8
	var mat := PhysicsMaterial.new()
	mat.friction = 0.75
	mat.bounce = 0.05
	physics_material_override = mat
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = RADIUS
	cap.height = HEIGHT
	cs.shape = cap
	add_child(cs)


func apply_debris_hit(impulse: float, position: Vector3, velocity: Vector3) -> void:
	if is_instance_valid(player) and player.has_method(&"apply_debris_hit"):
		player.apply_debris_hit(impulse, position, velocity)

class_name ShelterZone
extends Area3D
## A box-shaped volume that protects whoever is inside from wind and debris (FROZEN CONTRACT).
##
## Created by the World (Agent 2) inside buildings (interior rooms) and basements.
## Queried by Player (Agent 6) and NPC AI (Agent 7) through `WorldIndex.get_protection_at(pos)`
## and `WorldIndex.find_nearest_shelter(...)`.
##
## Protection 0 = fully exposed, 1 = perfectly safe. Effective wind on a body inside =
##   Wind.get_wind(pos) * (1.0 - protection)

## Full box size in local space (centered on the node origin).
@export var size: Vector3 = Vector3(4.0, 3.0, 4.0)
## Protection when the owning building is intact.
@export_range(0.0, 1.0) var base_protection: float = 0.5
## Basements keep their protection even when the building above is razed.
@export var is_basement: bool = false
## Max number of NPCs that will try to hide here.
@export var capacity: int = 6

## Building node that owns this zone (Agent 2 `Building`); may be null for standalone shelters.
var building: Node3D = null
## World-space point an actor walks to in order to enter (outside the front door / basement hatch).
var entry_point: Vector3 = Vector3.ZERO
## Where an actor stands/crouches once inside (world space). Defaults to the zone centre.
var hide_point: Vector3 = Vector3.ZERO
var occupants: int = 0


func _ready() -> void:
	add_to_group(GameConst.GROUP_SHELTER)
	collision_layer = GameConst.LAYER_TRIGGER
	collision_mask = GameConst.LAYER_PLAYER | GameConst.LAYER_NPC
	monitoring = false   # queries are geometric (contains_point); no physics callbacks needed
	monitorable = true
	if get_child_count() == 0:
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		cs.shape = box
		add_child(cs)
	if hide_point == Vector3.ZERO:
		hide_point = global_position + Vector3(0.0, -size.y * 0.5 + 0.1, 0.0)
	if entry_point == Vector3.ZERO:
		entry_point = global_position
	WorldIndex.register_shelter(self)


func _exit_tree() -> void:
	WorldIndex.unregister_shelter(self)


func contains_point(world_pos: Vector3) -> bool:
	var p := global_transform.affine_inverse() * world_pos
	var h := size * 0.5
	return absf(p.x) <= h.x and absf(p.y) <= h.y and absf(p.z) <= h.z


## Current protection, degraded by the owning building's damage stage.
func get_protection() -> float:
	if is_basement:
		return base_protection
	if building == null or not is_instance_valid(building):
		return base_protection
	var stage: int = building.get("damage_stage") if building.get("damage_stage") != null else 0
	match stage:
		GameConst.DamageStage.INTACT:
			return base_protection
		GameConst.DamageStage.WINDOWS_BROKEN:
			return base_protection * 0.7
		GameConst.DamageStage.ROOF_TORN:
			return base_protection * 0.3
		_:
			return 0.0


func has_room() -> bool:
	return occupants < capacity and get_protection() > 0.2

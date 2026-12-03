extends CharacterBody3D
## TEST-ONLY stand-in for the Player (group `player`): static, counts debris hits.

var health := GameConst.PLAYER_MAX_HEALTH
var hits := 0
var hit_impulse := 0.0


func _ready() -> void:
	add_to_group(GameConst.GROUP_PLAYER)
	collision_layer = GameConst.LAYER_PLAYER
	collision_mask = GameConst.MASK_CHARACTER
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	cs.shape = cap
	cs.position = Vector3(0.0, 0.9, 0.0)
	add_child(cs)


func apply_debris_hit(impulse: float, _position: Vector3, _velocity: Vector3) -> void:
	hits += 1
	hit_impulse += impulse
	health = maxf(health - impulse * 0.002, 0.0)


func is_in_vehicle() -> bool:
	return false


func get_protection() -> float:
	return WorldIndex.get_protection_at(global_position)

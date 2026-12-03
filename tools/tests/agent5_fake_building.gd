extends Node3D
## Minimal stand-in for Agent 2's Building (duck-typed parts only), used only by agent5_test:
## a tall pillar registered in WorldIndex so lightning can pick it as a near-strike target.

var height: float = 45.0
var footprint: Vector2 = Vector2(8.0, 8.0)


func _ready() -> void:
	add_to_group(GameConst.GROUP_BUILDING)
	WorldIndex.register_building(self)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(footprint.x, height, footprint.y)
	mi.mesh = bm
	mi.position = Vector3(0.0, height * 0.5, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.56, 0.6)
	mi.material_override = mat
	add_child(mi)


func _exit_tree() -> void:
	WorldIndex.unregister_building(self)


func get_center() -> Vector3:
	return global_position + Vector3(0.0, height * 0.5, 0.0)


func get_world_aabb() -> AABB:
	return AABB(global_position - Vector3(footprint.x * 0.5, 0.0, footprint.y * 0.5), Vector3(footprint.x, height, footprint.y))

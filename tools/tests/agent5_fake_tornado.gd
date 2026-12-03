extends Node3D
## Minimal stand-in for Agent 4's Tornado (wind-source contract), used only by agent5_test.
## Rankine vortex with radial inflow and a core updraft, plus a dark cone as a visual proxy.

var core_radius: float = 60.0
var intensity: float = 0.8
var vmax: float = 95.0


func _ready() -> void:
	add_to_group(GameConst.GROUP_TORNADO)
	Wind.register_source(self)
	var cone := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 70.0
	cm.bottom_radius = 12.0
	cm.height = 250.0
	cm.radial_segments = 24
	cone.mesh = cm
	cone.position = Vector3(0.0, 125.0, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.17, 0.17)
	mat.roughness = 1.0
	cone.material_override = mat
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(cone)


func _exit_tree() -> void:
	Wind.unregister_source(self)


func sample_wind(pos: Vector3) -> Vector3:
	var dx := pos.x - global_position.x
	var dz := pos.z - global_position.z
	var r := maxf(sqrt(dx * dx + dz * dz), 0.5)
	var vt := vmax * intensity * (r / core_radius if r < core_radius else core_radius / r)
	var tangential := Vector3(-dz, 0.0, dx) / r * vt
	var inflow := Vector3(-dx, 0.0, -dz) / r * vt * 0.3
	var up := Vector3.UP * (vt * 0.5 if r < core_radius else 0.0)
	return tangential + inflow + up


func get_influence_radius() -> float:
	return core_radius * 10.0


func get_core_radius() -> float:
	return core_radius


func get_intensity() -> float:
	return intensity


func get_velocity() -> Vector3:
	return Vector3.ZERO


func get_ef_rating() -> int:
	return 5

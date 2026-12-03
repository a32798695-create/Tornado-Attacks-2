extends Node3D
## TEST-ONLY tornado stand-in for Agent 7's tests: a moving Rankine vortex registered with Wind
## (sample_wind / get_influence_radius / get_core_radius / get_intensity / get_velocity /
## get_ef_rating), group `tornado`, with radial inflow and a core updraft. No visuals.

var velocity: Vector3 = Vector3.ZERO
var core_radius: float = 25.0
var vmax: float = 80.0
var intensity: float = 1.0
var influence: float = 400.0
var inflow: float = 0.35
var updraft: float = 0.5


func _ready() -> void:
	add_to_group(GameConst.GROUP_TORNADO)
	Wind.register_source(self)


func _exit_tree() -> void:
	Wind.unregister_source(self)


func _physics_process(delta: float) -> void:
	global_position += velocity * delta


func sample_wind(pos: Vector3) -> Vector3:
	var d := pos - global_position
	d.y = 0.0
	var r := d.length()
	var vm := vmax * intensity
	if r < 0.01:
		return Vector3.UP * vm * updraft
	var vt := vm * (r / core_radius) if r < core_radius else vm * core_radius / r
	var radial := d / r
	var w := Vector3(-radial.z, 0.0, radial.x) * vt - radial * vt * inflow
	if r < core_radius * 1.5:
		w.y = vm * updraft * (1.0 - r / (core_radius * 1.5))
	return w * clampf((influence - r) / 60.0, 0.0, 1.0)


func get_influence_radius() -> float:
	return influence


func get_core_radius() -> float:
	return core_radius


func get_intensity() -> float:
	return intensity


func get_velocity() -> Vector3:
	return velocity


func get_ef_rating() -> int:
	return 5

extends Node3D
## TEST-ONLY wind source for tools/tests/agent6_test (Agent 6). Implements the Wind-source contract
## (sample_wind / get_influence_radius / get_core_radius / get_intensity / get_velocity /
## get_ef_rating) in two modes:
##   UNIFORM — a "wind tunnel" disc of constant wind (`direction` · `speed`) with a soft 3 m edge;
##   VORTEX  — a Rankine vortex (Vmax = `speed`, core = `radius`) with radial inflow and a core updraft,
##             like the real Tornado of Agent 4.

enum Mode { UNIFORM, VORTEX }

var mode: int = Mode.UNIFORM
var direction: Vector3 = Vector3.RIGHT
var speed: float = 0.0
var radius: float = 15.0
var inflow: float = 0.35
var updraft: float = 0.6


func _ready() -> void:
	Wind.register_source(self)


func _exit_tree() -> void:
	Wind.unregister_source(self)


func sample_wind(pos: Vector3) -> Vector3:
	var d := pos - global_position
	d.y = 0.0
	var r := d.length()
	if mode == Mode.UNIFORM:
		if r > radius:
			return Vector3.ZERO
		return direction.normalized() * speed * clampf((radius - r) / 3.0, 0.0, 1.0)
	var rc := maxf(radius, 1.0)
	if r < 0.01:
		return Vector3.UP * speed * updraft
	var vt := speed * (r / rc if r < rc else rc / r)
	var radial := d / r
	var w := Vector3(-radial.z, 0.0, radial.x) * vt - radial * vt * inflow
	if r < rc * 1.2:
		w.y += speed * updraft * (1.0 - r / (rc * 1.2)) * clampf(1.0 - (pos.y - global_position.y) / 250.0, 0.0, 1.0)
	return w


func get_influence_radius() -> float:
	return radius * (1.5 if mode == Mode.UNIFORM else 12.0)


func get_core_radius() -> float:
	return radius


func get_intensity() -> float:
	return clampf(speed / 120.0, 0.0, 1.0)


func get_velocity() -> Vector3:
	return Vector3.ZERO


func get_ef_rating() -> int:
	return Aero.ef_rating(speed)

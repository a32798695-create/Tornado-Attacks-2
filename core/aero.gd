class_name Aero
extends RefCounted
## Aerodynamics helpers shared by every system that pushes bodies with wind (FROZEN CONTRACT).
## Wind is ALWAYS sampled through the `Wind` autoload; these helpers only turn it into forces.

## Quadratic drag: F = 0.5 * rho * Cd * A * |v_rel| * v_rel   (Newtons)
static func drag_force(wind: Vector3, body_velocity: Vector3, area: float, cd: float) -> Vector3:
	var rel := wind - body_velocity
	return rel * rel.length() * (0.5 * GameConst.AIR_DENSITY * cd * area)


## Dynamic pressure q = 0.5 * rho * v^2   (Pa)
static func dynamic_pressure(speed: float) -> float:
	return 0.5 * GameConst.AIR_DENSITY * speed * speed


## Upward lift of flat objects (roof panels, sheets, signs) caught by horizontal wind.
static func plate_lift(wind: Vector3, body_velocity: Vector3, area: float, cl: float = 0.6) -> Vector3:
	var rel := wind - body_velocity
	var horiz := Vector2(rel.x, rel.z).length()
	return Vector3.UP * (0.5 * GameConst.AIR_DENSITY * cl * area * horiz * horiz)


## Applies drag (+ optional lift) to a rigid body, clamped to `max_accel` (m/s^2) for solver stability.
## Also adds a small tumbling torque so debris spins realistically.
static func apply_wind(body: RigidBody3D, wind: Vector3, area: float, cd: float, lift_cl: float = 0.0, max_accel: float = 350.0) -> void:
	if body.freeze:
		return
	var f := drag_force(wind, body.linear_velocity, area, cd)
	if lift_cl > 0.0:
		f += plate_lift(wind, body.linear_velocity, area, lift_cl)
	var max_f := max_accel * body.mass
	var len := f.length()
	if len > max_f:
		f *= max_f / len
	if len > 1.0:
		body.apply_central_force(f)
		# tumble: torque perpendicular to the relative flow, scaled with body size
		var axis := (wind - body.linear_velocity).cross(Vector3.UP)
		if axis.length_squared() > 0.0001:
			body.apply_torque(axis.normalized() * minf(len, max_f) * 0.05 * sqrt(area))


## Enhanced Fujita rating for a 3-second gust speed (m/s). Returns -1 below EF0.
static func ef_rating(speed_ms: float) -> int:
	if speed_ms < 29.0:
		return -1
	if speed_ms < 38.0:
		return 0
	if speed_ms < 50.0:
		return 1
	if speed_ms < 61.0:
		return 2
	if speed_ms < 74.0:
		return 3
	if speed_ms < 90.0:
		return 4
	return 5


static func ms_to_kmh(speed_ms: float) -> float:
	return speed_ms * 3.6

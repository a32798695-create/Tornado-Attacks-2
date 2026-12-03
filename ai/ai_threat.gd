class_name AIThreat
extends RefCounted
## Threat assessment shared by pedestrians and drivers: nearest tornado (Wind source), its track,
## and a 0..1 danger score from distance, approach and intensity.

## source instance id -> [last position, last time]
static var _track := {}


static func source_velocity(src: Node3D) -> Vector3:
	if src.has_method(&"get_velocity"):
		var v: Variant = src.call(&"get_velocity")
		if v is Vector3:
			return v
	var id := src.get_instance_id()
	var now := Time.get_ticks_msec() * 0.001
	var p := src.global_position
	var vel := Vector3.ZERO
	if _track.has(id):
		var rec: Array = _track[id]
		var dt := now - float(rec[1])
		if dt > 0.05:
			vel = (p - (rec[0] as Vector3)) / dt
			_track[id] = [p, now]
		else:
			vel = rec[2] if rec.size() > 2 else Vector3.ZERO
			return vel
		rec = _track[id]
		rec.append(vel)
	else:
		_track[id] = [p, now, Vector3.ZERO]
	return vel


## {src, pos, dist, core, heading (unit, horizontal or ZERO), approach (−1..1), threat (0..1)}
static func assess(pos: Vector3) -> Dictionary:
	var src := Wind.get_nearest_source(pos)
	if src == null:
		return {"src": null, "pos": Vector3.INF, "dist": INF, "core": 0.0, "heading": Vector3.ZERO, "approach": 0.0, "threat": 0.0}
	var tp := src.global_position
	var to_me := Vector3(pos.x - tp.x, 0.0, pos.z - tp.z)
	var dist := to_me.length()
	var core := float(src.call(&"get_core_radius")) if src.has_method(&"get_core_radius") else 50.0
	var intensity := float(src.call(&"get_intensity")) if src.has_method(&"get_intensity") else 1.0
	var v := source_velocity(src)
	v.y = 0.0
	var heading := v.normalized() if v.length() > 0.5 else Vector3.ZERO
	var approach := heading.dot(to_me / maxf(dist, 0.001)) if heading != Vector3.ZERO else 0.0
	var d_eff := maxf(dist - core, 0.0)
	var prox := clampf(1.0 - d_eff / 700.0, 0.0, 1.0)
	var threat := pow(prox, 1.3) * (0.6 + 0.4 * (approach * 0.5 + 0.5)) * (0.4 + 0.6 * clampf(intensity, 0.0, 1.0))
	if dist < core * 2.0:
		threat += 0.3
	return {"src": src, "pos": tp, "dist": dist, "core": core, "heading": heading, "approach": approach, "threat": clampf(threat, 0.0, 1.0)}


## Escape direction: perpendicular to the tornado track (to the side we are already on),
## blended with "straight away".
static func flee_direction(pos: Vector3, info: Dictionary) -> Vector3:
	if info.get("src") == null:
		return Vector3.ZERO
	var tp: Vector3 = info["pos"]
	var away := Vector3(pos.x - tp.x, 0.0, pos.z - tp.z)
	away = away.normalized() if away.length_squared() > 0.0001 else Vector3.RIGHT
	var h: Vector3 = info["heading"]
	if h == Vector3.ZERO:
		return away
	var perp := Vector3(-h.z, 0.0, h.x)
	if perp.dot(away) < 0.0:
		perp = -perp
	return (perp * 0.75 + away * 0.55).normalized()

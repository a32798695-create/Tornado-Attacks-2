extends RefCounted
## Vehicles near a tornado (OWNER: Agent 4). Vehicles apply wind to themselves (Agent 6); here we
##  * wake parked/sleeping vehicles inside the tornado's influence (sleeping = false), and
##  * call vehicle.wreck() (duck-typed) when a vehicle stays in > WRECK_WIND for > WRECK_TIME.
## Heavy debris impacts wreck vehicles too — handled in Pools (accumulated impulse).

const WRECK_WIND := 85.0
const WRECK_TIME := 2.0
const WAKE_FACTOR := 0.8
const EXPOSURE_META := &"a4_wind_exposure"

var stats := {"wrecked": 0, "woken": 0, "max_wind": 0.0, "checked": 0}


func tick(dt: float, tornadoes: Array[Tornado], tree: SceneTree) -> void:
	if tornadoes.is_empty() or tree == null:
		return
	for n in tree.get_nodes_in_group(GameConst.GROUP_VEHICLE):
		var v := n as Node3D
		if v == null or not is_instance_valid(v):
			continue
		var p := v.global_position
		var near := false
		for t in tornadoes:
			var r := t.get_influence_radius()
			var tp := t.global_position
			var d2 := (p.x - tp.x) * (p.x - tp.x) + (p.z - tp.z) * (p.z - tp.z)
			if d2 >= r * r:
				continue
			near = true
			if d2 < r * r * WAKE_FACTOR * WAKE_FACTOR and v is RigidBody3D and (v as RigidBody3D).sleeping:
				(v as RigidBody3D).sleeping = false
				stats["woken"] += 1
		if not near:
			if v.has_meta(EXPOSURE_META):
				v.remove_meta(EXPOSURE_META)
			continue
		if not v.has_method(&"wreck"):
			continue
		if v.has_method(&"is_wrecked") and bool(v.call(&"is_wrecked")):
			continue
		stats["checked"] += 1
		var w := Wind.get_wind(p + Vector3.UP).length()
		if w > stats["max_wind"]:
			stats["max_wind"] = w
		var exposure := float(v.get_meta(EXPOSURE_META, 0.0))
		exposure = exposure + dt if w > WRECK_WIND else maxf(exposure - dt * 0.5, 0.0)
		v.set_meta(EXPOSURE_META, exposure)
		if exposure > WRECK_TIME:
			v.call(&"wreck")
			v.remove_meta(EXPOSURE_META)
			stats["wrecked"] += 1

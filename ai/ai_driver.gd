class_name AIDriver
extends Node3D
## AI driver of an Agent 6 Vehicle (duck-typed: enter / exit / set_controls / honk / is_drivable /
## is_wrecked / get_seat_transform / dimensions). Lives as a child of the car. For traffic cars the
## AIDriver itself is the vehicle's `driver`; for a parked car taken by a fleeing Pedestrian the
## pedestrian is the driver and the AIDriver drives on its behalf.
##
## Calm: lane following on LaneGraph (right-hand traffic, 2 lanes per direction on highways),
## pure-pursuit steering through set_controls, speed limits (city 13 / rural 20 / highway 28 m/s),
## slowing for turns and junctions, car following with a forward ray.
## Panic (sirens + personal reaction time): honks, speeds up, U-turns when heading at the tornado,
## routes away / perpendicular to its track, overtakes through the oncoming lane, swerves around
## obstacles. Stuck (< 1 m/s for ~4 s) or wrecked / flipped → abandons the car and runs (Pedestrian
## in FLEE / SEEK_SHELTER), Events.vehicle_abandoned.

signal abandoned(vehicle: Node3D)

enum Mode { CRUISE, PANIC, UTURN, REVERSE, ABANDONED, DEAD }
const MODE_NAMES: Array[StringName] = [&"cruise", &"panic", &"uturn", &"reverse", &"abandoned", &"dead"]

const RIG_SCENE: PackedScene = preload("res://ai/humanoid/humanoid_rig.tscn")
const PEDESTRIAN_SCENE_PATH := "res://ai/pedestrian.tscn"
const WHEELBASE := 2.7
const SPEC_STEER := 0.58          ## Vehicle max wheel angle at walking pace (rad)
const STEER_MIN := 0.12           ## … at STEER_FADE_KMH (Vehicle speed-sensitive steering)
const STEER_FADE_KMH := 120.0
const NEAR_DIST := 150.0
const TICK_NEAR := 1.0 / 20.0
const TICK_FAR := 1.0 / 5.0
const RAY_MASK := GameConst.LAYER_BUILDING | GameConst.LAYER_PROP | GameConst.LAYER_VEHICLE | GameConst.LAYER_PLAYER | GameConst.LAYER_NPC | GameConst.LAYER_DEBRIS
const STUCK_SPEED := 1.0
const STUCK_TIME := 4.0
const PANIC_SPEED_FACTOR := 1.3
const MAX_PANIC_SPEED := 34.0
const ABANDON_MAX_SPEED := 4.0

## (untyped on purpose: a static Array[AIDriver] keeps the script alive at exit → leak)
static var all: Array = []
static var perf_usec_total: int = 0
static var perf_ticks: int = 0
static var perf_max_usec: int = 0
static var abandoned_total: int = 0
static var uturns_total: int = 0
static var overtakes_total: int = 0

var vehicle: VehicleBody3D = null
var pedestrian: Pedestrian = null
var rig: HumanoidRig = null
var seed_value: int = 0
var mode: int = Mode.CRUISE
var health: float = 100.0
var panicking: bool = false
var speed_factor: float = 1.0
var aggressiveness: float = 0.5

var _rng := RandomNumberGenerator.new()
var _a := Vector2i.ZERO
var _b := Vector2i.ZERO
var _next := Vector2i.ZERO
var _lane: int = 0
var _next_lane: int = 0
var _has_route: bool = false
var _path := PackedVector3Array()
var _seg_index: int = 0
var _remaining: float = 0.0
var _lat: float = 0.0
var _lat_target: float = 0.0
var _overtake_time: float = 0.0
var _blocked_time: float = 0.0
var _blocked_by_vehicle: bool = false
var _block_static: bool = false
var _oncoming: bool = false
var _tick: float = 0.0
var _interval: float = TICK_NEAR
var _lod_timer: float = 0.0
var _reaction: float = -1.0
var _threat := {}
var _threat_timer: float = 0.0
var _route_timer: float = 0.0
var _uturn_check: float = 0.0
var _uturn_time: float = 0.0
var _stuck: float = 0.0
var _reverse_time: float = 0.0
var _reverse_steer: float = 0.0
var _reverse_count: int = 0
var _mode_after_reverse: int = Mode.CRUISE
var _wreck_time: float = 0.0
var _honk_cd: float = 0.0
var _v_desired: float = 0.0
var _v_target: float = 0.0
var _throttle: float = 0.0
var _steer: float = 0.0
var _brake: float = 0.0
var _released: bool = false
var _ray := PhysicsRayQueryParameters3D.new()


func _enter_tree() -> void:
	if not all.has(self):
		all.append(self)


func _exit_tree() -> void:
	all.erase(self)
	if _released:
		return
	_released = true
	if is_instance_valid(pedestrian):
		if pedestrian.is_in_vehicle():
			var spot := global_position
			if is_instance_valid(vehicle):
				spot = vehicle.global_position + vehicle.global_basis.x * 1.6
			spot.y = GameConst.GROUND_Y
			pedestrian.exit_vehicle.call_deferred(spot)
		else:
			pedestrian.release_vehicle()


# =====================================================================================
# Public API
# =====================================================================================
## Traffic car: the AIDriver takes the wheel itself. Call after the car is in the tree.
## Returns false when the car refused (occupied / wrecked / too fast) — the caller frees it.
func setup_traffic(car: Node3D, seed_in: int, initial_speed: float = 0.0) -> bool:
	vehicle = car as VehicleBody3D
	if vehicle == null or not vehicle.has_method(&"enter"):
		return false
	_init_common(seed_in)
	if not bool(vehicle.call(&"enter", self)):
		return false
	_spawn_rig()
	_route_from_position()
	if initial_speed > 0.0:
		vehicle.linear_velocity = _forward() * initial_speed
		# re-baseline the Vehicle's impact detector, or the spawn speed reads as a crash
		if vehicle.has_method(&"wake_up"):
			vehicle.call(&"wake_up")
	return true


## A Pedestrian already entered `car` (vehicle.enter(ped) succeeded): drive away from the storm.
func setup_from_pedestrian(car: Node3D, ped: Pedestrian) -> void:
	vehicle = car as VehicleBody3D
	pedestrian = ped
	_init_common(ped.seed_value)
	aggressiveness = clampf(1.0 - ped.bravery * 0.5, 0.3, 1.0)
	_spawn_rig()
	_route_from_position()
	_threat = AIThreat.assess(vehicle.global_position)
	_start_panic()


func get_mode_name() -> StringName:
	return MODE_NAMES[mode]


func is_panicking() -> bool:
	return panicking


func is_abandoned() -> bool:
	return _released


func get_vehicle() -> Node3D:
	return vehicle


## Vehicle hook: crashes / debris through broken glass hurt the driver.
func take_damage(amount: float, source: StringName = &"") -> void:
	if mode == Mode.DEAD or _released or amount <= 0.0:
		return
	if is_instance_valid(pedestrian):
		pedestrian.take_damage(amount, source)
		if pedestrian.is_dead():
			_on_driver_died()
		return
	health -= amount
	if health <= 0.0:
		health = 0.0
		_on_driver_died()


## Forces the panic reaction now (e.g. from a director).
func panic_now() -> void:
	if not panicking and not _released and mode != Mode.DEAD:
		_threat = AIThreat.assess(vehicle.global_position) if is_instance_valid(vehicle) else {}
		_start_panic()


# =====================================================================================
# Setup
# =====================================================================================
func _init_common(seed_in: int) -> void:
	seed_value = seed_in
	_rng.seed = hash(seed_in * 7919 + 13) & 0x7fffffff
	speed_factor = _rng.randf_range(0.88, 1.1)
	aggressiveness = _rng.randf()
	_ray.collision_mask = RAY_MASK
	if vehicle != null:
		_ray.exclude = [vehicle.get_rid()]
	_tick = _rng.randf() * TICK_NEAR
	_lod_timer = _rng.randf() * 0.5
	_honk_cd = _rng.randf_range(1.0, 4.0)
	name = "AIDriver"


func _spawn_rig() -> void:
	rig = RIG_SCENE.instantiate() as HumanoidRig
	rig.name = "DriverRig"
	add_child(rig)
	rig.setup(seed_value)
	rig.set_cast_shadows(false)
	if vehicle != null and vehicle.has_method(&"get_seat_transform"):
		var seat: Variant = vehicle.call(&"get_seat_transform")
		if seat is Transform3D:
			rig.seat_at(seat)


func _route_from_position() -> void:
	_has_route = false
	if vehicle == null:
		return
	var pos := vehicle.global_position
	var e := LaneGraph.nearest_edge(pos, _forward())
	if not e.get("ok", false):
		return
	var rp: Vector3 = e["road_point"]
	if Vector2(rp.x - pos.x, rp.z - pos.z).length() > 14.0:
		return
	_a = e["a"]
	_b = e["b"]
	_lane = _closest_lane(pos)
	_next = _choose_next(_a, _b)
	_has_route = true
	_lat = 0.0
	_lat_target = 0.0
	_rebuild_path()


func _closest_lane(pos: Vector3) -> int:
	var lanes := LaneGraph.lane_count(LaneGraph.segment_width(_a, _b))
	var best := 0
	var best_d := INF
	for l in lanes:
		var pts := LaneGraph.edge_points(_a, _b, l)
		var d := _dist_to_line(pos, pts[0], pts[1])
		if d < best_d:
			best_d = d
			best = l
	return best


func _choose_next(a: Vector2i, b: Vector2i) -> Vector2i:
	var opts := LaneGraph.exits(b)
	if opts.is_empty():
		return a
	var dir_in := LaneGraph.edge_dir(a, b)
	var flee := Vector3.ZERO
	if panicking and _threat.get("src") != null:
		flee = AIThreat.flee_direction(LaneGraph.node_pos(b), _threat)
	var best := opts[0]
	var best_s := -INF
	for o in opts:
		var d := LaneGraph.edge_dir(b, o)
		var s: float
		if flee != Vector3.ZERO:
			s = d.dot(flee) * 2.0 + _rng.randf() * 0.35
			if o == a:
				s -= 0.6
		else:
			s = (1.0 if d.dot(dir_in) > 0.7 else 0.55) + _rng.randf() * 0.8
			if o == a:
				s = -1.5
		if s > best_s:
			best_s = s
			best = o
	return best


func _rebuild_path() -> void:
	var p1 := LaneGraph.edge_points(_a, _b, _lane)
	_next_lane = mini(_lane, LaneGraph.lane_count(LaneGraph.segment_width(_b, _next)) - 1)
	var p2 := LaneGraph.edge_points(_b, _next, _next_lane)
	_path = PackedVector3Array([p1[0], p1[1], p2[0], p2[1]])


func _advance_edge() -> void:
	_a = _b
	_b = _next
	_lane = _next_lane
	_next = _choose_next(_a, _b)
	_lat = 0.0
	_lat_target = 0.0
	_overtake_time = 0.0
	_rebuild_path()


# =====================================================================================
# Per-frame
# =====================================================================================
func _physics_process(delta: float) -> void:
	if _released or not is_instance_valid(vehicle):
		return
	_lod_timer -= delta
	if _lod_timer <= 0.0:
		_lod_timer = 0.5
		_update_lod()
	_tick += delta
	if _tick < _interval:
		return
	var dt := _tick
	_tick = 0.0
	var t0 := Time.get_ticks_usec()
	_think(dt)
	if not _released and is_instance_valid(vehicle):
		vehicle.call(&"set_controls", _throttle, _steer, _brake, false)
	var us := Time.get_ticks_usec() - t0
	perf_usec_total += us
	perf_ticks += 1
	perf_max_usec = maxi(perf_max_usec, us)


func _update_lod() -> void:
	var focus := vehicle.global_position
	if is_instance_valid(GameState.focus_node):
		focus = GameState.focus_node.global_position
	else:
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			focus = cam.global_position
	var d := vehicle.global_position.distance_to(focus)
	_interval = TICK_NEAR if d < NEAR_DIST else TICK_FAR
	if is_instance_valid(rig):
		rig.set_animation_lod(0 if d < 30.0 else (1 if d < 55.0 else (2 if d < 80.0 else 3)))


func _think(dt: float) -> void:
	if mode == Mode.DEAD:
		_throttle = 0.0
		_steer = 0.0
		_brake = 0.5
		return
	if is_instance_valid(pedestrian) and pedestrian.is_dead():
		_on_driver_died()
		return
	_honk_cd -= dt
	_update_threat(dt)
	var fwd := _forward()
	var vel := vehicle.linear_velocity
	var v := vel.dot(fwd)
	var drivable := bool(vehicle.call(&"is_drivable")) if vehicle.has_method(&"is_drivable") else true
	var wrecked := bool(vehicle.call(&"is_wrecked")) if vehicle.has_method(&"is_wrecked") else false
	if wrecked or not drivable:
		_throttle = 0.0
		_steer = 0.0
		_brake = 1.0
		if vel.length() < ABANDON_MAX_SPEED:
			_wreck_time += dt
			if _wreck_time > 1.2:
				_abandon(&"wrecked")
		return
	_wreck_time = 0.0
	if mode == Mode.REVERSE:
		_reverse_time -= dt
		_throttle = -0.75
		_brake = 0.0
		_steer = _reverse_steer
		if _reverse_time <= 0.0:
			mode = _mode_after_reverse
			_stuck = 0.0
		return
	var pos := vehicle.global_position
	var target: Vector3
	var ld := clampf(4.5 + 0.55 * absf(v), 5.0, 16.0)
	if not _has_route:
		_route_timer -= dt
		if _route_timer <= 0.0:
			_route_timer = 1.0
			_route_from_position()
	if _has_route:
		_lat = move_toward(_lat, _lat_target, 2.2 * dt)
		var pts := _path
		if absf(_lat) > 0.01:
			pts = _path.duplicate()
			var left := -LaneGraph.right_of(LaneGraph.edge_dir(_a, _b)) * _lat
			pts[0] = pts[0] + left
			pts[1] = pts[1] + left
		if mode == Mode.UTURN:
			ld = 6.0
		target = _lookahead(pts, pos, ld)
		if _seg_index >= 2:
			_advance_edge()
		_v_desired = _route_speed()
	else:
		target = _offroad_goal(pos)
		ld = maxf(Vector2(target.x - pos.x, target.z - pos.z).length(), 4.0)
		_v_desired = 12.0 if panicking else 6.0
	_steer = _pursuit_steer(target, ld, absf(v))
	_v_target = minf(_v_desired, _follow_limit(pos, fwd, v, target))
	if mode == Mode.PANIC:
		_check_uturn(dt, pos, fwd)
	elif mode == Mode.UTURN:
		_uturn_time += dt
		if fwd.dot(LaneGraph.edge_dir(_a, _b)) > 0.8:
			mode = Mode.PANIC
		elif _uturn_time > 9.0:
			_uturn_time = 0.0
			_start_reverse(1.6, Mode.UTURN)
			return
	_maneuvers(dt)
	if _stuck_check(dt, v):
		return
	_speed_control(v)
	if panicking and _honk_cd <= 0.0:
		var blocked := _blocked_by_vehicle or _v_target < _v_desired * 0.5
		if blocked or _rng.randf() < 0.25:
			_honk(_rng.randf_range(0.4, 1.4) if blocked else _rng.randf_range(0.2, 0.6))
		_honk_cd = _rng.randf_range(1.5, 3.0) if blocked else _rng.randf_range(3.0, 8.0)
	elif not panicking and _blocked_time > 4.0 and _honk_cd <= 0.0:
		_honk(0.5)
		_honk_cd = _rng.randf_range(6.0, 10.0)


# ------------------------------------------------------------------ threat / panic
func _update_threat(dt: float) -> void:
	if not panicking:
		if _reaction < 0.0 and (Disaster.sirens_active or Disaster.phase >= GameConst.DisasterPhase.TORNADO_FORMING):
			_reaction = _rng.randf_range(0.5, 4.0)
		if _reaction > 0.0:
			_reaction -= dt
			if _reaction <= 0.0:
				_threat = AIThreat.assess(vehicle.global_position)
				_start_panic()
				return
	_threat_timer -= dt
	if _threat_timer <= 0.0 and (panicking or Disaster.phase >= GameConst.DisasterPhase.STORM_WARNING):
		_threat_timer = 0.5
		_threat = AIThreat.assess(vehicle.global_position)
		if panicking and is_instance_valid(rig) and _interval == TICK_NEAR and _threat.get("src") != null:
			rig.set_look_target((_threat["pos"] as Vector3) + Vector3(0.0, 90.0, 0.0), 0.5)


func _start_panic() -> void:
	panicking = true
	if mode == Mode.CRUISE:
		mode = Mode.PANIC
	speed_factor = maxf(speed_factor, 1.0) * lerpf(1.0, 1.12, aggressiveness)
	if pedestrian == null:
		Events.npc_panicked.emit(self)
	_honk(_rng.randf_range(0.5, 1.2))
	_honk_cd = _rng.randf_range(2.0, 4.0)
	if _has_route:
		_next = _choose_next(_a, _b)
		_rebuild_path()


func _check_uturn(dt: float, pos: Vector3, fwd: Vector3) -> void:
	_uturn_check -= dt
	if _uturn_check > 0.0 or not _has_route:
		return
	_uturn_check = 1.0
	if _threat.get("src") == null or _seg_index != 0:
		return
	var tp: Vector3 = _threat["pos"]
	var to_t := Vector3(tp.x - pos.x, 0.0, tp.z - pos.z)
	var dist := to_t.length()
	if dist > 450.0 or dist < 1.0:
		return
	to_t /= dist
	if fwd.dot(to_t) < 0.55:
		return
	if _remaining < 40.0 and LaneGraph.edge_dir(_b, _next).dot(to_t) < 0.3:
		return
	var t := _a
	_a = _b
	_b = t
	_lane = _closest_lane(pos)
	_next = _choose_next(_a, _b)
	_lat = 0.0
	_lat_target = 0.0
	_rebuild_path()
	mode = Mode.UTURN
	_uturn_time = 0.0
	uturns_total += 1
	_honk(0.8)


# ------------------------------------------------------------------ steering / speed
func _forward() -> Vector3:
	var f := vehicle.global_basis.z
	f.y = 0.0
	return f.normalized() if f.length_squared() > 0.0001 else Vector3.BACK


func _half_extents() -> Vector3:
	var dim: Variant = vehicle.get("dimensions")
	if dim is Vector3:
		return (dim as Vector3) * 0.5
	return Vector3(0.9, 0.72, 2.3)


## Pure pursuit: + target on the vehicle's left (local +X) → negative (left) steer input.
func _pursuit_steer(target: Vector3, ld: float, speed: float) -> float:
	var local := vehicle.to_local(target)
	var alpha := atan2(local.x, local.z)
	var s := sin(alpha) if absf(alpha) < PI * 0.5 else signf(alpha)
	var wheel := atan(2.0 * WHEELBASE * s / maxf(ld, 1.0))
	var smax := lerpf(SPEC_STEER, STEER_MIN, clampf(speed * 3.6 / STEER_FADE_KMH, 0.0, 1.0))
	return clampf(-wheel / smax, -1.0, 1.0)


## Lookahead point `ld` metres beyond the projection of `pos` on the polyline; sets _seg_index/_remaining.
func _lookahead(pts: PackedVector3Array, pos: Vector3, ld: float) -> Vector3:
	var best_i := 0
	var best_p := pts[0]
	var best_d := INF
	for i in pts.size() - 1:
		var a := pts[i]
		var ab := pts[i + 1] - a
		ab.y = 0.0
		var l2 := ab.length_squared()
		var t := 0.0
		if l2 > 0.0001:
			t = clampf(Vector3(pos.x - a.x, 0.0, pos.z - a.z).dot(ab) / l2, 0.0, 1.0)
		var q := a + ab * t
		var d := Vector2(pos.x - q.x, pos.z - q.z).length_squared()
		if d < best_d:
			best_d = d
			best_i = i
			best_p = q
	_seg_index = best_i
	_remaining = Vector2(pts[1].x - best_p.x, pts[1].z - best_p.z).length() if best_i == 0 else 0.0
	var rem := ld
	var p := best_p
	for i in range(best_i, pts.size() - 1):
		var e := pts[i + 1]
		var d2 := Vector2(e.x - p.x, e.z - p.z).length()
		if d2 >= rem:
			return p + (e - p) * (rem / maxf(d2, 0.001))
		rem -= d2
		p = e
	var n := pts.size()
	return p + (pts[n - 1] - pts[n - 2]).normalized() * rem


func _route_speed() -> float:
	if mode == Mode.UTURN:
		return 4.5
	var limit := LaneGraph.speed_limit(_a, _b) * speed_factor
	if panicking:
		limit = minf(limit * PANIC_SPEED_FACTOR, MAX_PANIC_SPEED)
	var turn := LaneGraph.edge_dir(_a, _b).dot(LaneGraph.edge_dir(_b, _next))
	if _seg_index == 0:
		if turn < -0.5:
			limit = minf(limit, 3.5 + 0.3 * _remaining)
		elif turn < 0.7:
			limit = minf(limit, 5.5 + 0.35 * _remaining)
		elif not panicking and _remaining < 22.0:
			limit = minf(limit, 9.0 + 0.3 * _remaining)
	elif turn < 0.7:
		limit = minf(limit, 6.0 if turn > -0.5 else 3.5)
	return limit


## Speed allowed by whatever is ahead (forward ray from the bumper toward the pursuit target).
func _follow_limit(pos: Vector3, fwd: Vector3, v: float, target: Vector3) -> float:
	_blocked_by_vehicle = false
	_block_static = false
	_oncoming = false
	var space := vehicle.get_world_3d().direct_space_state
	var to_t := Vector3(target.x - pos.x, 0.0, target.z - pos.z)
	var dir := fwd
	if to_t.length_squared() > 0.01:
		dir = (fwd + to_t.normalized()).normalized()
	var he := _half_extents()
	var from := pos + fwd * (he.z + 0.2) + Vector3.UP * 0.25
	var look := 6.0 + 1.6 * maxf(v, 0.0)
	_ray.from = from
	_ray.to = from + dir * look
	var hit := space.intersect_ray(_ray)
	if hit.is_empty():
		return INF
	var d := from.distance_to(hit["position"])
	var col := hit["collider"] as Node
	var u := 0.0
	if col is RigidBody3D:
		u = (col as RigidBody3D).linear_velocity.dot(dir)
	elif col is CharacterBody3D:
		u = (col as CharacterBody3D).velocity.dot(dir)
	_oncoming = u < -2.0
	u = maxf(u, 0.0)
	if col != null and col.is_in_group(GameConst.GROUP_VEHICLE):
		_blocked_by_vehicle = u < 3.0 and d < 16.0 and not _oncoming
	elif col != null and (col.is_in_group(GameConst.GROUP_NPC) or col.is_in_group(GameConst.GROUP_PLAYER)):
		pass
	else:
		_block_static = d < 14.0
	var gap := 2.5 + 0.9 * maxf(v, 0.0) * (0.6 if panicking else 1.0)
	return maxf(u + (d - gap) * 0.7, 0.0)


func _side_clear(side: float) -> bool:
	var space := vehicle.get_world_3d().direct_space_state
	var fwd := _forward()
	var he := _half_extents()
	var left := -LaneGraph.right_of(fwd)
	var from := vehicle.global_position + fwd * (he.z + 0.2) + left * side * he.x + Vector3.UP * 0.25
	var dir := (fwd + left * side * 0.3).normalized()
	_ray.from = from
	_ray.to = from + dir * (18.0 + 2.5 * maxf(vehicle.linear_velocity.length(), 0.0))
	return space.intersect_ray(_ray).is_empty()


func _maneuvers(dt: float) -> void:
	if _overtake_time > 0.0:
		_overtake_time -= dt
		if _overtake_time <= 0.0 or (_oncoming and _lat_target > 0.0):
			_overtake_time = 0.0
			_lat_target = 0.0
		return
	if not _has_route or _seg_index != 0 or _remaining < 30.0:
		_blocked_time = _blocked_time + dt if _blocked_by_vehicle else 0.0
		return
	if _blocked_by_vehicle:
		_blocked_time += dt
		if _blocked_time > (1.0 if panicking else 5.0):
			if _side_clear(1.0):
				_lat_target = LaneGraph.lane_offset(_lane) + GameConst.LANE_WIDTH * 0.5
				_overtake_time = _rng.randf_range(3.5, 5.5)
				overtakes_total += 1
				if panicking:
					_honk(0.5)
	elif _block_static:
		_blocked_time = 0.0
		if _side_clear(1.0):
			_lat_target = GameConst.LANE_WIDTH * 0.9
			_overtake_time = 2.5
		elif _side_clear(-1.0):
			_lat_target = -GameConst.LANE_WIDTH * 0.6
			_overtake_time = 2.5
	else:
		_blocked_time = 0.0


func _stuck_check(dt: float, v: float) -> bool:
	if v < STUCK_SPEED and _v_desired > 2.0:
		_stuck += dt
	else:
		_stuck = maxf(_stuck - dt * 2.0, 0.0)
	if panicking and _stuck > STUCK_TIME:
		if not _blocked_by_vehicle and _reverse_count < 1:
			_reverse_count += 1
			_start_reverse(1.5, mode)
			return true
		_abandon(&"stuck")
		return true
	if not panicking and _stuck > 6.0 and not _blocked_by_vehicle:
		_start_reverse(1.8, mode)
		return true
	return false


func _start_reverse(duration: float, after: int) -> void:
	_mode_after_reverse = after if after != Mode.REVERSE else Mode.CRUISE
	mode = Mode.REVERSE
	_reverse_time = duration
	_reverse_steer = -signf(_steer) if absf(_steer) > 0.05 else (1.0 if _rng.randf() < 0.5 else -1.0)
	_stuck = 0.0
	_throttle = -0.75
	_brake = 0.0
	_steer = _reverse_steer


func _speed_control(v: float) -> void:
	var err := _v_target - v
	if _v_target < 0.4:
		_throttle = 0.0
		_brake = 1.0 if v > 0.3 else 0.6
	elif err > 0.0:
		_throttle = clampf(0.2 + err * 0.3, 0.0, 1.0)
		_brake = 0.0
	elif err > -1.5:
		_throttle = clampf(0.2 + err * 0.12, 0.0, 0.2)
		_brake = 0.0
	else:
		_throttle = 0.0
		_brake = clampf(-err * 0.2, 0.0, 1.0)


func _offroad_goal(pos: Vector3) -> Vector3:
	if panicking and _threat.get("src") != null:
		return pos + AIThreat.flee_direction(pos, _threat) * 30.0
	var rp := CityLayout.nearest_road_point(pos)
	if Vector2(rp.x - pos.x, rp.z - pos.z).length() < 3.0:
		return pos + _forward() * 10.0
	return rp


func _honk(duration: float) -> void:
	if vehicle != null and vehicle.has_method(&"honk"):
		vehicle.call(&"honk", duration)


func _dist_to_line(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var ap := Vector2(p.x - a.x, p.z - a.z)
	var l2 := ab.length_squared()
	var t := clampf(ap.dot(ab) / l2, 0.0, 1.0) if l2 > 0.0001 else 0.0
	return (ap - ab * t).length()


# ------------------------------------------------------------------ death / abandon
func _on_driver_died() -> void:
	if mode == Mode.DEAD:
		return
	mode = Mode.DEAD
	_throttle = 0.0
	_steer = 0.0
	_brake = 0.5
	if is_instance_valid(vehicle):
		vehicle.call(&"set_controls", 0.0, 0.0, 0.5, false)
	if is_instance_valid(rig):
		rig.clear_look_target()
		rig.set_animation_lod(3)
	if pedestrian == null:
		Events.npc_died.emit(self)


func _abandon(reason: StringName) -> void:
	if _released:
		return
	_released = true
	mode = Mode.ABANDONED
	abandoned_total += 1
	var car := vehicle
	var spot := car.global_position
	if car.has_method(&"exit"):
		var s: Variant = car.call(&"exit")
		if s is Vector3:
			spot = s
	if is_instance_valid(rig):
		rig.queue_free()
		rig = null
	if is_instance_valid(pedestrian):
		pedestrian.exit_vehicle(spot)
	elif health > 0.0:
		_spawn_pedestrian(spot)
	car.set_meta(&"ai_abandon_reason", reason)
	Events.vehicle_abandoned.emit(car)
	abandoned.emit(car)
	queue_free()


func _spawn_pedestrian(spot: Vector3) -> void:
	for d in get_tree().get_nodes_in_group(&"npc_director"):
		if d.has_method(&"spawn_pedestrian"):
			var p: Variant = d.call(&"spawn_pedestrian", spot, seed_value, true)
			if p is Pedestrian:
				return
	var scene := load(PEDESTRIAN_SCENE_PATH) as PackedScene
	if scene == null:
		return
	var ped := scene.instantiate() as Pedestrian
	var parent := vehicle.get_parent() if vehicle.get_parent() != null else get_tree().current_scene
	parent.add_child(ped)
	ped.activate(seed_value, spot, true)

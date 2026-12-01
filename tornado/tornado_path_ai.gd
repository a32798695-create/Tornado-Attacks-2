extends RefCounted
## Ground-track AI of a Tornado (OWNER: Agent 4). Preloaded by tornado.gd, no global class name.
##
## Design goal: "hard to escape, but never unrealistically chasing".
##  * The parent supercell defines a fixed storm motion (spawn → player's region). The track never
##    deviates more than MAX_STORM_DEVIATION from it, so the funnel can never U-turn after a player.
##  * The goal (player's region + a lateral offset) is re-planned only at the sudden direction
##    changes every 25–60 s, never continuously.
##  * Mild bias towards densely built districts (more damage, more drama).
##  * Ground speed 12–22 m/s (a car always outruns it); occasional stalls and small loops.
##  * Bounces off the world edges and never leaves the world.

enum Mode { CRUISE, STALL, LOOP }

const MIN_SPEED := 12.0
const MAX_SPEED := 22.0
const MAX_STORM_DEVIATION := 1.75          ## rad (~100°): the track never runs against the storm motion
const GOAL_CONE := 1.2                     ## rad (~69°): goal direction clamp around the storm motion
const CHANGE_MIN := 25.0                   ## s between sudden direction changes
const CHANGE_MAX := 60.0
const SUDDEN_MIN := 0.349                  ## rad (20°)
const SUDDEN_MAX := 1.222                  ## rad (70°)
const TURN_RATE_NORMAL := 0.045            ## rad/s (~2.6°/s)
const TURN_RATE_SUDDEN := 0.16             ## rad/s (~9°/s) right after a sudden change
const SUDDEN_TURN_TIME := 7.0
const DEVIATION_RELAX := 0.018             ## rad/s once the sudden deviation stops being held
const DENSITY_INTERVAL := 10.0
const EDGE_MARGIN := 340.0                 ## start steering inwards this far from the world edge
const HARD_MARGIN := 90.0                  ## absolute position clamp from the world edge
const STALL_CHANCE := 0.14
const LOOP_CHANCE := 0.10
const LOOKAHEAD: Array[float] = [150.0, 300.0, 460.0]
const DENSITY_YAWS: Array[float] = [-0.5, -0.25, 0.0, 0.25, 0.5]

var rng := RandomNumberGenerator.new()
## Current unit heading (horizontal).
var heading := Vector3.RIGHT
## Current ground speed, m/s.
var speed := 15.0
## Mean motion of the parent storm (unit, horizontal).
var storm_motion := Vector3.RIGHT
var mode: int = Mode.CRUISE
## Set to true for one step when a sudden direction change happened (consumed by Tornado).
var heading_changed := false
var sudden_change_count := 0
var stall_count := 0
var loop_count := 0

var _goal := Vector3.ZERO
var _offset_sign := 1.0
var _deviation := 0.0
var _deviation_hold := 0.0
var _density_yaw := 0.0
var _speed_target := 16.0
var _change_timer := 30.0
var _density_timer := 0.0
var _mode_timer := 0.0
var _loop_rate := 0.0
var _sudden_turn_timer := 0.0


func setup(seed_value: int, start: Vector3, target: Vector3) -> void:
	rng.seed = seed_value
	storm_motion = flat_dir(target - start, Vector3.RIGHT)
	heading = storm_motion
	_goal = target
	_offset_sign = 1.0 if rng.randf() < 0.5 else -1.0
	speed = rng.randf_range(13.0, 17.0)
	_speed_target = rng.randf_range(14.0, 19.0)
	_change_timer = rng.randf_range(CHANGE_MIN, CHANGE_MAX)
	_density_timer = 0.0
	mode = Mode.CRUISE


## Advances the AI and returns the ground velocity (m/s). `speed_scale` slows the funnel
## while it forms or ropes out.
func step(delta: float, pos: Vector3, player_pos: Vector3, speed_scale: float) -> Vector3:
	heading_changed = false
	_change_timer -= delta
	_density_timer -= delta
	_mode_timer -= delta
	_deviation_hold -= delta
	_sudden_turn_timer -= delta
	if _change_timer <= 0.0:
		_sudden_change(pos, player_pos)
		_change_timer = rng.randf_range(CHANGE_MIN, CHANGE_MAX)
	if _density_timer <= 0.0:
		_density_timer = DENSITY_INTERVAL
		_density_yaw = _best_density_yaw(pos) * 0.6
	if mode != Mode.CRUISE and _mode_timer <= 0.0:
		mode = Mode.CRUISE
		_speed_target = rng.randf_range(MIN_SPEED + 1.0, MAX_SPEED)
	if _deviation_hold <= 0.0:
		_deviation = move_toward(_deviation, 0.0, DEVIATION_RELAX * delta)
	if mode == Mode.LOOP:
		heading = heading.rotated(Vector3.UP, _loop_rate * delta)
		heading = _apply_bounds(pos, heading)
	else:
		var to_goal := clamp_to_cone(flat_dir(_goal - pos, storm_motion), storm_motion, GOAL_CONE)
		var desired := clamp_to_cone(to_goal.rotated(Vector3.UP, _deviation + _density_yaw), storm_motion, MAX_STORM_DEVIATION)
		desired = _apply_bounds(pos, desired)
		var rate := TURN_RATE_SUDDEN if _sudden_turn_timer > 0.0 else TURN_RATE_NORMAL
		heading = rotate_towards(heading, desired, rate * delta)
	speed = move_toward(speed, clampf(_speed_target, 0.0, MAX_SPEED), 1.3 * delta)
	return heading * speed * speed_scale


## Keeps a world position inside the hard bounds.
static func clamp_to_world(pos: Vector3, margin: float = HARD_MARGIN) -> Vector3:
	var lim := GameConst.WORLD_HALF_EXTENT - margin
	return Vector3(clampf(pos.x, -lim, lim), pos.y, clampf(pos.z, -lim, lim))


static func flat_dir(v: Vector3, fallback: Vector3) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	if f.length_squared() < 0.0001:
		return fallback
	return f.normalized()


static func rotate_towards(from: Vector3, to: Vector3, max_angle: float) -> Vector3:
	var a := from.signed_angle_to(to, Vector3.UP)
	return from.rotated(Vector3.UP, clampf(a, -max_angle, max_angle)).normalized()


static func clamp_to_cone(v: Vector3, axis: Vector3, max_angle: float) -> Vector3:
	var a := axis.signed_angle_to(v, Vector3.UP)
	if absf(a) <= max_angle:
		return v
	return axis.rotated(Vector3.UP, signf(a) * max_angle)


## How built-up a spot is (0 = fields/forest, 1 = downtown). Pure function of CityLayout.
static func density_at(pos: Vector3) -> float:
	if not CityLayout.is_inside_world(pos):
		return 0.0
	match CityLayout.district_at(pos):
		GameConst.District.DOWNTOWN:
			return 1.0
		GameConst.District.COMMERCIAL:
			return 0.8
		GameConst.District.RESIDENTIAL:
			return 0.75
		GameConst.District.INDUSTRIAL:
			return 0.7
		GameConst.District.PARK:
			return 0.2
		GameConst.District.FOREST:
			return 0.15
	return 0.1


func _sudden_change(pos: Vector3, player_pos: Vector3) -> void:
	sudden_change_count += 1
	_replan_goal(pos, player_pos)
	_turn_storm_motion_inwards(pos)
	var sign_v := 1.0 if rng.randf() < 0.5 else -1.0
	_deviation = sign_v * rng.randf_range(SUDDEN_MIN, SUDDEN_MAX)
	_deviation_hold = rng.randf_range(8.0, 18.0)
	_sudden_turn_timer = SUDDEN_TURN_TIME
	var r := rng.randf()
	if r < STALL_CHANCE:
		mode = Mode.STALL
		stall_count += 1
		_mode_timer = rng.randf_range(6.0, 12.0)
		_speed_target = rng.randf_range(2.0, 5.0)
	elif r < STALL_CHANCE + LOOP_CHANCE:
		mode = Mode.LOOP
		loop_count += 1
		var period := rng.randf_range(16.0, 24.0)
		_loop_rate = sign_v * TAU / period
		_mode_timer = period
		_speed_target = 7.0
	else:
		mode = Mode.CRUISE
		_speed_target = rng.randf_range(MIN_SPEED, MAX_SPEED)
	heading_changed = true


func _replan_goal(pos: Vector3, player_pos: Vector3) -> void:
	var to_player := player_pos - pos
	to_player.y = 0.0
	if to_player.dot(storm_motion) > -60.0:
		# player still ahead: pass through their region with a lateral offset (sometimes tight)
		var right := storm_motion.cross(Vector3.UP).normalized()
		if rng.randf() < 0.25:
			_offset_sign = -_offset_sign
		var offset := _offset_sign * rng.randf_range(30.0, 240.0)
		_goal = clamp_to_world(player_pos + right * offset + storm_motion * 180.0, EDGE_MARGIN)
	else:
		# player is behind: carry on with the storm, never turn back
		_goal = clamp_to_world(pos + storm_motion * 1500.0, EDGE_MARGIN)


func _turn_storm_motion_inwards(pos: Vector3) -> void:
	var lim := GameConst.WORLD_HALF_EXTENT
	var ahead := pos + storm_motion * 700.0
	if absf(ahead.x) < lim - EDGE_MARGIN and absf(ahead.z) < lim - EDGE_MARGIN:
		return
	var to_center := flat_dir(-pos, storm_motion)
	var a := storm_motion.signed_angle_to(to_center, Vector3.UP)
	var turn := signf(a) * minf(absf(a), rng.randf_range(1.0, 1.75))
	storm_motion = storm_motion.rotated(Vector3.UP, turn).normalized()
	_goal = clamp_to_world(pos + storm_motion * 1200.0, EDGE_MARGIN)


func _apply_bounds(pos: Vector3, dir: Vector3) -> Vector3:
	var lim := GameConst.WORLD_HALF_EXTENT
	var out := dir
	var push := Vector3.ZERO
	var dx_east := lim - pos.x
	var dx_west := pos.x + lim
	var dz_north := lim - pos.z
	var dz_south := pos.z + lim
	if dx_east < EDGE_MARGIN:
		push.x -= 1.0 - dx_east / EDGE_MARGIN
	if dx_west < EDGE_MARGIN:
		push.x += 1.0 - dx_west / EDGE_MARGIN
	if dz_north < EDGE_MARGIN:
		push.z -= 1.0 - dz_north / EDGE_MARGIN
	if dz_south < EDGE_MARGIN:
		push.z += 1.0 - dz_south / EDGE_MARGIN
	if push.length_squared() > 0.0:
		out = flat_dir(out + push * 2.0, out)
	return out


func _best_density_yaw(pos: Vector3) -> float:
	var base := heading
	var best_yaw := 0.0
	var best_score := -INF
	for yaw in DENSITY_YAWS:
		var d := base.rotated(Vector3.UP, yaw)
		if absf(storm_motion.signed_angle_to(d, Vector3.UP)) > MAX_STORM_DEVIATION:
			continue
		var score := -absf(yaw) * 0.35
		for dist in LOOKAHEAD:
			score += density_at(pos + d * dist)
		if score > best_score:
			best_score = score
			best_yaw = yaw
	return best_yaw

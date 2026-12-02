extends RefCounted
## The vortex periodically flings large debris outward on ballistic arcs that land hundreds of
## metres away — some deliberately onto roads ahead of the player (never onto the player), creating
## blockages. Landed pieces settle into frozen static obstacles in Pools. (OWNER: Agent 4)

const DebrisKit := preload("res://destruction/debris_kit.gd")

const EJECT_IDS: Array[StringName] = [&"beam", &"steel_beam", &"car_wreck", &"tree_trunk", &"metal_sheet", &"road_sign", &"roof_panel"]
const EJECT_WEIGHTS: Array[float] = [18.0, 10.0, 8.0, 12.0, 18.0, 12.0, 22.0]
const INTERVAL_WEAK := 4.5
const INTERVAL_STRONG := 1.6
const LOW_PRESET_FACTOR := 1.6
const MAX_FOCUS_DISTANCE := 900.0
const ROAD_TARGET_CHANCE := 0.45
const ROAD_TARGET_MAX_DISTANCE := 750.0
const MIN_PLAYER_CLEARANCE := 35.0
const MIN_RANGE := 150.0
const MAX_RANGE := 480.0
const LAUNCH_SPEED := 55.0
const MIN_FLIGHT := 3.5
const MAX_FLIGHT := 9.0
const BALLISTIC_WIND_SCALE := 0.06
const WORLD_MARGIN := 60.0

var stats := {"ejected": 0, "road_targets": 0, "max_range": 0.0}

var _timers := {}
var _rng := RandomNumberGenerator.new()
var _weight_sum := 0.0


func _init() -> void:
	_rng.randomize()
	for wgt in EJECT_WEIGHTS:
		_weight_sum += wgt


func reset() -> void:
	_timers.clear()


func tick(dt: float, tornadoes: Array[Tornado], focus: Vector3) -> void:
	for t in tornadoes:
		if not t.is_touching_down():
			continue
		var key := t.get_instance_id()
		var timer: float = float(_timers.get(key, 1.0)) - dt
		if timer <= 0.0:
			timer = _next_interval(t)
			# ejecta matter more than old flying bodies: a full pool recycles its farthest/oldest body
			if t.global_position.distance_to(focus) < MAX_FOCUS_DISTANCE:
				eject(t)
		_timers[key] = timer


func _next_interval(t: Tornado) -> float:
	var base := lerpf(INTERVAL_WEAK, INTERVAL_STRONG, t.get_intensity())
	if Settings.preset == GameConst.QualityPreset.LOW:
		base *= LOW_PRESET_FACTOR
	return base * _rng.randf_range(0.7, 1.3)


## Launches one piece of large debris from the vortex. Returns the body or null (budget).
func eject(t: Tornado) -> RigidBody3D:
	var tp := t.global_position
	var rc := t.get_core_radius()
	var a := _rng.randf() * TAU
	var start := tp + Vector3(cos(a), 0.0, sin(a)) * rc * _rng.randf_range(0.6, 1.0) + Vector3(0.0, _rng.randf_range(30.0, 90.0), 0.0)
	var target := _pick_target(t)
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var d := Vector2(target.x - start.x, target.z - start.z).length()
	var tf := clampf(d / LAUNCH_SPEED, MIN_FLIGHT, MAX_FLIGHT)
	var vel := (target - start) / tf + Vector3(0.0, 0.5 * g * tf, 0.0)
	var ang := Vector3(_rng.randf_range(-5.0, 5.0), _rng.randf_range(-5.0, 5.0), _rng.randf_range(-5.0, 5.0))
	var body := Pools.spawn_debris(_pick_id(), Transform3D(DebrisKit.random_basis(_rng), start), vel, ang)
	if body == null:
		return null
	Pools.set_ballistic(body, tf + 0.6, BALLISTIC_WIND_SCALE)
	stats["ejected"] += 1
	var range_m := Vector2(target.x - tp.x, target.z - tp.z).length()
	if range_m > stats["max_range"]:
		stats["max_range"] = range_m
	return body


func _pick_target(t: Tornado) -> Vector3:
	var tp := t.global_position
	var player := _player_node()
	var lim := GameConst.WORLD_HALF_EXTENT - WORLD_MARGIN
	var target := Vector3.ZERO
	var has_player := player != null
	var pp := player.global_position if has_player else Vector3.INF
	if has_player and pp.distance_to(tp) < ROAD_TARGET_MAX_DISTANCE and _rng.randf() < ROAD_TARGET_CHANCE:
		var esc := _velocity_of(player)
		var dir := DebrisKit.flat_dir(esc) if esc.length() > 3.0 else DebrisKit.flat_dir(pp - tp)
		var ahead := pp + dir * _rng.randf_range(70.0, 220.0) + dir.cross(Vector3.UP) * _rng.randf_range(-40.0, 40.0)
		target = CityLayout.nearest_road_point(ahead)
		if target.distance_to(pp) < MIN_PLAYER_CLEARANCE:
			target = pp + dir * (MIN_PLAYER_CLEARANCE + 30.0)
		stats["road_targets"] += 1
	else:
		var dir: Vector3
		if _rng.randf() < 0.6:
			dir = t.get_heading().rotated(Vector3.UP, _rng.randf_range(-1.2, 1.2))
		else:
			var a := _rng.randf() * TAU
			dir = Vector3(cos(a), 0.0, sin(a))
		target = tp + dir * _rng.randf_range(MIN_RANGE, MAX_RANGE)
		if has_player and Vector2(target.x - pp.x, target.z - pp.z).length() < MIN_PLAYER_CLEARANCE:
			target += dir * (MIN_PLAYER_CLEARANCE + 20.0)
	return Vector3(clampf(target.x, -lim, lim), GameConst.GROUND_Y + 0.6, clampf(target.z, -lim, lim))


func _pick_id() -> StringName:
	var r := _rng.randf() * _weight_sum
	for i in EJECT_IDS.size():
		r -= EJECT_WEIGHTS[i]
		if r <= 0.0:
			return EJECT_IDS[i]
	return EJECT_IDS[EJECT_IDS.size() - 1]


static func _player_node() -> Node3D:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node
	if is_instance_valid(GameState.player):
		return GameState.player
	return null


static func _velocity_of(n: Node3D) -> Vector3:
	if n is RigidBody3D:
		return (n as RigidBody3D).linear_velocity
	if n is CharacterBody3D:
		return (n as CharacterBody3D).velocity
	return Vector3.ZERO

class_name NPCDirector
extends Node3D
## Keeps a living crowd around GameState.focus_node (Agent 7): spawns pooled Pedestrians on the
## sidewalks of CityLayout 40–150 m from the focus (out of the camera view), recycles far ones,
## caps corpses, re-reads Settings `npc_count` on quality changes. Group `npc_director`.
## Pedestrians tick themselves with AI LOD (15 Hz near / 4 Hz far, animation off beyond 80 m).

signal pedestrian_spawned(ped: Pedestrian)

const PEDESTRIAN_SCENE: PackedScene = preload("res://ai/pedestrian.tscn")
const MAINTENANCE_INTERVAL := 0.25
const MIN_SPACING := 1.6
const FALL_LIMIT_Y := -25.0
const INITIAL_SPAWNS_PER_TICK := 6
const INITIAL_MAX_TICKS := 40
const SEED_INTERVAL := 1.5
const VIEW_RANGE := 70.0

## ≥ 0 overrides Settings.q(&"npc_count").
@export var count_override: int = -1
@export var spawn_radius_min: float = 40.0
## Inner radius of the first fill (session start, under the loading overlay: in view allowed).
@export var initial_radius_min: float = 8.0
@export var initial_radius_max: float = 100.0
@export var spawn_radius_max: float = 150.0
@export var despawn_radius: float = 185.0
## Never spawn / despawn inside the camera frustum (closer than despawn_radius).
@export var avoid_view: bool = true
## Dead bodies kept in the world before the oldest is recycled.
@export var max_corpses: int = 10
@export var spawns_per_tick: int = 2
## Outdoor pedestrians wanted in the camera view (calm phase); < 0 = auto (max(2, count / 6)).
## Missing ones step out of building doors in view.
@export var min_in_view: int = -1
## Hidden pedestrians (inside, sheltered, in cars) do not count toward the target, up to
## target × this factor in total.
@export var hidden_extra_factor: float = 1.0
## Seed base for pedestrian looks / personalities (0 = random per run).
@export var seed_base: int = 0

var target_count: int = 0
var spawned_total: int = 0
var recycled_total: int = 0

var _active: Array[Pedestrian] = []
var _pool: Array[Pedestrian] = []
var _rng := RandomNumberGenerator.new()
var _maint: float = 0.0
var _seed_counter: int = 0
var _death_order: Array[Pedestrian] = []
var _initial_done: bool = false
var _initial_ticks: int = 0
var _seed_timer: float = 0.0
var _outdoor_in_view: int = 0


func _ready() -> void:
	add_to_group(&"npc_director")
	if seed_base == 0:
		_rng.randomize()
		seed_base = _rng.randi_range(1, 1 << 24)
	else:
		_rng.seed = seed_base
	target_count = _read_count()
	Events.quality_changed.connect(_on_quality_changed)
	Events.npc_died.connect(_on_npc_died)


func _exit_tree() -> void:
	for p in _pool:
		if is_instance_valid(p):
			p.free()
	_pool.clear()


# =====================================================================================
# Public API
# =====================================================================================
## Spawns (or reuses) a pedestrian at `pos`. seed_in < 0 → next seed. panic = already fleeing.
func spawn_pedestrian(pos: Vector3, seed_in: int = -1, panic: bool = false) -> Pedestrian:
	var ped: Pedestrian
	if not _pool.is_empty():
		ped = _pool.pop_back()
	else:
		ped = PEDESTRIAN_SCENE.instantiate() as Pedestrian
		ped.despawn_requested.connect(_on_despawn_requested, CONNECT_DEFERRED)
	ped.name = "Pedestrian%d" % spawned_total
	add_child(ped)
	var s := seed_in
	if s < 0:
		_seed_counter += 1
		s = seed_base + _seed_counter * 7
	ped.activate(s, pos, panic)
	_active.append(ped)
	spawned_total += 1
	pedestrian_spawned.emit(ped)
	return ped


## Returns a pedestrian to the pool (removes it from the world).
func recycle(ped: Pedestrian) -> void:
	if not is_instance_valid(ped):
		return
	_active.erase(ped)
	_death_order.erase(ped)
	ped.release_reservations()
	if ped.rig != null and ped.rig.is_ragdoll():
		ped.rig.stop_ragdoll()
	if ped.get_parent() != null:
		ped.get_parent().remove_child(ped)
	_pool.append(ped)
	recycled_total += 1


func get_active() -> Array[Pedestrian]:
	return _active


## {active, pooled, target, alive, dead, states: {name: count}, ragdolls: RagdollPool stats,
##  ai_ticks, ai_avg_us, ai_max_us, spawned, recycled}
func get_stats() -> Dictionary:
	var states := {}
	var dead := 0
	for p in _active:
		if not is_instance_valid(p):
			continue
		var n := p.get_state_name()
		states[n] = int(states.get(n, 0)) + 1
		if p.is_dead():
			dead += 1
	var avg := float(Pedestrian.perf_usec_total) / float(maxi(Pedestrian.perf_ticks, 1))
	return {
		"active": _active.size(), "pooled": _pool.size(), "target": target_count,
		"alive": _active.size() - dead, "dead": dead, "states": states,
		"ragdolls": RagdollPool.get_stats(), "ai_ticks": Pedestrian.perf_ticks,
		"ai_avg_us": avg, "ai_max_us": Pedestrian.perf_max_usec,
		"spawned": spawned_total, "recycled": recycled_total, "outdoor_in_view": _outdoor_in_view,
		"knock": Pedestrian.knock_reasons.duplicate(),
	}


# =====================================================================================
# Maintenance
# =====================================================================================
func _physics_process(delta: float) -> void:
	_maint -= delta
	if _maint > 0.0:
		return
	_maint = MAINTENANCE_INTERVAL
	_maintain()


func _maintain() -> void:
	var focus := _focus_pos()
	var cam := _camera()
	var outdoor := 0
	_outdoor_in_view = 0
	for i in range(_active.size() - 1, -1, -1):
		var p := _active[i]
		if not is_instance_valid(p):
			_active.remove_at(i)
			continue
		if p.global_position.y < FALL_LIMIT_Y and p.can_despawn():
			recycle(p)
			continue
		var pp := p.global_position
		var d := Vector2(pp.x - focus.x, pp.z - focus.z).length()
		if p.can_despawn() and d > despawn_radius and not (avoid_view and p.visible and d < despawn_radius * 1.4 and _in_view(cam, pp)):
			recycle(p)
			continue
		if _is_outdoor(p):
			outdoor += 1
			if d < VIEW_RANGE and _in_view(cam, pp + Vector3.UP):
				_outdoor_in_view += 1
	_trim_corpses(focus, cam)
	var cap := target_count + int(ceilf(float(target_count) * hidden_extra_factor))
	if outdoor >= target_count:
		_initial_done = true
	# the world streams in after the directors exist: wait for ground under the focus
	if is_inf(_ground_y(focus)):
		return
	if not _initial_done:
		# first fill: populate the whole neighbourhood at once (hidden by the loading overlay)
		var made := 0
		for k in INITIAL_SPAWNS_PER_TICK * 2:
			if made >= mini(INITIAL_SPAWNS_PER_TICK, target_count - outdoor):
				break
			if _try_spawn(focus, cam, initial_radius_min, initial_radius_max, false):
				made += 1
		outdoor += made
		_initial_ticks += 1
		if _initial_ticks >= INITIAL_MAX_TICKS or outdoor >= target_count:
			_initial_done = true
		return
	# view seeding: calm → people step out of doors in view; sirens / funnel forming → people come
	# out to look at the sky (they hear the sirens, look up, scream and run back in or flee)
	_seed_timer -= MAINTENANCE_INTERVAL
	if _seed_timer <= 0.0 and Disaster.phase <= GameConst.DisasterPhase.TORNADO_FORMING and cam != null:
		_seed_timer = SEED_INTERVAL
		var want := min_in_view if min_in_view >= 0 else maxi(2, target_count / 6)
		if Disaster.phase != GameConst.DisasterPhase.CALM:
			want += 1
		if _outdoor_in_view < want and _make_room(cap, focus, cam):
			_spawn_at_door_in_view(focus, cam)
	if outdoor >= target_count:
		return
	for k in mini(spawns_per_tick, target_count - outdoor):
		if not _make_room(cap, focus, cam):
			return
		_try_spawn(focus, cam, spawn_radius_min, spawn_radius_max, avoid_view)


func _is_outdoor(p: Pedestrian) -> bool:
	if p.is_dead():
		return false
	var st := p.state
	return st != Pedestrian.State.INSIDE and st != Pedestrian.State.SHELTERED and st != Pedestrian.State.IN_VEHICLE


## Keeps the total under `cap` by recycling a hidden or far, unseen pedestrian. False if impossible.
func _make_room(cap: int, focus: Vector3, cam: Camera3D) -> bool:
	if _active.size() < cap:
		return true
	var best: Pedestrian = null
	var best_score := -INF
	for p in _active:
		if not is_instance_valid(p) or not p.can_despawn():
			continue
		var d := p.global_position.distance_to(focus)
		var seen := p.visible and d < VIEW_RANGE * 1.5 and _in_view(cam, p.global_position + Vector3.UP)
		if seen:
			continue
		var score := d
		if p.state == Pedestrian.State.INSIDE:
			score += 1000.0
		elif p.state == Pedestrian.State.SHELTERED or p.is_dead():
			score += 500.0
		if score > best_score:
			best_score = score
			best = p
	if best == null:
		return false
	recycle(best)
	return true


## Calm-phase view seeding: someone steps out of a building door the camera sees (12–70 m away).
func _spawn_at_door_in_view(focus: Vector3, cam: Camera3D) -> bool:
	var doors: Array[Vector3] = []
	for sz in WorldIndex.get_shelters_in_radius(focus, VIEW_RANGE):
		if sz.is_basement:
			continue
		var e := sz.entry_point
		var d := Vector2(e.x - focus.x, e.z - focus.z).length()
		if d > 12.0 and d < VIEW_RANGE and _in_view(cam, e + Vector3.UP) \
				and Wind.get_wind(e + Vector3.UP).length() < GameConst.STAGGER_WIND_SPEED * 1.2:
			doors.append(e)
	if doors.is_empty():
		return false
	for attempt in 3:
		var pos: Vector3 = doors[_rng.randi() % doors.size()]
		var gy := _ground_y(pos)
		if is_inf(gy):
			continue
		pos.y = gy + 0.02
		if not _spacing_ok(pos):
			continue
		spawn_pedestrian(pos, -1, false)
		return true
	return false


func _try_spawn(focus: Vector3, cam: Camera3D, rmin: float, rmax: float, check_view: bool) -> bool:
	for attempt in 4:
		var r := SidewalkGraph.random_point_near(_rng, focus, rmin, rmax)
		if not r.get("ok", false):
			continue
		var pos: Vector3 = r["pos"]
		var gy := _ground_y(pos)
		if is_inf(gy):
			continue
		pos.y = gy + 0.02
		if check_view and _in_view(cam, pos + Vector3.UP):
			continue
		if not _spacing_ok(pos):
			continue
		# nobody steps out into a storm that would throw them over
		if Wind.get_wind(pos + Vector3.UP).length() > GameConst.STAGGER_WIND_SPEED * 1.2:
			continue
		var panic := Disaster.phase >= GameConst.DisasterPhase.TORNADO_FORMING
		spawn_pedestrian(pos, -1, panic)
		return true
	return false


## Height of walkable ground (world / building floor) under `pos`, INF when nothing is loaded there
## or the spot is covered (roof, wall top).
func _ground_y(pos: Vector3) -> float:
	var top := Vector3(pos.x, GameConst.GROUND_Y + 4.0, pos.z)
	var q := PhysicsRayQueryParameters3D.create(top, Vector3(pos.x, GameConst.GROUND_Y - 8.0, pos.z), GameConst.MASK_STATIC)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return INF
	var y: float = (hit["position"] as Vector3).y
	return y if y < GameConst.GROUND_Y + 1.2 else INF


func _spacing_ok(pos: Vector3) -> bool:
	for p in _active:
		if is_instance_valid(p) and p.global_position.distance_squared_to(pos) < MIN_SPACING * MIN_SPACING:
			return false
	return true


func _trim_corpses(focus: Vector3, cam: Camera3D) -> void:
	var guard := 0
	while _death_order.size() > max_corpses and guard < 4:
		guard += 1
		var victim: Pedestrian = null
		for p in _death_order:
			if not is_instance_valid(p) or not p.can_despawn():
				continue
			if avoid_view and p.visible and _in_view(cam, p.global_position) and p.global_position.distance_to(focus) < 60.0:
				continue
			victim = p
			break
		if victim == null:
			return
		recycle(victim)


func _on_npc_died(npc: Node3D) -> void:
	var p := npc as Pedestrian
	if p != null and _active.has(p) and not _death_order.has(p):
		_death_order.append(p)


func _on_despawn_requested(ped: Pedestrian) -> void:
	if _active.has(ped):
		recycle(ped)


func _on_quality_changed(_preset: int) -> void:
	target_count = _read_count()
	RagdollPool.enforce_budget()


func _read_count() -> int:
	if count_override >= 0:
		return count_override
	return int(Settings.q(&"npc_count"))


func _focus_pos() -> Vector3:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	var cam := _camera()
	return cam.global_position if cam != null else global_position


func _camera() -> Camera3D:
	if is_instance_valid(GameState.active_camera):
		return GameState.active_camera
	return get_viewport().get_camera_3d()


func _in_view(cam: Camera3D, pos: Vector3) -> bool:
	return cam != null and cam.is_position_in_frustum(pos)

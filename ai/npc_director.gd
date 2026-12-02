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

## ≥ 0 overrides Settings.q(&"npc_count").
@export var count_override: int = -1
@export var spawn_radius_min: float = 40.0
@export var spawn_radius_max: float = 150.0
@export var despawn_radius: float = 185.0
## Never spawn / despawn inside the camera frustum (closer than despawn_radius).
@export var avoid_view: bool = true
## Dead bodies kept in the world before the oldest is recycled.
@export var max_corpses: int = 10
@export var spawns_per_tick: int = 2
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
		"spawned": spawned_total, "recycled": recycled_total,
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
	var alive := 0
	for i in range(_active.size() - 1, -1, -1):
		var p := _active[i]
		if not is_instance_valid(p):
			_active.remove_at(i)
			continue
		if not p.is_dead():
			alive += 1
		if not p.can_despawn():
			continue
		var pp := p.global_position
		var d := Vector2(pp.x - focus.x, pp.z - focus.z).length()
		if d > despawn_radius and not (avoid_view and p.visible and d < despawn_radius * 1.4 and _in_view(cam, pp)):
			if not p.is_dead():
				alive -= 1
			recycle(p)
	_trim_corpses(focus, cam)
	if alive < target_count:
		var n := mini(spawns_per_tick, target_count - alive)
		for k in n:
			_try_spawn(focus, cam)


func _try_spawn(focus: Vector3, cam: Camera3D) -> void:
	for attempt in 4:
		var r := SidewalkGraph.random_point_near(_rng, focus, spawn_radius_min, spawn_radius_max)
		if not r.get("ok", false):
			continue
		var pos: Vector3 = r["pos"]
		pos.y = GameConst.GROUND_Y
		if avoid_view and _in_view(cam, pos + Vector3.UP):
			continue
		if not _spacing_ok(pos):
			continue
		var panic := Disaster.phase >= GameConst.DisasterPhase.TORNADO_FORMING
		spawn_pedestrian(pos, -1, panic)
		return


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

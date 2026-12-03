extends RefCounted
## Wind promotion of dormant MultiMesh props (Agent 2 `PropField`) to rigid bodies (OWNER: Agent 4).
##
## Around every tornado (up to its influence radius) and around the focus (~120 m, ambient storm
## wind) dormant props are checked against PropCatalog wind thresholds:
##   loose props      → field.detach(i) → Pools.spawn_prop (boxes, cones, bins, carts roll/fly
##                      already during STORM_WARNING, before the funnel arrives)
##   anchored props   → torn loose and flung (benches, mailboxes, billboards…)
##   trees            → uprooted (flying tree_trunk) or snapped (stump remnant + flying crown);
##                      Events.tree_uprooted
##   poles and signs  → bent (static bent remnant) or snapped (flying body, Events.pole_snapped);
##                      power_pole → Events.power_line_sparked
## Evaluations and promotions are rate-limited per tick; field queries are cached for 0.5 s.

enum Kind { LOOSE, ANCHORED, TREE, POLE }

const TREE_IDS: Array[StringName] = [&"tree_deciduous", &"tree_pine"]
const POLE_IDS: Array[StringName] = [&"street_lamp", &"traffic_light", &"power_pole", &"siren_pole", &"stop_sign", &"road_sign", &"parking_meter"]
const FIELD_REFRESH := 0.5
const MAX_JOBS := 16
const AMBIENT_RADIUS := 120.0
const AMBIENT_MIN_WIND := 6.0
const MIN_TORNADO_RADIUS := 250.0
const EVALS_PER_TICK := 64
const TORNADO_PROMOTIONS_PER_TICK := 8
const AMBIENT_PROMOTIONS_PER_TICK := 3
const AMBIENT_RESERVE := 0.25
const UPROOT_MARGIN := 1.12
const BEND_MARGIN := 1.25
const BEND_CHANCE := 0.6
const PREFILTER_SLACK := 1.25


class Job extends RefCounted:
	var field: Node3D
	var tornado: Tornado
	var center := Vector3.ZERO
	var radius := 0.0
	var ambient := false
	var entries: Array = []
	var cursor := 0


var stats := {
	"evaluated": 0, "promoted": 0, "ambient_promoted": 0, "uprooted": 0, "snapped_trees": 0,
	"bent": 0, "snapped_poles": 0, "sparks": 0, "jobs": 0,
}

var _jobs: Array[Job] = []
var _job_index := 0
var _refresh_timer := 0.0
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.randomize()


func reset() -> void:
	_jobs.clear()
	_refresh_timer = 0.0


static func kind_of(id: StringName) -> int:
	if TREE_IDS.has(id):
		return Kind.TREE
	if POLE_IDS.has(id):
		return Kind.POLE
	return Kind.ANCHORED if PropCatalog.is_anchored(id) else Kind.LOOSE


func tick(dt: float, tornadoes: Array[Tornado], focus: Vector3) -> void:
	_refresh_timer -= dt
	if _refresh_timer <= 0.0:
		_refresh_timer = FIELD_REFRESH
		_rebuild_jobs(tornadoes, focus)
	if _jobs.is_empty():
		return
	var ambient_upper := Wind.ambient_speed + Wind.gust_amplitude * 1.35
	var evals := 0
	var promos_t := 0
	var promos_a := 0
	var tries := 0
	while evals < EVALS_PER_TICK and tries < _jobs.size():
		var job := _jobs[_job_index % _jobs.size()]
		_job_index += 1
		tries += 1
		if not is_instance_valid(job.field) or job.entries.is_empty():
			continue
		var n := job.entries.size()
		var count := mini(n, EVALS_PER_TICK - evals)
		for k in count:
			if job.ambient and promos_a >= AMBIENT_PROMOTIONS_PER_TICK:
				break
			if not job.ambient and promos_t >= TORNADO_PROMOTIONS_PER_TICK:
				break
			var idx := (job.cursor + k) % n
			var e: Dictionary = job.entries[idx]
			if e.is_empty():
				continue
			evals += 1
			if _evaluate(job, e, tornadoes, ambient_upper):
				job.entries[idx] = {}
				if job.ambient:
					promos_a += 1
				else:
					promos_t += 1
		job.cursor = (job.cursor + count) % n
	stats["evaluated"] += evals


func _rebuild_jobs(tornadoes: Array[Tornado], focus: Vector3) -> void:
	_jobs.clear()
	for t in tornadoes:
		var radius := minf(t.get_influence_radius(), maxf(t.get_damage_radius() * 1.3, MIN_TORNADO_RADIUS))
		if radius <= 0.0:
			continue
		var tp := t.global_position
		for f in WorldIndex.get_prop_fields_in_radius(tp, radius):
			if _jobs.size() >= MAX_JOBS:
				break
			var job := Job.new()
			job.field = f
			job.tornado = t
			job.center = tp
			job.radius = radius
			job.entries = f.call(&"query_radius", tp, radius)
			_jobs.append(job)
	if Wind.ambient_speed + Wind.gust_amplitude >= AMBIENT_MIN_WIND:
		for f in WorldIndex.get_prop_fields_in_radius(focus, AMBIENT_RADIUS):
			if _jobs.size() >= MAX_JOBS:
				break
			var job := Job.new()
			job.field = f
			job.center = focus
			job.radius = AMBIENT_RADIUS
			job.ambient = true
			job.entries = f.call(&"query_radius", focus, AMBIENT_RADIUS)
			_jobs.append(job)
	stats["jobs"] = _jobs.size()


func _evaluate(job: Job, e: Dictionary, tornadoes: Array[Tornado], ambient_upper: float) -> bool:
	var id := StringName(e.get("id", &""))
	if not PropCatalog.has(id):
		return false
	var thr := PropCatalog.get_wind_threshold(id)
	if thr >= 9000.0 or not PropCatalog.is_physical(id):
		return false
	var xf: Transform3D = e.get("transform", Transform3D.IDENTITY)
	var origin := xf.origin
	var est := ambient_upper
	for t in tornadoes:
		est += t.estimate_ground_speed(origin)
	if est * PREFILTER_SLACK < thr:
		return false
	var size := PropCatalog.get_size(id)
	var w := Wind.get_wind(origin + Vector3(0.0, clampf(size.y * 0.6, 0.3, 6.0), 0.0))
	var s := w.length()
	if s <= thr:
		return false
	var index := int(e.get("index", -1))
	if index < 0:
		return false
	match kind_of(id):
		Kind.TREE:
			return _promote_tree(job, index, id, xf, w, s, thr)
		Kind.POLE:
			return _promote_pole(job, index, id, xf, w, s, thr)
	return _promote_body(job, index, id, w, s, thr)


func _promote_body(job: Job, index: int, id: StringName, w: Vector3, s: float, thr: float) -> bool:
	if not Pools.can_spawn(AMBIENT_RESERVE if job.ambient else 0.0):
		return false
	var d: Dictionary = job.field.call(&"detach", index)
	if d.is_empty():
		return true
	var xf: Transform3D = d.get("transform", Transform3D.IDENTITY)
	xf.origin.y += 0.05
	var vel := w * 0.12 + Vector3(0.0, clampf((s - thr) * 0.08, 0.3, 4.0), 0.0)
	var ang := Vector3(_rng.randf_range(-1.5, 1.5), _rng.randf_range(-1.5, 1.5), _rng.randf_range(-1.5, 1.5))
	Pools.spawn_prop(id, xf, vel, ang)
	Events.prop_detached.emit(id, xf.origin)
	stats["promoted"] += 1
	if job.ambient:
		stats["ambient_promoted"] += 1
	return true


func _promote_tree(job: Job, index: int, id: StringName, xf: Transform3D, w: Vector3, s: float, thr: float) -> bool:
	var d: Dictionary = job.field.call(&"detach", index)
	if d.is_empty():
		return true
	var pos := xf.origin
	var wdir := _flat(w)
	var lying := Basis.looking_at(wdir, Vector3.UP)
	var ang := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-0.5, 0.5), _rng.randf_range(-1.0, 1.0))
	if s > thr * UPROOT_MARGIN or _rng.randf() < 0.5:
		var body := Pools.spawn_debris(&"tree_trunk", Transform3D(lying, pos + Vector3(0.0, 1.2, 0.0)), w * 0.2 + Vector3(0.0, 3.0, 0.0), ang)
		if body == null:
			Pools.add_remnant(&"tree_trunk", Transform3D(lying, pos))
		if Pools.can_spawn(0.2):
			Pools.spawn_prop(&"branch", Transform3D(Basis(), pos + Vector3(0.0, 4.0, 0.0)), w * 0.3, ang * 2.0)
		stats["uprooted"] += 1
	else:
		Pools.add_remnant(&"tree_trunk", Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), pos + Vector3(0.0, 0.9, 0.36)), Vector3(1.2, 1.2, 0.3))
		var crown := Pools.spawn_debris(&"tree_trunk", Transform3D(lying, pos + Vector3(0.0, 3.5, 0.0)), w * 0.25 + Vector3(0.0, 2.0, 0.0), ang, Vector3(0.8, 0.8, 0.8))
		if crown == null:
			Pools.add_remnant(&"tree_trunk", Transform3D(lying, pos + wdir * 4.0), Vector3(0.8, 0.8, 0.8))
		stats["snapped_trees"] += 1
	Events.tree_uprooted.emit(pos)
	Events.prop_detached.emit(id, pos)
	return true


func _promote_pole(job: Job, index: int, id: StringName, xf: Transform3D, w: Vector3, s: float, thr: float) -> bool:
	var d: Dictionary = job.field.call(&"detach", index)
	if d.is_empty():
		return true
	var pos := xf.origin
	var wdir := _flat(w)
	var axis := Vector3.UP.cross(wdir).normalized()
	if s < thr * BEND_MARGIN and _rng.randf() < BEND_CHANCE:
		Pools.add_remnant(id, Transform3D(Basis(axis, _rng.randf_range(0.45, 1.15)) * xf.basis, pos))
		stats["bent"] += 1
	else:
		var ang := Vector3(_rng.randf_range(-2.0, 2.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-2.0, 2.0))
		var body := Pools.spawn_debris(id, Transform3D(xf.basis, pos + Vector3(0.0, 0.3, 0.0)), w * 0.15 + Vector3(0.0, 2.0, 0.0), ang)
		if body == null:
			Pools.add_remnant(id, Transform3D(Basis(axis, PI * 0.5 - 0.05) * xf.basis, pos))
		Events.pole_snapped.emit(pos)
		stats["snapped_poles"] += 1
	if id == &"power_pole":
		Events.power_line_sparked.emit(pos + Vector3.UP * 9.0)
		stats["sparks"] += 1
	Events.prop_detached.emit(id, pos)
	return true


static func _flat(v: Vector3) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	if f.length_squared() < 0.0001:
		return Vector3.RIGHT
	return f.normalized()

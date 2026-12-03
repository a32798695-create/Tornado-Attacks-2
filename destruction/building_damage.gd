extends RefCounted
## Progressive wind damage of buildings (OWNER: Agent 4). Driven by DestructionManager at 10–15 Hz.
##
## Each building near a tornado samples Wind at its four corners (mid height, just outside the
## walls) and above the roof. Effective wind v = 0.65·max + 0.35·mean. Against the threshold T of
## the NEXT stage (GameConst.STAGE_WIND_THRESHOLDS[construction]) integrity drops at
##     dI/dt = DAMAGE_RATE · ((v − T) / T)²
## Integrity bands: INTACT 1–0.8, WINDOWS 0.8–0.55, ROOF 0.55–0.25, WALLS 0.25–0, RAZED 0.
## A building advances one stage at a time (never skips; ≥ MIN_STAGE_INTERVAL between stages) and
## can never pass a stage whose threshold the wind does not exceed.

const DebrisKit := preload("res://destruction/debris_kit.gd")

const STAGE_INTEGRITY: Array[float] = [1.0, 0.8, 0.55, 0.25, 0.0]
const DAMAGE_RATE := 2.0
const MIN_STAGE_INTERVAL := 0.35
const HOT_PER_TICK := 24
const WARM_PER_TICK := 12
const HOT_FACTOR := 2.6
const HOT_MARGIN := 30.0
const CANDIDATE_REFRESH := 0.5
const MAX_DT := 1.0
const SAMPLE_OUTSET := 1.5
const SHAKE_RANGE := 320.0
const PRUNE_EVERY := 20
const RAZED_REMNANTS := 5


class BInfo extends RefCounted:
	var node: Node3D
	var uid := ""
	var construction := 0
	var floors := 1
	var points := PackedVector3Array()
	var aabb := AABB()
	var integrity := 1.0
	var last_eval := -1.0
	var last_change := -10.0
	var hot := false


var stats := {
	"evaluations": 0, "stage_counts": [0, 0, 0, 0, 0], "debris": 0, "furniture": 0,
	"windows": 0, "destroyed": 0, "max_wind": 0.0, "candidates": 0,
}
## uid -> true for every building evaluated live near a tornado (the damage swath skips them).
var touched_uids := {}

var _infos := {}
var _hot: Array[BInfo] = []
var _warm: Array[BInfo] = []
var _hot_cursor := 0
var _warm_cursor := 0
var _refresh_timer := 0.0
var _refresh_count := 0
var _rng := RandomNumberGenerator.new()
var _focus := Vector3.ZERO
var _seen := {}


func _init() -> void:
	_rng.randomize()


func reset() -> void:
	_infos.clear()
	_hot.clear()
	_warm.clear()
	touched_uids.clear()
	_refresh_timer = 0.0


func tick(dt: float, now: float, tornadoes: Array[Tornado], focus: Vector3) -> void:
	_focus = focus
	_refresh_timer -= dt
	if _refresh_timer <= 0.0:
		_refresh_timer = CANDIDATE_REFRESH
		_refresh_candidates(tornadoes)
	if not _hot.is_empty():
		var n := mini(_hot.size(), HOT_PER_TICK)
		for _k in n:
			_hot_cursor = (_hot_cursor + 1) % _hot.size()
			_evaluate(_hot[_hot_cursor], now)
	if not _warm.is_empty():
		var n := mini(_warm.size(), WARM_PER_TICK)
		for _k in n:
			_warm_cursor = (_warm_cursor + 1) % _warm.size()
			_evaluate(_warm[_warm_cursor], now)


static func stage_of(b: Node3D) -> int:
	var s: Variant = b.get(&"damage_stage")
	return int(s) if s != null else GameConst.DamageStage.INTACT


## Applies a stage through the Building contract (duck-typed) and persists it in WorldIndex.
## Sets stage + integrity on the building and WorldIndex. Building.set_damage_stage() may lower
## integrity further (its own per-stage cap); the value both sides finally agree on is returned.
static func apply_stage(b: Node3D, uid: String, stage: int, integrity: float) -> float:
	b.set(&"integrity", integrity)
	if b.has_method(&"set_damage_stage"):
		b.call(&"set_damage_stage", stage)
	else:
		b.set(&"damage_stage", stage)
	var integ: Variant = b.get(&"integrity")
	var final_i := minf(integrity, float(integ)) if integ != null else integrity
	if uid != "":
		WorldIndex.set_building_state(uid, stage, final_i)
	return final_i


func _refresh_candidates(tornadoes: Array[Tornado]) -> void:
	_refresh_count += 1
	if _refresh_count % PRUNE_EVERY == 0:
		_prune()
	_hot.clear()
	_warm.clear()
	_seen.clear()
	for t in tornadoes:
		var radius := t.get_damage_radius()
		if radius <= 0.0:
			continue
		var tp := t.global_position
		var hot_r := t.get_core_radius() * HOT_FACTOR + HOT_MARGIN
		for b in WorldIndex.get_buildings_in_radius(tp, radius):
			if not is_instance_valid(b):
				continue
			var info := _get_info(b)
			if stage_of(b) >= GameConst.DamageStage.RAZED:
				continue
			var dx := b.global_position.x - tp.x
			var dz := b.global_position.z - tp.z
			var is_hot := dx * dx + dz * dz < hot_r * hot_r
			var key := b.get_instance_id()
			if _seen.has(key):
				info.hot = info.hot or is_hot
				continue
			info.hot = is_hot
			_seen[key] = info
			if info.uid != "":
				touched_uids[info.uid] = true
	for key: int in _seen:
		var info := _seen[key] as BInfo
		if info.hot:
			_hot.append(info)
		else:
			_warm.append(info)
	stats["candidates"] = _seen.size()


func _prune() -> void:
	var dead: Array[int] = []
	for key: int in _infos:
		if not is_instance_valid((_infos[key] as BInfo).node):
			dead.append(key)
	for key in dead:
		_infos.erase(key)


func _get_info(b: Node3D) -> BInfo:
	var key := b.get_instance_id()
	var existing := _infos.get(key, null) as BInfo
	if existing != null:
		return existing
	var info := BInfo.new()
	info.node = b
	var uid_v: Variant = b.get(&"uid")
	info.uid = str(uid_v) if uid_v != null else ""
	var c: Variant = b.get(&"construction")
	info.construction = int(c) if c != null else GameConst.Construction.WOOD_FRAME
	var aabb := AABB(b.global_position - Vector3(5.0, 0.0, 5.0), Vector3(10.0, 6.0, 10.0))
	if b.has_method(&"get_world_aabb"):
		aabb = b.call(&"get_world_aabb")
	else:
		var fp: Variant = b.get(&"footprint")
		var h: Variant = b.get(&"height")
		if fp != null and h != null:
			var f2 := fp as Vector2
			aabb = AABB(b.global_position - Vector3(f2.x * 0.5, 0.0, f2.y * 0.5), Vector3(f2.x, float(h), f2.y))
	var base_y := maxf(aabb.position.y, GameConst.GROUND_Y)
	aabb = AABB(Vector3(aabb.position.x, base_y, aabb.position.z), Vector3(aabb.size.x, maxf(aabb.end.y - base_y, 2.5), aabb.size.z))
	info.aabb = aabb
	var fl: Variant = b.get(&"floors")
	info.floors = maxi(int(fl) if fl != null else int(round(aabb.size.y / 3.0)), 1)
	var mid := base_y + aabb.size.y * 0.55
	var x0 := aabb.position.x - SAMPLE_OUTSET
	var x1 := aabb.end.x + SAMPLE_OUTSET
	var z0 := aabb.position.z - SAMPLE_OUTSET
	var z1 := aabb.end.z + SAMPLE_OUTSET
	info.points = PackedVector3Array([
		Vector3(x0, mid, z0), Vector3(x1, mid, z0), Vector3(x0, mid, z1), Vector3(x1, mid, z1),
		Vector3((x0 + x1) * 0.5, aabb.end.y + 2.0, (z0 + z1) * 0.5),
	])
	var stage := stage_of(b)
	var integ: Variant = b.get(&"integrity")
	info.integrity = minf(float(integ) if integ != null else 1.0, STAGE_INTEGRITY[clampi(stage, 0, 4)])
	_infos[key] = info
	return info


func _evaluate(info: BInfo, now: float) -> void:
	var b := info.node
	if not is_instance_valid(b):
		return
	if info.last_eval < 0.0:
		info.last_eval = now
		return
	var dt := clampf(now - info.last_eval, 0.0, MAX_DT)
	info.last_eval = now
	if dt <= 0.0:
		return
	var stage := stage_of(b)
	if stage >= GameConst.DamageStage.RAZED:
		return
	var vmax := 0.0
	var vsum := 0.0
	var wmax := Vector3.ZERO
	for p in info.points:
		var w := Wind.get_wind(p)
		var s := w.length()
		vsum += s
		if s > vmax:
			vmax = s
			wmax = w
	var v := vmax * 0.65 + (vsum / float(info.points.size())) * 0.35
	stats["evaluations"] += 1
	if v > stats["max_wind"]:
		stats["max_wind"] = v
	var th: Array = GameConst.STAGE_WIND_THRESHOLDS.get(info.construction, GameConst.STAGE_WIND_THRESHOLDS[GameConst.Construction.WOOD_FRAME])
	var next := stage + 1
	var t_next := float(th[next])
	if v > t_next:
		var x := (v - t_next) / t_next
		info.integrity -= DAMAGE_RATE * x * x * dt
		if next < GameConst.DamageStage.RAZED and v <= float(th[next + 1]):
			info.integrity = maxf(info.integrity, STAGE_INTEGRITY[next + 1] + 0.01)
		info.integrity = maxf(info.integrity, 0.0)
		b.set(&"integrity", info.integrity)
	if info.integrity <= STAGE_INTEGRITY[next] + 0.0001 and now - info.last_change >= MIN_STAGE_INTERVAL:
		_advance(info, b, next, wmax, now)


func _advance(info: BInfo, b: Node3D, stage: int, wind: Vector3, now: float) -> void:
	info.last_change = now
	if stage >= GameConst.DamageStage.RAZED:
		info.integrity = 0.0
	# Building clears its interior as soon as the roof stage is applied: take the furniture first.
	var furniture: Array = []
	if stage == GameConst.DamageStage.ROOF_TORN and b.has_method(&"take_interior_props"):
		furniture = b.call(&"take_interior_props")
	info.integrity = apply_stage(b, info.uid, stage, info.integrity)
	var counts: Array = stats["stage_counts"]
	counts[stage] += 1
	Events.building_damaged.emit(b, stage)
	var c := info.aabb.get_center()
	var dist := Vector2(c.x - _focus.x, c.z - _focus.z).length()
	match stage:
		GameConst.DamageStage.WINDOWS_BROKEN:
			_shatter_windows(b, info, wind)
		GameConst.DamageStage.ROOF_TORN:
			_tear_roof(b, info, wind, dist, furniture)
		GameConst.DamageStage.WALLS_COLLAPSED:
			_collapse_walls(info, wind, dist)
		GameConst.DamageStage.RAZED:
			_raze(b, info, wind, dist)


func _shatter_windows(b: Node3D, info: BInfo, wind: Vector3) -> void:
	var xfs: Array = []
	if b.has_method(&"get_window_world_transforms"):
		xfs = b.call(&"get_window_world_transforms")
	if xfs.is_empty():
		var n := -DebrisKit.flat_dir(wind)
		Events.window_shattered.emit(info.aabb.get_center() + n * info.aabb.size.length() * 0.3, n, 4)
		stats["windows"] += 4
		return
	var groups := {}
	for xf: Transform3D in xfs:
		var nrm := xf.basis.z.normalized()
		var key := Vector2i(roundi(nrm.x * 1.4), roundi(nrm.z * 1.4))
		var g: Array = groups.get(key, [Vector3.ZERO, Vector3.ZERO, 0])
		g[0] += xf.origin
		g[1] += nrm
		g[2] += 1
		groups[key] = g
	for key: Vector2i in groups:
		var g: Array = groups[key]
		var count: int = g[2]
		Events.window_shattered.emit((g[0] as Vector3) / float(count), (g[1] as Vector3).normalized(), count)
		stats["windows"] += count


func _tear_roof(b: Node3D, info: BInfo, wind: Vector3, dist: float, props: Array) -> void:
	var aabb := info.aabb
	var top := aabb.end.y
	var desired := clampi(int(aabb.size.x * aabb.size.z / 14.0), 3, 14)
	var n := DebrisKit.allowance(desired, dist)
	stats["debris"] += DebrisKit.spawn_burst(DebrisKit.roof_ids(info.construction), n, aabb, top + 0.4, top + 1.8, wind, 6.0, 14.0, _rng)
	if props.is_empty():
		return
	var fn := DebrisKit.allowance(mini(props.size(), 10), dist)
	var spawned := 0
	for e: Dictionary in props:
		if spawned >= fn:
			break
		var id := StringName(e.get("id", &"chair"))
		if not PropCatalog.is_physical(id):
			continue
		var xf: Transform3D = e.get("transform", Transform3D(Basis(), b.global_position))
		xf.origin.y += 0.4
		var vel := wind * _rng.randf_range(0.15, 0.35) + Vector3(0.0, _rng.randf_range(5.0, 12.0), 0.0)
		var ang := Vector3(_rng.randf_range(-3.0, 3.0), _rng.randf_range(-3.0, 3.0), _rng.randf_range(-3.0, 3.0))
		if Pools.spawn_prop(id, xf, vel, ang) != null:
			spawned += 1
	stats["furniture"] += spawned


func _collapse_walls(info: BInfo, wind: Vector3, dist: float) -> void:
	var aabb := info.aabb
	var perim := 2.0 * (aabb.size.x + aabb.size.z)
	var desired := clampi(int(perim / 5.0) + info.floors, 4, 16)
	var n := DebrisKit.allowance(desired, dist)
	var y0 := aabb.position.y + 3.0
	var y1 := maxf(minf(aabb.end.y - 1.0, aabb.position.y + 12.0), y0 + 0.5)
	stats["debris"] += DebrisKit.spawn_burst(DebrisKit.wall_ids(info.construction), n, aabb, y0, y1, wind, 2.0, 9.0, _rng, 0.35)
	var k := clampf(1.0 - dist / SHAKE_RANGE, 0.0, 1.0)
	if k > 0.0:
		Events.camera_shake.emit(k * k * clampf(0.35 + 0.08 * float(info.floors), 0.35, 1.0), 0.6 + 0.5 * k)


func _raze(b: Node3D, info: BInfo, wind: Vector3, dist: float) -> void:
	Events.building_destroyed.emit(b)
	stats["destroyed"] += 1
	var aabb := info.aabb
	var desired := clampi(int(aabb.size.x * aabb.size.z / 30.0), 2, 8)
	var n := DebrisKit.allowance(desired, dist)
	var y0 := aabb.position.y + 2.5
	stats["debris"] += DebrisKit.spawn_burst(DebrisKit.rubble_ids(info.construction), n, aabb, y0, y0 + 2.0, wind, 1.0, 5.0, _rng, 0.3)
	var c := aabb.get_center()
	DebrisKit.scatter_remnants(DebrisKit.rubble_ids(info.construction), RAZED_REMNANTS, c, Vector2(aabb.size.x * 0.5 + 6.0, aabb.size.z * 0.5 + 6.0), _rng)
	var k := clampf(1.0 - dist / SHAKE_RANGE, 0.0, 1.0)
	if k > 0.0:
		Events.camera_shake.emit(k * k * 0.4, 0.5)

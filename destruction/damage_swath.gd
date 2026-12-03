extends RefCounted
## Damage swath memory (OWNER: Agent 4). The world streams only a few chunks around the player, so
## the tornado often crosses districts that are not loaded. Every SAMPLE_INTERVAL the track of each
## touching-down tornado is recorded (position, effective Vmax, core radius, translation, reach).
## When a chunk loads (Events.chunk_loaded) its buildings and dormant props that were never
## simulated live get the damage the recorded vortex would have done: buildings step silently
## through their stages (never skipping), trees lie uprooted, poles are bent, light props are gone,
## and razed lots get scattered static wreckage. A district the tornado crossed looks wiped out.

const DebrisKit := preload("res://destruction/debris_kit.gd")
const PropPromoter := preload("res://destruction/prop_promoter.gd")
const BuildingDamage := preload("res://destruction/building_damage.gd")

const SAMPLE_INTERVAL := 1.5
const MAX_SAMPLES := 400
const STRIDE := 6
const CHUNK_REACH := 92.0
const LIVE_MARGIN := 40.0
const REMNANTS_PER_RAZED := 5
const CHUNKS_PER_TICK := 1

var stats := {"samples": 0, "chunks": 0, "buildings": 0, "props": 0}

var _samples := PackedFloat32Array()
var _timers := {}
var _pending: Array[Vector2i] = []
var _rel := PackedInt32Array()
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.randomize()


func reset() -> void:
	_samples.clear()
	_timers.clear()
	_pending.clear()


func sample_count() -> int:
	return int(_samples.size() / float(STRIDE))


func record(dt: float, tornadoes: Array[Tornado]) -> void:
	for t in tornadoes:
		if not t.is_touching_down():
			continue
		var key := t.get_instance_id()
		var timer: float = float(_timers.get(key, 0.0)) - dt
		if timer <= 0.0:
			timer = SAMPLE_INTERVAL
			_add_sample(t)
		_timers[key] = timer


func _add_sample(t: Tornado) -> void:
	if sample_count() >= MAX_SAMPLES:
		_samples = _samples.slice(STRIDE)
	var p := t.global_position
	_samples.append(p.x)
	_samples.append(p.z)
	_samples.append(t.get_effective_vmax())
	_samples.append(t.get_core_radius())
	_samples.append(t.get_velocity().length() * Tornado.TRANSLATION_COUPLING)
	_samples.append(t.get_influence_radius())
	stats["samples"] += 1


func queue_chunk(coord: Vector2i) -> void:
	if _samples.is_empty() or _pending.has(coord):
		return
	_pending.append(coord)


## Applies the swath to pending chunks. `touched_uids` = buildings already simulated live.
func process_pending(touched_uids: Dictionary, tornadoes: Array[Tornado]) -> void:
	for _k in CHUNKS_PER_TICK:
		if _pending.is_empty():
			return
		_apply_chunk(_pending.pop_front(), touched_uids, tornadoes)


## Highest near-ground wind (m/s) the recorded track produced at `pos` (0 if none).
func estimate(pos: Vector3) -> float:
	_select_relevant(pos, 0.0)
	return _estimate_rel(pos)


func _select_relevant(center: Vector3, extra: float) -> void:
	_rel.clear()
	var n := sample_count()
	for k in n:
		var o := k * STRIDE
		var dx := center.x - _samples[o]
		var dz := center.z - _samples[o + 1]
		var reach := _samples[o + 5] + extra
		if dx * dx + dz * dz < reach * reach:
			_rel.append(k)


func _estimate_rel(pos: Vector3) -> float:
	var best := 0.0
	for k in _rel:
		var o := k * STRIDE
		var dx := pos.x - _samples[o]
		var dz := pos.z - _samples[o + 1]
		var r := sqrt(dx * dx + dz * dz)
		var r_inf := _samples[o + 5]
		if r >= r_inf:
			continue
		var taper := 1.0
		var ts := r_inf * 0.55
		if r > ts:
			var q := clampf((r - ts) / (r_inf - ts), 0.0, 1.0)
			taper = 1.0 - q * q * (3.0 - 2.0 * q)
		var v := (Tornado.profile_ground_speed(r, _samples[o + 2], _samples[o + 3]) + _samples[o + 4]) * taper
		best = maxf(best, v)
	return best


func _is_live(pos: Vector3, tornadoes: Array[Tornado]) -> bool:
	for t in tornadoes:
		var tp := t.global_position
		var r := t.get_damage_radius() + LIVE_MARGIN
		if (pos.x - tp.x) * (pos.x - tp.x) + (pos.z - tp.z) * (pos.z - tp.z) < r * r:
			return true
	return false


func _apply_chunk(coord: Vector2i, touched_uids: Dictionary, tornadoes: Array[Tornado]) -> void:
	var center := CityLayout.chunk_center(coord)
	_select_relevant(center, CHUNK_REACH)
	if _rel.is_empty():
		return
	stats["chunks"] += 1
	for b in WorldIndex.get_buildings_in_radius(center, CHUNK_REACH):
		if not is_instance_valid(b) or CityLayout.world_to_chunk(b.global_position) != coord:
			continue
		var uid_v: Variant = b.get(&"uid")
		var uid := str(uid_v) if uid_v != null else ""
		if uid != "" and touched_uids.has(uid):
			continue
		if _is_live(b.global_position, tornadoes):
			continue
		var est := _estimate_rel(b.global_position)
		var c: Variant = b.get(&"construction")
		var th: Array = GameConst.STAGE_WIND_THRESHOLDS.get(int(c) if c != null else 0, GameConst.STAGE_WIND_THRESHOLDS[GameConst.Construction.WOOD_FRAME])
		var target := 0
		for s in range(1, 5):
			if est > float(th[s]):
				target = s
		var cur := BuildingDamage.stage_of(b)
		if target <= cur:
			continue
		for s in range(cur + 1, target + 1):
			BuildingDamage.apply_stage(b, uid, s, BuildingDamage.STAGE_INTEGRITY[s])
		if uid != "":
			touched_uids[uid] = true
		stats["buildings"] += 1
		if target >= GameConst.DamageStage.RAZED:
			var ids := DebrisKit.rubble_ids(int(c) if c != null else 0)
			DebrisKit.scatter_remnants(ids, REMNANTS_PER_RAZED, b.global_position, Vector2(12.0, 12.0), _rng)
	for f in WorldIndex.get_prop_fields_in_radius(center, CHUNK_REACH):
		var entries: Array = f.call(&"query_radius", center, CHUNK_REACH)
		for e: Dictionary in entries:
			var id := StringName(e.get("id", &""))
			var thr := PropCatalog.get_wind_threshold(id)
			if thr >= 9000.0 or not PropCatalog.is_physical(id):
				continue
			var xf: Transform3D = e.get("transform", Transform3D.IDENTITY)
			if _is_live(xf.origin, tornadoes):
				continue
			var est := _estimate_rel(xf.origin)
			if est <= thr:
				continue
			var d: Dictionary = f.call(&"detach", int(e.get("index", -1)))
			if d.is_empty():
				continue
			stats["props"] += 1
			_leave_remnant(id, xf)


func _leave_remnant(id: StringName, xf: Transform3D) -> void:
	var pos := xf.origin
	var a := _rng.randf() * TAU
	var dir := Vector3(cos(a), 0.0, sin(a))
	match PropPromoter.kind_of(id):
		PropPromoter.Kind.TREE:
			Pools.add_remnant(&"tree_trunk", Transform3D(Basis.looking_at(dir, Vector3.UP), pos))
		PropPromoter.Kind.POLE:
			var axis := Vector3.UP.cross(dir).normalized()
			Pools.add_remnant(id, Transform3D(Basis(axis, _rng.randf_range(0.5, 1.4)) * xf.basis, pos))

extends Node
## Autoload `Pools` — object pooling + budget for every free-flying physics body
## (loose props promoted from MultiMesh, furniture, building debris, uprooted trees…).
## OWNER: Agent 4 (Destruction). Consumers: A2 (world props), A4, A7.
##
## Contract (unchanged):
##   spawn_prop(id, xform, lin_vel, ang_vel) -> RigidBody3D or null (budget exhausted / not physical)
##   spawn_debris(id, xform, lin_vel, ang_vel, scale) -> RigidBody3D or null  (tagged as debris: hurts on impact)
##   release(body)            — return body to the pool
##   get_active_count(), get_budget()  (budget = Settings.q(&"max_debris")), get_active_bodies()
##   wake_in_radius(pos, radius), clear_all()
## Extensions (A4):
##   get_free_slots(), can_spawn(reserve_ratio), set_ballistic(body, seconds, wind_scale),
##   add_remnant(id, xform, scale), clear_remnants(), get_remnant_count(), get_stats()
## Bodies carry metadata: "prop_id" (StringName), "spawn_time" (float), "is_debris" (bool).
##
## Wind is applied centrally here: one staggered loop turns Wind.get_wind() into Aero drag/lift and
## writes it to `constant_force`/`constant_torque`, so the engine integrates it every step without
## per-body scripts. Bodies near a tornado core refresh every physics tick, others every 2–4 ticks.
## Resting bodies settle into frozen static obstacles (roads stay blocked); bodies far from the focus
## and from every tornado freeze (LOD); when the budget is full the farthest settled body is
## recycled and left behind as a static MultiMesh "remnant" (debris everywhere, zero physics cost).

const FAR_RELEASE_DISTANCE := 700.0
const KILL_Y := -60.0
const SETTLE_SPEED := 0.6
const SETTLE_TIME := 3.0
const LOD_FREEZE_DISTANCE := 250.0
const LOD_WAKE_DISTANCE := 220.0
const TORNADO_LOD_MARGIN := 60.0
const CORE_HOT_FACTOR := 1.8
const NEAR_FOCUS_WAKE := 150.0
const WAKE_CHECK_FRAMES := 15
const STATIC_FRICTION := 0.6
const MAX_ACCEL := 350.0
const FLAT_LIFT_CL := 0.4
const TUMBLE_TORQUE := 0.05
const IMPACT_MIN_SPEED := 4.0
const IMPACT_EVENT_COOLDOWN := 0.18
const HIT_COOLDOWN := 0.5
const MAX_IMPACT_EVENTS_PER_FRAME := 6
const PROP_HIT_MIN_SPEED := 9.0
const HEAVY_VEHICLE_HIT := 9000.0
const VEHICLE_WRECK_DEBRIS_IMPULSE := 30000.0
const CCD_SPEED := 25.0
const HIT_SEARCH_DEPTH := 4
const REMNANT_MIN_CAPACITY := 48
const REMNANT_MAX_CAPACITY := 256
const MAX_TORNADOES := 4
## Away from tornadoes, bodies lying on the ground feel the storm wind of the surface layer
## (log profile: ~55 % of the 10 m wind at ground level, full strength from 3 m up).
const GROUND_LAYER_HEIGHT := 3.0
const GROUND_LAYER_MIN := 0.55


class BodyInfo extends RefCounted:
	var body: RigidBody3D
	var id: StringName
	var idx := -1
	var active := false
	var area := 1.0
	var cd := 1.0
	var lift := 0.0
	var hold_wind := 10.0
	var is_debris := false
	var spawn_time := 0.0
	var last_update := 0.0
	var settle_t := 0.0
	var wind := Vector3.ZERO
	var prev_vel := Vector3.ZERO
	var wind_scale := 1.0
	var ballistic_until := -1.0
	var lod_frozen := false
	var rest_frozen := false
	var settled := false
	var ccd := false
	var level := 0
	var impact_cd := 0.0
	var hit_cd := 0.0
	var scale := Vector3.ONE
	var shape_xform := Transform3D.IDENTITY


class Remnant extends RefCounted:
	var mmi: MultiMeshInstance3D
	var next := 0
	var used := 0
	var capacity := 64


var _free := {}                         # StringName -> Array (of RigidBody3D)
var _active: Array[RigidBody3D] = []
var _infos: Array[BodyInfo] = []
var _remnants := {}                     # StringName -> Remnant
var _container: Node3D
var _remnant_root: Node3D
var _phys_mat: PhysicsMaterial
var _time := 0.0
var _frame := 0
var _preset := GameConst.QualityPreset.MEDIUM
var _focus := Vector3.ZERO
var _impact_events_frame := 0
var _t_count := 0
var _t_pos := PackedVector3Array()
var _t_infl2 := PackedFloat32Array()
var _t_core2 := PackedFloat32Array()
var _stats := {
	"spawned_props": 0, "spawned_debris": 0, "rejected": 0, "recycled": 0, "released": 0,
	"remnants": 0, "impacts": 0, "hits": 0, "ballistic": 0, "settled": 0, "lod_frozen": 0,
	"woken": 0, "vehicles_wrecked": 0, "max_height": 0.0, "max_speed": 0.0,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_container = Node3D.new()
	_container.name = "PooledBodies"
	add_child(_container)
	_remnant_root = Node3D.new()
	_remnant_root.name = "Remnants"
	add_child(_remnant_root)
	_phys_mat = PhysicsMaterial.new()
	_phys_mat.friction = 0.8
	_phys_mat.bounce = 0.05
	_t_pos.resize(MAX_TORNADOES)
	_t_infl2.resize(MAX_TORNADOES)
	_t_core2.resize(MAX_TORNADOES)
	_preset = Settings.preset
	Events.game_session_started.connect(clear_all)
	Events.quality_changed.connect(func(p: int) -> void: _preset = p)


# =====================================================================================
# Contract API
# =====================================================================================
func get_budget() -> int:
	return int(Settings.q(&"max_debris"))


func get_active_count() -> int:
	return _active.size()


func get_active_bodies() -> Array[RigidBody3D]:
	return _active


func get_free_slots() -> int:
	return maxi(get_budget() - _active.size(), 0)


## Visual scale a pooled body was spawned with (Vector3.ONE for bodies not owned by the pools).
func get_body_scale(body: RigidBody3D) -> Vector3:
	var info := body.get_meta(&"_pool_info", null) as BodyInfo if is_instance_valid(body) else null
	return info.scale if info != null else Vector3.ONE


## True if a spawn would succeed without recycling a body that is still flying near the focus.
## `reserve_ratio` keeps that share of the budget for the tornado (ambient promotion uses 0.25).
func can_spawn(reserve_ratio: float = 0.0) -> bool:
	var budget := get_budget()
	if float(_active.size()) < float(budget) * (1.0 - reserve_ratio):
		return true
	if reserve_ratio > 0.0:
		return false
	for info in _infos:
		if info.body.freeze:
			return true
	return false


func spawn_prop(id: StringName, xform: Transform3D, lin_vel := Vector3.ZERO, ang_vel := Vector3.ZERO) -> RigidBody3D:
	return _spawn(id, xform, lin_vel, ang_vel, Vector3.ONE, false)


func spawn_debris(id: StringName, xform: Transform3D, lin_vel := Vector3.ZERO, ang_vel := Vector3.ZERO, scale := Vector3.ONE) -> RigidBody3D:
	return _spawn(id, xform, lin_vel, ang_vel, scale, true)


func release(body: RigidBody3D) -> void:
	if body == null or not is_instance_valid(body):
		return
	var info := body.get_meta(&"_pool_info", null) as BodyInfo
	if info == null or not info.active:
		return
	_remove_index(info.idx)
	info.active = false
	body.freeze = true
	body.visible = false
	body.process_mode = Node.PROCESS_MODE_DISABLED
	body.collision_layer = 0
	body.collision_mask = 0
	body.constant_force = Vector3.ZERO
	body.constant_torque = Vector3.ZERO
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.continuous_cd = false
	info.ccd = false
	body.global_position = Vector3(0, -1000, 0)
	if not _free.has(info.id):
		_free[info.id] = []
	_free[info.id].append(body)
	_stats["released"] += 1


func clear_all() -> void:
	for i in range(_infos.size() - 1, -1, -1):
		release(_infos[i].body)
	clear_remnants()


## Unfreezes settled bodies near `pos` (e.g. the tornado arrives) and wakes sleeping ones.
func wake_in_radius(pos: Vector3, radius: float) -> void:
	var r2 := radius * radius
	for info in _infos:
		var b := info.body
		if b.global_position.distance_squared_to(pos) >= r2:
			continue
		if b.freeze:
			_unfreeze(info)
		elif b.sleeping:
			b.sleeping = false


## Launches a pooled body on a near-ballistic arc: for `seconds` the wind acts only at
## `wind_scale` strength and CCD is forced on (tornado ejecta landing far away).
func set_ballistic(body: RigidBody3D, seconds: float, wind_scale: float = 0.08) -> void:
	if body == null or not is_instance_valid(body):
		return
	var info := body.get_meta(&"_pool_info", null) as BodyInfo
	if info == null or not info.active:
		return
	info.ballistic_until = _time + seconds
	info.wind_scale = clampf(wind_scale, 0.0, 1.0)
	info.ccd = true
	body.continuous_cd = true
	_stats["ballistic"] += 1


## Leaves a static, collision-free copy of prop `id` (wreckage that stays after bodies are
## recycled, bent poles, stumps). Ring buffer per id: the oldest remnant is reused when full.
func add_remnant(id: StringName, xform: Transform3D, scale := Vector3.ONE) -> void:
	if not PropCatalog.has(id):
		return
	var r := _remnants.get(id, null) as Remnant
	if r == null:
		r = _create_remnant(id)
		_remnants[id] = r
	var t := Transform3D(xform.basis * Basis.from_scale(scale), xform.origin)
	r.mmi.multimesh.set_instance_transform(r.next, t)
	r.next = (r.next + 1) % r.capacity
	r.used = mini(r.used + 1, r.capacity)
	r.mmi.multimesh.visible_instance_count = r.used
	_stats["remnants"] += 1


func clear_remnants() -> void:
	for id: StringName in _remnants:
		var r := _remnants[id] as Remnant
		r.used = 0
		r.next = 0
		r.mmi.multimesh.visible_instance_count = 0


func get_remnant_count() -> int:
	var n := 0
	for id: StringName in _remnants:
		n += (_remnants[id] as Remnant).used
	return n


## Counters for profiling / test logs (cumulative since start).
func get_stats() -> Dictionary:
	var s := _stats.duplicate()
	s["active"] = _active.size()
	s["budget"] = get_budget()
	s["remnants_visible"] = get_remnant_count()
	var frozen := 0
	for info in _infos:
		if info.body.freeze:
			frozen += 1
	s["frozen"] = frozen
	return s


# =====================================================================================
# Spawning
# =====================================================================================
func _spawn(id: StringName, xform: Transform3D, lin_vel: Vector3, ang_vel: Vector3, scale: Vector3, debris: bool) -> RigidBody3D:
	if not PropCatalog.is_physical(id):
		return null
	if _active.size() >= get_budget() and not _recycle_one():
		_stats["rejected"] += 1
		return null
	var body := _take_body(id)
	var info := body.get_meta(&"_pool_info") as BodyInfo
	var mi := body.get_node(^"Mesh") as MeshInstance3D
	var cs := body.get_node(^"Shape") as CollisionShape3D
	mi.scale = scale
	cs.transform = Transform3D(Basis.from_scale(scale)) * info.shape_xform
	var vol := scale.x * scale.y * scale.z
	body.mass = maxf(PropCatalog.get_mass(id) * vol, 0.5)
	body.process_mode = Node.PROCESS_MODE_INHERIT
	body.visible = true
	body.global_transform = Transform3D(xform.basis.orthonormalized(), xform.origin)
	body.collision_layer = GameConst.LAYER_DEBRIS if debris else GameConst.LAYER_PROP
	body.collision_mask = GameConst.MASK_DEBRIS
	body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	body.freeze = false
	body.sleeping = false
	body.constant_force = Vector3.ZERO
	body.constant_torque = Vector3.ZERO
	body.linear_velocity = lin_vel
	body.angular_velocity = ang_vel
	body.reset_physics_interpolation()
	var now := Time.get_ticks_msec() * 0.001
	body.set_meta(&"spawn_time", now)
	body.set_meta(&"is_debris", debris)
	var size := PropCatalog.get_size(id) * scale
	info.scale = scale
	info.area = PropCatalog.get_frontal_area(id) * maxf(scale.x * scale.y, maxf(scale.y * scale.z, scale.x * scale.z))
	body.set_meta(&"area", info.area)
	info.cd = PropCatalog.get_drag_cd(id)
	info.lift = FLAT_LIFT_CL if minf(size.y, minf(size.x, size.z)) < 0.25 else 0.0
	info.hold_wind = _hold_wind(id, body.mass, info.area, info.cd)
	info.is_debris = debris
	info.spawn_time = _time
	info.last_update = _time
	info.settle_t = 0.0
	info.wind = Vector3.ZERO
	info.prev_vel = lin_vel
	info.wind_scale = 1.0
	info.ballistic_until = -1.0
	info.lod_frozen = false
	info.rest_frozen = false
	info.settled = false
	info.ccd = false
	body.continuous_cd = false
	info.level = 1
	info.impact_cd = 0.0
	info.hit_cd = 0.0
	info.active = true
	info.idx = _infos.size()
	_infos.append(info)
	_active.append(body)
	if debris:
		_stats["spawned_debris"] += 1
		Events.debris_spawned.emit(body)
	else:
		_stats["spawned_props"] += 1
	return body


func _take_body(id: StringName) -> RigidBody3D:
	var list: Array = _free.get(id, [])
	while not list.is_empty():
		var b := list.pop_back() as RigidBody3D
		if is_instance_valid(b):
			return b
	return _create_body(id)


func _create_body(id: StringName) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = "Pooled_%s" % id
	body.set_meta(&"prop_id", id)
	body.add_to_group(GameConst.GROUP_WIND_BODY)
	body.add_to_group(GameConst.GROUP_DEBRIS)
	body.continuous_cd = false
	body.contact_monitor = true
	body.max_contacts_reported = 2
	body.physics_material_override = _phys_mat
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.linear_damp = 0.0
	body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp = 0.6
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = Assets.get_mesh(id)
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	var shape := Assets.get_collision_shape(id)
	if shape == null:
		var box := BoxShape3D.new()
		box.size = PropCatalog.get_size(id).max(Vector3(0.05, 0.05, 0.05))
		shape = box
	cs.shape = shape
	body.add_child(cs)
	var info := BodyInfo.new()
	info.body = body
	info.id = id
	info.shape_xform = Assets.get_collision_transform(id)
	body.set_meta(&"_pool_info", info)
	body.body_entered.connect(_on_body_impact.bind(info))
	_container.add_child(body)
	return body


static func _hold_wind(id: StringName, mass: float, area: float, cd: float) -> float:
	var cat_w := PropCatalog.get_wind_threshold(id)
	if not PropCatalog.is_anchored(id) and cat_w > 0.0 and cat_w < 9000.0:
		return cat_w
	return sqrt(STATIC_FRICTION * mass * 9.81 / maxf(0.5 * GameConst.AIR_DENSITY * cd * area, 0.01))


func _remove_index(i: int) -> void:
	var last := _infos.size() - 1
	if i < 0 or i > last:
		return
	if i != last:
		_infos[i] = _infos[last]
		_infos[i].idx = i
		_active[i] = _active[last]
	_infos.remove_at(last)
	_active.remove_at(last)


## Frees budget: farthest frozen (settled/LOD) body first, then the oldest/farthest one that is not
## in a ballistic flight and not right next to the focus. Settled bodies leave a remnant behind.
func _recycle_one() -> bool:
	if _infos.is_empty():
		return false
	var best: BodyInfo = null
	var best_score := -INF
	for info in _infos:
		var b := info.body
		var d2 := b.global_position.distance_squared_to(_focus)
		var score: float
		if b.freeze:
			score = 1.0e12 + d2
		elif info.ballistic_until > _time:
			continue
		else:
			score = d2 * 0.5 + (_time - info.spawn_time) * 400.0
			if d2 < 3600.0:
				score -= 1.0e9
		if score > best_score:
			best_score = score
			best = info
	if best == null:
		best = _infos[0]
	_retire(best)
	_stats["recycled"] += 1
	return true


func _retire(info: BodyInfo) -> void:
	var b := info.body
	var landed := b.global_position.y < 4.0 and b.linear_velocity.length_squared() < 2.25
	if (info.settled or info.rest_frozen or landed) and b.global_position.y < 6.0:
		add_remnant(info.id, b.global_transform, info.scale)
	release(b)


func _create_remnant(id: StringName) -> Remnant:
	var r := Remnant.new()
	r.capacity = clampi(get_budget() * 2, REMNANT_MIN_CAPACITY, REMNANT_MAX_CAPACITY)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = Assets.get_mesh(id)
	mm.instance_count = r.capacity
	mm.visible_instance_count = 0
	var lim := GameConst.WORLD_HALF_EXTENT + 100.0
	mm.custom_aabb = AABB(Vector3(-lim, -20.0, -lim), Vector3(lim * 2.0, 200.0, lim * 2.0))
	r.mmi = MultiMeshInstance3D.new()
	# Static instances: physics interpolation would only keep extra CPU copies of the buffer.
	r.mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	r.mmi.name = "Remnant_%s" % id
	r.mmi.multimesh = mm
	_remnant_root.add_child(r.mmi)
	return r


# =====================================================================================
# Simulation loop
# =====================================================================================
func _physics_process(delta: float) -> void:
	_time += delta
	_frame += 1
	_impact_events_frame = 0
	_focus = _focus_position()
	_refresh_tornado_cache()
	var budget := get_budget()
	if _infos.size() > budget:
		_recycle_one()
	var far2 := FAR_RELEASE_DISTANCE * FAR_RELEASE_DISTANCE
	var lod2 := LOD_FREEZE_DISTANCE * LOD_FREEZE_DISTANCE
	var i := _infos.size() - 1
	while i >= 0:
		var info := _infos[i]
		i -= 1
		var b := info.body
		if not is_instance_valid(b):
			_remove_index(info.idx)
			continue
		var period := 1 if info.level >= 2 else (2 if info.level == 1 else 4)
		if b.freeze:
			period = WAKE_CHECK_FRAMES
		if (info.idx + _frame) % period != 0:
			continue
		var p := b.global_position
		var dt := _time - info.last_update
		info.last_update = _time
		var dfocus2 := p.distance_squared_to(_focus)
		info.level = _tornado_level(p)
		if p.y < KILL_Y or (dfocus2 > far2 and info.level == 0):
			_retire(info)
			continue
		if b.freeze:
			_check_wake(info, p, dfocus2)
			continue
		if dfocus2 > lod2 and info.level == 0 and info.ballistic_until < _time:
			_freeze(info, true)
			continue
		if info.ballistic_until > 0.0 and info.ballistic_until <= _time:
			info.ballistic_until = -1.0
			info.wind_scale = 1.0
		var w := _body_wind(p, info.level)
		info.wind = w
		var v := b.linear_velocity
		info.prev_vel = v
		_apply_aero(info, b, w * info.wind_scale, v)
		var speed2 := v.length_squared()
		if p.y > _stats["max_height"]:
			_stats["max_height"] = p.y
		if speed2 > _stats["max_speed"] * _stats["max_speed"]:
			_stats["max_speed"] = sqrt(speed2)
		var want_ccd := _want_ccd(info, b, speed2)
		if want_ccd != info.ccd:
			info.ccd = want_ccd
			b.continuous_cd = want_ccd
		# leaky settle timer: a passing gust delays settling instead of restarting it
		var hold := info.hold_wind * 0.9
		if speed2 < SETTLE_SPEED * SETTLE_SPEED and w.length_squared() < hold * hold and info.ballistic_until < _time:
			info.settle_t += dt
			if info.settle_t > SETTLE_TIME:
				_freeze(info, false)
		else:
			info.settle_t = maxf(info.settle_t - dt * (2.0 if speed2 > 4.0 else 0.5), 0.0)
			if b.sleeping and w.length_squared() > info.hold_wind * info.hold_wind:
				b.sleeping = false


func _apply_aero(info: BodyInfo, b: RigidBody3D, w: Vector3, v: Vector3) -> void:
	var f := Aero.drag_force(w, v, info.area, info.cd)
	if info.lift > 0.0:
		f += Aero.plate_lift(w, v, info.area, info.lift)
	var max_f := MAX_ACCEL * b.mass
	var flen := f.length()
	if flen > max_f:
		f *= max_f / flen
		flen = max_f
	if flen <= 1.0:
		b.constant_force = Vector3.ZERO
		b.constant_torque = Vector3.ZERO
		return
	b.constant_force = f
	var axis := (w - v).cross(Vector3.UP)
	if axis.length_squared() > 0.0001:
		b.constant_torque = axis.normalized() * flen * TUMBLE_TORQUE * sqrt(info.area)
	else:
		b.constant_torque = Vector3.ZERO


func _want_ccd(info: BodyInfo, b: RigidBody3D, speed2: float) -> bool:
	if info.ballistic_until > _time:
		return true
	if speed2 < CCD_SPEED * CCD_SPEED:
		return false
	match _preset:
		GameConst.QualityPreset.LOW:
			return false
		GameConst.QualityPreset.MEDIUM:
			return b.mass >= 250.0
	return b.mass >= 40.0


func _freeze(info: BodyInfo, lod: bool) -> void:
	var b := info.body
	info.rest_frozen = b.linear_velocity.length_squared() < 1.0
	b.constant_force = Vector3.ZERO
	b.constant_torque = Vector3.ZERO
	b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	b.freeze = true
	info.settle_t = 0.0
	if lod:
		info.lod_frozen = true
		_stats["lod_frozen"] += 1
	else:
		info.settled = true
		_stats["settled"] += 1


func _unfreeze(info: BodyInfo) -> void:
	var b := info.body
	b.freeze = false
	b.sleeping = false
	info.settled = false
	info.lod_frozen = false
	info.rest_frozen = false
	info.settle_t = 0.0
	info.last_update = _time
	_stats["woken"] += 1


func _check_wake(info: BodyInfo, p: Vector3, dfocus2: float) -> void:
	if info.lod_frozen:
		if dfocus2 < LOD_WAKE_DISTANCE * LOD_WAKE_DISTANCE or info.level > 0:
			_unfreeze(info)
		return
	if info.level == 0 and dfocus2 > NEAR_FOCUS_WAKE * NEAR_FOCUS_WAKE:
		return
	var w := _body_wind(p, info.level)
	if w.length_squared() > info.hold_wind * info.hold_wind:
		_unfreeze(info)


## Wind acting on a pooled body: the full field near tornadoes (the vortex model has its own
## surface profile), the surface-layer-reduced storm wind elsewhere.
func _body_wind(p: Vector3, level: int) -> Vector3:
	var w := Wind.get_wind(p)
	if level > 0:
		return w
	var h := p.y - GameConst.GROUND_Y
	if h >= GROUND_LAYER_HEIGHT:
		return w
	var gf := lerpf(GROUND_LAYER_MIN, 1.0, clampf(h / GROUND_LAYER_HEIGHT, 0.0, 1.0))
	return Vector3(w.x * gf, w.y, w.z * gf)


func _refresh_tornado_cache() -> void:
	_t_count = 0
	for s in Wind.get_sources():
		if _t_count >= MAX_TORNADOES:
			break
		if not s.has_method(&"get_influence_radius"):
			continue
		var infl: float = s.get_influence_radius()
		if infl <= 0.0:
			continue
		var core: float = s.get_core_radius() * CORE_HOT_FACTOR
		_t_pos[_t_count] = s.global_position
		_t_infl2[_t_count] = (infl + TORNADO_LOD_MARGIN) * (infl + TORNADO_LOD_MARGIN)
		_t_core2[_t_count] = core * core
		_t_count += 1


## 0 = outside every tornado, 1 = inside an influence radius, 2 = near a core.
func _tornado_level(p: Vector3) -> int:
	var level := 0
	for k in _t_count:
		var tp := _t_pos[k]
		var dx := p.x - tp.x
		var dz := p.z - tp.z
		var d2 := dx * dx + dz * dz
		if d2 < _t_core2[k]:
			return 2
		if d2 < _t_infl2[k]:
			level = 1
	return level


func _focus_position() -> Vector3:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	if is_instance_valid(GameState.active_camera):
		return GameState.active_camera.global_position
	return Vector3.ZERO


# =====================================================================================
# Impacts & debris damage
# =====================================================================================
func _on_body_impact(other: Node, info: BodyInfo) -> void:
	if not info.active or not is_instance_valid(info.body):
		return
	var body := info.body
	var rel := info.prev_vel
	if other is RigidBody3D:
		rel -= (other as RigidBody3D).linear_velocity
	elif other is CharacterBody3D:
		rel -= (other as CharacterBody3D).velocity
	var speed := rel.length()
	if speed < IMPACT_MIN_SPEED:
		return
	var impulse := speed * body.mass
	var pos := body.global_position
	if _time >= info.impact_cd and _impact_events_frame < MAX_IMPACT_EVENTS_PER_FRAME:
		info.impact_cd = _time + IMPACT_EVENT_COOLDOWN
		_impact_events_frame += 1
		_stats["impacts"] += 1
		Events.debris_impact.emit(pos, impulse, PropCatalog.get_material(info.id))
	if not info.is_debris and speed < PROP_HIT_MIN_SPEED:
		return
	if _time < info.hit_cd:
		return
	var target := _find_hit_target(other)
	if target == null:
		return
	info.hit_cd = _time + HIT_COOLDOWN
	_stats["hits"] += 1
	target.call(&"apply_debris_hit", impulse, pos, info.prev_vel)
	if target.is_in_group(GameConst.GROUP_VEHICLE):
		_vehicle_debris_damage(target, impulse)


func _find_hit_target(n: Node) -> Node:
	var cur := n
	for _d in HIT_SEARCH_DEPTH:
		if cur == null:
			return null
		if cur.has_method(&"apply_debris_hit"):
			return cur
		cur = cur.get_parent()
	return null


func _vehicle_debris_damage(v: Node, impulse: float) -> void:
	if impulse < HEAVY_VEHICLE_HIT:
		return
	var acc := float(v.get_meta(&"a4_debris_damage", 0.0)) + impulse
	v.set_meta(&"a4_debris_damage", acc)
	if acc < VEHICLE_WRECK_DEBRIS_IMPULSE or not v.has_method(&"wreck"):
		return
	if v.has_method(&"is_wrecked") and bool(v.call(&"is_wrecked")):
		return
	v.call(&"wreck")
	_stats["vehicles_wrecked"] += 1

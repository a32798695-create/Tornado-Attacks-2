class_name Pedestrian
extends CharacterBody3D
## Smart city pedestrian (Agent 7): personality-driven state machine, sidewalk navigation from
## CityLayout, cheap raycast steering, tornado panic (alert / film / flee / shelter / steal a car),
## wind knockdown + physical ragdoll (HumanoidRig), debris damage and death.
##
## Group `npc`, layer LAYER_NPC, mask MASK_CHARACTER. Self-ticking with AI LOD: 15 Hz near / 4 Hz far,
## animation every frame → off beyond 80 m, collision movement only near the focus.
## Spawned/pooled by NPCDirector (`activate()`); also usable stand-alone.

signal despawn_requested(ped: Pedestrian)

enum State {
	WANDER, TALK, SIT, PHONE, ENTER_BUILDING, INSIDE,
	ALERT, FILM, FLEE, SEEK_SHELTER, SHELTERED, SEEK_VEHICLE, IN_VEHICLE,
	STUMBLE, COVER_HEAD, RAGDOLL, GET_UP, DEAD,
}
const STATE_NAMES: Array[StringName] = [
	&"wander", &"talk", &"sit", &"phone", &"enter_building", &"inside",
	&"alert", &"film", &"flee", &"seek_shelter", &"sheltered", &"seek_vehicle", &"in_vehicle",
	&"stumble", &"cover_head", &"ragdoll", &"get_up", &"dead",
]
const RIG_SCENE: PackedScene = preload("res://ai/humanoid/humanoid_rig.tscn")

const ACCEL := 9.0
const TURN_RATE := 7.0
const ARRIVE_DIST := 1.1
const NEAR_DIST := 50.0
const ANIM_LOD_DISTS: Array[float] = [30.0, 55.0, 80.0]
const SHADOW_DIST := 35.0
const LOD_INTERVAL := 0.5
const AI_HZ_NEAR := 15.0
const AI_HZ_FAR := 4.0
const GRAVITY := 9.8
const MAX_HEALTH := 100.0
const SHELTER_SEARCH := 200.0
const VEHICLE_SEARCH := 40.0
const RAY_MASK := GameConst.MASK_STATIC | GameConst.LAYER_PROP | GameConst.LAYER_VEHICLE | GameConst.LAYER_DEBRIS
const SCREAMS_PER_SECOND := 6
const DEBRIS_DAMAGE_PER_IMPULSE := 0.06
const KNOCK_DELAY := 0.35
const IMPACT_DAMAGE_PER_DV := 9.0

## All active pedestrians (partner search / separation / stats).
## (untyped on purpose: a static Array[Pedestrian] keeps the script alive at exit → leak)
static var all: Array = []
static var perf_usec_total: int = 0
static var perf_ticks: int = 0
static var perf_max_usec: int = 0
static var _scream_window_ms: int = 0
static var _scream_count: int = 0
static var _bench_reservations := {}
## Knock-downs by cause (&"wind", &"debris", &"vehicle") — for stats / tests.
static var knock_reasons := {}

# ---- personality (0..1 unless noted)
var bravery: float = 0.5
var curiosity: float = 0.5
var panic_threshold: float = 0.5
var sociability: float = 0.5
var walk_speed: float = 1.4      ## m/s
var run_speed: float = 5.0       ## m/s
var knock_factor: float = 1.0    ## × GameConst.KNOCKDOWN_WIND_SPEED
var reaction_delay: float = 1.0  ## s after the sirens

var health: float = MAX_HEALTH
var state: int = State.WANDER
var state_time: float = 0.0
var rig: HumanoidRig
var seed_value: int = 0

var _rng := RandomNumberGenerator.new()
var _built := false
var _shape: CollisionShape3D
var _ray := PhysicsRayQueryParameters3D.new()
var _car_query := PhysicsShapeQueryParameters3D.new()
var _duration: float = 0.0
var _phase: int = 0
var _target: Vector3 = Vector3.ZERO
var _has_target: bool = false
var _node: Vector3i = SidewalkGraph.NONE
var _prev_node: Vector3i = SidewalkGraph.NONE
var _desired: Vector3 = Vector3.ZERO
var _yaw: float = 0.0
var _face_dir: Vector3 = Vector3.ZERO
var _avoid_side: float = 0.0
var _avoid_timer: float = 0.0
var _stuck_time: float = 0.0
var _progress_pos: Vector3 = Vector3.ZERO
var _ai_accum: float = 0.0
var _ai_interval: float = 1.0 / AI_HZ_NEAR
var _lod_timer: float = 0.0
var _lod: int = 0
var _activity_timer: float = 0.0
var _scream_cd: float = 0.0
var _panicked: bool = false
var _filmed: bool = false
var _sirens_heard: bool = false
var _reaction_timer: float = -1.0
var _threat: Dictionary = {}
var _eff_wind: float = 0.0
var _wind_vec: Vector3 = Vector3.ZERO
var _flee_dir: Vector3 = Vector3.ZERO
var _shelter: ShelterZone = null
var _shelter_hide: Vector3 = Vector3.ZERO
var _vehicle: Node3D = null
var _bench_key: String = ""
var _bench_xf: Transform3D = Transform3D()
var _partner: Pedestrian = null
var _door: Vector3 = Vector3.ZERO
var _calm_time: float = 0.0
var _resume_state: int = State.FLEE
var _died: bool = false
var _activated: bool = false
var _over_wind_time: float = 0.0


func _ready() -> void:
	_ensure_built()
	if not _activated:
		_auto_activate.call_deferred()


## Stand-alone use (placed in a scene without a director): activate with an id-based seed.
func _auto_activate() -> void:
	if not _activated and is_inside_tree():
		activate(int(get_instance_id() % 100000) + 1, global_position)


func _enter_tree() -> void:
	if not all.has(self):
		all.append(self)
	add_to_group(GameConst.GROUP_NPC)


func _exit_tree() -> void:
	all.erase(self)
	release_reservations()


# =====================================================================================
# Public API
# =====================================================================================
## (Re)initialises a pooled pedestrian at `pos` with a look/personality from `seed_in`.
## `panic` = spawn already aware of the storm (e.g. leaving an abandoned car).
func activate(seed_in: int, pos: Vector3, panic: bool = false) -> void:
	_ensure_built()
	_activated = true
	if rig.is_ragdoll():
		rig.stop_ragdoll()
	release_reservations()
	seed_value = seed_in
	_rng.seed = hash(seed_in) & 0x7fffffff
	bravery = _rng.randf()
	curiosity = _rng.randf()
	panic_threshold = _rng.randf_range(0.2, 0.8)
	sociability = _rng.randf()
	walk_speed = _rng.randf_range(1.1, 1.6)
	run_speed = _rng.randf_range(3.8, 6.0) * lerpf(0.9, 1.1, 1.0 - bravery * 0.3)
	knock_factor = _rng.randf_range(0.85, 1.25)
	reaction_delay = _rng.randf_range(0.3, 3.0)
	health = MAX_HEALTH
	_died = false
	_panicked = panic
	_filmed = false
	_sirens_heard = false
	_reaction_timer = -1.0
	_threat = {}
	_flee_dir = Vector3.ZERO
	_face_dir = Vector3.ZERO
	_calm_time = 0.0
	_vehicle = null
	_shelter = null
	_has_target = false
	_node = SidewalkGraph.NONE
	_prev_node = SidewalkGraph.NONE
	_scream_cd = _rng.randf_range(0.0, 2.0)
	_activity_timer = _rng.randf_range(2.0, 6.0)
	_lod_timer = _rng.randf() * LOD_INTERVAL
	_ai_accum = _rng.randf() * _ai_interval
	rig.setup(seed_in)
	rig.auto_freeze_when_settled = true
	global_position = pos
	velocity = Vector3.ZERO
	_desired = Vector3.ZERO
	_yaw = _rng.randf() * TAU
	rig.rotation.y = _yaw
	_set_physical(true)
	visible = true
	set_physics_process(true)
	reset_physics_interpolation()
	_update_lod()
	if panic:
		_sirens_heard = true
		_threat = AIThreat.assess(global_position)
		_decide_panic()
	else:
		_enter(State.WANDER)


func get_state_name() -> StringName:
	return STATE_NAMES[state]


func is_dead() -> bool:
	return state == State.DEAD


func is_in_vehicle() -> bool:
	return state == State.IN_VEHICLE


## Hidden inside a building or a vehicle.
func is_hidden() -> bool:
	return state == State.INSIDE or state == State.IN_VEHICLE


func is_ragdolled() -> bool:
	return rig != null and rig.is_ragdoll()


func is_panicking() -> bool:
	return _panicked


## The director may recycle this pedestrian (never while it sits in a car, alive or dead).
func can_despawn() -> bool:
	return state != State.IN_VEHICLE and not (state == State.DEAD and is_instance_valid(_vehicle))


## The car this pedestrian died in is gone: it may now be recycled.
func release_vehicle() -> void:
	_vehicle = null


## Siren reaction (also detected automatically from Disaster); reacts after the personal delay.
func on_sirens() -> void:
	if _sirens_heard:
		return
	_sirens_heard = true
	_reaction_timer = reaction_delay


## Debris contact (called by Pools). Damage ∝ impulse; strong hits knock over / kill.
func apply_debris_hit(impulse: float, position: Vector3, hit_velocity: Vector3) -> void:
	if state == State.IN_VEHICLE or state == State.INSIDE:
		return
	if state == State.DEAD:
		rig.start_ragdoll(hit_velocity.normalized() * minf(impulse, 900.0), position)
		return
	_damage(impulse * DEBRIS_DAMAGE_PER_IMPULSE)
	if impulse > 120.0 or state == State.DEAD:
		_knockdown(hit_velocity.normalized() * minf(impulse, 900.0), position, &"debris")
	_scream(&"npc_scream", true)


## Crash damage while driving (Vehicle calls this on its driver).
func take_damage(amount: float, _source: StringName = &"") -> void:
	_damage(amount)


## Called by AIDriver when the car is abandoned: reappear next to it, panicking.
func exit_vehicle(spot: Vector3) -> void:
	_vehicle = null
	global_position = spot
	reset_physics_interpolation()
	velocity = Vector3.ZERO
	visible = true
	_set_physical(true)
	set_physics_process(true)
	_sirens_heard = true
	_threat = AIThreat.assess(spot)
	if state == State.DEAD or health <= 0.0:
		_die()
		rig.start_ragdoll(Vector3.ZERO, Vector3.INF)
		return
	_decide_panic(false)


## Frees bench / shelter / vehicle reservations (on despawn, death, state change).
func release_reservations() -> void:
	_release_shelter()
	_release_bench()
	if is_instance_valid(_vehicle) and _vehicle.has_meta(&"ai_reserved_by") and _vehicle.get_meta(&"ai_reserved_by") == self:
		_vehicle.remove_meta(&"ai_reserved_by")
	if state != State.IN_VEHICLE:
		_vehicle = null
	if is_instance_valid(_partner) and _partner._partner == self:
		_partner._partner = null
	_partner = null


# =====================================================================================
# Setup / LOD
# =====================================================================================
func _ensure_built() -> void:
	if _built:
		return
	_built = true
	collision_layer = GameConst.LAYER_NPC
	collision_mask = GameConst.MASK_CHARACTER
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.35
	_shape = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.75
	_shape.shape = cap
	_shape.position = Vector3(0.0, 0.875, 0.0)
	add_child(_shape)
	rig = RIG_SCENE.instantiate() as HumanoidRig
	rig.name = "Rig"
	add_child(rig)
	rig.ragdoll_impact.connect(_on_ragdoll_impact)
	rig.ragdoll_recycled.connect(_on_ragdoll_recycled)
	_ray.collision_mask = RAY_MASK
	_ray.exclude = [get_rid()]
	var sphere := SphereShape3D.new()
	sphere.radius = 3.6
	_car_query.shape = sphere
	_car_query.collision_mask = GameConst.LAYER_VEHICLE
	set_physics_process(false)


func _set_physical(on: bool) -> void:
	collision_layer = GameConst.LAYER_NPC if on else 0
	collision_mask = GameConst.MASK_CHARACTER if on else 0


func _focus_pos() -> Vector3:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	return cam.global_position if cam != null else global_position


func _update_lod() -> void:
	var d := global_position.distance_to(_focus_pos())
	_lod = 0 if d < NEAR_DIST else 1
	_ai_interval = 1.0 / (AI_HZ_NEAR if _lod == 0 else AI_HZ_FAR)
	var al := 3
	for i in ANIM_LOD_DISTS.size():
		if d < ANIM_LOD_DISTS[i]:
			al = i
			break
	rig.set_animation_lod(al)
	rig.set_cast_shadows(d < SHADOW_DIST and bool(Settings.q(&"shadows")))


# =====================================================================================
# Per-frame
# =====================================================================================
func _physics_process(delta: float) -> void:
	_lod_timer -= delta
	if _lod_timer <= 0.0:
		_lod_timer = LOD_INTERVAL
		_update_lod()
	_scream_cd -= delta
	state_time += delta
	if state == State.INSIDE:
		if state_time > _duration:
			_exit_building()
		return
	if state == State.IN_VEHICLE:
		return
	_ai_accum += delta
	if _ai_accum >= _ai_interval:
		var t0 := Time.get_ticks_usec()
		_ai_tick(_ai_accum)
		var us := Time.get_ticks_usec() - t0
		perf_usec_total += us
		perf_ticks += 1
		perf_max_usec = maxi(perf_max_usec, us)
		_ai_accum = 0.0
	if state == State.RAGDOLL or state == State.DEAD:
		if rig.get_ragdoll_mode() == HumanoidRig.RagdollMode.ACTIVE:
			var p := rig.get_ragdoll_position()
			global_position = Vector3(p.x, p.y - 0.9, p.z)
		return
	_move(delta)


func _move(delta: float) -> void:
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var want := _desired
	if _lod == 0 and want.length_squared() > 0.01:
		want += _separation() * 1.5
	hv = hv.move_toward(want, ACCEL * delta)
	velocity.x = hv.x
	velocity.z = hv.z
	var grounded := true
	if _lod == 0 and want == Vector3.ZERO and hv.length_squared() < 0.0025 and is_on_floor():
		# standing still on the floor (talk / phone / shelter / alert): no sweep needed
		velocity = Vector3.ZERO
	elif _lod == 0:
		if is_on_floor():
			velocity.y = -0.5
		else:
			velocity.y -= GRAVITY * delta
		move_and_slide()
		grounded = is_on_floor()
		if is_on_wall() and hv.length() > 0.5:
			_try_step_up(hv.normalized())
	else:
		global_position += hv * delta
		velocity.y = 0.0
	var face := hv if hv.length() > 0.35 else _face_dir
	if face.length_squared() > 0.0025:
		_yaw = lerp_angle(_yaw, atan2(-face.x, -face.z), 1.0 - exp(-TURN_RATE * delta))
		rig.rotation.y = _yaw
	rig.set_locomotion(hv.length(), grounded)


func _try_step_up(dir: Vector3) -> void:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3.UP * 0.45
	_ray.from = from
	_ray.to = from + dir * 0.7
	if space.intersect_ray(_ray).is_empty():
		global_position += Vector3.UP * 0.22 + dir * 0.05


func _separation() -> Vector3:
	var push := Vector3.ZERO
	var p := global_position
	for item in all:
		var o := item as Pedestrian
		if o == null or o == self or o.state == State.INSIDE or o.state == State.IN_VEHICLE:
			continue
		var d := Vector3(p.x - o.global_position.x, 0.0, p.z - o.global_position.z)
		var l2 := d.length_squared()
		if l2 < 0.64 and l2 > 0.0001:
			push += d / sqrt(l2) * (0.8 - sqrt(l2))
	return push


# =====================================================================================
# AI tick
# =====================================================================================
func _ai_tick(dt: float) -> void:
	if state == State.DEAD:
		return
	if not _sirens_heard and (Disaster.sirens_active or Disaster.phase >= GameConst.DisasterPhase.TORNADO_FORMING):
		on_sirens()
	if _sirens_heard:
		_threat = AIThreat.assess(global_position)
	if _reaction_timer > 0.0:
		_reaction_timer -= dt
		if _reaction_timer <= 0.0:
			_react_to_sirens()
	if state == State.RAGDOLL:
		_tick_ragdoll(dt)
		return
	_sample_wind()
	if _check_knockdown(dt):
		return
	if _check_vehicle_hit():
		return
	_brace_against_wind()
	match state:
		State.WANDER:
			_tick_wander(dt)
		State.TALK:
			_tick_talk()
		State.SIT:
			_tick_sit()
		State.PHONE:
			_tick_timed_idle()
		State.ENTER_BUILDING:
			_tick_enter_building()
		State.ALERT:
			_tick_alert()
		State.FILM:
			_tick_film()
		State.FLEE:
			_tick_flee(dt)
		State.SEEK_SHELTER:
			_tick_seek_shelter()
		State.SHELTERED:
			_tick_sheltered(dt)
		State.SEEK_VEHICLE:
			_tick_seek_vehicle()
		State.STUMBLE:
			_tick_stumble()
		State.COVER_HEAD:
			_tick_cover_head()
		State.GET_UP:
			_tick_get_up()


func _enter(s: int) -> void:
	if state == State.TALK and s != State.TALK:
		rig.set_talking(false)
	if state == State.SIT and s != State.SIT:
		_release_bench()
	state = s
	state_time = 0.0
	_phase = 0
	_has_target = false
	_desired = Vector3.ZERO
	_avoid_side = 0.0
	_stuck_time = 0.0
	_progress_pos = global_position
	if s != State.ALERT and s != State.FILM:
		rig.clear_look_target()
	match s:
		State.WANDER:
			rig.set_pose(&"walk")
		State.TALK:
			rig.set_pose(&"idle")
			rig.set_talking(true)
			_duration = _rng.randf_range(6.0, 14.0)
		State.SIT:
			rig.set_pose(&"walk")
			_duration = _rng.randf_range(10.0, 30.0)
		State.PHONE:
			rig.set_pose(&"phone")
			_duration = _rng.randf_range(4.0, 10.0)
		State.ENTER_BUILDING:
			rig.set_pose(&"walk")
		State.ALERT:
			rig.set_pose(&"look_up")
			_duration = _rng.randf_range(1.5, 3.5) + (1.0 - bravery) * 3.0
			_scream(&"npc_shout", false)
		State.FILM:
			rig.set_pose(&"phone")
			_duration = _rng.randf_range(15.0, 40.0)
		State.FLEE, State.SEEK_SHELTER, State.SEEK_VEHICLE:
			rig.set_pose(&"run")
		State.SHELTERED:
			rig.set_pose(&"cower")
		State.STUMBLE:
			rig.set_pose(&"fall")
			_duration = _rng.randf_range(1.0, 1.6)
		State.COVER_HEAD:
			rig.set_pose(&"cower")
			_duration = _rng.randf_range(2.0, 5.0)
		State.GET_UP:
			rig.set_pose(&"crouch")
			_duration = _rng.randf_range(0.9, 1.4)


# ------------------------------------------------------------------ calm behaviour
func _tick_wander(dt: float) -> void:
	if not _has_target:
		_pick_wander_target()
	var d := _flat_dist(_target)
	if d < ARRIVE_DIST:
		_has_target = false
		if _node != SidewalkGraph.NONE:
			var nxt := SidewalkGraph.pick_next(_node, _prev_node, _rng)
			_prev_node = _node
			_node = nxt
			_target = SidewalkGraph.corner_position(_node)
			_has_target = true
		return
	_go_to(_target, walk_speed, true)
	_activity_timer -= dt
	if _activity_timer <= 0.0:
		_activity_timer = _rng.randf_range(3.0, 7.0)
		_roll_activity()


func _pick_wander_target() -> void:
	if _node == SidewalkGraph.NONE:
		_node = SidewalkGraph.nearest_node(global_position)
	if _node != SidewalkGraph.NONE:
		var p := SidewalkGraph.corner_position(_node)
		if _flat_dist(p) < ARRIVE_DIST:
			var nxt := SidewalkGraph.pick_next(_node, _prev_node, _rng)
			_prev_node = _node
			_node = nxt
			p = SidewalkGraph.corner_position(_node)
		_target = p
	else:
		var ang := _rng.randf() * TAU
		_target = global_position + Vector3(cos(ang), 0.0, sin(ang)) * _rng.randf_range(10.0, 30.0)
	_has_target = true


## Calm activities between walks (no fall-through: a failed choice just keeps walking).
func _roll_activity() -> void:
	var r := _rng.randf()
	var p_talk := 0.05 + 0.2 * sociability
	if r < p_talk:
		_try_start_talk()
		return
	r -= p_talk
	if r < 0.2:
		_try_sit()
		return
	r -= 0.2
	if r < 0.1:
		_enter(State.PHONE)
		return
	r -= 0.1
	if r < 0.08:
		_try_enter_building()


func _try_start_talk() -> bool:
	for item in all:
		var o := item as Pedestrian
		if o == null or o == self or o.state != State.WANDER or o._partner != null or o._lod != 0:
			continue
		if o.global_position.distance_squared_to(global_position) < 49.0:
			_partner = o
			o._partner = self
			_enter(State.TALK)
			o._enter(State.TALK)
			o._duration = _duration
			return true
	return false


func _tick_talk() -> void:
	if not is_instance_valid(_partner) or _partner.state != State.TALK or state_time > _duration:
		if is_instance_valid(_partner) and _partner._partner == self:
			_partner._partner = null
		_partner = null
		_enter(State.WANDER)
		return
	_face_dir = _flat_dir(_partner.global_position)
	rig.set_look_target(_partner.rig.get_head_position(), 0.8)
	if _flat_dist(_partner.global_position) > 1.6:
		_go_to(_partner.global_position, walk_speed * 0.7, false)
	else:
		_desired = Vector3.ZERO


func _try_sit() -> bool:
	for f in WorldIndex.get_prop_fields_in_radius(global_position, 15.0):
		if not f.has_method(&"query_radius"):
			continue
		var items: Array = f.call(&"query_radius", global_position, 15.0)
		for it: Dictionary in items:
			if StringName(it.get("id", &"")) != &"bench":
				continue
			var key := "%d:%d" % [f.get_instance_id(), int(it.get("index", 0))]
			var holder: Variant = _bench_reservations.get(key)
			if holder != null and is_instance_valid(holder):
				continue
			_bench_reservations[key] = self
			_bench_key = key
			_bench_xf = it.get("transform", Transform3D())
			_enter(State.SIT)
			return true
	return false


func _release_bench() -> void:
	if _bench_key != "" and _bench_reservations.get(_bench_key) == self:
		_bench_reservations.erase(_bench_key)
	_bench_key = ""


func _tick_sit() -> void:
	var front := _bench_xf.basis.z.normalized()
	front.y = 0.0
	if _phase == 0:
		var approach := _bench_xf.origin + front * 0.7
		if _flat_dist(approach) < 0.45 or state_time > 25.0:
			_phase = 1
			state_time = 0.0
			global_position = _bench_xf.origin + front * 0.12
			reset_physics_interpolation()
			_desired = Vector3.ZERO
			velocity = Vector3.ZERO
			_face_dir = front
			_yaw = atan2(-front.x, -front.z)
			rig.rotation.y = _yaw
			rig.set_pose(&"sit")
		else:
			_go_to(approach, walk_speed, false)
		return
	_desired = Vector3.ZERO
	_face_dir = front
	if state_time > _duration:
		_enter(State.WANDER)


func _tick_timed_idle() -> void:
	_desired = Vector3.ZERO
	if state_time > _duration:
		_enter(State.WANDER)


func _try_enter_building() -> bool:
	var best := Vector3.INF
	var best_d := 30.0
	for b in WorldIndex.get_buildings_in_radius(global_position, 30.0):
		var parts: Variant = b.get("parts")
		if parts is Dictionary and (parts as Dictionary).has("door_transform"):
			var dx: Transform3D = b.global_transform * ((parts as Dictionary)["door_transform"] as Transform3D)
			var p := dx.origin + dx.basis.z.normalized() * 0.6
			var d := _flat_dist(p)
			if d < best_d:
				best_d = d
				best = p
	if best == Vector3.INF:
		for s in WorldIndex.get_shelters_in_radius(global_position, 30.0):
			if s.is_basement:
				continue
			var d2 := _flat_dist(s.entry_point)
			if d2 < best_d:
				best_d = d2
				best = s.entry_point
	if best == Vector3.INF:
		return false
	_door = best
	_enter(State.ENTER_BUILDING)
	return true


func _tick_enter_building() -> void:
	if _flat_dist(_door) < 1.2:
		_enter(State.INSIDE)
		_duration = _rng.randf_range(20.0, 80.0)
		visible = false
		_set_physical(false)
		_desired = Vector3.ZERO
		velocity = Vector3.ZERO
		return
	if state_time > 40.0:
		_enter(State.WANDER)
		return
	_go_to(_door, walk_speed, _flat_dist(_door) > 3.0)


func _exit_building() -> void:
	var storm := Disaster.phase >= GameConst.DisasterPhase.STORM_WARNING and Disaster.phase < GameConst.DisasterPhase.AFTERMATH
	if Disaster.sirens_active or storm:
		state_time = 0.0
		_duration = 10.0
		return
	visible = true
	_set_physical(true)
	global_position = _door
	reset_physics_interpolation()
	_enter(State.WANDER)


# ------------------------------------------------------------------ storm behaviour
func _react_to_sirens() -> void:
	match state:
		State.WANDER, State.TALK, State.SIT, State.PHONE, State.ENTER_BUILDING:
			if is_instance_valid(_partner):
				_partner._partner = null
			_partner = null
			_enter(State.ALERT)
		State.INSIDE:
			_duration = INF


func _tick_alert() -> void:
	_desired = Vector3.ZERO
	var src: Variant = _threat.get("src")
	if src != null:
		var tp: Vector3 = _threat["pos"]
		_face_dir = _flat_dir(tp)
		rig.set_look_target(tp + Vector3(0.0, 120.0, 0.0), 1.0)
	if state_time < _duration:
		return
	if curiosity > 0.55 and float(_threat.get("threat", 0.0)) < panic_threshold * 0.8 and not _filmed:
		_filmed = true
		_enter(State.FILM)
		return
	_decide_panic()


func _tick_film() -> void:
	_desired = Vector3.ZERO
	var src: Variant = _threat.get("src")
	var too_close := false
	if src != null:
		var tp: Vector3 = _threat["pos"]
		_face_dir = _flat_dir(tp)
		rig.set_look_target(tp + Vector3(0.0, 80.0, 0.0), 0.6)
		too_close = float(_threat["dist"]) < float(_threat["core"]) + 130.0
	if too_close or float(_threat.get("threat", 0.0)) > panic_threshold or _eff_wind > GameConst.KNOCKDOWN_WIND_SPEED * knock_factor * 0.8 or state_time > _duration:
		_decide_panic()


## Chooses what to do once panicking: shelter, a car or running away.
func _decide_panic(announce: bool = true) -> void:
	if not _panicked:
		_panicked = true
		Events.npc_panicked.emit(self)
	if announce:
		_scream(&"npc_scream", false)
	var src: Variant = _threat.get("src")
	if src != null and float(_threat["dist"]) < float(_threat["core"]) + 45.0:
		_enter(State.FLEE)
		return
	if _rng.randf() < 0.55 + bravery * 0.35:
		if _try_seek_shelter() or _try_seek_vehicle():
			return
	else:
		if _try_seek_vehicle() or _try_seek_shelter():
			return
	_enter(State.FLEE)


func _flee_vector() -> Vector3:
	var dir := AIThreat.flee_direction(global_position, _threat)
	if dir == Vector3.ZERO:
		if _flee_dir == Vector3.ZERO:
			var ang := _rng.randf() * TAU
			_flee_dir = Vector3(cos(ang), 0.0, sin(ang))
		return _flee_dir
	return dir


func _tick_flee(dt: float) -> void:
	_flee_dir = _flee_vector()
	var dir := _flee_dir
	var headwind := maxf(-_wind_vec.dot(dir), 0.0)
	var slow := clampf(1.0 - maxf(headwind - 10.0, 0.0) / 30.0, 0.4, 1.0)
	_desired = _steer(dir, run_speed * slow, 5.0)
	_stuck_check(dt)
	if _eff_wind > GameConst.STAGGER_WIND_SPEED and _desired.length() > 2.0 and _rng.randf() < 0.05 * (_eff_wind - GameConst.STAGGER_WIND_SPEED) / 10.0:
		_resume_state = State.FLEE
		_enter(State.STUMBLE)
		_scream(&"npc_scream", false)
		return
	if _eff_wind > GameConst.STAGGER_WIND_SPEED * 1.4 and _rng.randf() < 0.3:
		_enter(State.COVER_HEAD)
		return
	if int(state_time / 2.5) != int((state_time - dt) / 2.5):
		var src: Variant = _threat.get("src")
		if src == null or float(_threat["dist"]) > float(_threat["core"]) + 70.0:
			if _try_seek_shelter(120.0):
				return
	if _is_aftermath():
		_calm_down()


func _try_seek_shelter(radius: float = SHELTER_SEARCH) -> bool:
	var tp: Vector3 = _threat.get("pos", Vector3.INF)
	var s := WorldIndex.find_nearest_shelter(global_position, radius, 0.3, tp)
	if s == null:
		return false
	_release_shelter()
	_shelter = s
	s.occupants += 1
	var off := Vector3(_rng.randf_range(-0.32, 0.32) * s.size.x, 0.0, _rng.randf_range(-0.32, 0.32) * s.size.z)
	_shelter_hide = s.hide_point + s.global_basis * off
	_enter(State.SEEK_SHELTER)
	return true


func _release_shelter() -> void:
	if is_instance_valid(_shelter):
		_shelter.occupants = maxi(_shelter.occupants - 1, 0)
	_shelter = null


func _tick_seek_shelter() -> void:
	if not is_instance_valid(_shelter) or _shelter.get_protection() < 0.2:
		_release_shelter()
		_enter(State.FLEE)
		return
	if _phase == 0:
		var entry := _shelter.entry_point
		var d := _flat_dist(entry)
		if d < 1.3:
			if _shelter.is_basement or absf(_shelter_hide.y - global_position.y) > 1.0:
				_teleport_into_shelter()
			else:
				_phase = 1
				state_time = 0.0
			return
		_go_to(entry, run_speed, d > 3.0)
		if state_time > maxf(25.0, d / maxf(run_speed, 1.0) * 3.0):
			_release_shelter()
			_enter(State.FLEE)
		return
	if _flat_dist(_shelter_hide) < 0.6 or state_time > 8.0:
		if state_time > 8.0:
			_teleport_into_shelter()
		else:
			_enter(State.SHELTERED)
		return
	_go_to(_shelter_hide, walk_speed * 1.3, false)


func _teleport_into_shelter() -> void:
	global_position = _shelter_hide + Vector3.UP * 0.05
	reset_physics_interpolation()
	velocity = Vector3.ZERO
	_enter(State.SHELTERED)


func _tick_sheltered(dt: float) -> void:
	_desired = Vector3.ZERO
	if not is_instance_valid(_shelter) or _shelter.get_protection() < 0.2:
		_release_shelter()
		_enter(State.FLEE)
		return
	if _face_dir == Vector3.ZERO:
		_face_dir = Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0))
	if float(_threat.get("threat", 0.0)) < 0.04:
		_calm_time += dt
	else:
		_calm_time = 0.0
	if _is_aftermath() and _calm_time > 6.0:
		var entry := _shelter.entry_point
		var basement := _shelter.is_basement
		_release_shelter()
		if basement:
			global_position = entry
			reset_physics_interpolation()
		_calm_down()


func _try_seek_vehicle() -> bool:
	if not is_inside_tree():
		return false
	var best: Node3D = null
	var best_d := VEHICLE_SEARCH
	for n in get_tree().get_nodes_in_group(GameConst.GROUP_VEHICLE):
		var v := n as Node3D
		if v == null:
			continue
		var d := _flat_dist(v.global_position)
		if d >= best_d:
			continue
		if v.has_method(&"has_driver") and bool(v.call(&"has_driver")):
			continue
		if v.has_method(&"is_drivable") and not bool(v.call(&"is_drivable")):
			continue
		var holder: Variant = v.get_meta(&"ai_reserved_by") if v.has_meta(&"ai_reserved_by") else null
		if holder != null and is_instance_valid(holder) and holder != self:
			continue
		best = v
		best_d = d
	if best == null:
		return false
	_vehicle = best
	best.set_meta(&"ai_reserved_by", self)
	_enter(State.SEEK_VEHICLE)
	return true


func _vehicle_door() -> Vector3:
	if _vehicle.has_method(&"get_interaction_position"):
		var p: Variant = _vehicle.call(&"get_interaction_position", self)
		if p is Vector3:
			return p
	return _vehicle.global_position + _vehicle.global_basis.x * 1.4


func _tick_seek_vehicle() -> void:
	if not is_instance_valid(_vehicle) or (_vehicle.has_method(&"has_driver") and bool(_vehicle.call(&"has_driver"))):
		_vehicle = null
		_decide_panic(false)
		return
	var door := _vehicle_door()
	if _flat_dist(door) < 1.7:
		var ok := bool(_vehicle.call(&"enter", self)) if _vehicle.has_method(&"enter") else false
		if ok:
			_start_driving()
		else:
			_vehicle.remove_meta(&"ai_reserved_by")
			_vehicle = null
			_enter(State.FLEE)
		return
	_go_to(door, run_speed, _flat_dist(door) > 3.5)
	if state_time > 15.0:
		_vehicle.remove_meta(&"ai_reserved_by")
		_vehicle = null
		_enter(State.FLEE)


func _start_driving() -> void:
	var v := _vehicle
	v.remove_meta(&"ai_reserved_by")
	_enter(State.IN_VEHICLE)
	_vehicle = v
	visible = false
	_set_physical(false)
	velocity = Vector3.ZERO
	_desired = Vector3.ZERO
	set_physics_process(false)
	var drv := AIDriver.new()
	v.add_child(drv)
	drv.setup_from_pedestrian(v, self)


func _tick_stumble() -> void:
	_desired = _desired * 0.6
	if state_time > 0.4 and rig.get_pose() == &"fall":
		rig.set_pose(&"crouch")
	if state_time > _duration:
		_enter(_resume_state)


func _tick_cover_head() -> void:
	_desired = Vector3.ZERO
	if state_time > _duration:
		if _eff_wind > GameConst.STAGGER_WIND_SPEED * 1.6:
			state_time = 0.0
			_duration = _rng.randf_range(1.5, 3.0)
			return
		if not _try_seek_shelter(80.0):
			_enter(State.FLEE)


func _tick_get_up() -> void:
	_desired = Vector3.ZERO
	if state_time < _duration:
		return
	if _sirens_heard and not _is_aftermath():
		_decide_panic(false)
	else:
		_calm_down()


func _calm_down() -> void:
	rig.clear_look_target()
	_enter(State.WANDER)


func _is_aftermath() -> bool:
	if Disaster.phase >= GameConst.DisasterPhase.AFTERMATH:
		return true
	return Disaster.phase == GameConst.DisasterPhase.DISSIPATING and float(_threat.get("threat", 0.0)) < 0.05


# ------------------------------------------------------------------ wind / ragdoll / damage
func _sample_wind() -> void:
	var p := global_position + Vector3.UP
	var w := Wind.get_wind(p) * (1.0 - WorldIndex.get_protection_at(p))
	_wind_vec = Vector3(w.x, 0.0, w.z)
	_eff_wind = _wind_vec.length()


## Same rule as the player: knocked over when the wind stays above the threshold for a moment
## (KNOCK_DELAY) or a gust exceeds it by 30 %. Braced poses resist more.
func _check_knockdown(dt: float) -> bool:
	var resist := GameConst.KNOCKDOWN_WIND_SPEED * knock_factor
	var pose := rig.get_pose()
	if pose == &"cower" or pose == &"sit":
		resist *= 1.3
	elif pose == &"crouch":
		resist *= 1.15
	if _eff_wind <= resist:
		_over_wind_time = maxf(_over_wind_time - dt * 2.0, 0.0)
		return false
	_over_wind_time += dt
	if _over_wind_time < KNOCK_DELAY and _eff_wind < resist * 1.3:
		return false
	_over_wind_time = 0.0
	var strength := clampf((_eff_wind - resist) * 0.25 + 2.5, 2.5, 10.0)
	var dir := _wind_vec / maxf(_eff_wind, 0.001)
	_knockdown((dir * strength + Vector3.UP * 1.2) * rig.body.mass, global_position + Vector3.UP * 1.3)
	_scream(&"npc_scream", true)
	return true


## Running through a strong wind: crouched, braced run (lower profile, resists more).
func _brace_against_wind() -> void:
	if state != State.FLEE and state != State.SEEK_SHELTER and state != State.SEEK_VEHICLE:
		return
	var pose := rig.get_pose()
	if _eff_wind > GameConst.STAGGER_WIND_SPEED * 1.25:
		if pose != &"crouch":
			rig.set_pose(&"crouch")
	elif pose == &"crouch" and _eff_wind < GameConst.STAGGER_WIND_SPEED * 1.05:
		rig.set_pose(&"run")


## Car about to hit us (moving vehicle whose box sweeps over our position within ~0.15 s):
## knocked down + damage ∝ closing speed² (a parked or slow car only blocks).
func _check_vehicle_hit() -> bool:
	if not is_inside_tree() or state == State.SIT or state == State.SHELTERED:
		return false
	var space := get_world_3d().direct_space_state
	var me := global_position + Vector3.UP * 0.9
	_car_query.transform = Transform3D(Basis.IDENTITY, me)
	for h in space.intersect_shape(_car_query, 3):
		var car := h["collider"] as RigidBody3D
		if car == null:
			continue
		var cv := car.linear_velocity
		var speed := cv.length()
		if speed < 3.5:
			continue
		var vdir := cv / speed
		var rel := me - car.global_position
		var along := rel.dot(vdir)
		var side := (rel - vdir * along).length()
		var he := Vector3(0.95, 0.75, 2.35)
		var dim: Variant = car.get("dimensions")
		if dim is Vector3:
			he = (dim as Vector3) * 0.5
		var aligned := absf(vdir.dot(car.global_basis.z.normalized())) > 0.7
		var front := he.z if aligned else he.x
		var half_w := he.x if aligned else he.z
		var closing := speed - maxf(velocity.dot(vdir), 0.0)
		var reach := front + 0.35 + closing * (_ai_interval + 0.08)
		if along <= 0.0 or side > half_w + 0.4 or along > reach or closing < 3.5:
			continue
		_damage((closing - 3.0) * (closing - 3.0) * 0.9)
		var push := cv * 0.8 + Vector3.UP * (1.0 + closing * 0.12)
		_knockdown(push * rig.body.mass, me, &"vehicle")
		_scream(&"npc_scream", true)
		return true
	return false


func _knockdown(impulse: Vector3, at: Vector3, reason: StringName = &"wind") -> void:
	if state == State.IN_VEHICLE or state == State.INSIDE:
		return
	knock_reasons[reason] = int(knock_reasons.get(reason, 0)) + 1
	_release_shelter()
	_release_bench()
	if is_instance_valid(_partner):
		_partner._partner = null
	_partner = null
	_set_physical(false)
	rig.start_ragdoll(impulse, at)
	if state != State.DEAD:
		if state != State.RAGDOLL:
			Events.npc_ragdolled.emit(self)
		_enter(State.RAGDOLL)
		_calm_time = 0.0


func _tick_ragdoll(dt: float) -> void:
	if not rig.is_ragdoll():
		_get_up()
		return
	var p := rig.get_ragdoll_position()
	var w := Wind.get_wind(p) * (1.0 - WorldIndex.get_protection_at(p))
	var eff := Vector2(w.x, w.z).length()
	if eff < GameConst.KNOCKDOWN_WIND_SPEED * knock_factor * 0.85 and rig.is_ragdoll_settled():
		_calm_time += dt
	else:
		_calm_time = 0.0
	if _calm_time > 2.0 and health > 0.0:
		_get_up()


func _get_up() -> void:
	var p := rig.get_ragdoll_position()
	var facing := rig.get_ragdoll_facing()
	var ground := _ground_below(p)
	rig.stop_ragdoll()
	global_position = ground
	reset_physics_interpolation()
	velocity = Vector3.ZERO
	_set_physical(true)
	_yaw = atan2(-facing.x, -facing.z)
	rig.rotation.y = _yaw
	_face_dir = facing
	_enter(State.GET_UP)


func _ground_below(p: Vector3) -> Vector3:
	if not is_inside_tree():
		return Vector3(p.x, maxf(p.y - 0.9, GameConst.GROUND_Y), p.z)
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.5, p + Vector3.DOWN * 6.0, GameConst.MASK_STATIC)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return Vector3(p.x, maxf(p.y - 0.9, GameConst.GROUND_Y), p.z)
	return (hit["position"] as Vector3) + Vector3.UP * 0.05


func _damage(amount: float) -> void:
	if state == State.DEAD or amount <= 0.0:
		return
	health -= amount
	if health <= 0.0:
		health = 0.0
		_die()


func _die() -> void:
	if _died:
		return
	_died = true
	release_reservations()
	if state != State.IN_VEHICLE:
		_set_physical(false)
		if not rig.is_ragdoll():
			rig.start_ragdoll(Vector3.ZERO, Vector3.INF)
		state = State.DEAD
		state_time = 0.0
	else:
		state = State.DEAD
	_desired = Vector3.ZERO
	Events.npc_died.emit(self)


func _on_ragdoll_impact(speed_change: float, _pos: Vector3) -> void:
	var dmg := (speed_change - 6.0) * IMPACT_DAMAGE_PER_DV
	if dmg > 0.0:
		_damage(dmg)
		if state != State.DEAD and speed_change > 9.0:
			_scream(&"npc_scream", true)


func _on_ragdoll_recycled() -> void:
	if state == State.DEAD:
		if despawn_requested.get_connections().is_empty():
			queue_free()
		else:
			despawn_requested.emit(self)
	else:
		_get_up()


func _scream(id: StringName, urgent: bool) -> void:
	if _scream_cd > 0.0 and not urgent:
		return
	var now := Time.get_ticks_msec()
	if now - _scream_window_ms > 1000:
		_scream_window_ms = now
		_scream_count = 0
	if _scream_count >= SCREAMS_PER_SECOND:
		return
	_scream_count += 1
	_scream_cd = _rng.randf_range(3.0, 7.0)
	var head := global_position + Vector3.UP * 1.6
	if id == &"npc_scream":
		Events.npc_scream.emit(head)
	if Audio.has_stream(id):
		Audio.play_3d(id, head, -2.0 if id == &"npc_scream" else -5.0, _rng.randf_range(0.85, 1.25), 90.0)


# ------------------------------------------------------------------ steering helpers
func _go_to(target: Vector3, speed: float, avoid: bool) -> void:
	var dir := _flat_dir(target)
	var d := _flat_dist(target)
	var s := speed if d > 2.0 else speed * clampf(d / 2.0, 0.35, 1.0)
	_desired = _steer(dir, s, 3.5 + speed * 0.4) if avoid else dir * s


## Raycast steering: deflects around buildings/props/cars/debris, keeps a side for a while.
func _steer(dir: Vector3, speed: float, look: float) -> Vector3:
	if dir == Vector3.ZERO:
		return Vector3.ZERO
	if _lod > 0 or not is_inside_tree():
		return dir * speed
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3.UP * 0.7
	var dc := _ray_dist(space, from, dir, look)
	if dc >= look:
		_avoid_timer -= _ai_interval
		if _avoid_timer <= 0.0:
			_avoid_side = 0.0
		return dir * speed
	if _avoid_side == 0.0:
		var dl := _ray_dist(space, from, dir.rotated(Vector3.UP, 0.7), look)
		var dr := _ray_dist(space, from, dir.rotated(Vector3.UP, -0.7), look)
		_avoid_side = 1.0 if dl >= dr else -1.0
	_avoid_timer = 0.8
	var nd := dir.rotated(Vector3.UP, 1.0 * _avoid_side)
	if _ray_dist(space, from, nd, look * 0.6) < look * 0.5:
		nd = dir.rotated(Vector3.UP, 1.8 * _avoid_side)
	return nd * speed * (0.6 if dc < 1.2 else 1.0)


func _ray_dist(space: PhysicsDirectSpaceState3D, from: Vector3, dir: Vector3, length: float) -> float:
	_ray.from = from
	_ray.to = from + dir * length
	var hit := space.intersect_ray(_ray)
	if hit.is_empty():
		return length
	return from.distance_to(hit["position"])


func _stuck_check(dt: float) -> void:
	if global_position.distance_squared_to(_progress_pos) > 1.0:
		_progress_pos = global_position
		_stuck_time = 0.0
		return
	_stuck_time += dt
	if _stuck_time > 3.0:
		_stuck_time = 0.0
		_avoid_side = -_avoid_side if _avoid_side != 0.0 else 1.0
		_flee_dir = _flee_dir.rotated(Vector3.UP, _rng.randf_range(-1.2, 1.2))


func _flat_dir(target: Vector3) -> Vector3:
	var d := Vector3(target.x - global_position.x, 0.0, target.z - global_position.z)
	return d.normalized() if d.length_squared() > 0.0001 else Vector3.ZERO


func _flat_dist(target: Vector3) -> float:
	return Vector2(target.x - global_position.x, target.z - global_position.z).length()

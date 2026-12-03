class_name HumanoidRig
extends Node3D
## Procedurally animated humanoid with a physical ragdoll (contract: docs/ARCHITECTURE.md §4).
## Used by pedestrians and AI drivers (Agent 7) and by the Player (Agent 6).
##
## * Origin = ground point between the feet; the character faces −Z.
## * Body = one skinned mesh (HumanoidBody, parts from `Assets.build_humanoid(seed)`), 16 bones.
## * Animation: named poses blended smoothly + procedural layers (walk/run cycle with counter-
##   swinging arms and torso bob, breathing idle, flailing, trembling, gestures, look-at).
## * Ragdoll: RigidBody3D segments (11 on High/Ultra, 10 Medium, 6 Low) + ConeTwist/Hinge/6DOF
##   joints, inheriting the current velocity, pushed by `Aero.apply_wind(Wind.get_wind(...))`.
##   Global budget through RagdollPool; when denied the rig plays an animated knockdown instead
##   (is_ragdoll() is still true, so callers do not need to care).
##
## Contract API:
##   setup(seed), set_locomotion(speed, grounded), set_pose(pose), start_ragdoll(impulse, at),
##   is_ragdoll(), stop_ragdoll(), get_ragdoll_position()
## Extras: seat_at(), set_look_target(), clear_look_target(), set_talking(), set_animation_lod(),
##   set_cast_shadows(), snap_pose(), get_pose(), get_ragdoll_velocity(), get_ragdoll_facing(),
##   get_head_position(), freeze_ragdoll(), is_ragdoll_settled(), get_body_seed(), get_height()
##
## Owner notes: while is_ragdoll(), disable the owner's own collision and keep the owner near
## get_ragdoll_position() (the bodies are top-level, the visible skeleton follows them anyway).
## To get up: move the owner to the ground under get_ragdoll_position(), then stop_ragdoll() —
## the visible pose blends from the ragdoll back into the current animated pose.

signal ragdoll_started
signal ragdoll_stopped
## Hard deceleration of the core while ragdolled (m/s lost in one physics step) — damage hook.
signal ragdoll_impact(speed_change: float, position: Vector3)
## The budget pool (or settling) froze this ragdoll: pose baked, physics freed, still is_ragdoll().
signal ragdoll_frozen
## Too many frozen bodies: the owner should stop_ragdoll() (get up) or despawn this character.
signal ragdoll_recycled

enum RagdollMode { NONE, ACTIVE, FROZEN, FALLBACK }

## Pelvis height above the rig origin in the &"drive" pose (see seat_at()).
const DRIVE_PELVIS_HEIGHT := 0.5
const BLEND_BACK_TIME := 0.6
const SETTLE_FREEZE_TIME := 4.0
const FALLBACK_FALL_TIME := 0.5
const FROZEN_WAKE_INTERVAL := 0.5
const KILL_Y := -60.0
const VISIBILITY_END := 260.0
const LOD_FRAME_SKIP: Array[int] = [1, 2, 4, 0]
const AIR_FALL_DELAY := 0.35

## Budget priority: a ragdoll is never frozen to make room for a lower-priority one.
## The Player's rig should use 10.
@export var ragdoll_priority: int = 0
## Freeze (bake pose, free physics) once the ragdoll rested for SETTLE_FREEZE_TIME seconds.
@export var auto_freeze_when_settled: bool = true
@export var cast_shadows: bool = true

var skeleton: Skeleton3D
var mesh_instance: MeshInstance3D
var body: HumanoidBody

var _seed: int = 0
var _offset: float = 0.0
var _pose_name: StringName = &"idle"
var _eff_pose: StringName = &"idle"
var _target := PackedFloat32Array()
var _cur := PackedFloat32Array()
var _work := PackedFloat32Array()
var _blend_rate: float = 6.0
var _speed: float = 0.0
var _grounded: bool = true
var _air_time: float = 0.0
var _gait_w: float = 0.0
var _run_w: float = 0.0
var _phase: float = 0.0
var _time: float = 0.0
var _talking: bool = false
var _talk_w: float = 0.0
var _look_target: Vector3 = Vector3.INF
var _look_weight: float = 0.0
var _look_w: float = 0.0
var _anim_lod: int = 0
var _frame_counter: int = 0
var _lod_accum: float = 0.0
var _static_done: bool = false

var _local: Array[Transform3D] = []
var _glob: Array[Transform3D] = []
var _blend_from: Array[Transform3D] = []
var _blend_t: float = -1.0

var _mode: int = RagdollMode.NONE
var _rd: HumanoidRagdoll = null
var _ragdoll_age: float = 0.0
var _frozen_pos: Vector3 = Vector3.ZERO
var _frozen_check: float = 0.0
var _fb_time: float = 0.0
var _fb_dir: Vector3 = Vector3.FORWARD
var _fb_velocity: Vector3 = Vector3.ZERO
var _fb_slide: Vector3 = Vector3.ZERO
var _fb_pelvis_world: Vector3 = Vector3.ZERO

var _last_pos: Vector3 = Vector3.ZERO
var _vel_est: Vector3 = Vector3.ZERO


## Humanoid rigs currently in the tree (the shared HumanoidBody cache is dropped at 0).
static var _live_rigs: int = 0

func _ready() -> void:
	_ensure_nodes()
	if body == null:
		setup(int(get_instance_id() % 100000))
	_last_pos = global_position
	set_physics_process(_mode == RagdollMode.ACTIVE or _mode == RagdollMode.FROZEN)


func _enter_tree() -> void:
	_live_rigs += 1


func _exit_tree() -> void:
	_teardown_physics()
	RagdollPool.forget(self)
	if _mode != RagdollMode.NONE:
		_mode = RagdollMode.NONE
		_reset_fallback()
	_live_rigs -= 1
	if _live_rigs <= 0:
		# last humanoid left the tree (scene change / quit): drop the shared mesh cache
		_live_rigs = 0
		HumanoidBody.clear_cache()


# =====================================================================================
# Contract API
# =====================================================================================
## Builds/rebuilds the body for a seed (same seed = same look). Safe to call before add_child.
func setup(seed_value: int) -> void:
	_ensure_nodes()
	if _mode != RagdollMode.NONE:
		_teardown_physics()
		RagdollPool.forget(self)
		_mode = RagdollMode.NONE
		_reset_fallback()
	_seed = seed_value
	body = HumanoidBody.get_for_seed(seed_value)
	for b in HumanoidBody.BONE_COUNT:
		skeleton.set_bone_rest(b, body.rests[b])
	skeleton.reset_bone_poses()
	mesh_instance.mesh = body.mesh
	mesh_instance.skin = body.skin
	_offset = float(absi(seed_value) % 997) * 0.731
	_phase = fmod(_offset, TAU)
	_pose_name = &"idle"
	_speed = 0.0
	_grounded = true
	_air_time = 0.0
	_gait_w = 0.0
	_run_w = 0.0
	_talking = false
	_talk_w = 0.0
	_look_target = Vector3.INF
	_look_w = 0.0
	_blend_t = -1.0
	_refresh_target()
	snap_pose()


## Horizontal speed in m/s and whether the feet touch the ground (drives the gait / fall layer).
func set_locomotion(speed: float, grounded: bool) -> void:
	_speed = maxf(speed, 0.0)
	_grounded = grounded
	if _static_done and (_speed > 0.05 or not grounded):
		_static_done = false


## &"idle", &"walk", &"run", &"sit", &"cower", &"look_up", &"phone", &"drive", &"fall", &"crouch".
func set_pose(pose: StringName) -> void:
	if not HumanoidPose.has_pose(pose):
		push_warning("HumanoidRig.set_pose: unknown pose '%s'" % pose)
		pose = &"idle"
	if pose == _pose_name:
		return
	_pose_name = pose
	_refresh_target()


func get_pose() -> StringName:
	return _pose_name


## Turns the character into a physical ragdoll (or an animated knockdown when the global budget is
## exhausted). `impulse` in N·s (whole body), `at` = world point of application (INF = centre).
func start_ragdoll(impulse: Vector3 = Vector3.ZERO, at: Vector3 = Vector3.INF) -> void:
	if body == null:
		setup(int(get_instance_id() % 100000))
	if _mode == RagdollMode.ACTIVE:
		if _rd != null:
			_rd.apply_impulse(impulse, at)
		return
	if not is_inside_tree():
		return
	var was_ragdoll := _mode != RagdollMode.NONE
	var vel := _estimate_velocity()
	if _mode == RagdollMode.FALLBACK:
		vel = _fb_velocity
	elif _mode == RagdollMode.FROZEN:
		vel = Vector3.ZERO
	if RagdollPool.request(self):
		_build_ragdoll(vel, impulse, at)
	elif _mode == RagdollMode.NONE:
		_start_fallback(impulse, vel)
	if not was_ragdoll:
		_ragdoll_age = 0.0
		ragdoll_started.emit()


func is_ragdoll() -> bool:
	return _mode != RagdollMode.NONE


## Ends the ragdoll; the visible pose blends from the ragdoll into the animated pose.
## Move the owner to the ground under get_ragdoll_position() first (or right after).
func stop_ragdoll() -> void:
	if _mode == RagdollMode.NONE:
		return
	if _mode == RagdollMode.ACTIVE:
		_sync_ragdoll()
	var from := _capture_world()
	_teardown_physics()
	RagdollPool.forget(self)
	_mode = RagdollMode.NONE
	_reset_fallback()
	_refresh_target()
	set_physics_process(false)
	_blend_from = from
	_blend_t = 0.0
	_static_done = false
	_air_time = 0.0
	_grounded = true
	ragdoll_stopped.emit()


## World position of the pelvis (the body's centre) — valid in every mode.
func get_ragdoll_position() -> Vector3:
	match _mode:
		RagdollMode.ACTIVE:
			if _rd != null and _rd.is_valid():
				return _rd.get_core_position()
		RagdollMode.FROZEN:
			return _frozen_pos
		RagdollMode.FALLBACK:
			return _fb_pelvis_world
	if body == null:
		return global_position
	return global_transform * Vector3(0.0, body.pelvis_height, 0.0)


# =====================================================================================
# Extras
# =====================================================================================
func get_ragdoll_velocity() -> Vector3:
	match _mode:
		RagdollMode.ACTIVE:
			return _rd.get_core_velocity() if _rd != null else Vector3.ZERO
		RagdollMode.FALLBACK:
			return _fb_velocity
	return Vector3.ZERO


func get_ragdoll_speed() -> float:
	match _mode:
		RagdollMode.ACTIVE:
			return _rd.speed if _rd != null else 0.0
		RagdollMode.FALLBACK:
			return _fb_velocity.length()
	return 0.0


func get_ragdoll_age() -> float:
	return _ragdoll_age


func get_ragdoll_mode() -> int:
	return _mode


## True once the ragdoll body has come to rest (frozen bodies are always settled).
func is_ragdoll_settled() -> bool:
	match _mode:
		RagdollMode.ACTIVE:
			return _rd != null and _rd.settled_time > 0.6
		RagdollMode.FROZEN:
			return true
		RagdollMode.FALLBACK:
			return _fb_time > FALLBACK_FALL_TIME + 0.4
	return false


## Horizontal direction from pelvis to head while lying (a good facing for getting up).
func get_ragdoll_facing() -> Vector3:
	_fk(_glob)
	var skel := skeleton.global_transform
	var d := skel * _glob[HumanoidBody.Bone.HEAD].origin - skel * _glob[HumanoidBody.Bone.PELVIS].origin
	d.y = 0.0
	if d.length_squared() < 0.0001:
		return -global_transform.basis.z
	return d.normalized()


func get_head_position() -> Vector3:
	if _mode == RagdollMode.ACTIVE and _rd != null and _rd.is_valid():
		return _rd.get_head_position()
	_fk(_glob)
	return skeleton.global_transform * _glob[HumanoidBody.Bone.HEAD].origin


func get_body_seed() -> int:
	return _seed


func get_height() -> float:
	return body.height if body != null else 1.75


## Places the rig for driving. `seat` = Vehicle.get_seat_transform(): origin on the seat cushion
## under the hips, −Z = the vehicle front (humanoid convention). `forward` (optional) overrides the
## look direction (e.g. vehicle.global_basis.z). Switches to &"drive" and snaps the pose.
func seat_at(seat: Transform3D, forward: Vector3 = Vector3.ZERO) -> void:
	var up := seat.basis.y.normalized()
	if up.length_squared() < 0.5:
		up = Vector3.UP
	var fwd := forward if forward.length_squared() > 0.0001 else -seat.basis.z
	fwd = (fwd - up * fwd.dot(up)).normalized()
	if fwd.length_squared() < 0.5:
		fwd = Vector3.FORWARD
	var cushion := 0.15
	if body != null:
		cushion = body.part_aabbs[HumanoidBody.Bone.PELVIS].size.y * 0.8
	global_transform = Transform3D(Basis.looking_at(fwd, up), seat.origin + up * (cushion - DRIVE_PELVIS_HEIGHT))
	set_pose(&"drive")
	snap_pose()


## Makes the head (and a bit of the torso) turn towards a world point. weight 0..1.
func set_look_target(world_pos: Vector3, weight: float = 1.0) -> void:
	_look_target = world_pos
	_look_weight = clampf(weight, 0.0, 1.0)
	_static_done = false


func clear_look_target() -> void:
	_look_target = Vector3.INF
	_look_weight = 0.0


## Conversation gestures (hands + nods) on top of the current pose.
func set_talking(on: bool) -> void:
	_talking = on
	_static_done = false


## 0 = every frame, 1 = every 2nd frame, 2 = every 4th frame, 3 = frozen (no animation).
func set_animation_lod(level: int) -> void:
	level = clampi(level, 0, 3)
	if level != _anim_lod:
		_anim_lod = level
		_static_done = false


func get_animation_lod() -> int:
	return _anim_lod


func set_cast_shadows(on: bool) -> void:
	cast_shadows = on
	if mesh_instance != null:
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Jumps straight to the target pose (no blending) — e.g. right after spawning.
func snap_pose() -> void:
	if _target.size() != HumanoidPose.CH_COUNT:
		_refresh_target()
	_cur = _target.duplicate()
	_static_done = false
	if body != null and skeleton != null:
		_update_animation(0.0)


## Called by RagdollPool (or settling): bake the current ragdoll pose, free the physics bodies.
func freeze_ragdoll() -> void:
	if _mode != RagdollMode.ACTIVE:
		return
	_sync_ragdoll()
	_frozen_pos = _rd.get_core_position() if _rd != null and _rd.is_valid() else get_ragdoll_position()
	_teardown_physics()
	_mode = RagdollMode.FROZEN
	_frozen_check = FROZEN_WAKE_INTERVAL
	set_physics_process(true)
	RagdollPool.add_frozen(self)
	ragdoll_frozen.emit()


## Called by RagdollPool when too many frozen bodies exist.
func recycle_ragdoll() -> void:
	if ragdoll_recycled.get_connections().is_empty():
		stop_ragdoll()
	else:
		ragdoll_recycled.emit()


# =====================================================================================
# Internals — nodes
# =====================================================================================
func _ensure_nodes() -> void:
	if skeleton != null:
		return
	if _local.is_empty():
		_local.resize(HumanoidBody.BONE_COUNT)
		_glob.resize(HumanoidBody.BONE_COUNT)
		_work.resize(HumanoidPose.CH_COUNT)
	skeleton = Skeleton3D.new()
	skeleton.name = "Skeleton"
	for b in HumanoidBody.BONE_COUNT:
		skeleton.add_bone(HumanoidBody.BONE_NAMES[b])
	for b in HumanoidBody.BONE_COUNT:
		if HumanoidBody.PARENTS[b] >= 0:
			skeleton.set_bone_parent(b, HumanoidBody.PARENTS[b])
	add_child(skeleton)
	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Body"
	skeleton.add_child(mesh_instance)
	mesh_instance.skeleton = NodePath("..")
	mesh_instance.visibility_range_end = VISIBILITY_END
	mesh_instance.visibility_range_end_margin = 10.0
	mesh_instance.extra_cull_margin = 1.0
	set_cast_shadows(cast_shadows)


func _refresh_target() -> void:
	var want_fall := _air_time > AIR_FALL_DELAY and HumanoidPose.GAIT_WEIGHTS.has(_pose_name)
	_eff_pose = &"fall" if want_fall else _pose_name
	if _mode == RagdollMode.FALLBACK:
		_eff_pose = &"fall" if _fb_time < FALLBACK_FALL_TIME else &"lying"
	_target = HumanoidPose.get_pose(_eff_pose).duplicate()
	if _eff_pose == &"drive" and body != null:
		_target[HumanoidPose.ROOT_Y] = DRIVE_PELVIS_HEIGHT - body.pelvis_height
	_blend_rate = 11.0 if _eff_pose == &"fall" else 6.0
	_static_done = false


func _estimate_velocity() -> Vector3:
	var n: Node = get_parent()
	for i in 3:
		if n == null:
			break
		if n is CharacterBody3D:
			return (n as CharacterBody3D).velocity
		if n is RigidBody3D:
			return (n as RigidBody3D).linear_velocity
		n = n.get_parent()
	return _vel_est


# =====================================================================================
# Internals — animation
# =====================================================================================
func _process(delta: float) -> void:
	_time += delta
	if delta > 0.0:
		var gp := global_position
		_vel_est = _vel_est.lerp((gp - _last_pos) / delta, 0.3)
		_last_pos = gp
	if body == null:
		return
	match _mode:
		RagdollMode.ACTIVE:
			_ragdoll_age += delta
			_sync_ragdoll()
			return
		RagdollMode.FROZEN:
			_ragdoll_age += delta
			return
		RagdollMode.FALLBACK:
			_ragdoll_age += delta
	_lod_accum += delta
	_frame_counter += 1
	var forced := _blend_t >= 0.0 or _mode == RagdollMode.FALLBACK
	if not forced:
		if _static_done:
			return
		var skip := LOD_FRAME_SKIP[_anim_lod]
		if skip == 0:
			_update_animation(_lod_accum)
			_lod_accum = 0.0
			_static_done = true
			return
		if _frame_counter % skip != 0:
			return
	_update_animation(_lod_accum)
	_lod_accum = 0.0


func _update_animation(dt: float) -> void:
	# airborne → automatic fall pose for locomotion poses
	if _mode == RagdollMode.NONE:
		_air_time = 0.0 if _grounded else _air_time + dt
		var want_fall := _air_time > AIR_FALL_DELAY and HumanoidPose.GAIT_WEIGHTS.has(_pose_name)
		if want_fall != (_eff_pose == &"fall" and _pose_name != &"fall"):
			_refresh_target()
	var k := 1.0 - exp(-_blend_rate * dt) if dt > 0.0 else 0.0
	var converged := true
	for i in HumanoidPose.CH_COUNT:
		var v := lerpf(_cur[i], _target[i], k)
		if absf(v - _target[i]) > 0.002:
			converged = false
		_cur[i] = v
		_work[i] = v
	# gait cycle
	var gw := HumanoidPose.gait_weights(_eff_pose)
	var moving := _grounded and _speed > 0.12 and gw.x > 0.0 and _mode == RagdollMode.NONE
	var gait_target := clampf(_speed / 1.1, 0.0, 1.0) if moving else 0.0
	_gait_w = lerpf(_gait_w, gait_target, 1.0 - exp(-8.0 * dt))
	var run_target := clampf((_speed - 2.3) / 2.2, 0.0, 1.0)
	if _pose_name == &"run" and _speed > 1.0:
		run_target = maxf(run_target, 0.7)
	_run_w = lerpf(_run_w, run_target, 1.0 - exp(-5.0 * dt))
	if _gait_w > 0.001:
		var stride := lerpf(1.35, 2.7, _run_w) * body.scale_factor
		_phase = fmod(_phase + TAU * maxf(_speed, 0.6) / stride * dt, TAU)
		HumanoidPose.add_gait(_work, _phase, _gait_w, _run_w, gw.x, gw.y)
	var lively := _eff_pose == &"idle" or _eff_pose == &"walk" or _eff_pose == &"run" or _eff_pose == &"phone" or _eff_pose == &"look_up" or _eff_pose == &"sit"
	var idle_w := (1.0 - _gait_w) if lively else 0.0
	HumanoidPose.add_idle_life(_work, _time, idle_w, _offset, _eff_pose == &"idle" and _look_w < 0.05 and not _talking)
	if _eff_pose == &"fall":
		HumanoidPose.add_flail(_work, _time, 1.0)
	elif _eff_pose == &"cower":
		HumanoidPose.add_tremble(_work, _time, 1.0)
	elif _eff_pose == &"crouch":
		HumanoidPose.add_tremble(_work, _time, 0.35)
	_talk_w = lerpf(_talk_w, 1.0 if _talking else 0.0, 1.0 - exp(-4.0 * dt))
	HumanoidPose.add_talk(_work, _time, _talk_w, _offset)
	_apply_look(dt)
	if _mode == RagdollMode.FALLBACK:
		_update_fallback(dt)
	_apply_channels(_work)
	if _blend_t >= 0.0:
		_apply_blend_back(dt)
	else:
		_push_locals()
	var procedural := lively or _talking or _look_w > 0.01 or _eff_pose == &"fall" or _eff_pose == &"cower" or _eff_pose == &"crouch" or _gait_w > 0.001
	if converged and not procedural and _blend_t < 0.0 and _mode == RagdollMode.NONE:
		_static_done = true


func _apply_look(dt: float) -> void:
	var want := _look_weight if _look_target != Vector3.INF else 0.0
	_look_w = lerpf(_look_w, want, 1.0 - exp(-5.0 * dt))
	if _look_w < 0.01 or _look_target == Vector3.INF:
		return
	var local := global_transform.affine_inverse() * _look_target
	var head_y := body.height * 0.92
	var yaw := clampf(atan2(-local.x, -local.z), -1.3, 1.3)
	var flat := Vector2(local.x, local.z).length()
	var pitch := clampf(atan2(local.y - head_y, maxf(flat, 0.1)), -0.9, 0.7)
	_work[HumanoidPose.NECK_YAW] += yaw * 0.7 * _look_w
	_work[HumanoidPose.SPINE_YAW] += yaw * 0.3 * _look_w
	_work[HumanoidPose.NECK_PITCH] -= pitch * 0.8 * _look_w


## Pelvis height needed for the lower foot to touch the ground.
func _leg_drop(hip: float, knee: float, roll: float) -> float:
	return -body.hip_offset_y + (body.thigh_length * cos(hip) + body.shin_length * cos(hip - knee)) * cos(roll)


func _apply_channels(c: PackedFloat32Array) -> void:
	var root_y := c[HumanoidPose.ROOT_Y]
	var lock := c[HumanoidPose.GROUND_LOCK]
	if lock > 0.001:
		var need := body.ankle_height + maxf(_leg_drop(c[HumanoidPose.HIP_L_PITCH], c[HumanoidPose.KNEE_L], c[HumanoidPose.HIP_L_ROLL]), _leg_drop(c[HumanoidPose.HIP_R_PITCH], c[HumanoidPose.KNEE_R], c[HumanoidPose.HIP_R_ROLL]))
		root_y += lock * (need - body.pelvis_height)
	var R := Vector3.RIGHT
	var Z := Vector3.BACK
	var U := Vector3.UP
	var rests := body.rests
	var q := Quaternion(U, -0.4 * c[HumanoidPose.SPINE_YAW]) * Quaternion(R, -c[HumanoidPose.ROOT_PITCH]) * Quaternion(Z, c[HumanoidPose.ROOT_ROLL])
	var pelvis := Transform3D(Basis(q), rests[HumanoidBody.Bone.PELVIS].origin + Vector3(0.0, root_y, 0.0))
	if _mode == RagdollMode.FALLBACK:
		pelvis = _fallback_tilt() * pelvis
		_fb_pelvis_world = skeleton.global_transform * pelvis.origin
	_local[HumanoidBody.Bone.PELVIS] = pelvis
	_local[HumanoidBody.Bone.TORSO] = Transform3D(Basis(Quaternion(U, c[HumanoidPose.SPINE_YAW]) * Quaternion(R, -c[HumanoidPose.SPINE_PITCH]) * Quaternion(Z, c[HumanoidPose.SPINE_ROLL])), rests[HumanoidBody.Bone.TORSO].origin)
	_local[HumanoidBody.Bone.HEAD] = Transform3D(Basis(Quaternion(U, c[HumanoidPose.NECK_YAW]) * Quaternion(R, -c[HumanoidPose.NECK_PITCH])), rests[HumanoidBody.Bone.HEAD].origin)
	_local[HumanoidBody.Bone.UPPER_ARM_L] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.SH_L_PITCH]) * Quaternion(Z, -c[HumanoidPose.SH_L_ROLL])), rests[HumanoidBody.Bone.UPPER_ARM_L].origin)
	_local[HumanoidBody.Bone.LOWER_ARM_L] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.EL_L])), rests[HumanoidBody.Bone.LOWER_ARM_L].origin)
	_local[HumanoidBody.Bone.HAND_L] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.WRIST_L])), rests[HumanoidBody.Bone.HAND_L].origin)
	_local[HumanoidBody.Bone.UPPER_ARM_R] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.SH_R_PITCH]) * Quaternion(Z, c[HumanoidPose.SH_R_ROLL])), rests[HumanoidBody.Bone.UPPER_ARM_R].origin)
	_local[HumanoidBody.Bone.LOWER_ARM_R] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.EL_R])), rests[HumanoidBody.Bone.LOWER_ARM_R].origin)
	_local[HumanoidBody.Bone.HAND_R] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.WRIST_R])), rests[HumanoidBody.Bone.HAND_R].origin)
	_local[HumanoidBody.Bone.UPPER_LEG_L] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.HIP_L_PITCH]) * Quaternion(Z, -c[HumanoidPose.HIP_L_ROLL])), rests[HumanoidBody.Bone.UPPER_LEG_L].origin)
	_local[HumanoidBody.Bone.LOWER_LEG_L] = Transform3D(Basis(Quaternion(R, -c[HumanoidPose.KNEE_L])), rests[HumanoidBody.Bone.LOWER_LEG_L].origin)
	_local[HumanoidBody.Bone.FOOT_L] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.ANKLE_L])), rests[HumanoidBody.Bone.FOOT_L].origin)
	_local[HumanoidBody.Bone.UPPER_LEG_R] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.HIP_R_PITCH]) * Quaternion(Z, c[HumanoidPose.HIP_R_ROLL])), rests[HumanoidBody.Bone.UPPER_LEG_R].origin)
	_local[HumanoidBody.Bone.LOWER_LEG_R] = Transform3D(Basis(Quaternion(R, -c[HumanoidPose.KNEE_R])), rests[HumanoidBody.Bone.LOWER_LEG_R].origin)
	_local[HumanoidBody.Bone.FOOT_R] = Transform3D(Basis(Quaternion(R, c[HumanoidPose.ANKLE_R])), rests[HumanoidBody.Bone.FOOT_R].origin)
	var ps := 1.0 if c[HumanoidPose.PHONE] > 0.5 else 0.001
	_local[HumanoidBody.Bone.PHONE] = Transform3D(Basis().scaled(Vector3.ONE * ps), rests[HumanoidBody.Bone.PHONE].origin)


func _push_locals() -> void:
	for b in HumanoidBody.BONE_COUNT:
		skeleton.set_bone_pose(b, _local[b])


## Skeleton-space global transforms from the local poses.
func _fk(out: Array[Transform3D]) -> void:
	for b in HumanoidBody.BONE_COUNT:
		var p := HumanoidBody.PARENTS[b]
		out[b] = _local[b] if p < 0 else out[p] * _local[b]


## World transform of every bone as currently displayed.
func _capture_world() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	out.resize(HumanoidBody.BONE_COUNT)
	_fk(out)
	var skel := skeleton.global_transform
	for b in HumanoidBody.BONE_COUNT:
		out[b] = skel * out[b]
	return out


func _apply_blend_back(dt: float) -> void:
	_blend_t += dt
	var t := clampf(_blend_t / BLEND_BACK_TIME, 0.0, 1.0)
	t = t * t * (3.0 - 2.0 * t)
	_fk(_glob)
	var inv := skeleton.global_transform.affine_inverse()
	var blended: Array[Transform3D] = []
	blended.resize(HumanoidBody.BONE_COUNT)
	for b in HumanoidBody.BONE_COUNT:
		if b == HumanoidBody.Bone.PHONE or _blend_from.size() != HumanoidBody.BONE_COUNT:
			blended[b] = _glob[b]
			continue
		var from := (inv * _blend_from[b]).orthonormalized()
		blended[b] = from.interpolate_with(_glob[b], t)
	for b in HumanoidBody.BONE_COUNT:
		var p := HumanoidBody.PARENTS[b]
		if b == HumanoidBody.Bone.PHONE:
			skeleton.set_bone_pose(b, _local[b])
		elif p < 0:
			skeleton.set_bone_pose(b, blended[b])
		else:
			skeleton.set_bone_pose(b, blended[p].affine_inverse() * blended[b])
	if _blend_t >= BLEND_BACK_TIME:
		_blend_t = -1.0
		_blend_from.clear()


# =====================================================================================
# Internals — ragdoll
# =====================================================================================
func _ragdoll_config() -> int:
	match Settings.preset:
		GameConst.QualityPreset.LOW:
			return HumanoidRagdoll.Config.LOW
		GameConst.QualityPreset.MEDIUM:
			return HumanoidRagdoll.Config.MEDIUM
	return HumanoidRagdoll.Config.FULL


func _build_ragdoll(vel: Vector3, impulse: Vector3, at: Vector3) -> void:
	_blend_t = -1.0
	_blend_from.clear()
	var skel := skeleton.global_transform
	_fk(_glob)
	var cur: Array[Transform3D] = []
	cur.resize(HumanoidBody.BONE_COUNT)
	for b in HumanoidBody.BONE_COUNT:
		cur[b] = skel * _glob[b]
	_reset_fallback()
	_rd = HumanoidRagdoll.new()
	_rd.build(self, body, _ragdoll_config(), skel, cur, vel)
	_rd.apply_impulse(impulse, at)
	_mode = RagdollMode.ACTIVE
	set_physics_process(true)


func _teardown_physics() -> void:
	if _rd != null:
		_rd.destroy()
		_rd = null
	RagdollPool.release(self)


## Writes the segment bodies' transforms into the skeleton (other bones keep their local pose).
func _sync_ragdoll() -> void:
	if _rd == null or not _rd.is_valid():
		return
	var inv := skeleton.get_global_transform_interpolated().affine_inverse()
	for b in HumanoidBody.BONE_COUNT:
		var p := HumanoidBody.PARENTS[b]
		var si := _rd.bone_seg[b]
		if si >= 0 and _rd.root_bones[si] == b:
			var g := inv * _rd.bodies[si].get_global_transform_interpolated()
			_glob[b] = g
			_local[b] = g if p < 0 else _glob[p].affine_inverse() * g
			skeleton.set_bone_pose(b, _local[b])
		else:
			_glob[b] = _local[b] if p < 0 else _glob[p] * _local[b]


func _physics_process(delta: float) -> void:
	match _mode:
		RagdollMode.ACTIVE:
			if _rd == null or not _rd.is_valid():
				return
			var impact := _rd.physics_step(delta)
			if impact > 0.0:
				ragdoll_impact.emit(impact, _rd.get_core_position())
			if _rd.get_core_position().y < KILL_Y:
				freeze_ragdoll()
			elif auto_freeze_when_settled and _rd.settled_time > SETTLE_FREEZE_TIME:
				freeze_ragdoll()
		RagdollMode.FROZEN:
			_frozen_check -= delta
			if _frozen_check <= 0.0:
				_frozen_check = FROZEN_WAKE_INTERVAL
				var w := Wind.get_wind(_frozen_pos).length() * (1.0 - WorldIndex.get_protection_at(_frozen_pos))
				if w > GameConst.KNOCKDOWN_WIND_SPEED * 1.15:
					start_ragdoll(Vector3.ZERO, Vector3.INF)
		_:
			set_physics_process(false)


func _start_fallback(impulse: Vector3, vel: Vector3) -> void:
	_mode = RagdollMode.FALLBACK
	_fb_time = 0.0
	_fb_slide = Vector3.ZERO
	var push := vel + impulse / maxf(body.mass, 1.0)
	_fb_velocity = Vector3(push.x, 0.0, push.z)
	var dir := _fb_velocity
	if dir.length_squared() < 0.04:
		dir = global_transform.basis.z
	dir.y = 0.0
	_fb_dir = dir.normalized() if dir.length_squared() > 0.0001 else Vector3.BACK
	_blend_t = -1.0
	_refresh_target()
	set_physics_process(false)


func _reset_fallback() -> void:
	_fb_time = 0.0
	_fb_velocity = Vector3.ZERO
	_fb_slide = Vector3.ZERO


func _update_fallback(dt: float) -> void:
	var was_falling := _fb_time < FALLBACK_FALL_TIME
	_fb_time += dt
	if was_falling and _fb_time >= FALLBACK_FALL_TIME:
		_refresh_target()
	_fb_slide += _fb_velocity * dt
	_fb_velocity *= exp(-2.5 * dt)


## Rotation of the whole body about the feet towards the fall direction (skeleton space).
func _fallback_tilt() -> Transform3D:
	var t := clampf(_fb_time / FALLBACK_FALL_TIME, 0.0, 1.0)
	var angle := t * t * PI * 0.5
	var inv_basis := skeleton.global_transform.basis.orthonormalized().inverse()
	var d := inv_basis * _fb_dir
	d.y = 0.0
	if d.length_squared() < 0.0001:
		d = Vector3.BACK
	var axis := Vector3.UP.cross(d.normalized()).normalized()
	var slide := inv_basis * _fb_slide
	return Transform3D(Basis(axis, angle), slide + Vector3(0.0, 0.11 * sin(angle), 0.0))

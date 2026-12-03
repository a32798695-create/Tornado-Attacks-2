class_name HumanoidPose
extends RefCounted
## Procedural pose library for HumanoidRig.
##
## A pose is a vector of CH_COUNT "channels" (joint angles in radians, pelvis offsets in metres).
## The rig blends its current channel vector towards the target pose, adds procedural layers
## (gait cycle, breathing, flailing, look-at, gestures) and converts channels into bone rotations.
##
## Angle conventions (character faces −Z, +X = its right):
##   *_PITCH of limbs  > 0 : limb swings forward (arm raise / thigh flexion)
##   *_ROLL  of limbs  > 0 : limb moves outward (abduction)
##   EL_* / KNEE_*     > 0 : flexion (forearm forward / shin backward)
##   SPINE_PITCH       > 0 : lean forward;  NECK_PITCH > 0 : look down (< 0 = look up)
##   GROUND_LOCK 0..1      : 1 = pelvis height is solved so the lower foot touches the ground

enum {
	ROOT_Y, ROOT_PITCH, ROOT_ROLL,
	SPINE_PITCH, SPINE_ROLL, SPINE_YAW,
	NECK_PITCH, NECK_YAW,
	SH_L_PITCH, SH_L_ROLL, EL_L,
	SH_R_PITCH, SH_R_ROLL, EL_R,
	HIP_L_PITCH, HIP_L_ROLL, KNEE_L,
	HIP_R_PITCH, HIP_R_ROLL, KNEE_R,
	ANKLE_L, ANKLE_R, WRIST_L, WRIST_R,
	PHONE, GROUND_LOCK,
	CH_COUNT,
}

## Public poses (HumanoidRig.set_pose contract) + internal &"lying".
const POSES: Array[StringName] = [&"idle", &"walk", &"run", &"sit", &"cower", &"look_up", &"phone", &"drive", &"fall", &"crouch", &"lying", &"limp"]
## Poses in which the gait cycle drives the legs (value = [leg weight, arm swing weight]).
const GAIT_WEIGHTS := {
	&"idle": Vector2(1.0, 1.0), &"walk": Vector2(1.0, 1.0), &"run": Vector2(1.0, 1.0),
	&"crouch": Vector2(0.7, 0.3), &"phone": Vector2(0.9, 0.0), &"look_up": Vector2(0.9, 0.0),
}

static var _table := {}


static func has_pose(pose: StringName) -> bool:
	return POSES.has(pose)


static func get_pose(pose: StringName) -> PackedFloat32Array:
	if _table.is_empty():
		_build_table()
	return _table.get(pose, _table[&"idle"])


static func gait_weights(pose: StringName) -> Vector2:
	return GAIT_WEIGHTS.get(pose, Vector2.ZERO)


static func _make(values: Dictionary) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(CH_COUNT)
	a.fill(0.0)
	for k: int in values:
		a[k] = float(values[k])
	return a


static func _build_table() -> void:
	_table[&"idle"] = _make({SH_L_ROLL: 0.07, SH_R_ROLL: 0.07, EL_L: 0.12, EL_R: 0.12, GROUND_LOCK: 1.0})
	_table[&"walk"] = _make({SPINE_PITCH: 0.05, SH_L_ROLL: 0.07, SH_R_ROLL: 0.07, EL_L: 0.22, EL_R: 0.22, GROUND_LOCK: 1.0})
	_table[&"run"] = _make({SPINE_PITCH: 0.26, NECK_PITCH: -0.16, SH_L_PITCH: 0.15, SH_R_PITCH: 0.15,
		SH_L_ROLL: 0.12, SH_R_ROLL: 0.12, EL_L: 1.35, EL_R: 1.35, GROUND_LOCK: 1.0})
	_table[&"sit"] = _make({ROOT_Y: 0.05, HIP_L_PITCH: 1.45, HIP_R_PITCH: 1.45, KNEE_L: 1.25, KNEE_R: 1.25,
		HIP_L_ROLL: 0.06, HIP_R_ROLL: 0.06, SPINE_PITCH: -0.08, SH_L_PITCH: 0.4, SH_R_PITCH: 0.4,
		SH_L_ROLL: 0.05, SH_R_ROLL: 0.05, EL_L: 0.95, EL_R: 0.95, ANKLE_L: -0.1, ANKLE_R: -0.1, GROUND_LOCK: 1.0})
	_table[&"cower"] = _make({HIP_L_PITCH: 1.95, HIP_R_PITCH: 1.95, KNEE_L: 2.35, KNEE_R: 2.35,
		HIP_L_ROLL: 0.12, HIP_R_ROLL: 0.12, SPINE_PITCH: 0.95, NECK_PITCH: 0.55,
		SH_L_PITCH: 2.75, SH_R_PITCH: 2.75, SH_L_ROLL: -0.3, SH_R_ROLL: -0.3, EL_L: 1.9, EL_R: 1.9,
		ANKLE_L: 0.35, ANKLE_R: 0.35, GROUND_LOCK: 1.0})
	_table[&"crouch"] = _make({HIP_L_PITCH: 1.25, HIP_R_PITCH: 1.25, KNEE_L: 1.7, KNEE_R: 1.7,
		HIP_L_ROLL: 0.1, HIP_R_ROLL: 0.1, SPINE_PITCH: 0.45, NECK_PITCH: -0.25,
		SH_L_PITCH: 0.55, SH_R_PITCH: 0.55, SH_L_ROLL: 0.1, SH_R_ROLL: 0.1, EL_L: 0.7, EL_R: 0.7,
		ANKLE_L: 0.3, ANKLE_R: 0.3, GROUND_LOCK: 1.0})
	_table[&"look_up"] = _make({NECK_PITCH: -0.75, SPINE_PITCH: -0.12, SH_R_PITCH: 2.45, SH_R_ROLL: 0.12,
		EL_R: 0.1, WRIST_R: 0.2, SH_L_PITCH: 0.1, SH_L_ROLL: 0.08, EL_L: 0.35, GROUND_LOCK: 1.0})
	_table[&"phone"] = _make({SH_R_PITCH: 1.6, SH_R_ROLL: -0.3, EL_R: 0.45, WRIST_R: -0.2,
		SH_L_PITCH: 1.35, SH_L_ROLL: -0.45, EL_L: 0.85, NECK_PITCH: -0.05, PHONE: 1.0, GROUND_LOCK: 1.0})
	_table[&"drive"] = _make({HIP_L_PITCH: 1.3, HIP_R_PITCH: 1.3, KNEE_L: 1.05, KNEE_R: 1.05,
		HIP_L_ROLL: 0.08, HIP_R_ROLL: 0.08, SPINE_PITCH: -0.2, NECK_PITCH: 0.12,
		SH_L_PITCH: 1.0, SH_R_PITCH: 1.0, SH_L_ROLL: -0.12, SH_R_ROLL: -0.12, EL_L: 0.75, EL_R: 0.75})
	_table[&"fall"] = _make({SH_L_PITCH: 2.4, SH_R_PITCH: 2.2, SH_L_ROLL: 0.7, SH_R_ROLL: 0.7, EL_L: 0.5, EL_R: 0.5,
		SPINE_PITCH: -0.25, NECK_PITCH: -0.35, HIP_L_PITCH: 0.6, HIP_R_PITCH: -0.2, KNEE_L: 0.9, KNEE_R: 0.4})
	_table[&"lying"] = _make({SH_L_ROLL: 0.5, SH_R_ROLL: 0.4, SH_L_PITCH: 0.2, SH_R_PITCH: 0.15, EL_L: 0.3, EL_R: 0.25,
		HIP_L_ROLL: 0.15, HIP_R_ROLL: 0.1, KNEE_L: 0.2, KNEE_R: 0.1, NECK_PITCH: -0.1})
	# limp: an unconscious / dead body carried by someone else's physics (player tumble body)
	_table[&"limp"] = _make({SH_L_ROLL: 0.65, SH_R_ROLL: 0.55, SH_L_PITCH: 0.35, SH_R_PITCH: 0.1, EL_L: 0.45, EL_R: 0.3,
		HIP_L_ROLL: 0.2, HIP_R_ROLL: 0.12, HIP_L_PITCH: 0.15, KNEE_L: 0.35, KNEE_R: 0.15, NECK_PITCH: 0.25, SPINE_ROLL: 0.1})


## Adds the walk/run cycle. `phase` in radians, `w` overall gait weight, `run` 0..1 walk→run,
## `legs`/`arms` per-pose layer weights.
static func add_gait(ch: PackedFloat32Array, phase: float, w: float, run: float, legs: float, arms: float) -> void:
	if w <= 0.001:
		return
	var sp := sin(phase)
	var cp := cos(phase)
	var lw := w * legs
	var aw := w * arms
	var hip_amp := lerpf(0.42, 0.85, run) * lw
	var knee_amp := lerpf(0.75, 1.55, run) * lw
	ch[HIP_L_PITCH] += hip_amp * sp
	ch[HIP_R_PITCH] -= hip_amp * sp
	ch[KNEE_L] += knee_amp * pow(maxf(cp, 0.0), 1.4) + 0.08 * lw
	ch[KNEE_R] += knee_amp * pow(maxf(-cp, 0.0), 1.4) + 0.08 * lw
	ch[ANKLE_L] += 0.25 * lw * maxf(-sp, 0.0)
	ch[ANKLE_R] += 0.25 * lw * maxf(sp, 0.0)
	var arm_amp := lerpf(0.38, 0.95, run) * aw
	ch[SH_L_PITCH] -= arm_amp * sp
	ch[SH_R_PITCH] += arm_amp * sp
	ch[EL_L] += lerpf(0.25, 0.3, run) * aw * maxf(-sp, 0.0)
	ch[EL_R] += lerpf(0.25, 0.3, run) * aw * maxf(sp, 0.0)
	ch[SPINE_YAW] += lerpf(0.1, 0.2, run) * lw * sp
	ch[ROOT_ROLL] += 0.035 * lw * sp
	ch[NECK_YAW] -= lerpf(0.05, 0.1, run) * lw * sp


## Breathing, weight shift and idle head movement (scaled by `w`).
static func add_idle_life(ch: PackedFloat32Array, t: float, w: float, offset: float, look_around: bool) -> void:
	var br := sin(t * 1.6 + offset)
	ch[SPINE_PITCH] += 0.015 * br
	ch[SH_L_ROLL] += 0.012 * br
	ch[SH_R_ROLL] += 0.012 * br
	if w <= 0.001:
		return
	var sway := sin(t * 0.35 + offset * 2.0) * w
	ch[HIP_L_ROLL] += 0.035 * sway
	ch[HIP_R_ROLL] -= 0.035 * sway
	ch[ROOT_ROLL] += 0.02 * sway
	ch[SPINE_ROLL] -= 0.015 * sway
	if look_around:
		ch[NECK_YAW] += 0.4 * sin(t * 0.23 + offset * 3.0) * w
		ch[NECK_PITCH] += 0.06 * sin(t * 0.31 + offset) * w


## Panicked flailing for the &"fall" pose.
static func add_flail(ch: PackedFloat32Array, t: float, w: float) -> void:
	if w <= 0.001:
		return
	ch[SH_L_PITCH] += 0.7 * sin(t * 8.5) * w
	ch[SH_R_PITCH] += 0.7 * sin(t * 8.5 + 2.0) * w
	ch[EL_L] += 0.4 * absf(sin(t * 7.0)) * w
	ch[EL_R] += 0.4 * absf(sin(t * 7.0 + 1.3)) * w
	ch[HIP_L_PITCH] += 0.5 * sin(t * 6.0) * w
	ch[HIP_R_PITCH] -= 0.5 * sin(t * 6.0) * w
	ch[KNEE_L] += 0.4 * absf(sin(t * 6.0 + 1.0)) * w
	ch[KNEE_R] += 0.4 * absf(sin(t * 6.0 + 2.5)) * w


## Fear tremble (cower / crouch while the storm rages).
static func add_tremble(ch: PackedFloat32Array, t: float, w: float) -> void:
	if w <= 0.001:
		return
	ch[SPINE_ROLL] += 0.02 * sin(t * 31.0) * w
	ch[NECK_YAW] += 0.03 * sin(t * 23.0) * w
	ch[SH_L_PITCH] += 0.02 * sin(t * 27.0) * w


## Conversational hand gestures and nods.
static func add_talk(ch: PackedFloat32Array, t: float, w: float, offset: float) -> void:
	if w <= 0.001:
		return
	var g := 0.5 + 0.5 * sin(t * 2.1 + offset)
	ch[SH_R_PITCH] += 0.45 * g * w
	ch[EL_R] += 0.7 * g * w
	ch[SH_L_PITCH] += 0.2 * (0.5 + 0.5 * sin(t * 1.3 + offset * 2.0)) * w
	ch[EL_L] += 0.35 * (0.5 + 0.5 * sin(t * 1.3 + offset * 2.0)) * w
	ch[NECK_PITCH] += 0.07 * sin(t * 3.3 + offset) * w

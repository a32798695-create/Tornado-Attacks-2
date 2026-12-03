class_name PlayerAvatar
extends Node3D
## Procedurally animated humanoid built from `Assets.build_humanoid()` parts (no skeleton).
##
## Exposes the same duck-typed API as Agent 7's `HumanoidRig`, so the Player can drive either:
##   setup(seed), set_locomotion(speed, grounded), set_pose(pose)
## plus two Player-only extras: set_lean(Vector2) and set_steer(float).
## The Player uses it when res://ai/humanoid/humanoid_rig.tscn is not available.
##
## Conventions: feet at the origin, facing −Z. In the &"drive" / &"sit" poses the PELVIS joint sits
## at the origin instead (so the node can be placed directly at `Vehicle.get_seat_transform()`).

const SMOOTH_RATE := 11.0
const POSES: Array[StringName] = [&"idle", &"walk", &"run", &"sit", &"cower", &"look_up", &"phone", &"drive", &"fall", &"crouch", &"limp", &"lying"]

enum J { HIPS, SPINE, NECK, SH_L, SH_R, EL_L, EL_R, HIP_L, HIP_R, KN_L, KN_R, AN_L, AN_R }
const JOINT_COUNT := 13

var pose: StringName = &"idle"
var height: float = 1.75

var _joints: Array[Node3D] = []
var _cur := PackedVector3Array()
var _tgt := PackedVector3Array()
var _speed := 0.0
var _grounded := true
var _phase := 0.0
var _time := 0.0
var _lean := Vector2.ZERO
var _steer := 0.0
var _scale := 1.0
var _pelvis_height := 0.92
var _hips_y_cur := 0.92
var _built := false
var _noise := FastNoiseLite.new()


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if not _built:
		setup(1)


## Builds the body from the seeded part set. Safe to call again (rebuilds).
func setup(seed_value: int) -> void:
	for c in get_children():
		c.queue_free()
	_joints.clear()
	var data: Dictionary = Assets.build_humanoid(seed_value)
	var parts: Dictionary = data.get("parts", {})
	var joints: Dictionary = data.get("joints", {})
	height = float(data.get("height", 1.75))
	_scale = height / 1.75
	var s := _scale
	var pelvis: Vector3 = joints.get("pelvis", Vector3(0.0, 0.92, 0.0) * s)
	_pelvis_height = pelvis.y
	_hips_y_cur = pelvis.y
	var neck: Vector3 = joints.get("neck", Vector3(0.0, 1.47, 0.0) * s)
	var shoulder_l: Vector3 = joints.get("shoulder_l", Vector3(-0.24, 1.42, 0.0) * s)
	var shoulder_r: Vector3 = joints.get("shoulder_r", Vector3(0.24, 1.42, 0.0) * s)
	var hip_l: Vector3 = joints.get("hip_l", Vector3(-0.1, 0.9, 0.0) * s)
	var hip_r: Vector3 = joints.get("hip_r", Vector3(0.1, 0.9, 0.0) * s)
	var elbow: Vector3 = joints.get("elbow", Vector3(0.0, -0.3, 0.0) * s)
	var knee: Vector3 = joints.get("knee", Vector3(0.0, -0.42, 0.0) * s)
	var wrist: Vector3 = joints.get("wrist", Vector3(0.0, -0.28, 0.0) * s)
	var ankle: Vector3 = joints.get("ankle", Vector3(0.0, -0.42, 0.0) * s)
	_joints.resize(JOINT_COUNT)
	var hips := _add_joint(J.HIPS, self, pelvis)
	_add_part(parts, "pelvis", hips, Vector3(0.0, -0.18 * s, 0.0))
	var spine := _add_joint(J.SPINE, hips, Vector3.ZERO)
	_add_part(parts, "torso", spine, Vector3.ZERO)
	var neck_j := _add_joint(J.NECK, spine, neck - pelvis)
	_add_part(parts, "head", neck_j, Vector3.ZERO)
	var arm_roots: Array[Vector3] = [shoulder_l - pelvis, shoulder_r - pelvis]
	var leg_roots: Array[Vector3] = [hip_l - pelvis, hip_r - pelvis]
	for side in 2:
		var sh := _add_joint(J.SH_L + side, spine, arm_roots[side])
		_add_part(parts, "upper_arm", sh, Vector3.ZERO)
		var el := _add_joint(J.EL_L + side, sh, elbow)
		_add_part(parts, "lower_arm", el, Vector3.ZERO)
		var wr := Node3D.new()
		wr.position = wrist
		el.add_child(wr)
		_add_part(parts, "hand", wr, Vector3.ZERO)
		var hp := _add_joint(J.HIP_L + side, hips, leg_roots[side])
		_add_part(parts, "upper_leg", hp, Vector3.ZERO)
		var kn := _add_joint(J.KN_L + side, hp, knee)
		_add_part(parts, "lower_leg", kn, Vector3.ZERO)
		var an := _add_joint(J.AN_L + side, kn, ankle)
		_add_part(parts, "foot", an, Vector3.ZERO)
	_cur.resize(JOINT_COUNT)
	_tgt.resize(JOINT_COUNT)
	for i in JOINT_COUNT:
		_cur[i] = Vector3.ZERO
		_tgt[i] = Vector3.ZERO
	_noise.seed = seed_value
	_noise.frequency = 0.9
	_built = true


func set_locomotion(speed: float, grounded: bool) -> void:
	_speed = maxf(speed, 0.0)
	_grounded = grounded


func set_pose(new_pose: StringName) -> void:
	if POSES.has(new_pose):
		pose = new_pose


## Lean of the upper body: x = sideways (+ = top moves to the right), y = forward (+ = top moves forward).
func set_lean(lean: Vector2) -> void:
	_lean = lean.limit_length(1.2)


## Steering-wheel angle input for the &"drive" pose (−1 left … +1 right).
func set_steer(steer: float) -> void:
	_steer = clampf(steer, -1.0, 1.0)


func get_head_node() -> Node3D:
	return _joints[J.NECK] if _built else null


func _add_joint(index: int, parent: Node3D, offset: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = offset
	parent.add_child(n)
	_joints[index] = n
	return n


func _add_part(parts: Dictionary, key: String, parent: Node3D, offset: Vector3) -> void:
	var mesh: Mesh = parts.get(key)
	if mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = offset
	parent.add_child(mi)


func _process(delta: float) -> void:
	if not _built or not is_visible_in_tree():
		return
	_time += delta
	var hips_y := _compute_targets(delta)
	var k := 1.0 - exp(-SMOOTH_RATE * delta)
	_hips_y_cur = lerpf(_hips_y_cur, hips_y, k)
	for i in JOINT_COUNT:
		var c: Vector3 = _cur[i].lerp(_tgt[i], k)
		_cur[i] = c
		_joints[i].rotation = c
	var hp := _joints[J.HIPS].position
	hp.y = _hips_y_cur
	_joints[J.HIPS].position = hp


## Fills `_tgt` with joint euler angles for the current pose; returns the hips height.
func _compute_targets(delta: float) -> float:
	for i in JOINT_COUNT:
		_tgt[i] = Vector3.ZERO
	var s := _scale
	var hips_y := _pelvis_height
	var run := clampf((_speed - 2.0) / 5.5, 0.0, 1.0)
	var moving := clampf(_speed / 1.2, 0.0, 1.0)
	var stride := 1.25 + _speed * 0.14
	_phase = fmod(_phase + _speed * delta * TAU / maxf(stride * 2.0, 0.1), TAU)
	var sp := sin(_phase)
	var cp := cos(_phase)
	match pose:
		&"drive", &"sit":
			hips_y = 0.0
			_set_legs(1.5, -1.4, 0.15, 0.0)
			_tgt[J.SPINE] = Vector3(0.12, 0.0, 0.0)
			if pose == &"drive":
				var st := _steer * 0.35
				_tgt[J.SH_L] = Vector3(0.95 - st, 0.0, 0.18)
				_tgt[J.SH_R] = Vector3(0.95 + st, 0.0, -0.18)
				_tgt[J.EL_L] = Vector3(0.6, 0.0, 0.0)
				_tgt[J.EL_R] = Vector3(0.6, 0.0, 0.0)
			else:
				_tgt[J.SH_L] = Vector3(0.35, 0.0, 0.05)
				_tgt[J.SH_R] = Vector3(0.35, 0.0, -0.05)
				_tgt[J.EL_L] = Vector3(0.9, 0.0, 0.0)
				_tgt[J.EL_R] = Vector3(0.9, 0.0, 0.0)
		&"crouch", &"cower":
			hips_y = _pelvis_height - 0.38 * s
			var sw := moving * 0.35
			_tgt[J.HIP_L] = Vector3(1.25 + sp * sw, 0.0, -0.08)
			_tgt[J.HIP_R] = Vector3(1.25 - sp * sw, 0.0, 0.08)
			_tgt[J.KN_L] = Vector3(-2.0 - maxf(cp, 0.0) * sw, 0.0, 0.0)
			_tgt[J.KN_R] = Vector3(-2.0 - maxf(-cp, 0.0) * sw, 0.0, 0.0)
			_tgt[J.AN_L] = Vector3(0.65, 0.0, 0.0)
			_tgt[J.AN_R] = Vector3(0.65, 0.0, 0.0)
			if pose == &"cower":
				_tgt[J.SPINE] = Vector3(-0.75, 0.0, 0.0)
				_tgt[J.NECK] = Vector3(-0.5, 0.0, 0.0)
				_tgt[J.SH_L] = Vector3(2.7, 0.0, 0.25)
				_tgt[J.SH_R] = Vector3(2.7, 0.0, -0.25)
				_tgt[J.EL_L] = Vector3(2.1, 0.0, 0.0)
				_tgt[J.EL_R] = Vector3(2.1, 0.0, 0.0)
			else:
				_tgt[J.SPINE] = Vector3(-0.38, 0.0, 0.0)
				_tgt[J.NECK] = Vector3(0.25, 0.0, 0.0)
				_tgt[J.SH_L] = Vector3(0.45 - sp * sw, 0.0, -0.12)
				_tgt[J.SH_R] = Vector3(0.45 + sp * sw, 0.0, 0.12)
				_tgt[J.EL_L] = Vector3(0.7, 0.0, 0.0)
				_tgt[J.EL_R] = Vector3(0.7, 0.0, 0.0)
		&"fall":
			var t := _time * 3.2
			_tgt[J.SPINE] = Vector3(0.25 + _noise.get_noise_2d(t, 1.0) * 0.3, 0.0, _noise.get_noise_2d(t, 2.0) * 0.3)
			_tgt[J.NECK] = Vector3(0.3, 0.0, 0.0)
			_tgt[J.SH_L] = Vector3(0.6 + _noise.get_noise_2d(t, 3.0) * 1.6, 0.0, -2.1 + _noise.get_noise_2d(t, 4.0) * 0.7)
			_tgt[J.SH_R] = Vector3(0.6 + _noise.get_noise_2d(t, 5.0) * 1.6, 0.0, 2.1 + _noise.get_noise_2d(t, 6.0) * 0.7)
			_tgt[J.EL_L] = Vector3(0.4 + absf(_noise.get_noise_2d(t, 7.0)) * 1.4, 0.0, 0.0)
			_tgt[J.EL_R] = Vector3(0.4 + absf(_noise.get_noise_2d(t, 8.0)) * 1.4, 0.0, 0.0)
			_tgt[J.HIP_L] = Vector3(0.5 + _noise.get_noise_2d(t, 9.0) * 0.9, 0.0, -0.35)
			_tgt[J.HIP_R] = Vector3(0.2 + _noise.get_noise_2d(t, 10.0) * 0.9, 0.0, 0.35)
			_tgt[J.KN_L] = Vector3(-0.6 - absf(_noise.get_noise_2d(t, 11.0)) * 1.2, 0.0, 0.0)
			_tgt[J.KN_R] = Vector3(-0.4 - absf(_noise.get_noise_2d(t, 12.0)) * 1.2, 0.0, 0.0)
		&"limp", &"lying":
			_tgt[J.SPINE] = Vector3(0.1, 0.0, 0.05)
			_tgt[J.NECK] = Vector3(-0.35, 0.3, 0.0)
			_tgt[J.SH_L] = Vector3(0.3, 0.0, -1.3)
			_tgt[J.SH_R] = Vector3(-0.2, 0.0, 1.1)
			_tgt[J.EL_L] = Vector3(0.5, 0.0, 0.0)
			_tgt[J.EL_R] = Vector3(0.2, 0.0, 0.0)
			_set_legs(0.25, -0.4, 0.0, 0.18)
		_:
			hips_y = _locomotion_targets(sp, cp, run, moving)
	# upper-body lean (wind, stagger) on top of any standing pose
	if pose != &"drive" and pose != &"sit" and pose != &"limp" and pose != &"lying":
		var sp_rot: Vector3 = _tgt[J.SPINE]
		sp_rot.x -= _lean.y * 0.45
		sp_rot.z -= _lean.x * 0.45
		_tgt[J.SPINE] = sp_rot
		var hr: Vector3 = _tgt[J.HIPS]
		hr.x -= _lean.y * 0.12
		hr.z -= _lean.x * 0.12
		_tgt[J.HIPS] = hr
	return hips_y


func _locomotion_targets(sp: float, cp: float, run: float, moving: float) -> float:
	var hips_y := _pelvis_height
	if not _grounded and pose != &"look_up" and pose != &"phone":
		_tgt[J.HIP_L] = Vector3(0.55, 0.0, -0.05)
		_tgt[J.HIP_R] = Vector3(0.1, 0.0, 0.05)
		_tgt[J.KN_L] = Vector3(-0.9, 0.0, 0.0)
		_tgt[J.KN_R] = Vector3(-0.35, 0.0, 0.0)
		_tgt[J.SH_L] = Vector3(0.3, 0.0, -0.55)
		_tgt[J.SH_R] = Vector3(0.3, 0.0, 0.55)
		_tgt[J.EL_L] = Vector3(0.5, 0.0, 0.0)
		_tgt[J.EL_R] = Vector3(0.5, 0.0, 0.0)
		_tgt[J.SPINE] = Vector3(-0.1, 0.0, 0.0)
		return hips_y
	var swing := lerpf(0.42, 0.78, run) * moving
	_tgt[J.HIP_L] = Vector3(sp * swing, 0.0, 0.0)
	_tgt[J.HIP_R] = Vector3(-sp * swing, 0.0, 0.0)
	_tgt[J.KN_L] = Vector3(-maxf(cp, 0.0) * swing * (1.5 + run) - 0.05, 0.0, 0.0)
	_tgt[J.KN_R] = Vector3(-maxf(-cp, 0.0) * swing * (1.5 + run) - 0.05, 0.0, 0.0)
	_tgt[J.AN_L] = Vector3(-sp * swing * 0.25, 0.0, 0.0)
	_tgt[J.AN_R] = Vector3(sp * swing * 0.25, 0.0, 0.0)
	var arm := swing * 0.9
	_tgt[J.SH_L] = Vector3(-sp * arm, 0.0, -0.07)
	_tgt[J.SH_R] = Vector3(sp * arm, 0.0, 0.07)
	_tgt[J.EL_L] = Vector3(0.2 + run * 1.0, 0.0, 0.0)
	_tgt[J.EL_R] = Vector3(0.2 + run * 1.0, 0.0, 0.0)
	var breathe := sin(_time * 1.6) * 0.018 * (1.0 - moving)
	_tgt[J.SPINE] = Vector3(-(0.03 + run * 0.2) * moving + breathe, sin(_phase) * 0.08 * moving, 0.0)
	_tgt[J.NECK] = Vector3((0.03 + run * 0.12) * moving, 0.0, 0.0)
	hips_y += (absf(cp) * 0.035 - 0.025) * moving * _scale
	match pose:
		&"look_up":
			_tgt[J.NECK] = Vector3(0.6, 0.0, 0.0)
			_tgt[J.SPINE] = Vector3(0.12, 0.0, 0.0)
		&"phone":
			_tgt[J.SH_R] = Vector3(0.35, 0.0, 0.4)
			_tgt[J.EL_R] = Vector3(2.35, 0.0, 0.0)
			_tgt[J.NECK] = Vector3(-0.15, 0.0, 0.0)
	return hips_y


func _set_legs(hip: float, knee: float, ankle: float, spread: float) -> void:
	_tgt[J.HIP_L] = Vector3(hip, 0.0, -spread)
	_tgt[J.HIP_R] = Vector3(hip, 0.0, spread)
	_tgt[J.KN_L] = Vector3(knee, 0.0, 0.0)
	_tgt[J.KN_R] = Vector3(knee, 0.0, 0.0)
	_tgt[J.AN_L] = Vector3(ankle, 0.0, 0.0)
	_tgt[J.AN_R] = Vector3(ankle, 0.0, 0.0)

class_name HumanoidRagdoll
extends RefCounted
## Physics kit of one HumanoidRig ragdoll: RigidBody3D segments joined by Jolt-compatible joints
## (ConeTwistJoint3D for neck/shoulders/hips, HingeJoint3D for elbows/knees, Generic6DOFJoint3D
## for the spine). Built on demand by the rig (budget via RagdollPool) and destroyed on stop/freeze.
##
## Every segment body's frame equals the global frame of its ROOT bone, so syncing the skeleton is
## a single matrix product per segment. Joints are created while the bodies sit in the REST pose
## (limits are anatomical), then the bodies are teleported into the current animated pose.

enum Config { LOW, MEDIUM, FULL }

const PELVIS := HumanoidBody.Bone.PELVIS
const TORSO := HumanoidBody.Bone.TORSO
const HEAD := HumanoidBody.Bone.HEAD
const UPPER_ARM_L := HumanoidBody.Bone.UPPER_ARM_L
const LOWER_ARM_L := HumanoidBody.Bone.LOWER_ARM_L
const HAND_L := HumanoidBody.Bone.HAND_L
const UPPER_ARM_R := HumanoidBody.Bone.UPPER_ARM_R
const LOWER_ARM_R := HumanoidBody.Bone.LOWER_ARM_R
const HAND_R := HumanoidBody.Bone.HAND_R
const UPPER_LEG_L := HumanoidBody.Bone.UPPER_LEG_L
const LOWER_LEG_L := HumanoidBody.Bone.LOWER_LEG_L
const FOOT_L := HumanoidBody.Bone.FOOT_L
const UPPER_LEG_R := HumanoidBody.Bone.UPPER_LEG_R
const LOWER_LEG_R := HumanoidBody.Bone.LOWER_LEG_R
const FOOT_R := HumanoidBody.Bone.FOOT_R

## 11 bodies (High/Ultra).
const SEGMENTS_FULL := [[PELVIS], [TORSO], [HEAD], [UPPER_ARM_L], [LOWER_ARM_L, HAND_L], [UPPER_ARM_R], [LOWER_ARM_R, HAND_R],
	[UPPER_LEG_L], [LOWER_LEG_L, FOOT_L], [UPPER_LEG_R], [LOWER_LEG_R, FOOT_R]]
## 10 bodies (Medium): pelvis + torso merged.
const SEGMENTS_MEDIUM := [[PELVIS, TORSO], [HEAD], [UPPER_ARM_L], [LOWER_ARM_L, HAND_L], [UPPER_ARM_R], [LOWER_ARM_R, HAND_R],
	[UPPER_LEG_L], [LOWER_LEG_L, FOOT_L], [UPPER_LEG_R], [LOWER_LEG_R, FOOT_R]]
## 6 bodies (Low): trunk, head, whole arms, whole legs.
const SEGMENTS_LOW := [[PELVIS, TORSO], [HEAD], [UPPER_ARM_L, LOWER_ARM_L, HAND_L], [UPPER_ARM_R, LOWER_ARM_R, HAND_R],
	[UPPER_LEG_L, LOWER_LEG_L, FOOT_L], [UPPER_LEG_R, LOWER_LEG_R, FOOT_R]]

const DRAG_CD := 1.1
const IMPACT_DV := 7.5          ## m/s of speed lost in one step that counts as a hard impact
const SETTLE_SPEED := 0.45
const MAX_IMPULSE_SPEED := 14.0 ## a single body never receives more than this Δv from one impulse

var bodies: Array[RigidBody3D] = []
var joints: Array[Joint3D] = []
var root_bones := PackedInt32Array()
## bone -> segment index (-1 = bone simply follows its parent's segment)
var bone_seg := PackedInt32Array()
var areas := PackedFloat32Array()
var pelvis_index: int = 0
var torso_index: int = 0
var head_index: int = 0
var total_mass: float = 75.0
var age: float = 0.0
var settled_time: float = 0.0
var speed: float = 0.0
var _prev_speed := PackedFloat32Array()


static func segments_for(config: int) -> Array:
	match config:
		Config.LOW:
			return SEGMENTS_LOW
		Config.MEDIUM:
			return SEGMENTS_MEDIUM
	return SEGMENTS_FULL


## Creates bodies + joints as children of `rig`. `skel_xf` = skeleton global transform,
## `current_world` = current world transform of every bone, `velocity` = inherited velocity.
func build(rig: Node3D, hb: HumanoidBody, config: int, skel_xf: Transform3D, current_world: Array[Transform3D], velocity: Vector3) -> void:
	var segs := segments_for(config)
	bone_seg.resize(HumanoidBody.BONE_COUNT)
	bone_seg.fill(-1)
	root_bones.resize(segs.size())
	for si in segs.size():
		var bones: Array = segs[si]
		root_bones[si] = bones[0]
		for b: int in bones:
			bone_seg[b] = si
	var basis := skel_xf.basis.orthonormalized()
	var rest_world: Array[Transform3D] = []
	rest_world.resize(HumanoidBody.BONE_COUNT)
	for b in HumanoidBody.BONE_COUNT:
		rest_world[b] = Transform3D(basis, skel_xf * hb.rest_globals[b].origin)
	total_mass = 0.0
	areas.resize(segs.size())
	_prev_speed.resize(segs.size())
	_prev_speed.fill(velocity.length())
	for si in segs.size():
		var bones: Array = segs[si]
		var root: int = bones[0]
		var rb := RigidBody3D.new()
		rb.name = "Ragdoll_%s" % HumanoidBody.BONE_NAMES[root]
		rb.top_level = true
		rb.collision_layer = GameConst.LAYER_RAGDOLL
		rb.collision_mask = GameConst.MASK_RAGDOLL
		rb.linear_damp = 0.05
		rb.angular_damp = 1.5
		rb.continuous_cd = root == PELVIS or root == TORSO
		var seg_mass := 0.0
		var area := 0.0
		var root_inv := hb.rest_globals[root].affine_inverse()
		for b: int in bones:
			seg_mass += hb.get_bone_mass(b)
			var bb: AABB = hb.part_aabbs[b]
			area += maxf(bb.size.x, bb.size.z) * bb.size.y
			var sh := _bone_shape(b, bb)
			if sh == null:
				continue
			var cs := CollisionShape3D.new()
			cs.shape = sh
			cs.position = (root_inv * hb.rest_globals[b]).origin + bb.get_center()
			rb.add_child(cs)
		rb.mass = maxf(seg_mass, 0.5)
		total_mass += rb.mass
		areas[si] = area
		rig.add_child(rb)
		rb.global_transform = rest_world[root]
		bodies.append(rb)
		if root == PELVIS:
			pelvis_index = si
		if bone_seg[TORSO] == si:
			torso_index = si
		if root == HEAD:
			head_index = si
	# joints, created in the rest pose
	for si in segs.size():
		var root: int = root_bones[si]
		var pb: int = HumanoidBody.PARENTS[root]
		while pb >= 0 and bone_seg[pb] < 0:
			pb = HumanoidBody.PARENTS[pb]
		if pb < 0 or bone_seg[pb] == si:
			continue
		var j := _make_joint(root)
		j.name = "Joint_%s" % HumanoidBody.BONE_NAMES[root]
		j.top_level = true
		rig.add_child(j)
		j.global_transform = Transform3D(basis * _joint_basis(root), rest_world[root].origin)
		j.node_a = j.get_path_to(bodies[bone_seg[pb]])
		j.node_b = j.get_path_to(bodies[si])
		joints.append(j)
	# teleport into the current animated pose, inherit velocity
	for si in bodies.size():
		var rb := bodies[si]
		rb.global_transform = current_world[root_bones[si]].orthonormalized()
		rb.linear_velocity = velocity
		rb.angular_velocity = Vector3(randf_range(-1.0, 1.0), randf_range(-0.5, 0.5), randf_range(-1.0, 1.0))
		rb.reset_physics_interpolation()
	age = 0.0
	settled_time = 0.0


func destroy() -> void:
	for j in joints:
		if is_instance_valid(j):
			if j.get_parent() != null:
				j.get_parent().remove_child(j)
			j.queue_free()
	joints.clear()
	for rb in bodies:
		if is_instance_valid(rb):
			if rb.get_parent() != null:
				rb.get_parent().remove_child(rb)
			rb.queue_free()
	bodies.clear()


func is_valid() -> bool:
	return not bodies.is_empty() and is_instance_valid(bodies[pelvis_index])


func get_core_position() -> Vector3:
	return bodies[pelvis_index].global_position if is_valid() else Vector3.ZERO


func get_core_velocity() -> Vector3:
	return bodies[pelvis_index].linear_velocity if is_valid() else Vector3.ZERO


func get_head_position() -> Vector3:
	return bodies[head_index].global_position if is_valid() else Vector3.ZERO


## Splits an impulse: part at the closest body (lever arm → spin), the rest spread by mass.
## Δv per body is clamped for solver stability.
func apply_impulse(impulse: Vector3, at: Vector3) -> void:
	if not is_valid() or impulse.length_squared() < 0.0001:
		return
	var spread := impulse
	if at != Vector3.INF:
		var best := torso_index
		var best_d := INF
		for i in bodies.size():
			var d := bodies[i].global_position.distance_squared_to(at)
			if d < best_d:
				best_d = d
				best = i
		var local := impulse * 0.35
		var cap := bodies[best].mass * MAX_IMPULSE_SPEED
		if local.length() > cap:
			local = local.normalized() * cap
		bodies[best].apply_impulse(local, at - bodies[best].global_position)
		spread = impulse - local
	for rb in bodies:
		var part := spread * (rb.mass / total_mass)
		var cap2 := rb.mass * MAX_IMPULSE_SPEED
		if part.length() > cap2:
			part = part.normalized() * cap2
		rb.apply_central_impulse(part)


## Wind drag on every segment (torso strongly, limbs lightly — by area), impact + settle tracking.
## Returns the largest speed drop of the core bodies this step (0 = no hard impact).
func physics_step(delta: float) -> float:
	if not is_valid():
		return 0.0
	age += delta
	var p := bodies[pelvis_index].global_position
	var w := Wind.get_wind(p) * (1.0 - WorldIndex.get_protection_at(p))
	var impact := 0.0
	var max_speed := 0.0
	for i in bodies.size():
		var rb := bodies[i]
		Aero.apply_wind(rb, w, areas[i], DRAG_CD)
		var sp := rb.linear_velocity.length()
		if i == pelvis_index or i == torso_index or i == head_index:
			var drop := _prev_speed[i] - sp
			if drop > IMPACT_DV:
				impact = maxf(impact, drop)
			max_speed = maxf(max_speed, sp)
		_prev_speed[i] = sp
	speed = max_speed
	if max_speed < SETTLE_SPEED:
		settled_time += delta
	else:
		settled_time = 0.0
	return impact


static func _bone_shape(b: int, bb: AABB) -> Shape3D:
	if bb.size.length_squared() < 0.0001:
		return null
	match b:
		PELVIS, TORSO, FOOT_L, FOOT_R:
			var box := BoxShape3D.new()
			box.size = bb.size * 0.95
			return box
		HEAD:
			var sph := SphereShape3D.new()
			sph.radius = maxf(bb.size.x, maxf(bb.size.y, bb.size.z)) * 0.45
			return sph
		UPPER_ARM_L, UPPER_ARM_R, LOWER_ARM_L, LOWER_ARM_R, UPPER_LEG_L, UPPER_LEG_R, LOWER_LEG_L, LOWER_LEG_R:
			var cap := CapsuleShape3D.new()
			cap.radius = maxf(bb.size.x, bb.size.z) * 0.5
			cap.height = maxf(bb.size.y, cap.radius * 2.0 + 0.02)
			return cap
	return null


static func _make_joint(root: int) -> Joint3D:
	match root:
		TORSO:
			var g := Generic6DOFJoint3D.new()
			g.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -0.6)
			g.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, 0.6)
			g.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -0.5)
			g.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, 0.5)
			g.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -0.4)
			g.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, 0.4)
			return g
		LOWER_ARM_L, LOWER_ARM_R:
			# hinge angle = −(child rotation about +X): elbow flexion is negative
			var h := HingeJoint3D.new()
			h.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
			h.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, -2.5)
			h.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, 0.05)
			return h
		LOWER_LEG_L, LOWER_LEG_R:
			var k := HingeJoint3D.new()
			k.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
			k.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, -0.05)
			k.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, 2.5)
			return k
	var ct := ConeTwistJoint3D.new()
	match root:
		HEAD:
			ct.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, 0.7)
			ct.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, 0.8)
		UPPER_ARM_L, UPPER_ARM_R:
			ct.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, 1.5)
			ct.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, 1.0)
		_:
			ct.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, 1.2)
			ct.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, 0.4)
	return ct


## Joint frame orientation in skeleton space: cone-twist twist axis = joint X, hinge axis = joint Z.
static func _joint_basis(root: int) -> Basis:
	match root:
		HEAD:
			return Basis(Vector3.BACK, PI * 0.5)           # X → +Y (along the neck)
		LOWER_ARM_L, LOWER_ARM_R, LOWER_LEG_L, LOWER_LEG_R:
			return Basis(Vector3.UP, PI * 0.5)             # Z → +X (flexion axis)
		TORSO:
			return Basis()
	return Basis(Vector3.BACK, -PI * 0.5)                  # X → −Y (along hanging limbs)

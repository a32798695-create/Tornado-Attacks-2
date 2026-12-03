class_name HumanoidBody
extends RefCounted
## Skinned single-mesh humanoid assembled from the parts of `Assets.build_humanoid(seed)`.
##
## Every body part becomes a rigidly-weighted piece of ONE ArrayMesh (one surface per material),
## driven by a 16-bone Skeleton3D. That keeps a pedestrian at ~4 draw calls instead of ~16.
## Bodies are cached per seed (shared, immutable) so pooled NPCs re-use meshes.
##
## Skeleton space: feet on the ground at the origin, character faces −Z (Godot forward),
## +X is the character's right. All bone rests are pure translations (identity rotation).

enum Bone {
	PELVIS, TORSO, HEAD,
	UPPER_ARM_L, LOWER_ARM_L, HAND_L,
	UPPER_ARM_R, LOWER_ARM_R, HAND_R,
	UPPER_LEG_L, LOWER_LEG_L, FOOT_L,
	UPPER_LEG_R, LOWER_LEG_R, FOOT_R,
	PHONE,
}
const BONE_COUNT := 16
const BONE_NAMES: Array[String] = [
	"pelvis", "torso", "head",
	"upper_arm_l", "lower_arm_l", "hand_l",
	"upper_arm_r", "lower_arm_r", "hand_r",
	"upper_leg_l", "lower_leg_l", "foot_l",
	"upper_leg_r", "lower_leg_r", "foot_r",
	"phone",
]
## Parent bone of every bone (-1 = root).
const PARENTS: Array[int] = [-1, 0, 1, 1, 3, 4, 1, 6, 7, 0, 9, 10, 0, 12, 13, 8]
## Assets.build_humanoid part id per bone ("" = generated here).
const PART_IDS: Array[String] = [
	"pelvis", "torso", "head",
	"upper_arm", "lower_arm", "hand",
	"upper_arm", "lower_arm", "hand",
	"upper_leg", "lower_leg", "foot",
	"upper_leg", "lower_leg", "foot",
	"",
]
## Fraction of the total body mass per bone (sums to ~1).
const MASS_FRACTION: Array[float] = [0.14, 0.33, 0.07, 0.03, 0.022, 0.006, 0.03, 0.022, 0.006, 0.105, 0.05, 0.015, 0.105, 0.05, 0.015, 0.0]
const BASE_MASS := 75.0
const CACHE_MAX := 64

static var _cache := {}                 # int seed -> HumanoidBody
static var _cache_order: Array[int] = []
static var _phone_mesh: ArrayMesh = null

var seed_value: int = 0
var mesh: ArrayMesh
var skin: Skin
## Local rest transform per bone (relative to the parent bone).
var rests: Array[Transform3D] = []
## Skeleton-space rest transform per bone.
var rest_globals: Array[Transform3D] = []
## Bone-frame bounding box of the geometry bound to each bone (empty AABB for the phone).
var part_aabbs: Array[AABB] = []
var height: float = 1.75
var scale_factor: float = 1.0
var mass: float = BASE_MASS
var pelvis_height: float = 0.92
var ankle_height: float = 0.06
var hip_offset_y: float = -0.02
var thigh_length: float = 0.42
var shin_length: float = 0.42


## Shared, cached body for a seed (built on first use).
static func get_for_seed(seed_in: int) -> HumanoidBody:
	if _cache.has(seed_in):
		return _cache[seed_in]
	var b := HumanoidBody.new()
	b._build(seed_in)
	_cache[seed_in] = b
	_cache_order.append(seed_in)
	if _cache_order.size() > CACHE_MAX:
		_cache.erase(_cache_order.pop_front())
	return b


static func clear_cache() -> void:
	_cache.clear()
	_cache_order.clear()
	_phone_mesh = null


func get_bone_mass(bone: int) -> float:
	return mass * MASS_FRACTION[bone]


func _build(seed_in: int) -> void:
	seed_value = seed_in
	var h: Dictionary = Assets.build_humanoid(seed_in)
	var parts: Dictionary = h.get("parts", {})
	var j: Dictionary = h.get("joints", {})
	height = float(h.get("height", 1.75))
	scale_factor = height / 1.75
	mass = BASE_MASS * pow(scale_factor, 3.0)
	var s := scale_factor
	var pelvis: Vector3 = j.get("pelvis", Vector3(0, 0.92, 0) * s)
	var neck: Vector3 = j.get("neck", Vector3(0, 1.47, 0) * s)
	var sh_l: Vector3 = j.get("shoulder_l", Vector3(-0.24, 1.42, 0) * s)
	var sh_r: Vector3 = j.get("shoulder_r", Vector3(0.24, 1.42, 0) * s)
	var hip_l: Vector3 = j.get("hip_l", Vector3(-0.1, 0.9, 0) * s)
	var hip_r: Vector3 = j.get("hip_r", Vector3(0.1, 0.9, 0) * s)
	var elbow: Vector3 = j.get("elbow", Vector3(0, -0.3, 0) * s)
	var knee: Vector3 = j.get("knee", Vector3(0, -0.42, 0) * s)
	var wrist: Vector3 = j.get("wrist", Vector3(0, -0.28, 0) * s)
	var ankle: Vector3 = j.get("ankle", Vector3(0, -0.42, 0) * s)
	var offsets: Array[Vector3] = [
		pelvis, Vector3.ZERO, neck - pelvis,
		sh_l - pelvis, elbow, wrist,
		sh_r - pelvis, elbow, wrist,
		hip_l - pelvis, knee, ankle,
		hip_r - pelvis, knee, ankle,
		Vector3(0.0, -0.075, -0.04) * s,
	]
	rests.resize(BONE_COUNT)
	rest_globals.resize(BONE_COUNT)
	for b in BONE_COUNT:
		rests[b] = Transform3D(Basis(), offsets[b])
		rest_globals[b] = rests[b] if PARENTS[b] < 0 else rest_globals[PARENTS[b]] * rests[b]
	pelvis_height = pelvis.y
	hip_offset_y = hip_l.y - pelvis.y
	thigh_length = absf(knee.y)
	shin_length = absf(ankle.y)
	ankle_height = maxf(rest_globals[Bone.FOOT_L].origin.y, 0.0)
	_build_mesh(parts, s)


## Placement of a part mesh inside its bone frame.
func _part_placement(bone: int, part_mesh: Mesh) -> Transform3D:
	var aabb := part_mesh.get_aabb()
	match bone:
		Bone.PELVIS:
			# the pelvis block hangs below the pelvis joint (torso starts at the joint)
			return Transform3D(Basis(), Vector3(0.0, -aabb.end.y, 0.0))
		Bone.TORSO, Bone.HEAD:
			return Transform3D(Basis(), Vector3(0.0, -aabb.position.y, 0.0))
	return Transform3D()


func _build_mesh(parts: Dictionary, s: float) -> void:
	# material instance id -> accumulator
	var buckets := {}
	var order: Array[int] = []
	part_aabbs.resize(BONE_COUNT)
	for b in BONE_COUNT:
		var part_mesh: Mesh = _get_phone_mesh(s) if PART_IDS[b] == "" else parts.get(PART_IDS[b]) as Mesh
		if part_mesh == null:
			part_aabbs[b] = AABB()
			continue
		var place := _part_placement(b, part_mesh)
		part_aabbs[b] = place * part_mesh.get_aabb()
		var to_skel := rest_globals[b] * place
		for si in part_mesh.get_surface_count():
			if part_mesh is ArrayMesh and (part_mesh as ArrayMesh).surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var mat := part_mesh.surface_get_material(si)
			var key: int = mat.get_instance_id() if mat != null else 0
			if not buckets.has(key):
				buckets[key] = _new_bucket(mat)
				order.append(key)
			_append_surface(buckets[key], part_mesh.surface_get_arrays(si), to_skel, b)
	mesh = ArrayMesh.new()
	for key in order:
		var bk: Dictionary = buckets[key]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = bk["v"]
		arrays[Mesh.ARRAY_NORMAL] = bk["n"]
		arrays[Mesh.ARRAY_TANGENT] = bk["t"]
		arrays[Mesh.ARRAY_TEX_UV] = bk["uv"]
		if bk["has_color"]:
			arrays[Mesh.ARRAY_COLOR] = bk["c"]
		arrays[Mesh.ARRAY_BONES] = bk["bones"]
		arrays[Mesh.ARRAY_WEIGHTS] = bk["w"]
		arrays[Mesh.ARRAY_INDEX] = bk["i"]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var m: Material = bk["mat"]
		if m != null:
			mesh.surface_set_material(mesh.get_surface_count() - 1, m)
	skin = Skin.new()
	for b in BONE_COUNT:
		skin.add_bind(b, rest_globals[b].affine_inverse())


func _new_bucket(mat: Material) -> Dictionary:
	return {
		"mat": mat, "v": PackedVector3Array(), "n": PackedVector3Array(), "t": PackedFloat32Array(),
		"uv": PackedVector2Array(), "c": PackedColorArray(), "has_color": false,
		"bones": PackedInt32Array(), "w": PackedFloat32Array(), "i": PackedInt32Array(),
	}


func _append_surface(bk: Dictionary, arrays: Array, xf: Transform3D, bone: int) -> void:
	var src_v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var count := src_v.size()
	if count == 0:
		return
	var src_n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var src_t: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
	var src_uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var src_c: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
	var v: PackedVector3Array = bk["v"]
	var n: PackedVector3Array = bk["n"]
	var t: PackedFloat32Array = bk["t"]
	var uv: PackedVector2Array = bk["uv"]
	var c: PackedColorArray = bk["c"]
	var bones: PackedInt32Array = bk["bones"]
	var w: PackedFloat32Array = bk["w"]
	var idx: PackedInt32Array = bk["i"]
	var base := v.size()
	if src_c.size() == count and not bk["has_color"]:
		# first coloured surface: back-fill earlier vertices with white
		bk["has_color"] = true
		c.resize(base)
		c.fill(Color.WHITE)
	var basis := xf.basis
	for k in count:
		v.append(xf * src_v[k])
		n.append((basis * src_n[k]).normalized() if src_n.size() == count else Vector3.UP)
		if src_t.size() == count * 4:
			var tv := (basis * Vector3(src_t[k * 4], src_t[k * 4 + 1], src_t[k * 4 + 2])).normalized()
			t.append_array([tv.x, tv.y, tv.z, src_t[k * 4 + 3]])
		else:
			t.append_array([1.0, 0.0, 0.0, 1.0])
		uv.append(src_uv[k] if src_uv.size() == count else Vector2.ZERO)
		if bk["has_color"]:
			c.append(src_c[k] if src_c.size() == count else Color.WHITE)
		bones.append_array([bone, 0, 0, 0])
		w.append_array([1.0, 0.0, 0.0, 0.0])
	var src_i = arrays[Mesh.ARRAY_INDEX]
	if typeof(src_i) != TYPE_PACKED_INT32_ARRAY or src_i.size() == 0:
		for k in count:
			idx.append(base + k)
	else:
		for k: int in src_i:
			idx.append(base + k)
	bk["v"] = v
	bk["n"] = n
	bk["t"] = t
	bk["uv"] = uv
	bk["c"] = c
	bk["bones"] = bones
	bk["w"] = w
	bk["i"] = idx


## Small dark smartphone held in the right hand (only visible in the &"phone" pose).
static func _get_phone_mesh(s: float) -> ArrayMesh:
	if _phone_mesh == null:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		Assets.add_box(st, Transform3D(), Vector3(0.075, 0.15, 0.012))
		st.generate_tangents()
		_phone_mesh = st.commit()
		_phone_mesh.surface_set_material(0, Assets.get_material(&"rubber"))
	if is_equal_approx(s, 1.0):
		return _phone_mesh
	var st2 := SurfaceTool.new()
	st2.append_from(_phone_mesh, 0, Transform3D(Basis().scaled(Vector3.ONE * s), Vector3.ZERO))
	var m := st2.commit()
	m.surface_set_material(0, _phone_mesh.surface_get_material(0))
	return m

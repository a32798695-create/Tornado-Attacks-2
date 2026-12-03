class_name HumanoidBuilder
extends PropKit
## Procedural people (Agent 3) for Assets.build_humanoid(seed). Same parts / joints / pivots as the
## contract: feet at origin, facing −Z; pelvis spans y 0..0.18·s (hangs below the pelvis joint),
## torso and head start at their joint (y = 0), limbs hang down from their joint (pivot at top).
## Variety: 6 skin tones, 7 hair styles × 7 colours, T-shirt / long sleeves / jacket / hoodie /
## tank top, jeans / trousers / shorts / skirt, 5 shoe types, beards, glasses, caps.
## Everything is vertex coloured on shared vc_* materials (one material set for every person).

const SKIN: Array[Color] = [Color(0.96, 0.8, 0.69), Color(0.89, 0.69, 0.55), Color(0.78, 0.57, 0.42), Color(0.62, 0.42, 0.3), Color(0.45, 0.3, 0.2), Color(0.33, 0.22, 0.15)]
const HAIR: Array[Color] = [Color(0.05, 0.04, 0.04), Color(0.16, 0.1, 0.06), Color(0.3, 0.19, 0.1), Color(0.75, 0.6, 0.35), Color(0.55, 0.25, 0.1), Color(0.62, 0.62, 0.6), Color(0.9, 0.88, 0.85)]
const TOPS: Array[Color] = [Color(0.85, 0.15, 0.12), Color(0.15, 0.3, 0.6), Color(0.95, 0.95, 0.93), Color(0.12, 0.12, 0.13), Color(0.2, 0.5, 0.3),
	Color(0.95, 0.75, 0.2), Color(0.5, 0.3, 0.55), Color(0.55, 0.55, 0.57), Color(0.9, 0.5, 0.6), Color(0.3, 0.55, 0.75)]
const BOTTOMS: Array[Color] = [Color(0.17, 0.25, 0.42), Color(0.12, 0.16, 0.28), Color(0.1, 0.1, 0.11), Color(0.35, 0.35, 0.37), Color(0.62, 0.55, 0.4), Color(0.3, 0.22, 0.15)]

var s := 1.0
var height := 1.75
var skin := Color.WHITE
var top := Color.WHITE
var inner := Color.WHITE
var bottom := Color.WHITE
var hair := Color.BLACK
var shoe := Color.WHITE
var sole := Color.WHITE
var top_style := 0       # 0 tee, 1 long sleeves, 2 jacket, 3 hoodie, 4 tank top
var bottom_style := 0    # 0 jeans/trousers, 1 shorts, 2 skirt
var hair_style := 0      # 0 short, 1 buzz, 2 long, 3 ponytail, 4 bun, 5 bald, 6 cap
var cap_col := Color.WHITE
var beard := false
var glasses := false
var fem := false
var shoulder := 1.0


func generate(seed_value: int, mats: Dictionary) -> Dictionary:
	setup(0, 0, seed_value, false)
	height = rng.randf_range(1.6, 1.9)
	s = height / 1.75
	fem = rng.randf() < 0.5
	shoulder = rng.randf_range(0.9, 0.97) if fem else rng.randf_range(1.0, 1.1)
	skin = SKIN[rng.randi() % SKIN.size()]
	hair = HAIR[rng.randi() % (5 if rng.randf() < 0.85 else HAIR.size())]
	top = TOPS[rng.randi() % TOPS.size()]
	inner = TOPS[rng.randi() % TOPS.size()]
	bottom = BOTTOMS[rng.randi() % BOTTOMS.size()]
	top_style = rng.randi() % 5
	bottom_style = 0 if rng.randf() < 0.65 else (1 if not fem or rng.randf() < 0.5 else 2)
	hair_style = [2, 3, 4, 0, 6][rng.randi() % 5] if fem else [0, 0, 1, 5, 6, 2][rng.randi() % 6]
	cap_col = TOPS[rng.randi() % TOPS.size()]
	beard = not fem and rng.randf() < 0.3
	glasses = rng.randf() < 0.2
	var shoes: Array[Color] = [Color(0.95, 0.95, 0.95), Color(0.08, 0.08, 0.08), Color(0.35, 0.2, 0.1), Color(0.8, 0.15, 0.12), Color(0.2, 0.3, 0.55)]
	shoe = shoes[rng.randi() % shoes.size()]
	sole = Color(0.92, 0.92, 0.9) if shoe.get_luminance() < 0.6 and rng.randf() < 0.5 else Color(0.06, 0.06, 0.06)
	var parts := {
		"head": _part(_head, mats), "torso": _part(_torso, mats), "pelvis": _part(_pelvis, mats),
		"upper_arm": _part(_upper_arm, mats), "lower_arm": _part(_lower_arm, mats), "hand": _part(_hand, mats),
		"upper_leg": _part(_upper_leg, mats), "lower_leg": _part(_lower_leg, mats), "foot": _part(_foot, mats),
	}
	return {
		"parts": parts,
		"joints": {
			"pelvis": Vector3(0, 0.92, 0) * s, "neck": Vector3(0, 1.47, 0) * s,
			"shoulder_l": Vector3(-0.24 * shoulder, 1.42, 0) * s, "shoulder_r": Vector3(0.24 * shoulder, 1.42, 0) * s,
			"hip_l": Vector3(-0.1, 0.9, 0) * s, "hip_r": Vector3(0.1, 0.9, 0) * s,
			"elbow": Vector3(0, -0.3, 0) * s, "knee": Vector3(0, -0.42, 0) * s,
			"wrist": Vector3(0, -0.28, 0) * s, "ankle": Vector3(0, -0.42, 0) * s,
		},
		"height": height,
		"materials": {"skin": mats.get(&"vc_skin"), "shirt": mats.get(&"vc_cloth"), "pants": mats.get(&"vc_cloth"), "hair": mats.get(&"vc_hair")},
		"colors": {"skin": skin, "shirt": top, "pants": bottom, "hair": hair, "shoes": shoe},
		"style": {"top": top_style, "bottom": bottom_style, "hair": hair_style, "beard": beard, "glasses": glasses, "female": fem},
	}


func _part(fn: Callable, mats: Dictionary) -> ArrayMesh:
	b = MeshBuilder.new()
	fn.call()
	return b.commit(mats)


## Elliptic ring (12 points) at height y for lofted body parts.
func _ell(y: float, rx: float, rz: float, z_off: float = 0.0) -> PackedVector3Array:
	var r := PackedVector3Array()
	for k in 12:
		var a := TAU * float(k) / 12.0
		r.append(Vector3(cos(a) * rx, y, sin(a) * rz + z_off) * s)
	return r


func _sleeve_short() -> bool:
	return top_style == 0 or top_style == 4


func _limb(len_m: float, r0: float, r1: float, col: Color, key: StringName, joint_ball: bool) -> void:
	c(key, col)
	if joint_ball:
		b.ellipsoid(Vector3.ZERO, Vector3(r0, r0, r0) * s, 10, 6)
	b.cylinder(Vector3.ZERO, Vector3(0.0, -len_m * s, 0.0), r0 * s, r1 * s, 10, false, true)


# ------------------------------------------------------------------------------ parts
func _head() -> void:
	c(&"vc_skin", skin)
	b.cylinder(Vector3.ZERO, Vector3(0.0, 0.075 * s, 0.005 * s), 0.048 * s, 0.046 * s, 10, false, false)
	b.ellipsoid(Vector3(0.0, 0.15, 0.005) * s, Vector3(0.082, 0.105, 0.098) * s, 14, 10)
	b.ellipsoid(Vector3(0.0, 0.088, -0.025) * s, Vector3(0.064, 0.05, 0.068) * s, 12, 6)
	b.ellipsoid(Vector3(0.0, 0.13, -0.097) * s, Vector3(0.014, 0.025, 0.018) * s, 8, 5)
	for sx: float in [-1.0, 1.0]:
		b.ellipsoid(Vector3(sx * 0.083, 0.145, 0.012) * s, Vector3(0.012, 0.025, 0.018) * s, 8, 5)
	c(&"vc_plastic", Color(0.05, 0.04, 0.04))
	for sx: float in [-1.0, 1.0]:
		b.ellipsoid(Vector3(sx * 0.031, 0.158, -0.087) * s, Vector3(0.011, 0.008, 0.007) * s, 8, 4)
	c(&"vc_skin", skin * Color(0.75, 0.55, 0.55))
	bx(Vector3(0.0, 0.098, -0.09) * s, Vector3(0.032, 0.006, 0.01) * s)
	c(&"vc_hair", hair)
	for sx: float in [-1.0, 1.0]:
		b.box_basis(Vector3(sx * 0.031, 0.177, -0.091) * s, Vector3(0.03, 0.007, 0.012) * s, Basis(Vector3.BACK, sx * 0.12))
	if beard:
		b.ellipsoid(Vector3(0.0, 0.085, -0.028) * s, Vector3(0.069, 0.056, 0.072) * s, 12, 6)
	match hair_style:
		0, 2, 3, 4:
			b.ellipsoid(Vector3(0.0, 0.175, 0.02) * s, Vector3(0.087, 0.095, 0.1) * s, 14, 8)
			if hair_style == 2:
				soft_box(Vector3(0.0, 0.11, 0.07) * s, Vector3(0.17, 0.22, 0.07) * s, 0.025 * s)
				for sx: float in [-1.0, 1.0]:
					soft_box(Vector3(sx * 0.08, 0.1, 0.01) * s, Vector3(0.025, 0.17, 0.08) * s, 0.008 * s)
			elif hair_style == 3:
				b.cylinder(Vector3(0.0, 0.17, 0.1) * s, Vector3(0.0, 0.03, 0.14) * s, 0.028 * s, 0.015 * s, 8, true, true)
			elif hair_style == 4:
				b.ellipsoid(Vector3(0.0, 0.25, 0.06) * s, Vector3(0.042, 0.038, 0.042) * s, 10, 6)
		1:
			b.ellipsoid(Vector3(0.0, 0.168, 0.015) * s, Vector3(0.084, 0.092, 0.1) * s, 14, 8)
		6:
			c(&"vc_cloth", cap_col)
			b.ellipsoid(Vector3(0.0, 0.18, 0.015) * s, Vector3(0.088, 0.085, 0.102) * s, 14, 7)
			b.box_basis(Vector3(0.0, 0.205, -0.11) * s, Vector3(0.15, 0.012, 0.09) * s, Basis(Vector3.RIGHT, 0.18))
	if glasses:
		c(&"vc_plastic", Color(0.06, 0.06, 0.07))
		for sx: float in [-1.0, 1.0]:
			bx(Vector3(sx * 0.031, 0.158, -0.1) * s, Vector3(0.036, 0.024, 0.005) * s)
			bx(Vector3(sx * 0.07, 0.16, -0.05) * s, Vector3(0.004, 0.005, 0.09) * s)
		bx(Vector3(0.0, 0.162, -0.1) * s, Vector3(0.03, 0.004, 0.004) * s)


func _torso() -> void:
	var w := shoulder
	var waist := 0.85 if fem else 1.0
	var rings: Array[PackedVector3Array] = [_ell(0.0, 0.155 * waist, 0.1), _ell(0.12, 0.148 * waist, 0.097), _ell(0.3, 0.172 * w, 0.112, -0.004 if fem else 0.0),
		_ell(0.43, 0.195 * w, 0.106), _ell(0.51, 0.19 * w, 0.088), _ell(0.55, 0.085, 0.06)]
	var neckline := top_style == 4
	c(&"vc_cloth", top)
	b.loft(rings, true, true, not neckline)
	if neckline:
		c(&"vc_skin", skin)
		var neck: Array[PackedVector3Array] = [_ell(0.53, 0.14 * w, 0.07), _ell(0.555, 0.07, 0.05)]
		b.loft(neck, true, false, true)
	match top_style:
		2:
			c(&"vc_cloth", inner)
			b.box_basis(Vector3(0.0, 0.3, -0.103) * s, Vector3(0.09, 0.5, 0.01) * s, Basis())
			c(&"vc_cloth", top.darkened(0.25))
			for sx: float in [-1.0, 1.0]:
				b.box_basis(Vector3(sx * 0.055, 0.5, -0.085) * s, Vector3(0.06, 0.1, 0.012) * s, Basis(Vector3.BACK, sx * 0.5))
		3:
			c(&"vc_cloth", top.darkened(0.12))
			b.ellipsoid(Vector3(0.0, 0.53, 0.07) * s, Vector3(0.11, 0.07, 0.06) * s, 10, 6)
			b.ellipsoid(Vector3(0.0, 0.22, -0.1) * s, Vector3(0.1, 0.06, 0.015) * s, 10, 4)
		0, 1:
			c(&"vc_cloth", top.darkened(0.2))
			b.torus(Vector3(0.0, 0.545, 0.0) * s, Vector3.UP, 0.075 * s, 0.01 * s, 12, 4)
	if fem and top_style != 2:
		c(&"vc_cloth", top)
		for sx: float in [-1.0, 1.0]:
			b.ellipsoid(Vector3(sx * 0.055, 0.34, -0.088) * s, Vector3(0.06, 0.055, 0.045) * s, 10, 6)


func _pelvis() -> void:
	c(&"vc_cloth", bottom)
	var rings: Array[PackedVector3Array] = [_ell(0.0, 0.13, 0.085), _ell(0.07, 0.165, 0.102), _ell(0.18, 0.157, 0.1)]
	b.loft(rings, true, true, true)
	c(&"vc_rough", Color(0.1, 0.07, 0.05) if bottom_style != 2 else bottom.darkened(0.3))
	var belt: Array[PackedVector3Array] = [_ell(0.15, 0.16, 0.103), _ell(0.185, 0.158, 0.101)]
	b.loft(belt, true, false, false)
	if bottom_style == 2:
		c(&"vc_cloth", bottom)
		var skirt: Array[PackedVector3Array] = [_ell(0.1, 0.17, 0.11), _ell(-0.08, 0.2, 0.14), _ell(-0.2, 0.22, 0.16)]
		b.loft(skirt, true, false, true)


func _upper_arm() -> void:
	if top_style == 4:
		_limb(0.3, 0.056, 0.045, skin, &"vc_skin", true)
		return
	if _sleeve_short():
		c(&"vc_cloth", top)
		b.ellipsoid(Vector3.ZERO, Vector3(0.062, 0.062, 0.062) * s, 10, 6)
		b.cylinder(Vector3.ZERO, Vector3(0.0, -0.16 * s, 0.0), 0.062 * s, 0.056 * s, 10, false, true)
		c(&"vc_skin", skin)
		b.cylinder(Vector3(0.0, -0.15 * s, 0.0), Vector3(0.0, -0.3 * s, 0.0), 0.049 * s, 0.044 * s, 10, false, true)
		return
	_limb(0.3, 0.058, 0.048, top, &"vc_cloth", true)


func _lower_arm() -> void:
	if _sleeve_short():
		_limb(0.28, 0.044, 0.034, skin, &"vc_skin", true)
		return
	_limb(0.27, 0.047, 0.038, top, &"vc_cloth", true)
	c(&"vc_skin", skin)
	b.cylinder(Vector3(0.0, -0.26 * s, 0.0), Vector3(0.0, -0.28 * s, 0.0), 0.033 * s, 0.032 * s, 10, false, false)


func _hand() -> void:
	c(&"vc_skin", skin)
	soft_box(Vector3(0.0, -0.04, 0.0) * s, Vector3(0.07, 0.075, 0.03) * s, 0.01 * s)
	soft_box(Vector3(0.0, -0.088, -0.002) * s, Vector3(0.064, 0.04, 0.024) * s, 0.009 * s)
	b.cylinder(Vector3(0.0, -0.025, -0.016) * s, Vector3(0.0, -0.065, -0.036) * s, 0.011 * s, 0.009 * s, 6, true, true)


func _upper_leg() -> void:
	c(&"vc_cloth", bottom)
	b.ellipsoid(Vector3.ZERO, Vector3(0.08, 0.06, 0.08) * s, 10, 6)
	if bottom_style == 0:
		b.cylinder(Vector3.ZERO, Vector3(0.0, -0.42 * s, 0.0), 0.078 * s, 0.058 * s, 10, false, true)
		return
	b.cylinder(Vector3.ZERO, Vector3(0.0, -0.2 * s, 0.0), 0.08 * s, 0.07 * s, 10, false, true)
	c(&"vc_skin", skin)
	b.cylinder(Vector3(0.0, -0.18 * s, 0.0), Vector3(0.0, -0.42 * s, 0.0), 0.065 * s, 0.052 * s, 10, false, true)


func _lower_leg() -> void:
	if bottom_style == 0:
		_limb(0.42, 0.056, 0.044, bottom, &"vc_cloth", true)
		c(&"vc_cloth", bottom.darkened(0.15))
		b.cylinder(Vector3(0.0, -0.39 * s, 0.0), Vector3(0.0, -0.42 * s, 0.0), 0.047 * s, 0.047 * s, 10, false, false)
		return
	_limb(0.42, 0.052, 0.038, skin, &"vc_skin", true)
	c(&"vc_cloth", Color(0.95, 0.95, 0.95) if shoe.get_luminance() > 0.5 else Color(0.15, 0.15, 0.15))
	b.cylinder(Vector3(0.0, -0.36 * s, 0.0), Vector3(0.0, -0.42 * s, 0.0), 0.04 * s, 0.041 * s, 10, false, false)


func _foot() -> void:
	c(&"vc_rubber", sole)
	soft_box(Vector3(0.0, -0.064, -0.05) * s, Vector3(0.1, 0.014, 0.245) * s, 0.006 * s)
	c(&"vc_cloth" if shoe.get_luminance() > 0.7 else &"vc_paint", shoe)
	soft_box(Vector3(0.0, -0.035, -0.035) * s, Vector3(0.092, 0.05, 0.2) * s, 0.018 * s)
	b.ellipsoid(Vector3(0.0, -0.042, -0.135) * s, Vector3(0.046, 0.024, 0.05) * s, 10, 5)
	b.cylinder(Vector3(0.0, -0.035, 0.0) * s, Vector3(0.0, 0.0, 0.0), 0.046 * s, 0.044 * s, 10, false, true)
	if shoe.get_luminance() > 0.7:
		c(&"vc_paint", Color(0.2, 0.2, 0.22))
		for k in 3:
			bx(Vector3(0.0, -0.01, -0.07 - 0.03 * float(k)) * s, Vector3(0.05, 0.004, 0.008) * s)

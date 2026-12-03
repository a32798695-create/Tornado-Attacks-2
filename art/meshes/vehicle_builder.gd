class_name VehicleBuilder
extends PropKit
## Procedural vehicles (Agent 3): sedan, hatchback, suv, pickup, van, bus, police (+ burnt wrecks).
## Front = +Z, origin = centre of mass, ground at y = GROUND, wheel axis = X with the rim face on +X.
## Body = cross-sections lofted along Z (closed nose, open cabin tub, closed tail) whose floor line
## rises over each axle → real wheel arches; pillars + roof slab + separate glass, so seats and the
## dashboard show through the windows. Lights are VEHICLE_LIGHT surfaces (v_head, v_tail, v_bar)
## driven by the instance uniforms lights_on / brake_on / siren_on.
## One instance per build; only reads the material dictionary → safe on worker threads.

const GROUND := -0.55
const DIMENSIONS := {
	&"sedan": Vector3(1.8, 1.45, 4.6), &"hatchback": Vector3(1.75, 1.5, 4.0), &"suv": Vector3(1.95, 1.8, 4.8),
	&"pickup": Vector3(2.0, 1.85, 5.4), &"van": Vector3(2.0, 2.3, 5.2), &"bus": Vector3(2.55, 3.2, 11.5),
	&"police": Vector3(1.85, 1.5, 4.9),
}
## Steering column / wheel axis, pointing from the hub toward the driver's chest (the wheel plane
## leans 22° back from vertical; VehicleDressing mounts the rim with the same angle).
const STEERING_AXIS := Vector3(0.0, 0.381, -0.925)
const MASS := {&"sedan": 1400.0, &"hatchback": 1150.0, &"suv": 2000.0, &"pickup": 2300.0, &"van": 2400.0, &"bus": 11000.0, &"police": 1600.0}
## Side profiles (heights above the ground, z along the car): hood = nose → cowl top line,
## deck = tub end → tail top line, belt = window sill, cowl = windshield base, rf / rr = roof
## front / rear, rb = rear glass base, tub = end of the open cabin, posts = [[z bottom, z top]].
const PROFILES := {
	&"sedan": {"hood": [[2.3, 0.62], [2.2, 0.76], [1.9, 0.84], [0.95, 0.95]], "deck": [[-1.3, 0.95], [-1.5, 0.97], [-2.12, 0.99], [-2.3, 0.86]],
		"belt": 0.95, "cowl": 0.95, "rf": 0.22, "rr": -0.88, "rb": -1.5, "tub": -1.3, "posts": [[-0.22, -0.16]], "sill": 0.3, "rear_w": 0.22},
	&"police": {"hood": [[2.45, 0.64], [2.35, 0.77], [2.0, 0.85], [1.0, 0.96]], "deck": [[-1.38, 0.96], [-1.58, 0.98], [-2.27, 1.0], [-2.45, 0.87]],
		"belt": 0.96, "cowl": 1.0, "rf": 0.26, "rr": -0.92, "rb": -1.58, "tub": -1.38, "posts": [[-0.22, -0.16]], "sill": 0.3, "rear_w": 0.22},
	&"hatchback": {"hood": [[2.0, 0.62], [1.9, 0.76], [1.6, 0.84], [0.85, 0.95]], "deck": [[-1.72, 0.96], [-1.9, 0.97], [-2.0, 0.9]],
		"belt": 0.96, "cowl": 0.85, "rf": 0.18, "rr": -1.55, "rb": -1.88, "tub": -1.72, "posts": [[-0.3, -0.26], [-1.22, -1.15]], "sill": 0.3, "rear_w": 0.14},
	&"suv": {"hood": [[2.4, 0.78], [2.3, 0.92], [2.0, 1.0], [1.2, 1.1]], "deck": [[-2.22, 1.12], [-2.33, 1.12], [-2.4, 1.02]],
		"belt": 1.12, "cowl": 1.2, "rf": 0.58, "rr": -2.18, "rb": -2.33, "tub": -2.22, "posts": [[-0.2, -0.15], [-1.3, -1.28]], "sill": 0.38, "rear_w": 0.13},
	&"pickup": {"hood": [[2.7, 0.8], [2.6, 0.96], [2.3, 1.04], [1.4, 1.12]], "deck": [[-0.62, 0.8], [-2.7, 0.8]],
		"belt": 1.14, "cowl": 1.4, "rf": 0.82, "rr": -0.5, "rb": -0.6, "tub": -0.62, "posts": [[0.05, 0.08]], "sill": 0.4, "rear_w": 0.12},
	&"van": {"hood": [[2.6, 0.72], [2.5, 0.92], [2.2, 1.04], [1.75, 1.18]], "deck": [[-2.5, 1.2], [-2.6, 1.15]],
		"belt": 1.2, "cowl": 1.75, "rf": 1.22, "rr": -2.52, "rb": -2.58, "tub": -2.5, "posts": [[0.85, 0.8], [-0.45, -0.45], [-1.55, -1.55]], "sill": 0.35, "rear_w": 0.12},
	&"bus": {"hood": [[5.75, 0.95], [5.7, 1.0]], "deck": [[-5.6, 1.25], [-5.75, 1.2]],
		"belt": 1.3, "cowl": 5.7, "rf": 5.58, "rr": -5.62, "rb": -5.7, "tub": -5.6, "posts": [], "sill": 0.38, "rear_w": 0.16},
}

var type: StringName = &"sedan"
var dim := Vector3(1.8, 1.45, 4.6)
var pr: Dictionary = {}
var paint := Color(0.6, 0.1, 0.1)
var wreck := false
var crush := 0.0
var wr := 0.36
var wx := 0.75
var wz := 1.59
var hl := 2.3
var hw := 0.9
var head_y := 0.0
var tail_y := 0.0
var tail_x := 0.6
var driver_head := Vector3.ZERO
var posts: Array = []

var body_b := MeshBuilder.new()
var glass_b := MeshBuilder.new()
var inner_b := MeshBuilder.new()
var wheel_b := MeshBuilder.new()
var wiper_b := MeshBuilder.new()


## Generates every part into the builders (no GPU resources yet).
func make(p_type: StringName, color: Color, p_wreck: bool) -> void:
	type = p_type if DIMENSIONS.has(p_type) else &"sedan"
	dim = DIMENSIONS[type]
	pr = PROFILES[type]
	paint = color
	wreck = p_wreck
	setup(0, 0, hash(String(type)) ^ hash(color.to_html()) ^ (77 if wreck else 0), false)
	wr = 0.55 if type == &"bus" else 0.36
	hl = dim.z * 0.5
	hw = dim.x * 0.5
	wx = hw - 0.15
	wz = hl - wr - 0.35
	crush = rng.randf_range(0.16, 0.32) if wreck else 0.0
	posts = (pr["posts"] as Array).duplicate()
	if type == &"bus":
		var z := 4.2
		while z > -5.0:
			posts.append([z, z])
			z -= 1.18
	var cowl := float(pr["cowl"])
	var hy := 2.05 if type == &"bus" else dim.y - 0.22
	driver_head = Vector3(dim.x * 0.22, _y(hy), cowl - (1.0 if type == &"bus" else 0.95))
	b = body_b
	wet = 1.0
	_shell()
	_greenhouse()
	_front()
	_rear()
	_sides()
	_extras()
	_interior()
	_wheel()
	_wiper()
	if wreck:
		_burn()


## Commits the meshes and returns the Assets.build_vehicle dictionary.
func build(mats: Dictionary) -> Dictionary:
	var coll := BoxShape3D.new()
	coll.size = Vector3(dim.x, dim.y - wr * 0.6 - crush, dim.z)
	var wy := GROUND + wr
	var cowl := float(pr["cowl"])
	var shield := _y(_interp(pr["hood"], cowl))
	var piv_z := cowl + 0.03
	var pivots: Array = [Vector3(0.09, shield + 0.03, piv_z), Vector3(-hw * 0.62, shield + 0.03, piv_z)]
	if type == &"bus":
		pivots = [Vector3(0.1, shield + 0.04, hl + 0.02), Vector3(-1.05, shield + 0.04, hl + 0.02)]
	# centre of the instrument hood's rear face (see _interior), where the cockpit gauges go
	var cluster := Vector3(driver_head.x, _y(float(pr["belt"])) + 0.11, _dash_z() - 0.16)
	return {
		"body": body_b.commit(mats), "glass": glass_b.commit(mats), "wheel": wheel_b.commit(mats),
		"interior": inner_b.commit(mats), "wiper": wiper_b.commit(mats),
		"wheel_positions": [Vector3(wx, wy, wz), Vector3(-wx, wy, wz), Vector3(wx, wy, -wz), Vector3(-wx, wy, -wz)],
		"wheel_radius": wr,
		"headlight_positions": [Vector3(hw * 0.62, head_y, hl), Vector3(-hw * 0.62, head_y, hl)],
		"taillight_positions": [Vector3(tail_x, tail_y, -hl), Vector3(-tail_x, tail_y, -hl)],
		"wiper_pivots": pivots,
		"driver_head": driver_head,
		"steering_wheel_pos": _steering_hub(),
		"cluster_face": cluster,
		"exit_left": Vector3(hw + 0.9, GROUND + 0.1, driver_head.z),
		"collision": coll,
		"collision_transform": Transform3D(Basis(), Vector3(0.0, GROUND + wr * 0.6 + coll.size.y * 0.5, 0.0)),
		"mass": MASS.get(type, 1400.0),
		"dimensions": dim,
		"light_surfaces": [&"v_head", &"v_tail", &"v_bar"],
		"wrecked": wreck,
	}


# ------------------------------------------------------------------------------ profile helpers
static func _y(h: float) -> float:
	return GROUND + h


## Z of the dashboard's reference line (its rear face is 0.13 m behind it, the hood's 0.16 m).
func _dash_z() -> float:
	return float(pr["cowl"]) - (0.35 if type == &"bus" else 0.3)


## Steering wheel hub: low enough in cars that the rim top passes just under the gauges.
func _steering_hub() -> Vector3:
	return driver_head + (Vector3(0.0, -0.36, 0.42) if type == &"bus" else Vector3(0.0, -0.4, 0.42))


static func _interp(ctrl: Array, z: float) -> float:
	var first: Array = ctrl[0]
	if z >= float(first[0]):
		return float(first[1])
	for i in ctrl.size() - 1:
		var p0: Array = ctrl[i]
		var p1: Array = ctrl[i + 1]
		if z <= float(p0[0]) and z >= float(p1[0]):
			var t := (float(p0[0]) - z) / maxf(float(p0[0]) - float(p1[0]), 0.0001)
			return lerpf(float(p0[1]), float(p1[1]), t)
	var last: Array = ctrl[ctrl.size() - 1]
	return float(last[1])


func _half_w(z: float) -> float:
	var e := clampf((hl - absf(z)) / 0.45, 0.0, 1.0)
	return hw - (0.03 if type == &"bus" else 0.08) * (1.0 - e) * (1.0 - e)


## Bottom line above the ground: sill, slightly raised bumpers, semicircular arch over each axle.
func _bottom(z: float) -> float:
	var y := float(pr["sill"]) + 0.05 * (1.0 - clampf((hl - absf(z)) / 0.3, 0.0, 1.0))
	var ra := wr + 0.05
	for az: float in [wz, -wz]:
		var d := absf(z - az)
		if d < ra:
			y = maxf(y, wr + sqrt(ra * ra - d * d))
	return y


func _stations(z_front: float, z_back: float, ctrl: Array) -> Array[float]:
	var zs: Array[float] = [z_front, z_back]
	for cp: Array in ctrl:
		var cz := float(cp[0])
		if cz < z_front - 0.01 and cz > z_back + 0.01:
			zs.append(cz)
	var ra := wr + 0.05
	for az: float in [wz, -wz]:
		for k in 9:
			var z := az + ra * cos(PI * float(k) / 8.0)
			if z < z_front - 0.01 and z > z_back + 0.01:
				zs.append(z)
	var step := 1.2 if type == &"bus" else 0.6
	var f := z_front - step
	while f > z_back + 0.05:
		zs.append(f)
		f -= step
	zs.sort()
	zs.reverse()
	var out: Array[float] = []
	for v in zs:
		if out.is_empty() or out[out.size() - 1] - v > 0.025:
			out.append(v)
	out[out.size() - 1] = z_back
	return out


## Cross-section: 10-point closed ring (soft shoulders, slight tumblehome) or 8-point open U.
static func _ring(z: float, w: float, yb: float, yt: float, open_top: bool) -> PackedVector3Array:
	var h := maxf(yt - yb, 0.02)
	var k := minf(0.07, h * 0.3)
	var ym := yt - minf(0.14, h * 0.35)
	var t := minf(0.035, w * 0.05)
	var kt := minf(0.06, (yt - ym) * 0.8)
	if open_top:
		return PackedVector3Array([Vector3(w - t, yt, z), Vector3(w, ym, z), Vector3(w, yb + k, z), Vector3(w - k, yb, z),
			Vector3(-w + k, yb, z), Vector3(-w, yb + k, z), Vector3(-w, ym, z), Vector3(-w + t, yt, z)])
	return PackedVector3Array([Vector3(w - k, yb, z), Vector3(w, yb + k, z), Vector3(w, ym, z), Vector3(w - t, yt - kt, z), Vector3(w - t - kt, yt, z),
		Vector3(-w + t + kt, yt, z), Vector3(-w + t, yt - kt, z), Vector3(-w, ym, z), Vector3(-w, yb + k, z), Vector3(-w + k, yb, z)])


func _pk() -> StringName:
	return &"vc_rough" if wreck else &"vc_car_paint"


func _lk(key: StringName) -> StringName:
	return &"vc_plastic" if wreck else key


func _door_col() -> Color:
	if type != &"police":
		return paint
	return Color(0.95, 0.95, 0.95) if paint.get_luminance() < 0.5 else Color(0.06, 0.06, 0.08)


## Quad on the side `s` (+1 = +X): a, b, c, d are CCW seen from +X; mirrored + reversed for s < 0.
func _sq(s: float, a: Vector3, bb: Vector3, cc: Vector3, d: Vector3) -> void:
	if s > 0.0:
		b.quad(a, bb, cc, d)
	else:
		var m := Vector3(-1.0, 1.0, 1.0)
		b.quad(d * m, cc * m, bb * m, a * m)


# ------------------------------------------------------------------------------ body shell
func _shell() -> void:
	var hood: Array = pr["hood"]
	var deck: Array = pr["deck"]
	var cowl := float(pr["cowl"])
	var tub := float(pr["tub"])
	var belt := float(pr["belt"])
	c(_pk(), paint)
	var front: Array[PackedVector3Array] = []
	for z in _stations(hl, cowl, hood):
		var e := 1.0 if z >= hl - 0.001 else 0.0
		front.append(_ring(z, _half_w(z) - 0.05 * e, _y(_bottom(z)) + 0.03 * e, _y(_interp(hood, z)) - 0.035 * e, false))
	b.loft(front, true, true, true)
	c(_pk(), _door_col())
	var mid: Array[PackedVector3Array] = []
	for z in _stations(cowl, tub, []):
		mid.append(_ring(z, _half_w(z), _y(_bottom(z)), _y(belt), true))
	b.loft(mid, false, false, false)
	c(_pk(), paint)
	var back: Array[PackedVector3Array] = []
	for z in _stations(tub, -hl, deck):
		var e := 1.0 if z <= -hl + 0.001 else 0.0
		back.append(_ring(z, _half_w(z) - 0.05 * e, _y(_bottom(z)) + 0.03 * e, _y(_interp(deck, z)) - 0.035 * e, false))
	b.loft(back, true, true, true)
	# black window-sill trim along the open tub, dark arch liners (hide the see-through under the arches)
	c(&"vc_rubber", Color(0.03, 0.03, 0.03))
	for s: float in [-1.0, 1.0]:
		b.box_mm(Vector3(s * (hw - 0.035) - 0.04, _y(belt) - 0.012, tub), Vector3(s * (hw - 0.035) + 0.04, _y(belt) + 0.012, cowl))
	c(&"vc_rough", Color(0.025, 0.025, 0.025))
	var ra := wr + 0.05
	for az: float in [wz, -wz]:
		b.box_mm(Vector3(-wx + 0.13, _y(0.22), az - ra * 0.92), Vector3(wx - 0.13, _y(wr + ra) - 0.01, az + ra * 0.92))


func _greenhouse() -> void:
	var cowl := float(pr["cowl"])
	var rf := float(pr["rf"])
	var rr := float(pr["rr"])
	var rb := float(pr["rb"])
	var belt := _y(float(pr["belt"]))
	var roof := _y(dim.y) - crush
	var shield := _y(_interp(pr["hood"], cowl))
	var back := maxf(belt, _y(_interp(pr["deck"], rb)))
	var bus := type == &"bus"
	var wbt := hw - 0.03
	var wrf := hw - (0.06 if bus else (0.1 if type == &"van" else 0.15))
	var slab := 0.32 if bus else (0.1 if type == &"van" else 0.075)
	var gtop := roof - slab + 0.005
	# roof slab with a slight crown
	c(_pk(), _door_col() if type == &"police" else paint)
	var rings: Array[PackedVector3Array] = [_ring(rf, wrf, roof - slab, roof, false), _ring((rf + rr) * 0.5, wrf, roof - slab, roof + 0.015, false), _ring(rr, wrf, roof - slab, roof, false)]
	b.loft(rings, true, true, true)
	# pillar lines front → back: [z bottom, y bottom, z top, width, y top]
	var lines: Array = [[cowl - 0.02, shield, rf + 0.02, 0.075, gtop + 0.01]]
	for p: Array in posts:
		lines.append([float(p[0]), belt, float(p[1]), 0.08, gtop + 0.01])
	lines.append([rb + 0.02, back, rr - 0.02, float(pr["rear_w"]), gtop + 0.01])
	for li in lines.size():
		var ln: Array = lines[li]
		var dark := li > 0 and li < lines.size() - 1 and not bus
		for s: float in [-1.0, 1.0]:
			c(&"vc_plastic" if dark else _pk(), Color(0.04, 0.04, 0.045) if dark else paint)
			b.beam(Vector3(s * (wbt - 0.005), float(ln[1]), float(ln[0])), Vector3(s * wrf, gtop + 0.01, float(ln[2])), float(ln[3]), 0.05, Vector3(s, 0.0, 0.0))
	if wreck:
		return
	# glass: side panes between consecutive pillars, windshield, rear window
	b = glass_b
	var tint := Color(0.42, 0.5, 0.55) if type != &"police" else Color(0.3, 0.35, 0.4)
	c(&"vc_glass", tint)
	var pane_top := roof - (0.32 if bus else slab) + 0.005
	for li in lines.size() - 1:
		var p: Array = lines[li]
		var q: Array = lines[li + 1]
		var zpb := _line_z(p, belt + 0.015) - float(p[3]) * 0.5
		var zpt := _line_z(p, pane_top) - float(p[3]) * 0.5
		var zqb := _line_z(q, belt + 0.015) + float(q[3]) * 0.5
		var zqt := _line_z(q, pane_top) + float(q[3]) * 0.5
		if zpb - zqb < 0.1:
			continue
		for s: float in [-1.0, 1.0]:
			_sq(s, Vector3(wbt + 0.004, belt + 0.015, zpb), Vector3(wbt + 0.004, belt + 0.015, zqb), Vector3(wrf + 0.006, pane_top, zqt), Vector3(wrf + 0.006, pane_top, zpt))
	b.quad(Vector3(-(wbt - 0.01), shield + 0.01, cowl - 0.005), Vector3(wbt - 0.01, shield + 0.01, cowl - 0.005), Vector3(wrf - 0.01, gtop, rf + 0.005), Vector3(-(wrf - 0.01), gtop, rf + 0.005))
	b.quad(Vector3(wbt - 0.01, back + 0.01, rb + 0.005), Vector3(-(wbt - 0.01), back + 0.01, rb + 0.005), Vector3(-(wrf - 0.01), gtop, rr - 0.005), Vector3(wrf - 0.01, gtop, rr - 0.005))
	if bus:
		# folding front door (right side, −X): lower glass leaves
		for leaf in 2:
			var z0 := 3.12 + 0.51 * float(leaf)
			_sq(-1.0, Vector3(hw + 0.006, _y(0.5), z0 + 0.48), Vector3(hw + 0.006, _y(0.5), z0 + 0.02), Vector3(hw + 0.006, belt - 0.03, z0 + 0.02), Vector3(hw + 0.006, belt - 0.03, z0 + 0.48))
	b = body_b


## z of a pillar line [z bottom, y bottom, z top, width, y top] at height y.
static func _line_z(ln: Array, y: float) -> float:
	var t := clampf((y - float(ln[1])) / maxf(float(ln[4]) - float(ln[1]), 0.0001), 0.0, 1.0)
	return lerpf(float(ln[0]), float(ln[2]), t)


# ------------------------------------------------------------------------------ details
func _front() -> void:
	var hood: Array = pr["hood"]
	var nose: Array = hood[0]
	var sill := float(pr["sill"])
	head_y = _y(float(nose[1]) - 0.1)
	var trim := Color(0.07, 0.07, 0.075)
	var painted_bumper := type in [&"sedan", &"hatchback", &"police", &"suv"]
	c(_pk() if painted_bumper else &"vc_plastic", paint if painted_bumper else Color(0.17, 0.17, 0.18))
	soft_box(Vector3(0.0, _y(sill + 0.12), hl - 0.07), Vector3(dim.x - 0.03, 0.2, 0.2), 0.05)
	c(&"vc_plastic", trim)
	bx(Vector3(0.0, _y(sill + 0.01), hl - 0.1), Vector3(dim.x * 0.8, 0.05, 0.16))
	bx(Vector3(0.0, head_y - 0.01, hl - 0.03), Vector3(hw * 0.72, 0.13, 0.07))
	c(&"vc_chrome", Color(0.78, 0.78, 0.8))
	for k in 3:
		bx(Vector3(0.0, head_y - 0.05 + 0.04 * float(k), hl + 0.006), Vector3(hw * 0.7, 0.012, 0.012))
	for s: float in [-1.0, 1.0]:
		c(_lk(&"v_head"), Color(1.0, 0.97, 0.9))
		soft_box(Vector3(s * hw * 0.62, head_y, hl - 0.04), Vector3(hw * 0.42, 0.12, 0.1), 0.025)
		c(_lk(&"v_head"), Color(1.0, 0.5, 0.08))
		bx(Vector3(s * (hw - 0.06), head_y, hl - 0.14), Vector3(0.05, 0.05, 0.12))
	_plate(Transform3D(Basis(), Vector3(0.0, _y(sill + 0.13), hl + 0.035)))


func _rear() -> void:
	var deck: Array = pr["deck"]
	var tail: Array = deck[deck.size() - 1]
	var sill := float(pr["sill"])
	var top := 1.12 if type == &"pickup" else float(tail[1])
	var vertical := type in [&"hatchback", &"suv", &"van", &"pickup", &"bus"]
	var painted_bumper := type in [&"sedan", &"hatchback", &"police", &"suv"]
	c(_pk() if painted_bumper else &"vc_chrome", paint if painted_bumper else Color(0.7, 0.7, 0.72))
	soft_box(Vector3(0.0, _y(sill + 0.12), -hl + 0.07), Vector3(dim.x - 0.03, 0.2, 0.2), 0.05)
	c(&"vc_plastic", Color(0.07, 0.07, 0.075))
	bx(Vector3(0.0, _y(sill + 0.01), -hl + 0.1), Vector3(dim.x * 0.8, 0.05, 0.16))
	if vertical:
		tail_x = hw - 0.09
		tail_y = _y(top - 0.24) if type != &"bus" else _y(0.95)
		for s: float in [-1.0, 1.0]:
			c(_lk(&"v_tail"), Color(0.95, 0.05, 0.03))
			soft_box(Vector3(s * tail_x, tail_y, -hl + 0.03), Vector3(0.11, 0.3, 0.08), 0.02)
			c(_lk(&"v_tail"), Color(1.0, 0.45, 0.05))
			bx(Vector3(s * tail_x, tail_y - 0.19, -hl + 0.03), Vector3(0.1, 0.07, 0.07))
	else:
		tail_x = hw * 0.66
		tail_y = _y(top - 0.11)
		for s: float in [-1.0, 1.0]:
			c(_lk(&"v_tail"), Color(0.95, 0.05, 0.03))
			soft_box(Vector3(s * tail_x, tail_y, -hl + 0.04), Vector3(hw * 0.42, 0.12, 0.08), 0.025)
			c(_lk(&"v_tail"), Color(1.0, 0.45, 0.05))
			bx(Vector3(s * (hw - 0.05), tail_y, -hl + 0.09), Vector3(0.05, 0.1, 0.1))
	_plate(Transform3D(Basis(Vector3.UP, PI), Vector3(0.0, _y(sill + 0.3), -hl - 0.035)))
	c(&"vc_chrome", Color(0.6, 0.6, 0.62))
	b.cylinder(Vector3(-hw * 0.55, _y(sill + 0.02), -hl - 0.03), Vector3(-hw * 0.55, _y(sill + 0.02), -hl + 0.3), 0.032, 0.032, 10, true, false)


func _plate(t: Transform3D) -> void:
	b.push(t)
	c(&"vc_paint", Color(0.93, 0.93, 0.9))
	bx(Vector3.ZERO, Vector3(0.52, 0.12, 0.01))
	c(&"vc_paint", Color(0.05, 0.1, 0.35))
	var letters := "ABCDEFGHKLMNOPRSTUXY"
	var digits := "0123456"
	var txt := ""
	for k in 3:
		txt += letters[rng.randi() % letters.length()]
	for k in 3:
		txt += digits[rng.randi() % digits.length()]
	pixel_text(txt, 0.0, 0.0, 0.006, 0.016)
	b.pop()


func _sides() -> void:
	var cowl := float(pr["cowl"])
	var belt := _y(float(pr["belt"]))
	for s: float in [-1.0, 1.0]:
		# mirror on an arm
		c(_pk(), paint)
		soft_box(Vector3(s * (hw + 0.1), belt + 0.08, cowl - 0.2), Vector3(0.08, 0.11, 0.17) * (2.0 if type == &"bus" else 1.0), 0.02)
		c(&"vc_plastic", Color(0.05, 0.05, 0.05))
		b.box_mm(Vector3(minf(s * hw, s * (hw + 0.07)), belt + 0.03, cowl - 0.17), Vector3(maxf(s * hw, s * (hw + 0.07)), belt + 0.055, cowl - 0.12))
	if type == &"bus":
		return
	# door seams + chrome handles
	var seams: Array[float] = [cowl + 0.05]
	for p: Array in posts:
		seams.append(float(p[0]))
	if type in [&"sedan", &"police"]:
		seams.append(float(pr["rb"]) + 0.14)
	for z in seams:
		var y0 := _y(_bottom(z)) + 0.05
		var y1 := belt - 0.17
		if y1 - y0 < 0.1:
			continue
		c(&"vc_plastic", Color(0.02, 0.02, 0.02))
		for s: float in [-1.0, 1.0]:
			bx(Vector3(s * (_half_w(z) + 0.001), (y0 + y1) * 0.5, z), Vector3(0.006, y1 - y0, 0.008))
	c(&"vc_chrome", Color(0.8, 0.8, 0.82))
	for i in seams.size() - 1:
		var hz := seams[i + 1] + 0.24
		for s: float in [-1.0, 1.0]:
			bx(Vector3(s * (_half_w(hz) + 0.006), belt - 0.1, hz), Vector3(0.018, 0.028, 0.15))


func _extras() -> void:
	var belt := _y(float(pr["belt"]))
	var roof := _y(dim.y) - crush
	var rf := float(pr["rf"])
	var rr := float(pr["rr"])
	match type:
		&"police":
			var bz := (rf + rr) * 0.5 + 0.1
			c(&"vc_plastic", Color(0.04, 0.04, 0.045))
			bx(Vector3(0.0, roof + 0.035, bz), Vector3(1.15, 0.07, 0.28))
			c(_lk(&"v_bar"), Color(1.0, 0.06, 0.05))
			soft_box(Vector3(0.3, roof + 0.11, bz), Vector3(0.52, 0.09, 0.24), 0.03)
			c(_lk(&"v_bar"), Color(0.1, 0.3, 1.0))
			soft_box(Vector3(-0.3, roof + 0.11, bz), Vector3(0.52, 0.09, 0.24), 0.03)
			c(&"vc_plastic", Color(0.03, 0.03, 0.03))
			for s: float in [-1.0, 1.0]:
				bx(Vector3(s * 0.32, _y(0.45), hl + 0.14), Vector3(0.06, 0.42, 0.06))
			bx(Vector3(0.0, _y(0.62), hl + 0.15), Vector3(0.78, 0.07, 0.06))
			bx(Vector3(0.0, _y(0.38), hl + 0.15), Vector3(0.78, 0.07, 0.06))
			c(&"vc_paint", Color(0.04, 0.04, 0.06) if _door_col().get_luminance() > 0.5 else Color(0.95, 0.95, 0.95))
			for s: float in [-1.0, 1.0]:
				b.push(Transform3D(Basis(Vector3.UP, s * PI * 0.5), Vector3(s * (hw + 0.004), belt - 0.27, float((posts[0] as Array)[0]))))
				pixel_text("POLICE", 0.0, 0.0, 0.0, 0.028)
				b.pop()
			c(&"vc_plastic", Color(0.02, 0.02, 0.02))
			b.cylinder(Vector3(-0.3, roof - 0.02, rr - 0.25), Vector3(-0.3, roof + 0.55, rr - 0.3), 0.006, 0.003, 4, false, false)
		&"suv":
			c(&"vc_plastic", Color(0.08, 0.08, 0.08))
			for s: float in [-1.0, 1.0]:
				b.box_mm(Vector3(s * (hw - 0.22) - 0.025, roof + 0.03, rr + 0.15), Vector3(s * (hw - 0.22) + 0.025, roof + 0.07, rf - 0.15))
				for zf: float in [rf - 0.2, rr + 0.2]:
					bx(Vector3(s * (hw - 0.22), roof + 0.02, zf), Vector3(0.05, 0.05, 0.1))
		&"hatchback":
			c(_pk(), paint)
			bx(Vector3(0.0, roof - 0.02, rr - 0.06), Vector3(dim.x * 0.72, 0.035, 0.18))
		&"sedan":
			c(&"vc_plastic", Color(0.02, 0.02, 0.02))
			b.cylinder(Vector3(0.35, roof - 0.02, rr - 0.1), Vector3(0.35, roof + 0.3, rr - 0.2), 0.005, 0.003, 4, false, false)
		&"pickup":
			_pickup_bed()
		&"van":
			c(&"vc_plastic", Color(0.05, 0.05, 0.05))
			b.box_mm(Vector3(-hw - 0.012, belt - 0.12, -1.6), Vector3(-hw + 0.01, belt - 0.1, 0.8))
			bx(Vector3(0.0, (_y(0.45) + belt) * 0.5, -hl - 0.002), Vector3(0.012, belt - _y(0.45), 0.01))
		&"bus":
			c(&"vc_plastic", Color(0.03, 0.03, 0.03))
			bx(Vector3(0.0, roof - 0.17, hl + 0.005), Vector3(1.7, 0.24, 0.02))
			c(&"vc_glow", Color(1.0, 0.55, 0.08))
			pixel_text("33 CITY", 0.0, roof - 0.17, hl + 0.016, 0.028)
			c(&"vc_paint", Color(0.85, 0.86, 0.87))
			soft_box(Vector3(0.0, roof + 0.13, -1.2), Vector3(1.4, 0.26, 2.2), 0.06)
			c(&"vc_plastic", Color(0.05, 0.05, 0.05))
			for k in 6:
				bx(Vector3(0.0, _y(0.75) + 0.07 * float(k), -hl - 0.006), Vector3(1.5, 0.025, 0.012))
			for k in 2:
				bx(Vector3(-hw - 0.004, (_y(0.5) + belt) * 0.5, 3.12 + 1.02 * float(k)), Vector3(0.012, belt - _y(0.5), 0.04))


func _pickup_bed() -> void:
	var floor_y := _y(0.8)
	var top := _y(1.12)
	var z0 := float(pr["tub"]) - 0.02
	var z1 := -hl + 0.02
	c(_pk(), paint)
	bx(Vector3(0.0, (floor_y + _y(float(pr["belt"]))) * 0.5, z0), Vector3(dim.x - 0.08, _y(float(pr["belt"])) - floor_y, 0.06))
	for s: float in [-1.0, 1.0]:
		b.box_mm(Vector3(s * hw - (0.05 if s > 0.0 else 0.0), floor_y, z1), Vector3(s * hw + (0.0 if s > 0.0 else 0.05), top, z0))
	bx(Vector3(0.0, (floor_y + top) * 0.5 - 0.01, z1 + 0.025), Vector3(dim.x - 0.1, top - floor_y - 0.02, 0.05))
	c(&"vc_plastic", Color(0.06, 0.06, 0.065))
	for s: float in [-1.0, 1.0]:
		b.box_mm(Vector3(s * hw - (0.07 if s > 0.0 else -0.0), top, z1), Vector3(s * hw + (0.0 if s > 0.0 else 0.07), top + 0.025, z0))
		bx(Vector3(s * (hw - 0.3), floor_y + 0.12, -wz), Vector3(0.4, 0.24, 0.9))
	c(&"vc_rough", Color(0.1, 0.1, 0.1))
	for k in 6:
		var x := -hw + 0.2 + float(k) * (dim.x - 0.4) / 5.0
		bx(Vector3(x, floor_y + 0.012, (z0 + z1) * 0.5), Vector3(0.05, 0.025, z0 - z1 - 0.1))
	b.box_mm(Vector3(-hw + 0.05, floor_y, z1 + 0.05), Vector3(hw - 0.05, floor_y + 0.008, z0 - 0.03))


# ------------------------------------------------------------------------------ interior
func _interior() -> void:
	b = inner_b
	wet = 0.0
	var cowl := float(pr["cowl"])
	var tub := float(pr["tub"])
	var belt := _y(float(pr["belt"]))
	var roof := _y(dim.y) - crush
	var floor_y := _y(float(pr["sill"]) + 0.07)
	var iw := hw - 0.07
	var palette: Array[Color] = [Color(0.12, 0.12, 0.13), Color(0.5, 0.45, 0.38), Color(0.22, 0.2, 0.19), Color(0.3, 0.12, 0.1)]
	var seat_col: Color = palette[rng.randi() % palette.size()]
	if type == &"bus":
		seat_col = Color(0.15, 0.25, 0.55)
	c(&"vc_rough", Color(0.08, 0.08, 0.08))
	face_y(-iw, tub, iw, cowl, floor_y)
	c(&"vc_plastic", Color(0.18, 0.18, 0.19))
	for s: float in [-1.0, 1.0]:
		var x := s * (hw - 0.055)
		if s > 0.0:
			b.quad(Vector3(x, belt - 0.01, cowl), Vector3(x, belt - 0.01, tub), Vector3(x, floor_y, tub), Vector3(x, floor_y, cowl))
		else:
			b.quad(Vector3(x, floor_y, cowl), Vector3(x, floor_y, tub), Vector3(x, belt - 0.01, tub), Vector3(x, belt - 0.01, cowl))
	c(&"vc_plastic", Color(0.55, 0.53, 0.5))
	var slab := 0.32 if type == &"bus" else (0.1 if type == &"van" else 0.075)
	var hy := roof - slab - 0.006
	b.quad(Vector3(-iw, hy, float(pr["rr"])), Vector3(iw, hy, float(pr["rr"])), Vector3(iw, hy, float(pr["rf"])), Vector3(-iw, hy, float(pr["rf"])))
	# dashboard (matte: no sky glare in first person), instrument hood carrying the gauges
	# (cluster_face), steering column up to the wheel hub, console
	var dash_z := _dash_z()
	c(&"vc_rough", Color(0.045, 0.045, 0.05))
	soft_box(Vector3(0.0, belt - 0.08, dash_z + 0.06), Vector3(iw * 2.0, 0.3, 0.38), 0.06)
	c(&"vc_plastic", Color(0.06, 0.06, 0.065))
	soft_box(Vector3(driver_head.x, belt + 0.11, dash_z - 0.06), Vector3(0.42, 0.1, 0.2), 0.03)
	var hub := _steering_hub()
	var column_start := Vector3(driver_head.x, belt - 0.05, dash_z - 0.1) if type == &"bus" else hub + STEERING_AXIS * -0.2
	b.cylinder(column_start, hub, 0.03, 0.025, 8, true, true)
	if type != &"bus":
		bx(Vector3(0.0, floor_y + 0.15, cowl - 0.81), Vector3(0.22, 0.3, 0.78))
	# seats
	var sy := driver_head.y - 0.72
	var seat_z := driver_head.z - 0.1
	c(&"vc_fabric", seat_col)
	var front_x: Array[float] = [driver_head.x]
	if type != &"bus":
		front_x.append(-driver_head.x)
	for x in front_x:
		_seat(Vector3(x, sy, seat_z), 0.5)
	if type == &"bus":
		var z := seat_z - 1.4
		var row := 0
		while z > tub + 0.5:
			for s: float in [-1.0, 1.0]:
				c(&"vc_fabric", seat_col)
				bx(Vector3(s * (hw - 0.56), _y(0.86), z), Vector3(0.88, 0.12, 0.42))
				b.box_basis(Vector3(s * (hw - 0.56), _y(1.18), z - 0.22), Vector3(0.88, 0.55, 0.08), Basis(Vector3.RIGHT, -0.12))
				c(&"vc_metal", Color(0.6, 0.6, 0.62))
				bx(Vector3(s * (hw - 0.56), _y(0.62), z), Vector3(0.06, 0.36, 0.06))
			if row % 2 == 0:
				c(&"vc_paint", Color(0.95, 0.75, 0.1))
				for s: float in [-1.0, 1.0]:
					b.cylinder(Vector3(s * 0.32, floor_y, z + 0.3), Vector3(s * 0.32, roof - slab, z + 0.3), 0.02, 0.02, 6, false, false)
			z -= 0.82
			row += 1
		return
	var rows := 2 if type == &"van" else 1
	var rz := seat_z - 0.95
	while rows > 0 and rz - 0.42 > tub - 0.08:
		c(&"vc_fabric", seat_col)
		soft_box(Vector3(0.0, sy - 0.05, rz), Vector3(iw * 2.0 - 0.1, 0.14, 0.5), 0.04)
		b.push(Transform3D(Basis(Vector3.RIGHT, -0.2), Vector3(0.0, sy + 0.25, rz - 0.3)))
		soft_box(Vector3.ZERO, Vector3(iw * 2.0 - 0.1, 0.6, 0.12), 0.04)
		b.pop()
		rz -= 0.95
		rows -= 1


func _seat(p: Vector3, w: float) -> void:
	soft_box(p - Vector3(0.0, 0.07, 0.0), Vector3(w, 0.14, 0.5), 0.04)
	b.push(Transform3D(Basis(Vector3.RIGHT, -0.22), p + Vector3(0.0, 0.3, -0.3)))
	soft_box(Vector3.ZERO, Vector3(w, 0.62, 0.12), 0.04)
	soft_box(Vector3(0.0, 0.42, -0.01), Vector3(w * 0.52, 0.17, 0.1), 0.03)
	b.pop()


# ------------------------------------------------------------------------------ wheel, wiper, wreck
func _wheel() -> void:
	b = wheel_b
	wet = 1.0
	var r := wr
	var h := (0.3 if type == &"bus" else 0.22) * 0.5
	var rim := r * (0.6 if type == &"bus" else 0.64)
	c(&"vc_rubber", Color(0.02, 0.02, 0.02) if wreck else Color(0.045, 0.045, 0.045))
	b.lathe(Vector3.ZERO, Vector3.RIGHT, PackedVector2Array([Vector2(rim, -h), Vector2(r - 0.035, -h - 0.004), Vector2(r - 0.004, -h + 0.035),
		Vector2(r, 0.0), Vector2(r - 0.004, h - 0.035), Vector2(r - 0.035, h + 0.004), Vector2(rim, h)]), 28)
	var metal := Color(0.75, 0.76, 0.78)
	if type in [&"van", &"pickup", &"bus"]:
		metal = Color(0.82, 0.82, 0.8) if type != &"bus" else Color(0.7, 0.72, 0.74)
	if wreck:
		metal = Color(0.2, 0.18, 0.16)
	c(&"vc_metal", metal * 0.35)
	b.disc(Vector3(h - 0.055, 0.0, 0.0), Vector3.RIGHT, rim, 24)
	b.disc(Vector3(-h + 0.02, 0.0, 0.0), Vector3.LEFT, rim, 16)
	c(&"vc_metal", metal)
	b.torus(Vector3(h - 0.02, 0.0, 0.0), Vector3.RIGHT, rim - 0.012, 0.014, 24, 6)
	var spokes := 8 if type == &"bus" else 5
	for k in spokes:
		var a := TAU * float(k) / float(spokes)
		b.box_basis(Vector3(h - 0.035, cos(a) * rim * 0.5, sin(a) * rim * 0.5), Vector3(0.03, rim * 0.8, 0.065 if type != &"bus" else 0.05), Basis(Vector3.RIGHT, a))
	c(&"vc_chrome", metal)
	b.cylinder(Vector3(h - 0.06, 0.0, 0.0), Vector3(h - 0.012, 0.0, 0.0), rim * 0.24, rim * 0.19, 14, false, true)


func _wiper() -> void:
	b = wiper_b
	var ln := 0.92 if type == &"bus" else 0.5
	c(&"vc_plastic", Color(0.04, 0.04, 0.04))
	b.cylinder(Vector3(0.0, 0.0, -0.015), Vector3(0.0, 0.0, 0.02), 0.022, 0.018, 10, true, true)
	bx(Vector3(ln * 0.5, 0.0, 0.012), Vector3(ln, 0.016, 0.012))
	c(&"vc_rubber", Color(0.03, 0.03, 0.03))
	bx(Vector3(ln * 0.55, 0.0, 0.026), Vector3(ln * 0.86, 0.022, 0.02))


func _burn() -> void:
	var n := FastNoiseLite.new()
	n.seed = rng.randi()
	n.frequency = 0.9
	var belt := _y(float(pr["belt"]))
	var half := hl
	body_b.crumple(n, 0.075, func(p: Vector3) -> float: return 0.45 + 0.9 * clampf(absf(p.z) / half, 0.0, 1.0) + (0.6 if p.y > belt else 0.0))
	body_b.darken_by_noise(n, 0.8, Color(0.05, 0.045, 0.04))
	var rust := FastNoiseLite.new()
	rust.seed = rng.randi()
	rust.frequency = 1.7
	body_b.darken_by_noise(rust, 0.3, Color(0.34, 0.16, 0.07))
	inner_b.crumple(n, 0.04)
	inner_b.darken_by_noise(n, 0.9, Color(0.03, 0.03, 0.03))
	wheel_b.darken_by_noise(n, 0.5, Color(0.04, 0.04, 0.04))

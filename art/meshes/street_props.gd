class_name StreetProps
extends PropKit
## Street furniture + farm props (Agent 3). Pivot bottom centre, +Y up, front +Z.
## Tall props (lamps, signals, signs, billboards, poles) use the prop_sway materials (s_*).

const DARK_METAL := Color(0.17, 0.18, 0.19)
const GALV := Color(0.62, 0.64, 0.66)
const CONCRETE := Color(0.6, 0.59, 0.56)
const WHITE := Color(0.92, 0.92, 0.9)
const BLACK := Color(0.05, 0.05, 0.05)
const RED := Color(0.75, 0.08, 0.06)
const YELLOW := Color(0.95, 0.75, 0.1)
const WOOD := Color(0.55, 0.38, 0.22)


func make(id: StringName) -> bool:
	match id:
		&"trash_can": trash_can()
		&"dumpster": dumpster()
		&"bench": bench()
		&"street_lamp": street_lamp()
		&"traffic_light": traffic_light()
		&"stop_sign": stop_sign()
		&"road_sign": road_sign()
		&"fire_hydrant": fire_hydrant()
		&"mailbox": mailbox()
		&"newspaper_box": newspaper_box()
		&"billboard": billboard()
		&"bus_stop": bus_stop()
		&"cardboard_box": cardboard_box()
		&"fence_segment": fence_segment()
		&"flower_bed": flower_bed()
		&"bicycle": bicycle()
		&"shopping_cart": shopping_cart()
		&"traffic_cone": traffic_cone()
		&"road_barrier": road_barrier()
		&"power_pole": power_pole()
		&"picnic_table": picnic_table()
		&"vending_machine": vending_machine()
		&"gas_pump": gas_pump()
		&"pallet": pallet()
		&"barrel": barrel()
		&"tire": tire()
		&"bbq_grill": bbq_grill()
		&"lawn_chair": lawn_chair()
		&"siren_pole": siren_pole()
		&"parking_meter": parking_meter()
		&"puddle": puddle()
		&"hay_bale": hay_bale()
		&"silo": silo()
		&"water_tank": water_tank()
		&"tractor": tractor()
		_:
			return false
	return true


# ---------------------------------------------------------------------------- street
func trash_can() -> void:
	var cols := [Color(0.16, 0.36, 0.2), Color(0.32, 0.33, 0.35), Color(0.14, 0.26, 0.5)]
	var body: Color = cols[variant % 3]
	c(&"vc_plastic", body)
	lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.235, 0.0), Vector2(0.25, 0.05), Vector2(0.272, 0.83), Vector2(0.292, 0.85), Vector2(0.292, 0.88)]), 20, true, false)
	c(&"vc_plastic", body.darkened(0.3))
	lathe(Vector3(0, 0.875, 0), PackedVector2Array([Vector2(0.3, 0.0), Vector2(0.3, 0.035), Vector2(0.27, 0.08), Vector2(0.17, 0.115), Vector2(0.0, 0.125)]), 20, false, false)
	if lod < 2:
		c(&"vc_plastic", BLACK)
		bx(Vector3(0, 0.93, 0.2), Vector3(0.26, 0.09, 0.07))   # swing flap
		vcyl(0.0, 0.0, 0.0, 0.035, 0.245, 20)                   # base ring
	if hi():
		c(&"vc_plastic", body.darkened(0.15))
		for i in 8:
			var a := TAU * float(i) / 8.0
			b.box_basis(Vector3(sin(a) * 0.268, 0.45, cos(a) * 0.268), Vector3(0.03, 0.72, 0.03), Basis(Vector3.UP, a))
		c(&"vc_paint", WHITE)
		face_z(-0.09, 0.5, 0.09, 0.62, 0.275)


func dumpster() -> void:
	var cols := [Color(0.13, 0.33, 0.18), Color(0.12, 0.25, 0.45), Color(0.38, 0.22, 0.12)]
	var body: Color = cols[variant % 3]
	c(&"vc_paint", body)
	# trapezoid body: wider at the top-back
	var prof := PackedVector2Array([Vector2(-0.5, 0.15), Vector2(0.45, 0.15), Vector2(0.6, 1.22), Vector2(-0.6, 1.22)])
	b.push(Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3.ZERO))
	b.prism(prof, -0.98, 0.98)
	b.pop()
	c(&"vc_paint", body.darkened(0.2))
	bx(Vector3(0, 1.24, 0), Vector3(2.0, 0.06, 1.26))          # top lip
	bx(Vector3(0, 0.55, 0.5), Vector3(2.0, 0.12, 0.08))        # front rib
	if lod < 2:
		c(&"vc_plastic", Color(0.08, 0.08, 0.08))
		b.box_basis(Vector3(-0.49, 1.33, -0.02), Vector3(0.96, 0.05, 1.28), Basis(Vector3.RIGHT, -0.12))
		b.box_basis(Vector3(0.49, 1.3, 0.0), Vector3(0.96, 0.05, 1.28), Basis(Vector3.RIGHT, -0.03))
		for x in [-0.75, 0.75]:
			wheel_x(Vector3(x, 0.08, 0.35), 0.075, 0.05, BLACK, GALV)
			wheel_x(Vector3(x, 0.08, -0.35), 0.075, 0.05, BLACK, GALV)
	if hi():
		c(&"vc_metal", body.darkened(0.4))
		bx(Vector3(-1.02, 0.85, 0), Vector3(0.06, 0.18, 0.9))      # fork pockets
		bx(Vector3(1.02, 0.85, 0), Vector3(0.06, 0.18, 0.9))
		c(&"vc_paint", WHITE)
		face_z(-0.4, 0.75, 0.4, 0.95, 0.531)


func bench() -> void:
	var slat_col := WOOD if variant % 2 == 0 else Color(0.2, 0.4, 0.25)
	c(&"vc_metal", DARK_METAL)
	for x in [-0.78, 0.78]:
		bmm(Vector3(x - 0.03, 0.0, 0.18), Vector3(x + 0.03, 0.43, 0.24))      # front leg
		b.beam(Vector3(x, 0.0, -0.22), Vector3(x, 0.86, -0.3), 0.06, 0.05)    # back leg / back support
		bmm(Vector3(x - 0.03, 0.38, -0.25), Vector3(x + 0.03, 0.43, 0.24))    # seat rail
		if lod < 2:
			b.beam(Vector3(x, 0.62, -0.18), Vector3(x, 0.62, 0.22), 0.05, 0.04)  # armrest
			b.beam(Vector3(x, 0.43, 0.2), Vector3(x, 0.62, 0.2), 0.04, 0.04)
	c(&"vc_wood", slat_col)
	var n := 5 if lod < 2 else 2
	for i in n:
		var z := lerpf(0.2, -0.2, float(i) / float(n - 1))
		bmm(Vector3(-0.9, 0.43, z - 0.04), Vector3(0.9, 0.465, z + 0.04))
	var nb := 3 if lod < 2 else 1
	for i in nb:
		var y := 0.55 + float(i) * 0.11
		var z := -0.235 - (y - 0.5) * 0.12
		b.box_basis(Vector3(0, y, z), Vector3(1.8, 0.08, 0.035), Basis(Vector3.RIGHT, -0.12))


func street_lamp() -> void:
	c(&"vc_rough", CONCRETE)
	vcyl(0.0, 0.0, 0.0, 0.25, 0.2, 10)
	c(&"s_metal8", DARK_METAL)
	vcyl(0.0, 0.0, 0.25, 6.6, 0.1, 12, false)
	b.cylinder(Vector3(0, 6.6, 0), Vector3(0, 6.75, 0), 0.07, 0.055, sg(10), false, true)
	if lod < 2:
		vcyl(0.0, 0.0, 0.25, 0.9, 0.13, 12, false)            # base shroud
		cyl(Vector3(0, 0.9, 0), Vector3(0, 1.0, 0), 0.13, 0.1, 12, false)
	# curved arm towards +Z
	var pts: Array[Vector3] = [Vector3(0, 6.35, 0), Vector3(0, 6.75, 0.25), Vector3(0, 6.9, 0.7), Vector3(0, 6.88, 1.25)]
	var segs := 3 if lod < 2 else 1
	for i in segs:
		var i0 := i if segs == 3 else 0
		var i1 := i + 1 if segs == 3 else 3
		cyl(pts[i0], pts[i1], 0.05, 0.045, 8)
	# luminaire head (cobra head)
	c(&"s_paint8", Color(0.3, 0.31, 0.33))
	b.box_basis(Vector3(0, 6.86, 1.35), Vector3(0.34, 0.1, 0.62), Basis(Vector3.RIGHT, 0.05))
	if lod < 2:
		bx(Vector3(0, 6.93, 1.3), Vector3(0.26, 0.06, 0.45))
	c(&"s_emissive8", Color(1.0, 0.86, 0.6))
	b.push(Transform3D(Basis(Vector3.RIGHT, 0.05), Vector3(0, 6.805, 1.37)))
	face_y(-0.13, -0.24, 0.13, 0.24, 0.0)
	b.quad(Vector3(-0.13, 0.0, -0.24), Vector3(0.13, 0.0, -0.24), Vector3(0.13, 0.0, 0.24), Vector3(-0.13, 0.0, 0.24))
	b.pop()


## Pole at the origin, mast arm along +Z over the road; signal heads face +X (towards traffic that
## drives along −X under the arm). variant 0 = green lit, 1 = amber, 2 = red.
func traffic_light() -> void:
	c(&"vc_rough", CONCRETE)
	vcyl(0.0, 0.0, 0.0, 0.2, 0.25, 10)
	c(&"s_metal8", Color(0.36, 0.38, 0.38))
	vcyl(0.0, 0.0, 0.2, 6.0, 0.12, 12)
	cyl(Vector3(0, 5.6, 0), Vector3(0, 5.75, 3.4), 0.07, 0.05, 8)
	if lod < 2:
		b.beam(Vector3(0, 4.9, 0.05), Vector3(0, 5.65, 1.6), 0.04, 0.04)   # brace
		bx(Vector3(0.12, 1.1, 0), Vector3(0.12, 0.3, 0.2))                   # push button box
	_signal_head(Vector3(0.0, 5.2, 3.2))
	if lod < 2:
		_signal_head(Vector3(0.0, 5.25, 1.9))
		_signal_head(Vector3(0.1, 3.0, 0.0))


func _signal_head(p: Vector3) -> void:
	c(&"s_paint8", Color(0.12, 0.12, 0.1) if variant % 2 == 0 else Color(0.85, 0.7, 0.1))
	bx(p + Vector3(0.0, -0.45, 0.0), Vector3(0.26, 0.9, 0.3))
	if lod < 2:
		c(&"s_paint8", Color(0.08, 0.08, 0.08))
		bx(p + Vector3(-0.005, -0.45, 0.0), Vector3(0.24, 1.0, 0.42))    # backplate
	var lit := 2 - (variant % 3)                                       # index from the top: 0 red,1 amber,2 green
	var lens_cols := [Color(1.0, 0.1, 0.05), Color(1.0, 0.6, 0.05), Color(0.1, 1.0, 0.45)]
	for k in 3:
		var y := p.y - 0.15 - float(k) * 0.29
		var on := k == lit
		var lc: Color = lens_cols[k]
		c(&"s_emissive8", lc if on else lc.darkened(0.88))
		b.disc(Vector3(p.x + 0.135, y, p.z), Vector3.RIGHT, 0.1, sg(14))
		if hi():
			c(&"s_paint8", Color(0.08, 0.08, 0.08))
			b.box_basis(Vector3(p.x + 0.2, y + 0.08, p.z), Vector3(0.14, 0.02, 0.24), Basis(Vector3.BACK, 0.25))


func stop_sign() -> void:
	c(&"s_metal3", GALV)
	square_post(0.0, -0.03, 0.0, 2.15, 0.05)
	var oct := PackedVector2Array()
	for i in 8:
		var a := TAU * (float(i) + 0.5) / 8.0
		oct.append(Vector2(cos(a), sin(a)) * 0.4)
	b.push(Transform3D(Basis(), Vector3(0, 2.05, 0)))
	c(&"s_paint3", WHITE)
	b.prism(oct, -0.012, 0.0)
	var inner := PackedVector2Array()
	for p in oct:
		inner.append(p * 0.9)
	c(&"s_paint3", Color(0.72, 0.05, 0.05))
	b.prism(inner, 0.0, 0.004, false)
	c(&"s_paint3", WHITE)
	pixel_text("STOP", 0.0, 0.0, 0.006, 0.032)
	b.pop()


func road_sign() -> void:
	c(&"s_metal3", GALV)
	square_post(0.0, -0.03, 0.0, 2.5, 0.055)
	var kind := variant % 4
	b.push(Transform3D(Basis(), Vector3(0, 2.15, 0)))
	match kind:
		0:  # green guide sign
			c(&"s_paint3", Color(0.05, 0.38, 0.18))
			bx(Vector3(0, 0, 0.0), Vector3(1.2, 0.6, 0.02))
			c(&"s_paint3", WHITE)
			face_z(-0.57, -0.27, 0.57, -0.25, 0.011)
			face_z(-0.57, 0.25, 0.57, 0.27, 0.011)
			pixel_text("MAIN", -0.1, 0.07, 0.012, 0.035)
			text_bars(-0.5, 0.45, -0.12, 0.06, 0.012)
		1:  # speed limit
			c(&"s_paint3", WHITE)
			bx(Vector3(0, 0, 0.0), Vector3(0.6, 0.76, 0.02))
			c(&"s_paint3", BLACK)
			face_z(-0.27, -0.36, 0.27, -0.345, 0.011)
			face_z(-0.27, 0.345, 0.27, 0.36, 0.011)
			pixel_text("SPEED", 0.0, 0.23, 0.012, 0.022)
			pixel_text("35", 0.0, -0.08, 0.012, 0.055)
		2:  # yield triangle
			c(&"s_paint3", Color(0.75, 0.05, 0.05))
			b.prism(PackedVector2Array([Vector2(-0.45, 0.3), Vector2(0.0, -0.45), Vector2(0.45, 0.3)]), -0.01, 0.0)
			c(&"s_paint3", WHITE)
			b.prism(PackedVector2Array([Vector2(-0.27, 0.2), Vector2(0.0, -0.25), Vector2(0.27, 0.2)]), 0.0, 0.004, false)
		_:  # yellow warning diamond
			c(&"s_paint3", YELLOW)
			b.prism(PackedVector2Array([Vector2(0.0, -0.42), Vector2(0.42, 0.0), Vector2(0.0, 0.42), Vector2(-0.42, 0.0)]), -0.01, 0.0)
			c(&"s_paint3", BLACK)
			b.prism(PackedVector2Array([Vector2(-0.04, -0.2), Vector2(0.04, -0.2), Vector2(0.04, 0.12), Vector2(-0.04, 0.12)]), 0.0, 0.004, false)
			b.prism(PackedVector2Array([Vector2(-0.04, 0.17), Vector2(0.04, 0.17), Vector2(0.04, 0.25), Vector2(-0.04, 0.25)]), 0.0, 0.004, false)
	b.pop()


func fire_hydrant() -> void:
	var col := RED if variant % 2 == 0 else YELLOW
	c(&"vc_paint", col)
	lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.16, 0.0), Vector2(0.16, 0.06), Vector2(0.12, 0.08), Vector2(0.115, 0.55), Vector2(0.14, 0.57), Vector2(0.14, 0.6), Vector2(0.12, 0.62), Vector2(0.1, 0.7), Vector2(0.05, 0.75), Vector2(0.0, 0.76)]), 16, true, false)
	c(&"vc_paint", col.darkened(0.25))
	vcyl(0.0, 0.0, 0.75, 0.8, 0.025, 6)
	cyl(Vector3(0, 0.42, 0.1), Vector3(0, 0.42, 0.21), 0.065, 0.06, 12)        # pumper nozzle (+Z)
	if lod < 2:
		cyl(Vector3(0.1, 0.42, 0), Vector3(0.18, 0.42, 0), 0.045, 0.04, 10)
		cyl(Vector3(-0.1, 0.42, 0), Vector3(-0.18, 0.42, 0), 0.045, 0.04, 10)
	if hi():
		c(&"vc_metal", Color(0.4, 0.38, 0.35))
		for i in 6:
			var a := TAU * float(i) / 6.0
			vcyl(cos(a) * 0.14, sin(a) * 0.14, 0.055, 0.08, 0.012, 6)
		c(&"vc_metal", Color(0.3, 0.3, 0.3))
		b.box_basis(Vector3(0, 0.42, 0.215), Vector3(0.05, 0.05, 0.02), Basis(Vector3.BACK, PI * 0.25))


func mailbox() -> void:
	if variant % 2 == 0:
		# blue collection box on legs
		var blue := Color(0.1, 0.22, 0.52)
		c(&"vc_paint", blue)
		for x in [-0.18, 0.18]:
			for z in [-0.18, 0.18]:
				bmm(Vector3(x - 0.025, 0.0, z - 0.025), Vector3(x + 0.025, 0.25, z + 0.025))
		bx(Vector3(0, 0.62, 0), Vector3(0.46, 0.75, 0.46))
		lathe(Vector3(0, 0.995, 0), PackedVector2Array([Vector2(0.23, 0.0), Vector2(0.2, 0.12), Vector2(0.12, 0.18), Vector2(0.0, 0.2)]), 14, false, false, Vector3.UP)
		c(&"vc_paint", blue.darkened(0.3))
		bx(Vector3(0, 0.88, 0.235), Vector3(0.3, 0.1, 0.03))       # pull-down slot
		if hi():
			c(&"vc_paint", WHITE)
			face_z(-0.12, 0.55, 0.12, 0.7, 0.231)
			pixel_text("US", 0.0, 0.47, 0.231, 0.02)
	else:
		# residential post mailbox with a red flag
		c(&"vc_wood", Color(0.45, 0.32, 0.2))
		bmm(Vector3(-0.05, 0.0, -0.05), Vector3(0.05, 1.0, 0.05))
		bx(Vector3(0, 1.0, 0), Vector3(0.22, 0.04, 0.5))
		c(&"vc_metal", Color(0.25, 0.26, 0.27))
		bx(Vector3(0, 1.1, 0), Vector3(0.22, 0.16, 0.48))
		b.cylinder(Vector3(0, 1.18, -0.24), Vector3(0, 1.18, 0.24), 0.11, 0.11, sg(12), true, true)
		c(&"vc_paint", RED)
		bx(Vector3(0.12, 1.22, -0.08), Vector3(0.015, 0.2, 0.03))
		bx(Vector3(0.12, 1.3, -0.03), Vector3(0.015, 0.06, 0.1))


func newspaper_box() -> void:
	var cols := [Color(0.7, 0.1, 0.08), Color(0.12, 0.3, 0.6), Color(0.85, 0.7, 0.1)]
	var col: Color = cols[variant % 3]
	c(&"vc_metal", DARK_METAL)
	bmm(Vector3(-0.04, 0.0, -0.04), Vector3(0.04, 0.42, 0.04))
	bx(Vector3(0, 0.02, 0), Vector3(0.36, 0.04, 0.36))
	c(&"vc_paint", col)
	bx(Vector3(0, 0.75, 0), Vector3(0.46, 0.66, 0.42))
	b.box_basis(Vector3(0, 1.08, -0.02), Vector3(0.47, 0.05, 0.46), Basis(Vector3.RIGHT, -0.12))
	c(&"vc_glass", Color(0.8, 0.85, 0.9))
	face_z(-0.18, 0.78, 0.18, 1.0, 0.212)
	if lod < 2:
		c(&"vc_paint", WHITE)
		face_z(-0.17, 0.79, 0.17, 0.99, 0.2105)
		c(&"vc_metal", GALV)
		bx(Vector3(0.12, 0.62, 0.215), Vector3(0.08, 0.12, 0.02))   # coin mech
		bx(Vector3(0.0, 0.72, 0.22), Vector3(0.22, 0.025, 0.03))   # handle
	if hi():
		c(&"vc_paint", Color(0.15, 0.15, 0.15))
		text_bars(-0.15, 0.15, 0.95, 0.025, 0.212)
		text_bars(-0.15, 0.1, 0.9, 0.015, 0.212)


func billboard() -> void:
	c(&"vc_rough", CONCRETE)
	for x in [-2.0, 2.0]:
		vcyl(x, 0.0, 0.0, 0.3, 0.35, 10)
	c(&"s_metal8", Color(0.42, 0.43, 0.44))
	for x in [-2.0, 2.0]:
		vcyl(x, 0.0, 0.3, 6.2, 0.18, 12)
	bx(Vector3(0, 6.15, -0.1), Vector3(8.0, 0.25, 0.25))
	bx(Vector3(0, 6.0, 0.35), Vector3(7.6, 0.06, 0.9))                  # catwalk
	if lod < 2:
		for i in 9:
			var x := -3.6 + float(i) * 0.9
			bx(Vector3(x, 6.4, 0.78), Vector3(0.04, 0.8, 0.04))         # railing posts
		bx(Vector3(0, 6.78, 0.78), Vector3(7.6, 0.05, 0.05))
		for x in [-2.6, 0.0, 2.6]:
			b.beam(Vector3(x, 9.6, 0.02), Vector3(x, 9.95, 0.95), 0.05, 0.05)  # light arms
	c(&"s_paint8", Color(0.2, 0.2, 0.22))
	bx(Vector3(0, 8.05, -0.12), Vector3(8.0, 4.2, 0.12))               # panel frame
	# advert artwork (vertex coloured quads)
	var palettes := [
		[Color(0.95, 0.8, 0.1), Color(0.85, 0.1, 0.1), Color(0.1, 0.1, 0.12)],
		[Color(0.1, 0.45, 0.75), Color(0.95, 0.95, 0.95), Color(0.95, 0.55, 0.1)],
		[Color(0.1, 0.55, 0.3), Color(0.98, 0.9, 0.7), Color(0.6, 0.1, 0.4)],
		[Color(0.12, 0.12, 0.14), Color(0.9, 0.2, 0.25), Color(0.9, 0.9, 0.9)],
	]
	var pal: Array = palettes[variant % 4]
	c(&"s_paint8", pal[0])
	face_z(-3.9, 6.05, 3.9, 10.05, -0.055)
	c(&"s_paint8", pal[1])
	if variant % 2 == 0:
		b.push(Transform3D(Basis(Vector3.BACK, 0.0), Vector3(2.1, 8.1, -0.05)))
		b.disc(Vector3.ZERO, Vector3.BACK, 1.5, sg(24))
		b.pop()
	else:
		face_z(-3.9, 6.05, 3.9, 7.0, -0.05)
	c(&"s_paint8", pal[2])
	pixel_text("STORM", -1.4, 9.1, -0.045, 0.16)
	text_bars(-3.5, 0.2, 7.9, 0.28, -0.045)
	text_bars(-3.5, -0.6, 7.4, 0.16, -0.045)
	if lod < 2:
		c(&"s_emissive8", Color(1.0, 0.95, 0.85))
		for x in [-2.6, 0.0, 2.6]:
			bx(Vector3(x, 9.95, 0.98), Vector3(0.5, 0.08, 0.2))


func bus_stop() -> void:
	c(&"vc_metal", Color(0.3, 0.32, 0.34))
	for x in [-1.95, 1.95]:
		for z in [-0.7, 0.55]:
			bmm(Vector3(x - 0.04, 0.0, z - 0.04), Vector3(x + 0.04, 2.45, z + 0.04))
	c(&"vc_paint", Color(0.2, 0.22, 0.25))
	b.box_basis(Vector3(0, 2.5, -0.05), Vector3(4.1, 0.1, 1.6), Basis(Vector3.RIGHT, 0.06))
	bx(Vector3(0, 0.12, -0.72), Vector3(3.9, 0.05, 0.05))
	bx(Vector3(0, 2.38, -0.72), Vector3(3.9, 0.05, 0.05))
	c(&"vc_glass", Color(0.85, 0.92, 0.95))
	b.quad2(Vector3(-1.9, 0.15, -0.72), Vector3(1.9, 0.15, -0.72), Vector3(1.9, 2.35, -0.72), Vector3(-1.9, 2.35, -0.72))
	b.quad2(Vector3(-1.95, 0.15, -0.65), Vector3(-1.95, 0.15, 0.5), Vector3(-1.95, 2.35, 0.5), Vector3(-1.95, 2.35, -0.65))
	# ad light box on the right side
	c(&"vc_paint", Color(0.2, 0.22, 0.25))
	bx(Vector3(1.95, 1.3, -0.05), Vector3(0.14, 2.0, 1.2))
	c(&"vc_glow", Color(0.95, 0.9, 0.75))
	b.quad(Vector3(2.025, 0.4, 0.5), Vector3(2.025, 0.4, -0.6), Vector3(2.025, 2.2, -0.6), Vector3(2.025, 2.2, 0.5))
	c(&"vc_wood", WOOD)
	bx(Vector3(-0.3, 0.45, -0.5), Vector3(2.4, 0.05, 0.35))
	if lod < 2:
		c(&"vc_metal", DARK_METAL)
		for x in [-1.3, 0.7]:
			bx(Vector3(x, 0.22, -0.5), Vector3(0.05, 0.45, 0.3))
		c(&"vc_paint", Color(0.1, 0.35, 0.7))
		bx(Vector3(-1.6, 2.75, 0.62), Vector3(0.5, 0.35, 0.03))       # route sign
		c(&"vc_paint", WHITE)
		pixel_text("BUS", -1.6, 2.75, 0.633, 0.035)


func cardboard_box() -> void:
	var col := Color(0.62, 0.45, 0.28) if variant % 2 == 0 else Color(0.7, 0.55, 0.36)
	c(&"vc_rough", col)
	bx(Vector3(0, 0.19, 0), Vector3(0.5, 0.38, 0.4))
	if lod < 2:
		c(&"vc_rough", col.darkened(0.08))
		b.box_basis(Vector3(0, 0.395, 0.27), Vector3(0.48, 0.006, 0.16), Basis(Vector3.RIGHT, 0.5))
		b.box_basis(Vector3(0, 0.395, -0.27), Vector3(0.48, 0.006, 0.16), Basis(Vector3.RIGHT, -0.5))
	if hi():
		c(&"vc_plastic", Color(0.75, 0.62, 0.4))
		face_y(-0.25, -0.03, 0.25, 0.03, 0.382)
		c(&"vc_paint", Color(0.15, 0.12, 0.1))
		text_bars(-0.18, 0.1, 0.25, 0.03, 0.201)


func fence_segment() -> void:
	var picket := variant % 2 == 0
	var col := WHITE if picket else Color(0.5, 0.36, 0.22)
	c(&"vc_wood", col)
	for x in [-1.2, 1.2]:
		bmm(Vector3(x - 0.05, 0.0, -0.05), Vector3(x + 0.05, 1.2, 0.05))
		if lod < 2:
			_post_cap(x)
	bmm(Vector3(-1.2, 0.25, -0.04), Vector3(1.2, 0.33, 0.0))
	bmm(Vector3(-1.2, 0.85, -0.04), Vector3(1.2, 0.93, 0.0))
	var n := 11 if lod == 0 else (6 if lod == 1 else 0)
	if lod == 2:
		bmm(Vector3(-1.2, 0.08, 0.0), Vector3(1.2, 1.05, 0.02))
		return
	for i in n:
		var x := lerpf(-1.05, 1.05, float(i) / float(n - 1))
		var w := 0.09 if picket else 0.14
		b.prism(PackedVector2Array([Vector2(x - w * 0.5, 0.06), Vector2(x + w * 0.5, 0.06), Vector2(x + w * 0.5, 1.02), Vector2(x, 1.1), Vector2(x - w * 0.5, 1.02)]), 0.0, 0.022)


func _post_cap(x: float) -> void:
	b.prism(PackedVector2Array([Vector2(x - 0.06, 1.2), Vector2(x + 0.06, 1.2), Vector2(x, 1.27)]), -0.06, 0.06)


func flower_bed() -> void:
	c(&"vc_rough", Color(0.55, 0.32, 0.24) if variant % 2 == 0 else Color(0.62, 0.6, 0.56))
	bmm(Vector3(-1.0, 0.0, -0.5), Vector3(1.0, 0.32, -0.42))
	bmm(Vector3(-1.0, 0.0, 0.42), Vector3(1.0, 0.32, 0.5))
	bmm(Vector3(-1.0, 0.0, -0.42), Vector3(-0.92, 0.32, 0.42))
	bmm(Vector3(0.92, 0.0, -0.42), Vector3(1.0, 0.32, 0.42))
	c(&"vc_rough", Color(0.25, 0.17, 0.11))
	face_y(-0.92, -0.42, 0.92, 0.42, 0.28)
	var flower_cols := [Color(0.9, 0.15, 0.2), Color(0.95, 0.8, 0.1), Color(0.7, 0.2, 0.75), Color(1.0, 0.95, 0.95), Color(0.95, 0.45, 0.1)]
	var plants := 14 if lod == 0 else (6 if lod == 1 else 3)
	for i in plants:
		var p := Vector3(rng.randf_range(-0.78, 0.78), 0.3, rng.randf_range(-0.3, 0.3))
		c(&"vc_leaves", Color(0.2, 0.42, 0.14).darkened(rng.randf_range(0.0, 0.3)))
		b.blob(p + Vector3(0, 0.06, 0), Vector3(0.13, 0.1, 0.13), sg(8), maxi(sg(8) >> 1, 3), rng, 0.25)
		if lod < 2:
			c(&"vc_paint", flower_cols[rng.randi() % flower_cols.size()])
			for k in 3:
				var fp := p + Vector3(rng.randf_range(-0.09, 0.09), rng.randf_range(0.13, 0.2), rng.randf_range(-0.09, 0.09))
				b.ellipsoid(fp, Vector3(0.035, 0.02, 0.035), 6, 3)


func bicycle() -> void:
	var cols := [Color(0.75, 0.1, 0.1), Color(0.1, 0.3, 0.7), Color(0.12, 0.12, 0.12)]
	var frame: Color = cols[variant % 3]
	var r := 0.34
	var wf := Vector3(0, r, 0.52)
	var wr := Vector3(0, r, -0.52)
	for wc in [wf, wr]:
		c(&"vc_rubber", BLACK)
		b.torus(wc, Vector3.RIGHT, r - 0.02, 0.022, sg(24), maxi(sg(8) >> 1, 3))
		if lod < 2:
			c(&"vc_chrome", GALV)
			b.torus(wc, Vector3.RIGHT, r - 0.05, 0.008, sg(20), 3)
			vcyl(wc.x, wc.z, wc.y - 0.03, wc.y + 0.03, 0.03, 8)
		if hi():
			for k in 8:
				var a := TAU * float(k) / 8.0
				b.beam(wc, wc + Vector3(0, cos(a), sin(a)) * (r - 0.05), 0.004, 0.004)
	c(&"vc_paint", frame)
	var bb := Vector3(0, 0.3, -0.05)      # bottom bracket
	var seat := Vector3(0, 0.78, -0.2)
	var head := Vector3(0, 0.8, 0.38)
	cyl(bb, seat, 0.02, 0.02, 8)
	cyl(seat + Vector3(0, -0.04, 0), head, 0.02, 0.02, 8)
	cyl(bb, head + Vector3(0, -0.1, 0), 0.022, 0.022, 8)
	cyl(bb, wr, 0.014, 0.014, 6)
	cyl(seat + Vector3(0, -0.03, 0), wr, 0.012, 0.012, 6)
	cyl(head + Vector3(0, 0.08, 0), wf, 0.016, 0.016, 8)
	c(&"vc_metal", DARK_METAL)
	cyl(head + Vector3(0, 0.08, 0), head + Vector3(0, 0.16, -0.03), 0.015, 0.015, 6)
	cyl(head + Vector3(-0.25, 0.16, -0.03), head + Vector3(0.25, 0.16, -0.03), 0.012, 0.012, 6)
	c(&"vc_rubber", BLACK)
	b.box_basis(seat + Vector3(0, 0.05, 0), Vector3(0.12, 0.05, 0.25), Basis())
	if hi():
		c(&"vc_metal", DARK_METAL)
		b.torus(bb, Vector3.RIGHT, 0.09, 0.008, 14, 3)
		cyl(bb + Vector3(-0.08, 0, 0), bb + Vector3(0.08, 0, 0), 0.01, 0.01, 6)
		bx(bb + Vector3(0.1, -0.12, 0.0), Vector3(0.08, 0.02, 0.04))
		bx(bb + Vector3(-0.1, 0.12, 0.0), Vector3(0.08, 0.02, 0.04))


func shopping_cart() -> void:
	c(&"vc_chrome", Color(0.75, 0.77, 0.8))
	var y0 := 0.42
	var y1 := 0.95
	# basket outline (tapered: narrower at the front)
	var corners := [Vector3(-0.27, y0, -0.42), Vector3(0.27, y0, -0.42), Vector3(0.22, y0, 0.42), Vector3(-0.22, y0, 0.42)]
	var top := [Vector3(-0.3, y1, -0.46), Vector3(0.3, y1, -0.46), Vector3(0.27, y1, 0.48), Vector3(-0.27, y1, 0.48)]
	for i in 4:
		cyl(corners[i], corners[(i + 1) % 4], 0.008, 0.008, 4, false)
		cyl(top[i], top[(i + 1) % 4], 0.01, 0.01, 4, false)
		cyl(corners[i], top[i], 0.008, 0.008, 4, false)
	var bars := 7 if lod == 0 else (3 if lod == 1 else 0)
	for k in bars:
		var t := float(k + 1) / float(bars + 1)
		for side in [0, 2]:
			var a: Vector3 = (corners[side] as Vector3).lerp(corners[side + 1], t)
			var bt: Vector3 = (top[side] as Vector3).lerp(top[side + 1], t)
			cyl(a, bt, 0.005, 0.005, 3, false)
		for side in [1, 3]:
			var a2: Vector3 = (corners[side] as Vector3).lerp(corners[(side + 1) % 4], t)
			var bt2: Vector3 = (top[side] as Vector3).lerp(top[(side + 1) % 4], t)
			cyl(a2, bt2, 0.005, 0.005, 3, false)
		var yy := lerpf(y0, y1, t)
		cyl(Vector3(-0.28, yy, -0.44), Vector3(-0.25, yy, 0.45), 0.005, 0.005, 3, false)
		cyl(Vector3(0.28, yy, -0.44), Vector3(0.25, yy, 0.45), 0.005, 0.005, 3, false)
	if lod == 2:
		c(&"vc_chrome", Color(0.7, 0.72, 0.75))
		b.quad2(corners[0], corners[1], top[1], top[0])
	# chassis + handle
	cyl(Vector3(-0.22, 0.1, -0.4), Vector3(-0.18, 0.1, 0.42), 0.012, 0.012, 6)
	cyl(Vector3(0.22, 0.1, -0.4), Vector3(0.18, 0.1, 0.42), 0.012, 0.012, 6)
	cyl(Vector3(-0.24, 0.1, -0.42), Vector3(-0.27, y0, -0.42), 0.012, 0.012, 6)
	cyl(Vector3(0.24, 0.1, -0.42), Vector3(0.27, y0, -0.42), 0.012, 0.012, 6)
	cyl(Vector3(-0.3, y1, -0.46), Vector3(-0.3, y1 + 0.05, -0.55), 0.012, 0.012, 6)
	cyl(Vector3(0.3, y1, -0.46), Vector3(0.3, y1 + 0.05, -0.55), 0.012, 0.012, 6)
	c(&"vc_plastic", Color(0.75, 0.1, 0.1))
	cyl(Vector3(-0.31, y1 + 0.05, -0.55), Vector3(0.31, y1 + 0.05, -0.55), 0.018, 0.018, 8)
	for p in [Vector3(-0.2, 0.05, -0.38), Vector3(0.2, 0.05, -0.38), Vector3(-0.17, 0.05, 0.38), Vector3(0.17, 0.05, 0.38)]:
		wheel_x(p, 0.05, 0.03, Color(0.15, 0.15, 0.15), GALV)


func traffic_cone() -> void:
	c(&"vc_plastic", Color(0.08, 0.08, 0.08))
	bx(Vector3(0, 0.015, 0), Vector3(0.4, 0.03, 0.4))
	var orange := Color(1.0, 0.42, 0.05)
	var prof := [Vector2(0.15, 0.03), Vector2(0.115, 0.25), Vector2(0.1, 0.33), Vector2(0.075, 0.47), Vector2(0.06, 0.55), Vector2(0.03, 0.7)]
	var bands := [orange, WHITE, orange, WHITE, orange]
	for i in 5:
		c(&"vc_plastic" if i % 2 == 0 else &"vc_paint", bands[i])
		lathe(Vector3.ZERO, PackedVector2Array([prof[i], prof[i + 1]]), 16, false, i == 4)


func road_barrier() -> void:
	if variant % 2 == 0:
		# water-filled plastic jersey barrier, orange / white halves
		var prof := PackedVector2Array([Vector2(-0.25, 0.0), Vector2(0.25, 0.0), Vector2(0.25, 0.12), Vector2(0.12, 0.3), Vector2(0.1, 0.95), Vector2(-0.1, 0.95), Vector2(-0.12, 0.3), Vector2(-0.25, 0.12)])
		b.push(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO))
		c(&"vc_plastic", Color(1.0, 0.45, 0.06))
		b.prism(prof, -1.0, 0.0)
		c(&"vc_plastic", WHITE)
		b.prism(prof, 0.0, 1.0)
		b.pop()
		if lod < 2:
			c(&"vc_plastic", Color(0.9, 0.9, 0.88))
			vcyl(-0.6, 0.0, 0.95, 0.99, 0.06, 8)
			vcyl(0.6, 0.0, 0.95, 0.99, 0.06, 8)
	else:
		# striped A-frame barricade with a warning lamp
		c(&"vc_metal", GALV)
		for x in [-0.9, 0.9]:
			b.beam(Vector3(x, 0.0, 0.22), Vector3(x, 0.95, 0.0), 0.05, 0.03)
			b.beam(Vector3(x, 0.0, -0.22), Vector3(x, 0.95, 0.0), 0.05, 0.03)
		for y in [0.45, 0.8]:
			c(&"vc_paint", WHITE)
			bx(Vector3(0, y, 0.03), Vector3(1.95, 0.2, 0.03))
			if lod < 2:
				c(&"vc_paint", Color(1.0, 0.42, 0.05))
				for k in 5:
					var x0 := -0.95 + float(k) * 0.4
					b.quad(Vector3(x0, y - 0.1, 0.046), Vector3(x0 + 0.14, y - 0.1, 0.046), Vector3(x0 + 0.24, y + 0.1, 0.046), Vector3(x0 + 0.1, y + 0.1, 0.046))
		c(&"vc_emissive", Color(1.0, 0.6, 0.1))
		vcyl(0.8, 0.03, 0.9, 1.0, 0.05, 10)


func power_pole() -> void:
	c(&"s_wood8", Color(0.34, 0.26, 0.19))
	vcyl(0.0, 0.0, 0.0, 10.0, 0.16, 12)
	b.cylinder(Vector3(0, 9.98, 0), Vector3(0, 10.0, 0), 0.155, 0.155, sg(12), false, true)
	bx(Vector3(0, 9.3, 0), Vector3(2.2, 0.12, 0.1))                    # cross-arm
	if lod < 2:
		b.beam(Vector3(0, 8.7, 0.08), Vector3(-0.7, 9.25, 0.08), 0.05, 0.03)   # braces
		b.beam(Vector3(0, 8.7, 0.08), Vector3(0.7, 9.25, 0.08), 0.05, 0.03)
	c(&"s_paint8", Color(0.55, 0.65, 0.6))
	for x in [-1.0, -0.4, 0.4, 1.0]:
		lathe(Vector3(x, 9.36, 0), PackedVector2Array([Vector2(0.03, 0.0), Vector2(0.06, 0.04), Vector2(0.03, 0.07), Vector2(0.055, 0.1), Vector2(0.03, 0.14), Vector2(0.0, 0.16)]), 8, true, false)
	if variant % 2 == 0 and lod < 2:
		c(&"s_metal8", Color(0.5, 0.52, 0.5))
		vcyl(0.0, 0.32, 7.2, 8.2, 0.24, 14)                            # transformer can
		b.cylinder(Vector3(0, 8.2, 0.32), Vector3(0, 8.28, 0.32), 0.24, 0.18, sg(14), false, true)
		bx(Vector3(0, 7.9, 0.14), Vector3(0.12, 0.4, 0.06))
	if hi():
		c(&"s_metal8", GALV)
		for k in 8:
			bx(Vector3(0.0, 0.8 + float(k) * 0.45, 0.16), Vector3(0.08, 0.02, 0.06))   # climbing steps


func picnic_table() -> void:
	c(&"vc_wood", Color(0.52, 0.37, 0.22))
	var n := 5 if lod < 2 else 1
	for i in n:
		var z := lerpf(-0.36, 0.36, float(i) / float(maxi(n - 1, 1))) if n > 1 else 0.0
		var w := 0.15 if n > 1 else 0.85
		bmm(Vector3(-1.0, 0.72, z - w * 0.5 + 0.005), Vector3(1.0, 0.77, z + w * 0.5 - 0.005))
	for s in [-1.0, 1.0]:
		bmm(Vector3(-1.0, 0.42, s * 0.62 - 0.14), Vector3(1.0, 0.46, s * 0.62 + 0.14))
	for x in [-0.75, 0.75]:
		b.beam(Vector3(x, 0.0, -0.75), Vector3(x, 0.72, 0.15), 0.06, 0.12)
		b.beam(Vector3(x, 0.0, 0.75), Vector3(x, 0.72, -0.15), 0.06, 0.12)
		bmm(Vector3(x - 0.04, 0.38, -0.8), Vector3(x + 0.04, 0.42, 0.8))


func vending_machine() -> void:
	var cols := [Color(0.75, 0.08, 0.08), Color(0.08, 0.25, 0.6), Color(0.1, 0.1, 0.1)]
	var col: Color = cols[variant % 3]
	c(&"vc_paint", col)
	soft_box(Vector3(0, 0.95, -0.02), Vector3(1.0, 1.9, 0.76), 0.03)
	c(&"vc_glass", Color(0.85, 0.9, 0.95))
	face_z(-0.45, 0.65, 0.18, 1.8, 0.37)
	c(&"vc_paint", Color(0.85, 0.85, 0.85))
	face_z(-0.44, 0.66, 0.17, 1.79, 0.33)
	if lod < 2:
		var prod := [Color(0.9, 0.1, 0.1), Color(0.1, 0.6, 0.2), Color(0.95, 0.8, 0.1), Color(0.1, 0.4, 0.85), Color(0.95, 0.5, 0.1)]
		for row in 5:
			var y := 0.72 + float(row) * 0.21
			c(&"vc_metal", GALV)
			bx(Vector3(-0.135, y - 0.01, 0.29), Vector3(0.6, 0.015, 0.06))
			if hi():
				for k in 6:
					c(&"vc_plastic", prod[(row + k) % prod.size()])
					vcyl(-0.39 + float(k) * 0.1, 0.3, y, y + 0.14, 0.03, 8)
	c(&"vc_glow", Color(0.9, 0.95, 1.0))
	face_z(-0.45, 1.82, 0.45, 1.88, 0.361)
	c(&"vc_paint", col.darkened(0.4))
	bx(Vector3(0.32, 1.2, 0.37), Vector3(0.2, 0.9, 0.04))                # payment column
	bx(Vector3(-0.13, 0.3, 0.37), Vector3(0.55, 0.22, 0.04))             # delivery slot
	if hi():
		c(&"vc_glow", Color(0.3, 0.9, 0.4))
		face_z(0.26, 1.45, 0.38, 1.52, 0.392)
		c(&"vc_metal", GALV)
		for k in 9:
			bx(Vector3(0.28 + float(k % 3) * 0.04, 1.2 - floorf(float(k) / 3.0) * 0.045, 0.392), Vector3(0.03, 0.03, 0.01))


func gas_pump() -> void:
	var brand := [Color(0.8, 0.1, 0.1), Color(0.1, 0.45, 0.2), Color(0.1, 0.3, 0.7)][variant % 3] as Color
	c(&"vc_rough", CONCRETE)
	bx(Vector3(0, 0.08, 0), Vector3(0.8, 0.16, 0.6))
	c(&"vc_paint", Color(0.92, 0.92, 0.9))
	soft_box(Vector3(0, 0.92, 0), Vector3(0.72, 1.52, 0.48), 0.03)
	c(&"vc_paint", brand)
	bx(Vector3(0, 1.62, 0), Vector3(0.74, 0.24, 0.5))
	bx(Vector3(0, 0.3, 0), Vector3(0.73, 0.1, 0.49))
	for side in [1.0, -1.0]:
		var z: float = side * 0.245
		c(&"vc_glow", Color(0.3, 0.85, 0.5))
		b.push(Transform3D(Basis(Vector3.UP, 0.0 if side > 0.0 else PI), Vector3.ZERO))
		face_z(-0.25, 1.15, 0.05, 1.38, 0.243)
		c(&"vc_paint", Color(0.1, 0.1, 0.12))
		face_z(-0.27, 1.13, 0.07, 1.4, 0.242)
		b.pop()
		if lod < 2:
			c(&"vc_rubber", Color(0.08, 0.08, 0.08))
			bx(Vector3(0.22, 0.9, z + side * 0.04), Vector3(0.1, 0.22, 0.06))      # holster + nozzle
			cyl(Vector3(0.22, 0.82, z + side * 0.06), Vector3(0.33, 0.5, z + side * 0.12), 0.015, 0.015, 6)
			cyl(Vector3(0.33, 0.5, z + side * 0.12), Vector3(0.36, 1.45, z + side * 0.05), 0.015, 0.015, 6)
		if hi():
			c(&"vc_paint", Color(0.85, 0.85, 0.2))
			for k in 3:
				bx(Vector3(-0.2 + float(k) * 0.12, 0.98, z + side * 0.005), Vector3(0.08, 0.05, 0.01))
	c(&"vc_paint", WHITE)
	pixel_text("GAS", 0.0, 1.62, 0.252, 0.03)


func pallet() -> void:
	c(&"vc_wood", Color(0.62, 0.48, 0.32) if variant % 2 == 0 else Color(0.5, 0.38, 0.25))
	var nt := 7 if lod < 2 else 1
	for i in nt:
		if nt == 1:
			bmm(Vector3(-0.6, 0.125, -0.5), Vector3(0.6, 0.15, 0.5))
			break
		var z := lerpf(-0.44, 0.44, float(i) / float(nt - 1))
		bmm(Vector3(-0.6, 0.125, z - 0.05), Vector3(0.6, 0.15, z + 0.05))
	for x in [-0.55, 0.0, 0.55]:
		bmm(Vector3(x - 0.045, 0.02, -0.5), Vector3(x + 0.045, 0.125, 0.5))
	if lod < 2:
		for z in [-0.45, 0.0, 0.45]:
			bmm(Vector3(-0.6, 0.0, z - 0.05), Vector3(0.6, 0.02, z + 0.05))


func barrel() -> void:
	var cols := [Color(0.1, 0.25, 0.55), Color(0.7, 0.12, 0.08), Color(0.42, 0.25, 0.13), Color(0.9, 0.7, 0.1)]
	var col: Color = cols[variant % 4]
	c(&"vc_paint", col)
	lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.27, 0.0), Vector2(0.285, 0.02), Vector2(0.285, 0.88), Vector2(0.27, 0.9)]), 18, true, true)
	if lod < 2:
		c(&"vc_paint", col.darkened(0.25))
		for y in [0.3, 0.6]:
			b.torus(Vector3(0, y, 0), Vector3.UP, 0.287, 0.012, sg(18), 4)
	if hi():
		c(&"vc_metal", GALV)
		vcyl(0.12, 0.05, 0.9, 0.915, 0.03, 8)
		vcyl(-0.15, -0.02, 0.9, 0.912, 0.02, 8)
		if variant % 4 == 3:
			c(&"vc_paint", BLACK)
			b.push(Transform3D(Basis(Vector3.UP, 0.0), Vector3.ZERO))
			b.prism(PackedVector2Array([Vector2(-0.1, 0.38), Vector2(0.1, 0.38), Vector2(0.0, 0.55)]), 0.287, 0.29, false)
			b.pop()


func tire() -> void:
	b.push(Transform3D(Basis(), Vector3(0, 0.35, 0)))
	c(&"vc_rubber", Color(0.06, 0.06, 0.06))
	lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.22, -0.1), Vector2(0.3, -0.12), Vector2(0.345, -0.1), Vector2(0.35, 0.0), Vector2(0.345, 0.1), Vector2(0.3, 0.12), Vector2(0.22, 0.1)]), 24, false, false, Vector3.BACK)
	b.cylinder(Vector3(0, 0, 0.1), Vector3(0, 0, -0.1), 0.22, 0.22, sg(24), false, false)
	if hi():
		for k in 24:
			var a := TAU * float(k) / 24.0
			b.box_basis(Vector3(cos(a), sin(a), 0.0) * 0.352, Vector3(0.012, 0.04, 0.2), Basis(Vector3.BACK, a))
	b.pop()


func bbq_grill() -> void:
	c(&"vc_metal", DARK_METAL)
	for x in [-0.25, 0.25]:
		for z in [-0.22, 0.22]:
			bmm(Vector3(x - 0.02, 0.0, z - 0.02), Vector3(x + 0.02, 0.8, z + 0.02))
	bx(Vector3(0, 0.25, 0), Vector3(0.54, 0.02, 0.48))
	c(&"vc_paint", Color(0.12, 0.12, 0.12))
	bx(Vector3(0, 0.83, 0), Vector3(0.6, 0.12, 0.5))
	b.cylinder(Vector3(-0.3, 0.89, 0), Vector3(0.3, 0.89, 0), 0.25, 0.25, sg(16), true, true)
	c(&"vc_metal", GALV)
	bx(Vector3(-0.44, 0.84, 0), Vector3(0.28, 0.025, 0.4))
	bx(Vector3(0.44, 0.84, 0), Vector3(0.28, 0.025, 0.4))
	if lod < 2:
		cyl(Vector3(-0.22, 1.02, 0.27), Vector3(0.22, 1.02, 0.27), 0.012, 0.012, 6)
		c(&"vc_paint", Color(0.85, 0.85, 0.85))
		lathe(Vector3(0.1, 0.27, 0), PackedVector2Array([Vector2(0.15, 0.0), Vector2(0.15, 0.32), Vector2(0.08, 0.4), Vector2(0.02, 0.42)]), 12, true, true)
		wheel_x(Vector3(-0.27, 0.07, -0.22), 0.07, 0.04, BLACK, GALV)
		wheel_x(Vector3(0.27, 0.07, -0.22), 0.07, 0.04, BLACK, GALV)
	if hi():
		c(&"vc_paint", Color(0.3, 0.3, 0.3))
		for k in 3:
			vcyl(-0.2 + float(k) * 0.08, 0.255, 0.77, 0.79, 0.015, 8)


func lawn_chair() -> void:
	var col := [WHITE, Color(0.15, 0.4, 0.2), Color(0.2, 0.3, 0.6)][variant % 3] as Color
	c(&"vc_plastic", col)
	b.box_basis(Vector3(0, 0.42, 0.02), Vector3(0.48, 0.035, 0.46), Basis(Vector3.RIGHT, -0.05))
	b.box_basis(Vector3(0, 0.62, -0.24), Vector3(0.46, 0.4, 0.03), Basis(Vector3.RIGHT, -0.18))
	for x in [-0.22, 0.22]:
		b.beam(Vector3(x, 0.0, 0.22), Vector3(x, 0.42, 0.2), 0.035, 0.035)
		b.beam(Vector3(x, 0.0, -0.24), Vector3(x, 0.42, -0.2), 0.035, 0.035)
		if lod < 2:
			bx(Vector3(x * 1.08, 0.6, 0.0), Vector3(0.05, 0.03, 0.42))
			b.beam(Vector3(x * 1.08, 0.42, 0.18), Vector3(x * 1.08, 0.6, 0.18), 0.03, 0.03)
	if hi():
		c(&"vc_plastic", col.darkened(0.1))
		for k in 4:
			bx(Vector3(0, 0.5 + float(k) * 0.08, -0.255 + float(k) * 0.015), Vector3(0.36, 0.012, 0.02))


func siren_pole() -> void:
	c(&"vc_rough", CONCRETE)
	vcyl(0.0, 0.0, 0.0, 0.35, 0.4, 12)
	c(&"s_metal8", GALV)
	vcyl(0.0, 0.0, 0.35, 10.9, 0.15, 12)
	b.cylinder(Vector3(0, 10.9, 0), Vector3(0, 11.0, 0), 0.15, 0.22, sg(12), false, true)
	c(&"s_paint8", Color(0.92, 0.75, 0.1))
	vcyl(0.0, 0.0, 11.0, 11.45, 0.22, 14)                               # rotator drum
	c(&"s_paint8", Color(0.35, 0.37, 0.38))
	var horns := 6 if lod < 2 else 3
	for k in horns:
		var a := TAU * float(k) / float(horns)
		var d := Vector3(cos(a), 0.0, sin(a))
		var y := 11.23 + (0.12 if k % 2 == 0 else -0.12) * (1.0 if lod < 2 else 0.0)
		b.cylinder(Vector3(0, y, 0) + d * 0.18, Vector3(0, y, 0) + d * 0.58, 0.06, 0.2, sg(10), false, true)
	c(&"s_paint8", Color(0.3, 0.32, 0.33))
	b.cylinder(Vector3(0, 11.45, 0), Vector3(0, 11.55, 0), 0.22, 0.1, sg(12), false, true)
	if lod < 2:
		c(&"vc_paint", Color(0.55, 0.58, 0.55))
		bx(Vector3(0, 2.0, 0.22), Vector3(0.45, 0.6, 0.25))                 # control cabinet
		c(&"s_paint8", Color(0.1, 0.12, 0.2))
		b.box_basis(Vector3(0, 9.0, 0.35), Vector3(0.7, 0.04, 0.5), Basis(Vector3.RIGHT, 0.6))   # solar panel
		c(&"s_metal8", GALV)
		b.beam(Vector3(0, 8.8, 0.12), Vector3(0, 8.95, 0.3), 0.04, 0.04)


func parking_meter() -> void:
	c(&"vc_metal", DARK_METAL)
	vcyl(0.0, 0.0, 0.0, 1.05, 0.035, 8)
	c(&"vc_paint", Color(0.3, 0.33, 0.35))
	soft_box(Vector3(0, 1.2, 0), Vector3(0.2, 0.3, 0.14), 0.03)
	b.ellipsoid(Vector3(0, 1.35, 0), Vector3(0.1, 0.06, 0.07), sg(10), 4)
	c(&"vc_glass", Color(0.8, 0.85, 0.85))
	face_z(-0.07, 1.22, 0.07, 1.32, 0.071)
	if hi():
		c(&"vc_glow", Color(0.3, 0.9, 0.3))
		face_z(-0.04, 1.24, 0.04, 1.28, 0.068)
		c(&"vc_metal", GALV)
		bx(Vector3(0.0, 1.12, 0.07), Vector3(0.05, 0.01, 0.01))


func puddle() -> void:
	c(&"puddle", Color(1, 1, 1))
	var w := 1.0
	var d := 0.75
	b.quad_uv(Vector3(-w, 0.01, d), Vector3(w, 0.01, d), Vector3(w, 0.01, -d), Vector3(-w, 0.01, -d), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0))


# ---------------------------------------------------------------------------- farm
func hay_bale() -> void:
	var col := Color(0.82, 0.68, 0.38) if variant % 2 == 0 else Color(0.72, 0.62, 0.36)
	c(&"vc_wood", col)
	lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.68, 0.0), Vector2(0.78, 0.08), Vector2(0.8, 0.6), Vector2(0.78, 1.12), Vector2(0.68, 1.2), Vector2(0.0, 1.2)]), 22)
	if hi():
		c(&"vc_wood", col.darkened(0.15))
		for k in 3:
			b.torus(Vector3(0, 0.3 + float(k) * 0.3, 0), Vector3.UP, 0.8, 0.008, 22, 3)
		for k in 4:
			b.torus(Vector3(0, 1.2, 0), Vector3.UP, 0.12 + float(k) * 0.14, 0.01, 18, 3)


func silo() -> void:
	var metal := variant % 2 == 0
	c(&"vc_rough", CONCRETE)
	vcyl(0.0, 0.0, 0.0, 0.4, 2.6, 20)
	if metal:
		c(&"f_metal", Color(0.78, 0.8, 0.82))
	else:
		c(&"vc_rough", Color(0.7, 0.68, 0.63))
	vcyl(0.0, 0.0, 0.4, 11.0, 2.45, 24, false)
	c(&"vc_metal" if metal else &"vc_rough", Color(0.72, 0.74, 0.76) if metal else Color(0.62, 0.6, 0.56))
	lathe(Vector3(0, 11.0, 0), PackedVector2Array([Vector2(2.5, 0.0), Vector2(2.3, 0.9), Vector2(1.6, 1.9), Vector2(0.6, 2.5), Vector2(0.3, 2.6)]), 24, false, false)
	b.cylinder(Vector3(0, 13.6, 0), Vector3(0, 14.0, 0), 0.3, 0.2, sg(10), false, true)
	if lod < 2:
		c(&"vc_metal", Color(0.4, 0.42, 0.44))
		for k in (6 if metal else 9):
			b.torus(Vector3(0, 1.4 + float(k) * (1.6 if metal else 1.1), 0), Vector3.UP, 2.47, 0.03, sg(24), 3)
		# ladder on the +Z side
		for x in [-0.22, 0.22]:
			bmm(Vector3(x - 0.025, 0.4, 2.5), Vector3(x + 0.025, 12.0, 2.55))
		if hi():
			for k in 38:
				bx(Vector3(0, 0.7 + float(k) * 0.3, 2.525), Vector3(0.44, 0.025, 0.025))
			c(&"vc_metal", Color(0.35, 0.36, 0.37))
			bx(Vector3(0, 6.0, 2.75), Vector3(0.7, 0.04, 0.4))


func water_tank() -> void:
	c(&"vc_metal", Color(0.4, 0.42, 0.42))
	for k in 4:
		var a := TAU * (float(k) + 0.5) / 4.0
		var p := Vector3(cos(a), 0.0, sin(a)) * 0.9
		bmm(p + Vector3(-0.05, 0.0, -0.05), p + Vector3(0.05, 0.9, 0.05))
	var col := [Color(0.82, 0.84, 0.85), Color(0.25, 0.4, 0.3), Color(0.2, 0.3, 0.5)][variant % 3] as Color
	c(&"vc_paint", col)
	lathe(Vector3(0, 0.85, 0), PackedVector2Array([Vector2(0.0, 0.0), Vector2(1.15, 0.0), Vector2(1.2, 0.08), Vector2(1.2, 1.7), Vector2(0.9, 2.0), Vector2(0.2, 2.15), Vector2(0.0, 2.15)]), 24)
	if lod < 2:
		c(&"vc_paint", col.darkened(0.2))
		for y in [1.3, 1.9]:
			b.torus(Vector3(0, y, 0), Vector3.UP, 1.21, 0.02, sg(24), 3)
		c(&"vc_metal", GALV)
		vcyl(0.0, 0.0, 2.98, 3.0, 0.2, 10)
		cyl(Vector3(0, 1.1, 1.18), Vector3(0, 1.1, 1.4), 0.06, 0.06, 8)


func tractor() -> void:
	var cols := [Color(0.15, 0.45, 0.15), Color(0.75, 0.1, 0.08), Color(0.95, 0.5, 0.08)]
	var col: Color = cols[variant % 3]
	var rear_r := 0.8
	var front_r := 0.45
	# wheels
	for x in [-0.88, 0.88]:
		_tractor_wheel(Vector3(x, rear_r, -1.0), rear_r, 0.45)
		_tractor_wheel(Vector3(x * 0.88, front_r, 1.3), front_r, 0.28)
	c(&"vc_paint", col)
	soft_box(Vector3(0, 1.1, 0.9), Vector3(0.75, 0.75, 1.9), 0.06)       # hood
	bx(Vector3(0, 0.7, 0.0), Vector3(0.6, 0.5, 2.6))                     # frame/engine block
	c(&"vc_metal", Color(0.15, 0.15, 0.15))
	face_z(-0.3, 0.85, 0.3, 1.38, 1.851)                                 # grille
	if lod < 2:
		c(&"vc_paint", col)
		for x in [-0.88, 0.88]:
			b.box_basis(Vector3(x, 1.65, -1.0), Vector3(0.5, 0.06, 1.3), Basis())   # rear fenders
			bx(Vector3(x, 1.35, -0.4), Vector3(0.5, 0.6, 0.06))
		c(&"vc_metal", Color(0.12, 0.12, 0.12))
		vcyl(0.22, 1.3, 1.45, 2.4, 0.05, 8)                               # exhaust stack
	# cab
	c(&"vc_paint", Color(0.15, 0.15, 0.15))
	for x in [-0.6, 0.6]:
		for z in [-1.45, -0.2]:
			bmm(Vector3(x - 0.04, 1.0, z - 0.04), Vector3(x + 0.04, 2.6, z + 0.04))
	c(&"vc_paint", col)
	soft_box(Vector3(0, 2.66, -0.82), Vector3(1.4, 0.12, 1.55), 0.04)
	c(&"vc_paint", Color(0.2, 0.2, 0.2))
	bx(Vector3(0, 1.0, -0.85), Vector3(1.3, 0.08, 1.3))
	c(&"vc_glass", Color(0.8, 0.88, 0.92))
	b.quad2(Vector3(-0.58, 1.6, -0.2), Vector3(0.58, 1.6, -0.2), Vector3(0.58, 2.58, -0.2), Vector3(-0.58, 2.58, -0.2))
	if lod < 2:
		b.quad2(Vector3(-0.6, 1.4, -1.42), Vector3(-0.6, 1.4, -0.24), Vector3(-0.6, 2.58, -0.24), Vector3(-0.6, 2.58, -1.42))
		b.quad2(Vector3(0.6, 1.4, -1.42), Vector3(0.6, 1.4, -0.24), Vector3(0.6, 2.58, -0.24), Vector3(0.6, 2.58, -1.42))
		c(&"vc_fabric", Color(0.1, 0.1, 0.1))
		soft_box(Vector3(0, 1.3, -1.05), Vector3(0.5, 0.12, 0.45), 0.03)
		soft_box(Vector3(0, 1.6, -1.3), Vector3(0.5, 0.5, 0.1), 0.03)
		c(&"vc_rubber", Color(0.08, 0.08, 0.08))
		b.torus(Vector3(0, 1.75, -0.55), Vector3(0, 0.6, 0.8).normalized(), 0.17, 0.018, sg(16), 4)
		c(&"vc_emissive", Color(1.0, 0.95, 0.8))
		for x in [-0.25, 0.25]:
			face_z(x - 0.07, 1.1, x + 0.07, 1.2, 1.852)


func _tractor_wheel(center: Vector3, r: float, w: float) -> void:
	c(&"vc_rubber", Color(0.07, 0.07, 0.07))
	b.cylinder(center + Vector3(-w * 0.5, 0, 0), center + Vector3(w * 0.5, 0, 0), r, r, sg(20), false, false)
	b.cylinder(center + Vector3(-w * 0.5, 0, 0), center + Vector3(w * 0.5, 0, 0), r * 0.62, r * 0.62, sg(16), false, false)
	if lod < 2:
		var sgn := signf(center.x)
		var lug := 14 if lod == 0 else 8
		for k in lug:
			var a := TAU * float(k) / float(lug)
			var p := center + Vector3(0, cos(a), sin(a)) * r
			b.box_basis(p, Vector3(w * 0.9, 0.05, 0.12), Basis(Vector3.RIGHT, -a) * Basis(Vector3.UP, 0.4 * sgn))
	c(&"vc_paint", Color(0.85, 0.75, 0.15))
	b.cylinder(center + Vector3(-w * 0.45, 0, 0), center + Vector3(w * 0.45, 0, 0), r * 0.62, r * 0.62, sg(16), true, true)

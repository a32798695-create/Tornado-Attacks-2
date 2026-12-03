class_name DebrisProps
extends PropKit
## Storm debris (Agent 3): planks, timber beams, steel I-beams, brick and concrete chunks (with
## rebar), bent corrugated sheets, shingled roof panels, wall panels with a window hole, uprooted
## trunks, burnt car wrecks (VehicleBuilder), rubble heaps. Broken ends are splintered / jagged.

const WOOD := Color(0.72, 0.56, 0.38)
const RAW := Color(0.86, 0.74, 0.55)


func make(id: StringName) -> bool:
	match id:
		&"plank": plank()
		&"beam": beam()
		&"steel_beam": steel_beam()
		&"brick_chunk": brick_chunk()
		&"concrete_chunk": concrete_chunk()
		&"metal_sheet": metal_sheet()
		&"roof_panel": roof_panel()
		&"wall_panel": wall_panel()
		&"tree_trunk": tree_trunk()
		&"car_wreck": car_wreck()
		&"rubble_pile": rubble_pile()
		_:
			return false
	return true


## Splintered end of a board/beam: strips of random length along +Z from z0.
func _splinters(x0: float, x1: float, y0: float, y1: float, z0: float, max_len: float, n: int) -> void:
	if lod >= 2:
		return
	var w := (x1 - x0) / float(n)
	for k in n:
		var xa := x0 + w * float(k)
		var top := rng.randf_range(y0 + (y1 - y0) * 0.5, y1)
		bmm(Vector3(xa, y0, z0), Vector3(xa + w * rng.randf_range(0.6, 0.95), top, z0 + rng.randf_range(0.02, max_len)))


func plank() -> void:
	var v := variant % 3
	var col: Color = [WOOD, Color(0.56, 0.53, 0.49), Color(0.92, 0.92, 0.89)][v]
	c(&"vc_paint" if v == 2 else &"vc_wood", col)
	bmm(Vector3(-0.1, 0.0, -1.5), Vector3(0.1, 0.05, 1.3))
	c(&"vc_wood", RAW)
	_splinters(-0.1, 0.1, 0.0, 0.05, 1.3, 0.2, 5 if hi() else 3)
	if hi():
		c(&"vc_metal", Color(0.42, 0.4, 0.38))
		for z: float in [-1.25, -0.45, 0.45]:
			for x: float in [-0.055, 0.055]:
				vcyl(x, z, 0.049, 0.056, 0.006, 6)


func beam() -> void:
	var col := WOOD if variant % 2 == 0 else Color(0.45, 0.33, 0.22)
	c(&"vc_wood", col)
	soft_box(Vector3(0.0, 0.15, -0.15), Vector3(0.3, 0.3, 4.7), 0.02)
	c(&"vc_wood", RAW)
	for row in 3:
		_splinters(-0.14, 0.14, 0.01 + 0.093 * float(row), 0.1 + 0.093 * float(row), 2.2, 0.32, 4 if hi() else 2)
	if lod < 2:
		c(&"vc_metal", Color(0.3, 0.3, 0.32))
		bmm(Vector3(-0.155, 0.04, -2.45), Vector3(0.155, 0.26, -2.05))
		if hi():
			for z: float in [-2.35, -2.15]:
				b.cylinder(Vector3(-0.17, 0.15, z), Vector3(0.17, 0.15, z), 0.018, 0.018, 6, true, true)


func steel_beam() -> void:
	var tf := 0.025
	var tw := 0.016
	var poly := PackedVector2Array([Vector2(-0.15, 0.0), Vector2(0.15, 0.0), Vector2(0.15, tf), Vector2(tw * 0.5, tf), Vector2(tw * 0.5, 0.4 - tf),
		Vector2(0.15, 0.4 - tf), Vector2(0.15, 0.4), Vector2(-0.15, 0.4), Vector2(-0.15, 0.4 - tf), Vector2(-tw * 0.5, 0.4 - tf), Vector2(-tw * 0.5, tf), Vector2(-0.15, tf)])
	c(&"vc_metal", Color(0.5, 0.24, 0.14))
	b.prism(poly, -3.0, 2.2)
	b.push(Transform3D(Basis(Vector3.RIGHT, -0.28), Vector3(0.0, 0.0, 2.2)))
	b.prism(poly, 0.0, 0.8)
	b.pop()
	if lod < 2:
		c(&"vc_metal", Color(0.35, 0.35, 0.37))
		bmm(Vector3(-0.16, -0.0, -3.02), Vector3(0.16, 0.4, -2.99))
	var n := FastNoiseLite.new()
	n.seed = rng.randi()
	n.frequency = 1.2
	b.darken_by_noise(n, 0.35, Color(0.3, 0.13, 0.06))


func brick_chunk() -> void:
	var col: Color = [Color(0.6, 0.27, 0.18), Color(0.46, 0.32, 0.24), Color(0.78, 0.66, 0.45)][variant % 3]
	c(&"vc_rough", Color(0.62, 0.6, 0.56))
	bx(Vector3(0.0, 0.14, 0.0), Vector3(0.4, 0.26, 0.34))
	for course in 4:
		if lod >= 1:
			var sh := 0.94 + 0.08 * float(course % 2)
			c(&"vc_rough", Color(col.r * sh, col.g * sh, col.b * sh))
			bx(Vector3(0.0, 0.035 + 0.075 * float(course), 0.0), Vector3(0.44, 0.065, 0.32))
			continue
		var off := 0.11 if course % 2 == 1 else 0.0
		for row in 2:
			for k in 2:
				if rng.randf() < 0.22 and course > 1:
					continue
				var x := -0.11 + 0.225 * float(k) + off - (0.11 if off > 0.0 and k == 1 else 0.0)
				var shade := rng.randf_range(0.85, 1.12)
				c(&"vc_rough", Color(col.r * shade, col.g * shade, col.b * shade))
				b.box_basis(Vector3(clampf(x, -0.14, 0.14), 0.035 + 0.075 * float(course), -0.1 + 0.2 * float(row)), Vector3(0.215, 0.065, 0.1), Basis(Vector3.UP, rng.randf_range(-0.05, 0.05)))


func concrete_chunk() -> void:
	var col: Color = [Color(0.6, 0.6, 0.58), Color(0.52, 0.51, 0.49), Color(0.68, 0.66, 0.62)][variant % 3]
	c(&"vc_rough", col)
	b.blob(Vector3(0.0, 0.3, 0.0), Vector3(0.6, 0.3, 0.45), sg(10), sg(7), rng, 0.16)
	if lod >= 2:
		return
	c(&"vc_metal", Color(0.4, 0.2, 0.1))
	var bars := 4 if hi() else 2
	for k in bars:
		var a := rng.randf_range(0.0, TAU)
		var start := Vector3(cos(a) * 0.3, rng.randf_range(0.2, 0.42), sin(a) * 0.22)
		var mid := start + Vector3(cos(a) * 0.45, rng.randf_range(0.0, 0.25), sin(a) * 0.35)
		var tip := mid + Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(0.1, 0.4), rng.randf_range(-0.3, 0.3))
		b.cylinder(start, mid, 0.012, 0.012, 5, false, false)
		b.cylinder(mid, tip, 0.012, 0.011, 5, false, true)


func metal_sheet() -> void:
	var col: Color = [Color(0.64, 0.66, 0.68), Color(0.48, 0.32, 0.22), Color(0.62, 0.16, 0.12)][variant % 3]
	c(&"vc_metal", col)
	var nx := 36 if hi() else (18 if lod == 1 else 6)
	var nz := 6 if lod < 2 else 2
	var bend := rng.randf_range(0.15, 0.45)
	var twist := rng.randf_range(-0.15, 0.15)
	var grid: Array[PackedVector3Array] = []
	for i in nz + 1:
		var z := -0.6 + 1.2 * float(i) / float(nz)
		var row := PackedVector3Array()
		for j in nx + 1:
			var x := -1.0 + 2.0 * float(j) / float(nx)
			var corr := 0.012 * sin(x * TAU / 0.11) if lod < 2 else 0.0
			var y := 0.02 + corr + bend * pow(absf(x), 2.0) * 0.5 + twist * x * z
			row.append(Vector3(x, y, z))
		grid.append(row)
	for i in nz:
		for j in nx:
			b.quad2(grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1])


func roof_panel() -> void:
	c(&"vc_wood", Color(0.7, 0.58, 0.4))
	bmm(Vector3(-1.5, 0.0, -1.0), Vector3(1.5, 0.03, 1.0))
	var base: Color = Color(0.26, 0.25, 0.25) if variant % 2 == 0 else Color(0.36, 0.25, 0.18)
	var rows := 14 if hi() else (7 if lod == 1 else 2)
	var step := 2.0 / float(rows)
	for r in rows:
		var shade := rng.randf_range(0.85, 1.15)
		c(&"vc_rough", Color(base.r * shade, base.g * shade, base.b * shade))
		var x1 := 1.5 - (rng.randf_range(0.0, 0.9) if r > rows - 3 and lod == 0 else 0.0)
		var z0 := -1.0 + step * float(r)
		b.box_basis(Vector3((x1 - 1.5) * 0.5, 0.045, z0 + step * 0.6), Vector3(x1 + 1.5, 0.014, step * 1.25), Basis(Vector3.RIGHT, -0.04))
		if hi():
			c(&"vc_rough", Color(base.r * 0.4, base.g * 0.4, base.b * 0.4))
			var x := -1.5 + rng.randf_range(0.1, 0.3)
			while x < x1 - 0.05:
				bmm(Vector3(x, 0.03, z0 + step * 0.05), Vector3(x + 0.012, 0.056, z0 + step * 0.55))
				x += 0.33


func wall_panel() -> void:
	var siding: Color = [Color(0.92, 0.92, 0.89), Color(0.56, 0.66, 0.76), Color(0.9, 0.81, 0.56)][variant % 3]
	var hole := Rect2(-0.75, 0.95, 1.0, 1.05)
	var pieces: Array[Rect2] = [Rect2(-1.5, 0.0, hole.position.x + 1.5, 2.5), Rect2(hole.end.x, 0.0, 1.5 - hole.end.x, 2.5),
		Rect2(hole.position.x, 0.0, hole.size.x, hole.position.y), Rect2(hole.position.x, hole.end.y, hole.size.x, 2.5 - hole.end.y)]
	for r in pieces:
		c(&"f_siding", siding)
		bmm(Vector3(r.position.x, r.position.y, 0.06), Vector3(r.end.x, r.end.y, 0.1))
		c(&"vc_paint", Color(0.93, 0.92, 0.88))
		bmm(Vector3(r.position.x, r.position.y, -0.1), Vector3(r.end.x, r.end.y, -0.085))
	c(&"vc_wood", WOOD)
	for x: float in [-1.48, -0.79, 0.29, 1.0, 1.46]:
		bmm(Vector3(x - 0.02, 0.0, -0.085), Vector3(x + 0.02, 2.5, 0.06))
	bmm(Vector3(-1.5, 0.0, -0.085), Vector3(1.5, 0.04, 0.06))
	bmm(Vector3(hole.position.x - 0.02, hole.position.y - 0.04, -0.085), Vector3(hole.end.x + 0.02, hole.position.y, 0.06))
	bmm(Vector3(hole.position.x - 0.02, hole.end.y, -0.085), Vector3(hole.end.x + 0.02, hole.end.y + 0.12, 0.06))
	if lod < 2:
		c(&"vc_paint", Color(0.96, 0.96, 0.94))
		bmm(Vector3(hole.position.x - 0.08, hole.position.y - 0.08, 0.1), Vector3(hole.end.x + 0.08, hole.position.y, 0.13))
		bmm(Vector3(hole.position.x - 0.08, hole.end.y, 0.1), Vector3(hole.end.x + 0.08, hole.end.y + 0.08, 0.13))
		bmm(Vector3(hole.position.x - 0.08, hole.position.y, 0.1), Vector3(hole.position.x, hole.end.y, 0.13))
		bmm(Vector3(hole.end.x, hole.position.y, 0.1), Vector3(hole.end.x + 0.08, hole.end.y, 0.13))
	if hi():
		c(&"vc_glass", Color(0.6, 0.68, 0.72))
		b.tri(Vector3(hole.position.x, hole.position.y, 0.08), Vector3(hole.position.x + 0.45, hole.position.y, 0.08), Vector3(hole.position.x, hole.position.y + 0.6, 0.08))
		b.tri(Vector3(hole.end.x, hole.end.y, 0.08), Vector3(hole.end.x - 0.3, hole.end.y, 0.08), Vector3(hole.end.x, hole.end.y - 0.4, 0.08))


func tree_trunk() -> void:
	var r0 := 0.3 if variant % 2 == 0 else 0.26
	c(&"bark", Color(1.0, 1.0, 1.0) if variant % 2 == 0 else Color(1.25, 1.2, 1.1))
	lathe(Vector3(0.0, r0, 0.0), PackedVector2Array([Vector2(r0 * 1.45, -3.5), Vector2(r0 * 1.15, -3.2), Vector2(r0, -2.6), Vector2(r0 * 0.86, 0.5), Vector2(r0 * 0.7, 3.2)]), 12, true, false, Vector3.BACK)
	if lod < 2:
		for k in (5 if hi() else 3):
			var a := TAU * float(k) / (5.0 if hi() else 3.0) + 0.3
			var d := Vector3(cos(a), sin(a), 0.0)
			var p0 := Vector3(0.0, r0, -3.3) + d * r0 * 0.9
			cyl(p0, p0 + d * r0 * 2.2 + Vector3(0.0, 0.0, -0.4 - rng.randf() * 0.3), r0 * 0.35, r0 * 0.1, 6)
		c(&"vc_rough", Color(0.32, 0.24, 0.17))
		b.blob(Vector3(0.0, r0, -3.55), Vector3(r0 * 2.2, r0 * 2.0, 0.35), sg(8), sg(5), rng, 0.25)
		c(&"bark", Color(1.0, 1.0, 1.0))
		for k in 3:
			var z := rng.randf_range(-1.5, 2.5)
			var a := rng.randf_range(0.0, TAU)
			var d := Vector3(cos(a), sin(a), 0.0)
			cyl(Vector3(0.0, r0, z) + d * r0 * 0.7, Vector3(0.0, r0, z + 0.25) + d * (r0 + 0.45), 0.07, 0.04, 6)
	c(&"vc_wood", RAW)
	b.disc(Vector3(0.0, r0, 3.2), Vector3.BACK, r0 * 0.7, sg(10))
	if lod < 2:
		for k in (7 if hi() else 3):
			var a := TAU * float(k) / 7.0
			var p := Vector3(cos(a) * r0 * 0.45, r0 + sin(a) * r0 * 0.45, 3.18)
			cyl(p, p + Vector3(0.0, 0.0, rng.randf_range(0.15, 0.55)), r0 * 0.18, 0.004, 4, false)


func car_wreck() -> void:
	var types: Array[StringName] = [&"sedan", &"hatchback", &"suv"]
	var cols: Array[Color] = [Color(0.55, 0.12, 0.1), Color(0.2, 0.3, 0.55), Color(0.6, 0.6, 0.62)]
	var v := variant % 3
	if lod >= 2:
		c(&"vc_rough", Color(0.12, 0.1, 0.09))
		soft_box(Vector3(0.0, 0.55, 0.0), Vector3(1.75, 0.6, 4.3), 0.1)
		soft_box(Vector3(0.0, 1.0, -0.3), Vector3(1.4, 0.42, 1.9), 0.08)
		return
	var vb := VehicleBuilder.new()
	vb.make(types[v], cols[v], true)
	var lift := Transform3D(Basis(), Vector3(0.0, -VehicleBuilder.GROUND, 0.0))
	b.append(vb.body_b, lift)
	if hi():
		b.append(vb.inner_b, lift)
	var missing := rng.randi() % 5
	var wheels: Array[Vector3] = [Vector3(vb.wx, VehicleBuilder.GROUND + vb.wr, vb.wz), Vector3(-vb.wx, VehicleBuilder.GROUND + vb.wr, vb.wz),
		Vector3(vb.wx, VehicleBuilder.GROUND + vb.wr, -vb.wz), Vector3(-vb.wx, VehicleBuilder.GROUND + vb.wr, -vb.wz)]
	for i in wheels.size():
		if i == missing:
			continue
		var flip := Basis(Vector3.UP, PI) if wheels[i].x < 0.0 else Basis()
		b.append(vb.wheel_b, lift * Transform3D(flip, wheels[i]))


func rubble_pile() -> void:
	var rings := 3 if lod >= 2 else (5 if lod == 1 else 8)
	var segs := sg(18)
	var big_r := 3.9
	var hmax := 1.4
	var n := FastNoiseLite.new()
	n.seed = rng.randi()
	n.frequency = 0.55
	var dark := variant % 2 == 1
	var pts: Array[PackedVector3Array] = []
	for i in rings + 1:
		var r := big_r * float(i) / float(rings)
		var ring := PackedVector3Array()
		for j in segs:
			var a := TAU * float(j) / float(segs)
			var rr := r * (1.0 + 0.14 * n.get_noise_2d(cos(a) * 3.0, sin(a) * 3.0))
			var h := hmax * pow(maxf(1.0 - pow(r / big_r, 2.0), 0.0), 1.3)
			if i < rings:
				h += 0.14 * n.get_noise_2d(cos(a) * r * 2.0 + 10.0, sin(a) * r * 2.0)
			ring.append(Vector3(cos(a) * rr, maxf(h, 0.0), sin(a) * rr))
		pts.append(ring)
	for i in rings:
		for j in segs:
			var j2 := (j + 1) % segs
			var p := pts[i][j]
			var f := n.get_noise_2d(p.x * 1.7, p.z * 1.7) * 0.5 + 0.5
			var col := Color(0.52, 0.49, 0.45).lerp(Color(0.38, 0.33, 0.29), f)
			if dark:
				col = col.lerp(Color(0.2, 0.17, 0.14), 0.5)
			if n.get_noise_2d(p.z * 0.8 + 40.0, p.x * 0.8) > 0.35:
				col = col.lerp(Color(0.55, 0.28, 0.2), 0.6)
			c(&"vc_rough", col)
			b.quad(pts[i][j], pts[i][j2], pts[i + 1][j2], pts[i + 1][j])
	if lod >= 2:
		return
	var count := 22 if hi() else 9
	for k in count:
		var a := rng.randf_range(0.0, TAU)
		var r := sqrt(rng.randf()) * big_r * 0.82
		var y := hmax * pow(maxf(1.0 - pow(r / big_r, 2.0), 0.0), 1.3) - 0.04
		var t := Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(0.0, TAU), rng.randf_range(-0.4, 0.4))), Vector3(cos(a) * r, y, sin(a) * r))
		b.push(t)
		match k % 5:
			0, 1:
				c(&"vc_rough", Color(0.6, 0.28, 0.19) if not dark else Color(0.3, 0.16, 0.12))
				bx(Vector3(0.0, 0.03, 0.0), Vector3(0.22, 0.065, 0.1))
			2:
				c(&"vc_wood", WOOD if not dark else Color(0.18, 0.13, 0.1))
				bx(Vector3(0.0, 0.02, 0.0), Vector3(0.18, 0.04, rng.randf_range(1.2, 2.6)))
			3:
				c(&"vc_rough", Color(0.58, 0.57, 0.54))
				b.blob(Vector3(0.0, 0.1, 0.0), Vector3(0.35, 0.18, 0.28), 6, 4, rng, 0.2)
			_:
				c(&"vc_metal", Color(0.55, 0.57, 0.6) if not dark else Color(0.25, 0.2, 0.17))
				b.box_basis(Vector3(0.0, 0.03, 0.0), Vector3(1.2, 0.01, 0.8), Basis(Vector3.FORWARD, 0.25))
		b.pop()

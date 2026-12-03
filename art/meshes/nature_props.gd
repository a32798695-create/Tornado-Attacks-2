class_name NatureProps
extends PropKit
## Trees, bushes, rocks, branches, leaf piles (Agent 3). Trees/bushes use the foliage_wind
## materials: UV2.x = trunk bend weight (from height), UV2.y = flutter weight (0 trunk → 1 leaves);
## vertex alpha = crown ambient occlusion. Budgets: trees ≤ ~3k tris at LOD0.

const BARK := Color(1.0, 1.0, 1.0)
const BIRCH := Color(2.2, 2.2, 2.1)


func make(id: StringName) -> bool:
	match id:
		&"tree_deciduous": tree_deciduous()
		&"tree_pine": tree_pine()
		&"bush": bush()
		&"branch": branch()
		&"leaf_pile": leaf_pile()
		&"rock": rock()
		_:
			return false
	return true


func _leaf(col: Color, ao: float) -> void:
	b.set_surface(&"t_leaf")
	b.set_color(Color(col.r, col.g, col.b, ao))


func tree_deciduous() -> void:
	b.track_uv2 = true
	var v := variant % 3
	var trunk_h: float = [3.0, 3.8, 3.2][v]
	var crown_c := Vector3(0.0, [5.9, 6.3, 6.0][v], 0.0)
	var crown_r: Vector3 = [Vector3(2.9, 2.6, 2.9), Vector3(2.3, 2.9, 2.3), Vector3(2.0, 2.2, 2.0)][v]
	var trunk_r: float = [0.3, 0.26, 0.16][v]
	var leaf_base: Color = [Color(0.3, 0.5, 0.18), Color(0.36, 0.52, 0.16), Color(0.45, 0.58, 0.2)][v]
	var bark_col := BIRCH if v == 2 else BARK
	# trunk with root flare
	b.uv2 = Vector2(0.0, 0.0)
	b.set_surface(&"t_bark")
	b.set_color(bark_col)
	b.lathe(Vector3.ZERO, Vector3.UP, PackedVector2Array([Vector2(trunk_r * 1.7, -0.05), Vector2(trunk_r * 1.25, 0.2), Vector2(trunk_r * 1.05, 0.6), Vector2(trunk_r, trunk_h * 0.6), Vector2(trunk_r * 0.85, trunk_h)]), sg(10))
	if hi():
		for k in 4:
			var a := TAU * float(k) / 4.0 + 0.4
			var d := Vector3(cos(a), 0.0, sin(a))
			b.cylinder(d * trunk_r * 0.8 + Vector3(0, 0.25, 0), d * trunk_r * 2.6 + Vector3(0, -0.05, 0), trunk_r * 0.35, trunk_r * 0.15, 6, false, true)
	# main branches
	var nb := 6 if lod == 0 else (4 if lod == 1 else 0)
	var top := Vector3(0, trunk_h, 0)
	var tips: Array[Vector3] = []
	for k in nb:
		var a := TAU * float(k) / float(nb) + rng.randf_range(-0.3, 0.3)
		var dir := Vector3(cos(a), rng.randf_range(0.5, 1.1), sin(a)).normalized()
		var tip := crown_c + Vector3(dir.x * crown_r.x, (dir.y - 0.6) * crown_r.y, dir.z * crown_r.z) * rng.randf_range(0.55, 0.8)
		var mid := top.lerp(tip, 0.5) + Vector3(0, 0.3, 0)
		b.uv2 = Vector2(0.0, 0.15)
		b.cylinder(top - Vector3(0, 0.3, 0), mid, trunk_r * 0.55, trunk_r * 0.35, sg(7), false, false)
		b.uv2 = Vector2(0.0, 0.3)
		b.cylinder(mid, tip, trunk_r * 0.35, trunk_r * 0.12, sg(6), false, true)
		tips.append(tip)
		if lod == 0:
			var side := tip + Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(0.3, 1.0), rng.randf_range(-1.0, 1.0))
			b.cylinder(mid.lerp(tip, 0.4), side, trunk_r * 0.15, trunk_r * 0.06, 5, false, true)
			tips.append(side)
	if nb == 0:
		b.uv2 = Vector2(0.0, 0.1)
		b.cylinder(top, crown_c, trunk_r * 0.8, trunk_r * 0.4, sg(6), false, true)
	# foliage clusters: on branch tips + filling the crown ellipsoid
	var clusters := 18 if lod == 0 else (9 if lod == 1 else 4)
	var cs := 8 if lod == 0 else (7 if lod == 1 else 6)
	var cr := 4 if lod == 0 else 3
	for k in clusters:
		var p: Vector3
		if k < tips.size() and lod < 2:
			p = tips[k]
		else:
			var u := rng.randf_range(0.0, TAU)
			var h := rng.randf_range(-0.6, 0.85)
			var rr := sqrt(1.0 - h * h) * rng.randf_range(0.35, 0.85)
			p = crown_c + Vector3(cos(u) * rr * crown_r.x, h * crown_r.y * 0.75, sin(u) * rr * crown_r.z)
		var size := (1.25 if lod == 0 else (1.6 if lod == 1 else 2.2)) * rng.randf_range(0.85, 1.2) * crown_r.x / 2.6
		var ao := clampf(0.55 + (p.y - crown_c.y + crown_r.y) / (crown_r.y * 2.0) * 0.5, 0.55, 1.0)
		var tint := leaf_base.lightened(rng.randf_range(-0.05, 0.15)).darkened(rng.randf_range(0.0, 0.2))
		_leaf(tint, ao)
		b.uv2 = Vector2(0.0, 1.0)
		b.blob(p, Vector3(size, size * 0.8, size), cs, cr, rng, 0.22, crown_c, 0.55)
	b.set_bend_from_height(9.0, 1.6)


func tree_pine() -> void:
	b.track_uv2 = true
	var v := variant % 3
	var h: float = [12.0, 10.5, 8.0][v]
	var base_r: float = [2.0, 2.3, 1.6][v]
	var tiers := 8 if lod == 0 else (5 if lod == 1 else 3)
	var trunk_r: float = [0.24, 0.27, 0.18][v]
	b.uv2 = Vector2.ZERO
	b.set_surface(&"t_bark")
	b.set_color(Color(0.85, 0.7, 0.6))
	b.lathe(Vector3.ZERO, Vector3.UP, PackedVector2Array([Vector2(trunk_r * 1.5, -0.05), Vector2(trunk_r * 1.1, 0.25), Vector2(trunk_r, 1.5), Vector2(trunk_r * 0.35, h * 0.92)]), sg(8))
	var needle := [Color(0.16, 0.3, 0.16), Color(0.2, 0.33, 0.15), Color(0.18, 0.34, 0.2)][v] as Color
	var y_start := h * 0.16
	var seg_n := 12 if lod == 0 else (9 if lod == 1 else 6)
	for t in tiers:
		var f := float(t) / float(tiers)
		var y0 := lerpf(y_start, h * 0.82, f)
		var tier_h := (h - y_start) / float(tiers) * 1.75
		var r := base_r * (1.0 - f * 0.82) * rng.randf_range(0.92, 1.08)
		var rim := PackedVector3Array()
		var mid := PackedVector3Array()
		var tip := PackedVector3Array()
		var rot := rng.randf_range(0.0, TAU)
		for k in seg_n:
			var a := TAU * float(k) / float(seg_n) + rot
			var jag := 1.0 if k % 2 == 0 else 0.72
			var rr := r * jag * rng.randf_range(0.9, 1.08)
			rim.append(Vector3(cos(a) * rr, y0 - (0.18 if k % 2 == 0 else 0.0) * r, sin(a) * rr))
			mid.append(Vector3(cos(a) * rr * 0.5, y0 + tier_h * 0.45, sin(a) * rr * 0.5))
			tip.append(Vector3(cos(a) * r * 0.06, y0 + tier_h, sin(a) * r * 0.06))
		var ao := lerpf(0.6, 1.0, f)
		b.set_surface(&"t_needle")
		b.set_color(Color(needle.r, needle.g, needle.b, ao).lightened(rng.randf_range(0.0, 0.08)))
		b.uv2 = Vector2(0.0, 0.7)
		var rings: Array[PackedVector3Array] = [rim, mid, tip]
		b.loft(rings, true, true, false)
	b.set_bend_from_height(h, 1.4)


func bush() -> void:
	b.track_uv2 = true
	var v := variant % 3
	var col: Color = [Color(0.27, 0.46, 0.17), Color(0.17, 0.33, 0.15), Color(0.3, 0.45, 0.2)][v]
	var n := 6 if lod == 0 else (4 if lod == 1 else 2)
	for k in n:
		var a := TAU * float(k) / float(n) + rng.randf_range(-0.4, 0.4)
		var rr := 0.0 if k == 0 else rng.randf_range(0.25, 0.4)
		var p := Vector3(cos(a) * rr, rng.randf_range(0.5, 0.65), sin(a) * rr)
		var s := rng.randf_range(0.42, 0.58) * (1.35 if lod == 2 else 1.0)
		_leaf(col.lightened(rng.randf_range(-0.05, 0.12)), clampf(0.6 + p.y * 0.4, 0.6, 1.0))
		b.uv2 = Vector2(0.0, 0.8)
		b.blob(p, Vector3(s, s * 0.85, s), sg(9), maxi(sg(8) >> 1, 3), rng, 0.25, Vector3(0, 0.3, 0), 0.5)
	if v == 2 and lod < 2:
		b.set_surface(&"t_leaf")
		for k in 24:
			var a := rng.randf_range(0.0, TAU)
			var e := rng.randf_range(0.2, 1.2)
			var p := Vector3(cos(a) * sin(e) * 0.68, 0.55 + cos(e) * 0.55, sin(a) * sin(e) * 0.68)
			b.set_color(Color(0.95, 0.5, 0.75, 1.0) if k % 3 != 0 else Color(1.0, 0.95, 0.95, 1.0))
			b.ellipsoid(p, Vector3(0.05, 0.04, 0.05), 5, 3)
	b.set_bend_from_height(1.2, 1.2)


func branch() -> void:
	c(&"vc_wood", Color(0.4, 0.3, 0.2))
	var a := Vector3(0, 0.12, -1.0)
	var m := Vector3(0.04, 0.16, 0.0)
	var e := Vector3(-0.03, 0.14, 0.95)
	cyl(a, m, 0.07, 0.05, 7)
	cyl(m, e, 0.05, 0.025, 6)
	if lod < 2:
		cyl(m + Vector3(0, 0, -0.2), Vector3(0.12, 0.26, 0.4), 0.025, 0.012, 5)
		cyl(m + Vector3(0, 0, 0.3), Vector3(-0.14, 0.24, 0.7), 0.02, 0.01, 5)
	c(&"vc_leaves", Color(0.3, 0.45, 0.16))
	var n := 4 if lod == 0 else (2 if lod == 1 else 1)
	for k in n:
		var p := Vector3(rng.randf_range(-0.12, 0.12), 0.18, lerpf(0.1, 0.9, float(k) / float(maxi(n - 1, 1))))
		b.blob(p, Vector3(0.18, 0.1, 0.22), sg(7), 3, rng, 0.3)


func leaf_pile() -> void:
	var cols := [Color(0.6, 0.35, 0.1), Color(0.7, 0.5, 0.12), Color(0.45, 0.25, 0.1), Color(0.55, 0.42, 0.15)]
	c(&"vc_leaves", Color(0.5, 0.32, 0.12))
	b.blob(Vector3(0, 0.0, 0), Vector3(0.55, 0.09, 0.5), sg(10), 3, rng, 0.2)
	if lod < 2:
		var n := 40 if lod == 0 else 16
		for k in n:
			var a := rng.randf_range(0.0, TAU)
			var r := sqrt(rng.randf()) * 0.6
			var p := Vector3(cos(a) * r, 0.012 + (0.6 - r) * 0.12, sin(a) * r)
			c(&"vc_leaves", cols[k % cols.size()])
			b.push(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)) * Basis(Vector3.RIGHT, rng.randf_range(-0.3, 0.3)), p))
			b.quad(Vector3(-0.03, 0.0, 0.04), Vector3(0.03, 0.0, 0.04), Vector3(0.025, 0.0, -0.04), Vector3(-0.025, 0.0, -0.04))
			b.pop()


func rock() -> void:
	var cols := [Color(0.52, 0.5, 0.47), Color(0.45, 0.42, 0.38), Color(0.6, 0.57, 0.5)]
	c(&"vc_rough", cols[variant % 3])
	b.blob(Vector3(0, 0.3, 0), Vector3(0.6, 0.42, 0.5), sg(12), maxi(sg(10) >> 1, 3), rng, 0.22)
	if lod < 2:
		c(&"vc_rough", (cols[variant % 3] as Color).darkened(0.1))
		b.blob(Vector3(0.35, 0.12, 0.2), Vector3(0.28, 0.18, 0.25), sg(8), 3, rng, 0.25)

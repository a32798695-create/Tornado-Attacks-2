class_name InteriorProps
extends PropKit
## Furniture and household items (Agent 3). Built with wet = 0 (vertex alpha) so they stay dry
## in the rain. Pivot bottom centre, front (the side you use) faces +Z.

const WOOD_L := Color(0.62, 0.45, 0.28)
const WOOD_D := Color(0.36, 0.24, 0.15)
const APPLIANCE := Color(0.92, 0.92, 0.9)
const STEEL := Color(0.7, 0.72, 0.74)
const BLACK := Color(0.06, 0.06, 0.07)


func make(id: StringName) -> bool:
	match id:
		&"sofa": sofa(2.0, 3)
		&"armchair": sofa(0.9, 1)
		&"table": table()
		&"chair": chair()
		&"tv": tv()
		&"lamp": lamp()
		&"painting": painting()
		&"fridge": fridge()
		&"kitchen_counter": kitchen_counter()
		&"stove": stove()
		&"bookshelf": bookshelf()
		&"books": books()
		&"rug": rug()
		&"bed": bed()
		&"wardrobe": wardrobe()
		&"door": door()
		&"washing_machine": washing_machine()
		&"plant_pot": plant_pot()
		&"desk": desk()
		&"office_chair": office_chair()
		&"computer": computer()
		&"kitchenware": kitchenware()
		&"stairs": stairs()
		&"shop_shelf": shop_shelf()
		_:
			return false
	return true


func _fabric_color() -> Color:
	var cols := [Color(0.45, 0.3, 0.28), Color(0.25, 0.32, 0.45), Color(0.4, 0.4, 0.38), Color(0.3, 0.42, 0.3)]
	return cols[variant % cols.size()]


func sofa(width: float, seats: int) -> void:
	var col := _fabric_color()
	var hw := width * 0.5
	c(&"vc_wood", WOOD_D)
	for x in [-hw + 0.08, hw - 0.08]:
		for z in [-0.35, 0.35]:
			vcyl(x, z, 0.0, 0.1, 0.025, 6)
	c(&"vc_fabric", col.darkened(0.15))
	soft_box(Vector3(0, 0.25, 0), Vector3(width, 0.3, 0.9), 0.05)                  # base
	soft_box(Vector3(0, 0.6, -0.36), Vector3(width, 0.6, 0.18), 0.06)               # back frame
	soft_box(Vector3(-hw + 0.1, 0.52, 0.02), Vector3(0.2, 0.36, 0.86), 0.06)        # arms
	soft_box(Vector3(hw - 0.1, 0.52, 0.02), Vector3(0.2, 0.36, 0.86), 0.06)
	c(&"vc_fabric", col)
	var inner := width - 0.4
	var sw := inner / float(seats)
	for i in seats:
		var x := -inner * 0.5 + sw * (float(i) + 0.5)
		soft_box(Vector3(x, 0.47, 0.06), Vector3(sw - 0.02, 0.16, 0.66), 0.06)       # seat cushion
		if lod < 2:
			b.box_basis(Vector3(x, 0.72, -0.2), Vector3(sw - 0.03, 0.42, 0.16), Basis(Vector3.RIGHT, -0.15))
	if hi() and seats > 1:
		c(&"vc_fabric", Color(0.85, 0.75, 0.4))
		b.box_basis(Vector3(-hw + 0.38, 0.68, -0.12), Vector3(0.36, 0.34, 0.1), Basis(Vector3.UP, 0.3) * Basis(Vector3.RIGHT, -0.3))


func table() -> void:
	var col := WOOD_L if variant % 2 == 0 else WOOD_D
	c(&"vc_wood", col)
	soft_box(Vector3(0, 0.725, 0), Vector3(1.6, 0.05, 0.9), 0.012)
	for x in [-0.72, 0.72]:
		for z in [-0.37, 0.37]:
			if lod < 2:
				b.cylinder(Vector3(x, 0.0, z), Vector3(x, 0.7, z), 0.025, 0.035, sg(8), true, false)
			else:
				bmm(Vector3(x - 0.03, 0.0, z - 0.03), Vector3(x + 0.03, 0.7, z + 0.03))
	if lod < 2:
		bx(Vector3(0, 0.65, 0.37), Vector3(1.4, 0.08, 0.025))
		bx(Vector3(0, 0.65, -0.37), Vector3(1.4, 0.08, 0.025))
		bx(Vector3(0.72, 0.65, 0), Vector3(0.025, 0.08, 0.7))
		bx(Vector3(-0.72, 0.65, 0), Vector3(0.025, 0.08, 0.7))


func chair() -> void:
	var col := WOOD_L if variant % 2 == 0 else WOOD_D
	c(&"vc_wood", col)
	soft_box(Vector3(0, 0.45, 0.02), Vector3(0.44, 0.04, 0.42), 0.01)
	for x in [-0.19, 0.19]:
		bmm(Vector3(x - 0.02, 0.0, 0.17), Vector3(x + 0.02, 0.43, 0.21))
		b.beam(Vector3(x, 0.0, -0.2), Vector3(x, 0.9, -0.23), 0.04, 0.04)
	bx(Vector3(0, 0.84, -0.225), Vector3(0.38, 0.1, 0.025))
	if lod < 2:
		for k in 3:
			bx(Vector3(-0.1 + float(k) * 0.1, 0.65, -0.215), Vector3(0.025, 0.3, 0.02))
		bx(Vector3(0, 0.15, 0.19), Vector3(0.36, 0.025, 0.02))
	if hi() and variant % 3 == 2:
		c(&"vc_fabric", Color(0.6, 0.2, 0.2))
		soft_box(Vector3(0, 0.485, 0.02), Vector3(0.4, 0.035, 0.38), 0.012)


func tv() -> void:
	c(&"vc_plastic", BLACK)
	soft_box(Vector3(0, 0.4, 0), Vector3(1.1, 0.64, 0.05), 0.01)
	bx(Vector3(0, 0.04, -0.02), Vector3(0.3, 0.02, 0.18))
	bx(Vector3(0, 0.07, -0.02), Vector3(0.05, 0.08, 0.04))
	c(&"vc_glow", [Color(0.12, 0.2, 0.35), Color(0.05, 0.06, 0.08), Color(0.25, 0.3, 0.4)][variant % 3] as Color)
	face_z(-0.53, 0.1, 0.53, 0.7, 0.026)


func lamp() -> void:
	c(&"vc_metal", [Color(0.15, 0.15, 0.15), Color(0.7, 0.6, 0.35), STEEL][variant % 3] as Color)
	b.cylinder(Vector3(0, 0, 0), Vector3(0, 0.03, 0), 0.15, 0.13, sg(14), false, true)
	vcyl(0.0, 0.0, 0.03, 1.3, 0.012, 6)
	c(&"vc_fabric", Color(0.92, 0.88, 0.78))
	lathe(Vector3(0, 1.22, 0), PackedVector2Array([Vector2(0.2, 0.0), Vector2(0.13, 0.32)]), 16)
	lathe(Vector3(0, 1.22, 0), PackedVector2Array([Vector2(0.13, 0.32), Vector2(0.2, 0.0)]), 16)
	c(&"vc_emissive", Color(1.0, 0.85, 0.55))
	b.ellipsoid(Vector3(0, 1.3, 0), Vector3(0.04, 0.05, 0.04), sg(8), 4)


func painting() -> void:
	var frame := [Color(0.65, 0.5, 0.2), WOOD_D, BLACK, Color(0.9, 0.9, 0.88)][variant % 4] as Color
	c(&"vc_wood", frame)
	bx(Vector3(0, 0.03, 0), Vector3(0.9, 0.06, 0.04))
	bx(Vector3(0, 0.57, 0), Vector3(0.9, 0.06, 0.04))
	bx(Vector3(-0.42, 0.3, 0), Vector3(0.06, 0.48, 0.04))
	bx(Vector3(0.42, 0.3, 0), Vector3(0.06, 0.48, 0.04))
	var pals := [
		[Color(0.3, 0.5, 0.75), Color(0.35, 0.55, 0.25), Color(0.95, 0.85, 0.5)],
		[Color(0.85, 0.3, 0.2), Color(0.95, 0.8, 0.3), Color(0.2, 0.2, 0.3)],
		[Color(0.9, 0.88, 0.82), Color(0.1, 0.1, 0.12), Color(0.8, 0.1, 0.1)],
		[Color(0.2, 0.3, 0.25), Color(0.6, 0.7, 0.4), Color(0.9, 0.95, 1.0)],
	]
	var pal: Array = pals[variant % 4]
	c(&"vc_paint", pal[0])
	face_z(-0.39, 0.06, 0.39, 0.54, 0.0)
	c(&"vc_paint", BLACK)
	face_nz(-0.45, 0.0, 0.45, 0.6, -0.02)
	if lod < 2:
		c(&"vc_paint", pal[1])
		face_z(-0.39, 0.06, 0.39, 0.24, 0.002)
		c(&"vc_paint", pal[2])
		b.push(Transform3D(Basis(), Vector3(0.18, 0.4, 0.004)))
		b.disc(Vector3.ZERO, Vector3.BACK, 0.07, sg(14))
		b.pop()


func fridge() -> void:
	var col := APPLIANCE if variant % 2 == 0 else STEEL
	c(&"vc_metal" if variant % 2 == 1 else &"vc_paint", col)
	soft_box(Vector3(0, 0.92, 0), Vector3(0.78, 1.78, 0.68), 0.03)
	c(&"vc_plastic", col.darkened(0.35))
	face_z(-0.38, 1.18, 0.38, 1.195, 0.341)
	c(&"vc_chrome", STEEL)
	bx(Vector3(-0.31, 1.45, 0.36), Vector3(0.03, 0.3, 0.03))
	bx(Vector3(-0.31, 0.85, 0.36), Vector3(0.03, 0.4, 0.03))
	c(&"vc_plastic", BLACK)
	bx(Vector3(0, 0.03, 0.3), Vector3(0.7, 0.06, 0.04))
	if hi():
		c(&"vc_paint", Color(0.9, 0.3, 0.2))
		bx(Vector3(0.15, 1.5, 0.345), Vector3(0.06, 0.06, 0.01))
		c(&"vc_paint", Color(0.95, 0.95, 0.8))
		bx(Vector3(0.05, 1.35, 0.344), Vector3(0.12, 0.16, 0.005))


func kitchen_counter() -> void:
	var cab := [Color(0.92, 0.92, 0.9), WOOD_L, Color(0.3, 0.38, 0.45)][variant % 3] as Color
	c(&"vc_wood" if variant % 3 == 1 else &"vc_paint", cab)
	bx(Vector3(0, 0.47, -0.02), Vector3(2.0, 0.76, 0.56))
	c(&"vc_rough", Color(0.25, 0.25, 0.27))
	bx(Vector3(0, 0.05, 0.25), Vector3(2.0, 0.1, 0.02))
	c(&"vc_rough", Color(0.55, 0.55, 0.53) if variant % 2 == 0 else Color(0.15, 0.15, 0.17))
	bx(Vector3(0, 0.88, 0.0), Vector3(2.02, 0.04, 0.62))
	if lod < 2:
		c(&"vc_paint" if variant % 3 != 1 else &"vc_wood", cab.darkened(0.06))
		for k in 4:
			var x := -0.75 + float(k) * 0.5
			bx(Vector3(x, 0.5, 0.265), Vector3(0.46, 0.66, 0.02))
		c(&"vc_chrome", STEEL)
		for k in 4:
			bx(Vector3(-0.58 + float(k) * 0.5, 0.75, 0.28), Vector3(0.1, 0.015, 0.02))
		c(&"vc_metal", STEEL)
		face_y(0.15, -0.2, 0.75, 0.2, 0.901)                              # sink
		c(&"vc_metal", Color(0.3, 0.32, 0.34))
		face_y(0.2, -0.16, 0.7, 0.16, 0.902)
		c(&"vc_chrome", STEEL)
		vcyl(0.45, -0.25, 0.9, 1.15, 0.015, 6)
		cyl(Vector3(0.45, 1.15, -0.25), Vector3(0.45, 1.15, -0.1), 0.012, 0.012, 6)


func stove() -> void:
	var col := APPLIANCE if variant % 2 == 0 else STEEL
	c(&"vc_paint" if variant % 2 == 0 else &"vc_metal", col)
	soft_box(Vector3(0, 0.45, 0), Vector3(0.7, 0.88, 0.6), 0.015)
	bx(Vector3(0, 0.98, -0.28), Vector3(0.7, 0.16, 0.04))
	c(&"vc_glass_dark", Color(0.3, 0.3, 0.32))
	face_z(-0.25, 0.25, 0.25, 0.55, 0.302)
	c(&"vc_rough", BLACK)
	face_y(-0.34, -0.29, 0.34, 0.29, 0.892)
	c(&"vc_chrome", STEEL)
	bx(Vector3(0, 0.66, 0.33), Vector3(0.5, 0.025, 0.03))
	if lod < 2:
		c(&"vc_metal", Color(0.2, 0.2, 0.2))
		for x in [-0.16, 0.16]:
			for z in [-0.14, 0.14]:
				b.torus(Vector3(x, 0.9, z), Vector3.UP, 0.08, 0.008, sg(16), 3)
		c(&"vc_plastic", BLACK)
		for k in 4:
			cyl(Vector3(-0.22 + float(k) * 0.15, 0.98, -0.26), Vector3(-0.22 + float(k) * 0.15, 0.98, -0.23), 0.022, 0.022, 8)


func bookshelf() -> void:
	var col := WOOD_L if variant % 2 == 0 else WOOD_D
	c(&"vc_wood", col)
	bx(Vector3(-0.48, 1.0, 0), Vector3(0.04, 2.0, 0.35))
	bx(Vector3(0.48, 1.0, 0), Vector3(0.04, 2.0, 0.35))
	bx(Vector3(0, 1.98, 0), Vector3(1.0, 0.04, 0.35))
	bx(Vector3(0, 1.0, -0.165), Vector3(0.92, 2.0, 0.02))
	var shelves := 5
	for k in shelves:
		var y := 0.05 + float(k) * 0.4
		bx(Vector3(0, y, 0), Vector3(0.92, 0.03, 0.33))
	if lod < 2:
		var cols := [Color(0.6, 0.1, 0.1), Color(0.1, 0.25, 0.5), Color(0.15, 0.4, 0.2), Color(0.8, 0.7, 0.3), Color(0.2, 0.2, 0.2), Color(0.85, 0.85, 0.8)]
		for k in shelves - 1:
			var y0 := 0.065 + float(k) * 0.4
			var x := -0.44
			if lod == 1:
				c(&"vc_paint", cols[k % cols.size()])
				bx(Vector3(-0.1, y0 + 0.13, 0.0), Vector3(0.64, 0.26, 0.24))
				continue
			while x < 0.4:
				var w := rng.randf_range(0.025, 0.06)
				var h := rng.randf_range(0.2, 0.32)
				c(&"vc_paint", cols[rng.randi() % cols.size()])
				bx(Vector3(x + w * 0.5, y0 + h * 0.5, 0.0), Vector3(w, h, rng.randf_range(0.18, 0.25)))
				x += w + 0.003
				if rng.randf() < 0.08:
					x += 0.12


func books() -> void:
	var cols := [Color(0.6, 0.1, 0.1), Color(0.1, 0.25, 0.5), Color(0.15, 0.4, 0.2), Color(0.8, 0.7, 0.3), Color(0.2, 0.2, 0.2)]
	var y := 0.0
	var n := 3 + variant % 3
	for k in n:
		var t := rng.randf_range(0.03, 0.06)
		var w := rng.randf_range(0.22, 0.3)
		var d := rng.randf_range(0.15, 0.2)
		c(&"vc_paint", cols[(k + variant) % cols.size()])
		b.box_basis(Vector3(0, y + t * 0.5, 0), Vector3(w, t, d), Basis(Vector3.UP, rng.randf_range(-0.25, 0.25)))
		if hi():
			c(&"vc_paint", Color(0.92, 0.9, 0.82))
			b.box_basis(Vector3(0.008, y + t * 0.5, 0), Vector3(w - 0.02, t * 0.8, d - 0.012), Basis(Vector3.UP, 0.0))
		y += t


func rug() -> void:
	var pals := [[Color(0.55, 0.12, 0.12), Color(0.85, 0.75, 0.5)], [Color(0.15, 0.25, 0.45), Color(0.8, 0.8, 0.75)], [Color(0.35, 0.3, 0.25), Color(0.6, 0.45, 0.25)]]
	var pal: Array = pals[variant % 3]
	c(&"vc_fabric", pal[0])
	bx(Vector3(0, 0.008, 0), Vector3(2.0, 0.016, 3.0))
	if lod < 2:
		c(&"vc_fabric", pal[1])
		face_y(-0.85, -1.35, 0.85, -1.25, 0.0165)
		face_y(-0.85, 1.25, 0.85, 1.35, 0.0165)
		face_y(-0.85, -1.25, -0.75, 1.25, 0.0165)
		face_y(0.75, -1.25, 0.85, 1.25, 0.0165)
		b.push(Transform3D(Basis(Vector3.UP, PI * 0.25), Vector3(0, 0.0166, 0)))
		face_y(-0.35, -0.35, 0.35, 0.35, 0.0)
		b.pop()


func bed() -> void:
	var frame := WOOD_L if variant % 2 == 0 else WOOD_D
	var duvet := [Color(0.85, 0.85, 0.82), Color(0.3, 0.4, 0.6), Color(0.6, 0.3, 0.35)][variant % 3] as Color
	c(&"vc_wood", frame)
	bx(Vector3(0, 0.2, 0), Vector3(1.6, 0.2, 2.0))
	bx(Vector3(0, 0.45, -0.98), Vector3(1.64, 0.9, 0.06))                   # headboard
	bx(Vector3(0, 0.25, 0.98), Vector3(1.64, 0.4, 0.05))
	c(&"vc_fabric", Color(0.92, 0.92, 0.9))
	soft_box(Vector3(0, 0.38, 0), Vector3(1.5, 0.18, 1.9), 0.06)
	c(&"vc_fabric", duvet)
	soft_box(Vector3(0, 0.5, 0.22), Vector3(1.56, 0.08, 1.42), 0.04)
	if lod < 2:
		c(&"vc_fabric", Color(0.95, 0.95, 0.93))
		soft_box(Vector3(-0.38, 0.52, -0.72), Vector3(0.6, 0.12, 0.36), 0.05)
		soft_box(Vector3(0.38, 0.52, -0.72), Vector3(0.6, 0.12, 0.36), 0.05)


func wardrobe() -> void:
	var col := WOOD_L if variant % 2 == 0 else Color(0.9, 0.9, 0.88)
	c(&"vc_wood" if variant % 2 == 0 else &"vc_paint", col)
	bx(Vector3(0, 1.07, 0), Vector3(1.2, 2.0, 0.6))
	bx(Vector3(0, 2.07, 0.01), Vector3(1.26, 0.05, 0.64))
	c(&"vc_wood", col.darkened(0.3))
	for x in [-0.55, 0.55]:
		bx(Vector3(x, 0.04, 0.0), Vector3(0.06, 0.08, 0.55))
	if lod < 2:
		c(&"vc_wood" if variant % 2 == 0 else &"vc_paint", col.darkened(0.05))
		bx(Vector3(-0.3, 1.07, 0.305), Vector3(0.58, 1.9, 0.02))
		bx(Vector3(0.3, 1.07, 0.305), Vector3(0.58, 1.9, 0.02))
		c(&"vc_chrome", STEEL)
		bx(Vector3(-0.04, 1.1, 0.325), Vector3(0.02, 0.18, 0.02))
		bx(Vector3(0.04, 1.1, 0.325), Vector3(0.02, 0.18, 0.02))


func door() -> void:
	var col := [Color(0.93, 0.93, 0.9), WOOD_L, WOOD_D][variant % 3] as Color
	var key := &"vc_paint" if variant % 3 == 0 else &"vc_wood"
	c(key, col)
	bx(Vector3(0, 1.05, 0), Vector3(0.9, 2.1, 0.045))
	if lod < 2:
		c(key, col.darkened(0.08))
		for row in 3:
			for cx in [-0.2, 0.2]:
				var y0 := 0.15 + float(row) * 0.65
				var hh := 0.55 if row < 2 else 0.6
				bx(Vector3(cx, y0 + hh * 0.5, 0.026), Vector3(0.3, hh, 0.012))
				bx(Vector3(cx, y0 + hh * 0.5, -0.026), Vector3(0.3, hh, 0.012))
	c(&"vc_chrome", Color(0.8, 0.7, 0.4))
	for z in [0.035, -0.035]:
		b.ellipsoid(Vector3(0.36, 1.0, z), Vector3(0.03, 0.03, 0.025), sg(8), 4)
	if hi():
		c(&"vc_metal", STEEL)
		for y in [0.25, 1.0, 1.85]:
			bx(Vector3(-0.45, y, 0.0), Vector3(0.012, 0.09, 0.05))


func washing_machine() -> void:
	c(&"vc_paint", APPLIANCE)
	soft_box(Vector3(0, 0.425, 0), Vector3(0.6, 0.85, 0.6), 0.02)
	c(&"vc_plastic", Color(0.8, 0.8, 0.8))
	b.torus(Vector3(0, 0.42, 0.305), Vector3.BACK, 0.18, 0.025, sg(20), maxi(sg(8) >> 1, 3))
	c(&"vc_glass_dark", Color(0.4, 0.45, 0.5))
	b.disc(Vector3(0, 0.42, 0.31), Vector3.BACK, 0.17, sg(20))
	if lod < 2:
		c(&"vc_plastic", Color(0.85, 0.85, 0.85))
		bx(Vector3(-0.17, 0.78, 0.3), Vector3(0.2, 0.06, 0.02))
		c(&"vc_glow", Color(0.3, 0.6, 0.9))
		face_z(0.03, 0.765, 0.13, 0.795, 0.301)
		c(&"vc_plastic", STEEL)
		cyl(Vector3(0.2, 0.78, 0.3), Vector3(0.2, 0.78, 0.33), 0.03, 0.03, 10)


func plant_pot() -> void:
	c(&"vc_rough", [Color(0.7, 0.38, 0.25), Color(0.9, 0.9, 0.88), Color(0.2, 0.22, 0.25)][variant % 3] as Color)
	lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.12, 0.0), Vector2(0.17, 0.3), Vector2(0.19, 0.32), Vector2(0.19, 0.34), Vector2(0.165, 0.34)]), 16, true, false)
	c(&"vc_rough", Color(0.22, 0.15, 0.1))
	b.disc(Vector3(0, 0.31, 0), Vector3.UP, 0.165, sg(16))
	c(&"vc_wood", Color(0.35, 0.28, 0.15))
	vcyl(0.0, 0.0, 0.3, 0.55, 0.015, 5)
	c(&"vc_leaves", Color(0.25, 0.5, 0.2))
	var n := 7 if lod == 0 else (4 if lod == 1 else 2)
	for k in n:
		var a := TAU * float(k) / float(n) + rng.randf_range(-0.3, 0.3)
		var p := Vector3(cos(a) * 0.12, rng.randf_range(0.55, 0.85), sin(a) * 0.12)
		b.blob(p, Vector3(0.12, 0.09, 0.12) * (1.4 if lod == 2 else 1.0), sg(7), 3, rng, 0.3)


func desk() -> void:
	var col := WOOD_L if variant % 2 == 0 else Color(0.85, 0.85, 0.83)
	var key := &"vc_wood" if variant % 2 == 0 else &"vc_paint"
	c(key, col)
	bx(Vector3(0, 0.735, 0), Vector3(1.4, 0.03, 0.7))
	bx(Vector3(-0.67, 0.36, 0), Vector3(0.03, 0.72, 0.66))
	bx(Vector3(0.45, 0.36, 0), Vector3(0.45, 0.72, 0.66))
	bx(Vector3(-0.1, 0.45, -0.32), Vector3(1.1, 0.5, 0.02))
	if lod < 2:
		c(key, col.darkened(0.08))
		for k in 3:
			bx(Vector3(0.45, 0.13 + float(k) * 0.22, 0.335), Vector3(0.42, 0.2, 0.015))
		c(&"vc_chrome", STEEL)
		for k in 3:
			bx(Vector3(0.45, 0.17 + float(k) * 0.22, 0.35), Vector3(0.12, 0.015, 0.015))


func office_chair() -> void:
	c(&"vc_plastic", BLACK)
	for k in 5:
		var a := TAU * float(k) / 5.0
		var d := Vector3(cos(a), 0.0, sin(a))
		b.beam(Vector3(0, 0.1, 0), d * 0.3 + Vector3(0, 0.07, 0), 0.04, 0.03)
		if lod < 2:
			vcyl(d.x * 0.3, d.z * 0.3, 0.0, 0.06, 0.03, 6)
	c(&"vc_chrome", STEEL)
	vcyl(0.0, 0.0, 0.1, 0.45, 0.025, 8)
	c(&"vc_fabric", [Color(0.12, 0.12, 0.14), Color(0.15, 0.2, 0.35), Color(0.35, 0.1, 0.1)][variant % 3] as Color)
	soft_box(Vector3(0, 0.5, 0.02), Vector3(0.5, 0.08, 0.48), 0.035)
	b.push(Transform3D(Basis(Vector3.RIGHT, -0.1), Vector3(0, 0.82, -0.24)))
	soft_box(Vector3.ZERO, Vector3(0.46, 0.55, 0.07), 0.03)
	b.pop()
	if lod < 2:
		c(&"vc_plastic", BLACK)
		for x in [-0.27, 0.27]:
			bx(Vector3(x, 0.62, 0.0), Vector3(0.04, 0.2, 0.04))
			bx(Vector3(x, 0.72, 0.03), Vector3(0.06, 0.03, 0.25))


func computer() -> void:
	c(&"vc_plastic", BLACK)
	bx(Vector3(0, 0.01, -0.06), Vector3(0.22, 0.02, 0.16))
	bx(Vector3(0, 0.1, -0.08), Vector3(0.05, 0.18, 0.03))
	soft_box(Vector3(0, 0.3, -0.06), Vector3(0.56, 0.34, 0.035), 0.008)
	c(&"vc_glow", [Color(0.2, 0.35, 0.6), Color(0.85, 0.88, 0.92), Color(0.15, 0.4, 0.3)][variant % 3] as Color)
	face_z(-0.26, 0.15, 0.26, 0.45, -0.041)
	c(&"vc_plastic", Color(0.15, 0.15, 0.16))
	bx(Vector3(0, 0.012, 0.09), Vector3(0.44, 0.024, 0.14))
	if hi():
		c(&"vc_plastic", Color(0.3, 0.3, 0.32))
		for row in 4:
			face_y(-0.2, 0.035 + float(row) * 0.03, 0.2, 0.055 + float(row) * 0.03, 0.0245)


func kitchenware() -> void:
	match variant % 3:
		0:
			c(&"vc_metal", STEEL)
			lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.12, 0.0), Vector2(0.125, 0.02), Vector2(0.125, 0.14)]), 18, false, false)
			c(&"vc_metal", STEEL.darkened(0.1))
			lathe(Vector3(0, 0.14, 0), PackedVector2Array([Vector2(0.13, 0.0), Vector2(0.1, 0.03), Vector2(0.0, 0.04)]), 18)
			c(&"vc_plastic", BLACK)
			vcyl(0.0, 0.0, 0.18, 0.2, 0.02, 8)
			bx(Vector3(-0.15, 0.11, 0), Vector3(0.06, 0.02, 0.03))
			bx(Vector3(0.15, 0.11, 0), Vector3(0.06, 0.02, 0.03))
		1:
			c(&"vc_paint", Color(0.8, 0.15, 0.1))
			lathe(Vector3.ZERO, PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.1, 0.0), Vector2(0.11, 0.08), Vector2(0.08, 0.16), Vector2(0.03, 0.18), Vector2(0.0, 0.19)]), 16)
			cyl(Vector3(0.08, 0.06, 0), Vector3(0.15, 0.14, 0), 0.02, 0.012, 6)
			c(&"vc_plastic", BLACK)
			cyl(Vector3(-0.06, 0.17, 0), Vector3(0.06, 0.17, 0), 0.012, 0.012, 6)
		_:
			c(&"vc_paint", Color(0.95, 0.95, 0.93))
			for k in 5:
				lathe(Vector3(0, float(k) * 0.022, 0), PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.09, 0.0), Vector2(0.13, 0.018), Vector2(0.135, 0.02)]), 16)


## Straight flight: bottom step at +Z, rising towards −Z to 3.0 m. Treads, risers, stringers, rail.
func stairs() -> void:
	var steps := 15 if lod < 2 else 1
	var rise := 3.0 / 15.0
	var run := 3.5 / 15.0
	c(&"vc_wood", WOOD_L)
	if lod == 2:
		var prof := PackedVector2Array([Vector2(1.75, 0.0), Vector2(-1.75, 0.0), Vector2(-1.75, 3.0)])
		b.push(Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3.ZERO))
		b.prism(prof, -0.5, 0.5)
		b.pop()
		return
	for i in steps:
		var z1 := 1.75 - float(i) * run
		var y1 := float(i + 1) * rise
		bmm(Vector3(-0.48, y1 - 0.035, z1 - run - 0.02), Vector3(0.48, y1, z1))       # tread
		c(&"vc_paint", Color(0.92, 0.92, 0.9))
		bmm(Vector3(-0.46, y1 - rise, z1 - 0.02), Vector3(0.46, y1 - 0.035, z1 - 0.005))  # riser
		c(&"vc_wood", WOOD_L)
	c(&"vc_wood", WOOD_D)
	for x in [-0.5, 0.5]:
		b.beam(Vector3(x, 0.0, 1.75), Vector3(x, 3.0, -1.75), 0.04, 0.3)
	if hi():
		b.beam(Vector3(0.48, 0.95, 1.75), Vector3(0.48, 3.95, -1.75), 0.05, 0.06)
		for i in range(0, steps, 2):
			var z := 1.75 - (float(i) + 0.5) * run
			var y := (float(i) + 1.0) * rise
			bx(Vector3(0.48, y + 0.45, z), Vector3(0.03, 0.9, 0.03))


func shop_shelf() -> void:
	c(&"vc_metal", Color(0.85, 0.86, 0.87))
	bx(Vector3(0, 0.06, 0), Vector3(2.0, 0.12, 0.5))
	bx(Vector3(0, 0.95, -0.02), Vector3(2.0, 1.7, 0.04))
	for x in [-0.98, 0.98]:
		bx(Vector3(x, 0.9, 0), Vector3(0.04, 1.8, 0.5))
	var cols := [Color(0.9, 0.2, 0.15), Color(0.1, 0.5, 0.8), Color(0.95, 0.8, 0.15), Color(0.2, 0.6, 0.25), Color(0.9, 0.5, 0.1), Color(0.95, 0.95, 0.92)]
	for k in 4:
		var y := 0.15 + float(k) * 0.42
		c(&"vc_metal", Color(0.8, 0.81, 0.82))
		bx(Vector3(0, y, 0.12), Vector3(1.92, 0.025, 0.4))
		if lod == 1:
			c(&"vc_paint", cols[k % cols.size()])
			bx(Vector3(0, y + 0.13, 0.1), Vector3(1.8, 0.24, 0.3))
		elif hi():
			var x := -0.9
			while x < 0.85:
				var w := rng.randf_range(0.08, 0.16)
				var h := rng.randf_range(0.12, 0.3)
				c(&"vc_paint", cols[rng.randi() % cols.size()])
				bx(Vector3(x + w * 0.5, y + 0.013 + h * 0.5, 0.12), Vector3(w * 0.9, h, 0.28))
				x += w

class_name BuildingBuilder
extends PropKit
## Buildings (Agent 3) for Assets.build_building(spec). Pure data + read-only materials, no nodes →
## safe on WorkerThreadPool threads. Local space: origin = footprint centre on the ground, the
## front door faces +Z. Facades have real window openings (reveals, frames, sills, muntins,
## shutters) with recessed glass in the separate "windows" mesh, corner boards / string courses /
## cornices, eaves with fascia + gutters, gable / hip / gambrel / flat (parapet) roofs, porches,
## shop fronts with awnings and sign bands, curtain walls with setbacks and rooftop units.
## Inside: floor slabs, partitions with door gaps, straight stairs with stairwell openings and
## railings, a basement room. Styles: house, farmhouse, cabin, barn, shed, warehouse, shop,
## gas_station, office, pavilion, apartment, office_tower (unknown styles fall back by construction).

const HOUSES := [&"house", &"farmhouse", &"cabin"]
const SIGNS: Array[String] = ["SHOP", "BAKERY", "CAFE", "DELI", "BOOKS", "PHARMACY", "MARKET", "DINER", "STORE", "TOYS"]

var mats: Dictionary = {}
var style: StringName = &"house"
var construction := 0
var fp := Vector2(10.0, 10.0)
var floors := 1
var fh := 3.0
var roof_kind: StringName = &"gable"
var has_basement := false
var color := Color.WHITE
var base_y := 0.3
var t := 0.22
var hx := 5.0
var hz := 5.0
var top_y := 3.3
var wall_key: StringName = &"f_siding"
var trim := Color(0.95, 0.95, 0.93)
var inner_col := Color(1.0, 1.0, 1.0)
var glass_key: StringName = &"glass"
var door_x := 0.0
var door_w := 1.3
var door_h := 2.3
var win_w := 1.0
var shutters := false
var shutter_col := Color(0.15, 0.25, 0.18)
var tiers: Array = []          # [first floor, end floor, inset]
var stair_holes: Array = []    # per floor index: Rect2 (xz) or null
var stair_x := 0.0

var wb := MeshBuilder.new()
var gb := MeshBuilder.new()
var rb := MeshBuilder.new()
var fb := MeshBuilder.new()
var ib := MeshBuilder.new()
var ob := MeshBuilder.new()
var bb := MeshBuilder.new()
var lb := MeshBuilder.new()
var out: Dictionary = {}


func generate(spec: Dictionary, p_mats: Dictionary) -> Dictionary:
	mats = p_mats
	fp = spec.get("footprint", Vector2(10.0, 10.0))
	fp = fp.max(Vector2(4.0, 4.0))
	floors = maxi(int(spec.get("floors", 1)), 1)
	fh = maxf(float(spec.get("floor_height", 3.0)), 2.4)
	has_basement = bool(spec.get("has_basement", false))
	construction = int(spec.get("construction", GameConst.Construction.WOOD_FRAME))
	style = StringName(spec.get("style", &"house"))
	roof_kind = StringName(spec.get("roof", &"gable"))
	color = spec.get("color", Color(0.9, 0.9, 0.87))
	setup(0, clampi(int(spec.get("lod", 0)), 0, 2), int(spec.get("seed", 0)), false)
	_setup_style()
	out = {"wall_colliders": [], "roof_colliders": [], "floor_colliders": [], "basement_colliders": [], "window_transforms": [], "interior_slots": [], "extras": []}
	_foundation()
	for ti in tiers.size():
		_tier_walls(ti)
	_roof()
	_floors()
	if lod == 0:
		_interior()
	if has_basement:
		_basement()
	_extras()
	_lod_mesh()
	out["walls"] = wb.commit(mats)
	out["windows"] = gb.commit(mats) if not gb.is_empty() else null
	out["roof"] = rb.commit(mats)
	out["floors"] = fb.commit(mats)
	out["foundation"] = ob.commit(mats)
	out["interior_walls"] = ib.commit(mats) if not ib.is_empty() else null
	out["basement"] = bb.commit(mats) if has_basement else null
	out["lod_mesh"] = lb.commit(mats)
	out["door_transform"] = Transform3D(Basis(), Vector3(door_x, base_y, hz))
	var hatch := Vector3(door_x, base_y, hz - 1.9)
	out["basement_hatch_top"] = Transform3D(Basis(), hatch)
	var bot := GameConst.BASEMENT_FLOOR_Y if has_basement else 0.0
	var ridge := float(out.get("_ridge", top_y + 1.0))
	out.erase("_ridge")
	out["aabb"] = AABB(Vector3(-hx - 0.6, bot - 0.3, -hz - 0.6), Vector3(fp.x + 1.2, ridge + 0.3 - bot + 0.3, fp.y + 1.2))
	return out


# ------------------------------------------------------------------------------ setup
func _setup_style() -> void:
	hx = fp.x * 0.5
	hz = fp.y * 0.5
	var house := HOUSES.has(style)
	match construction:
		GameConst.Construction.BRICK:
			wall_key = &"f_brick"
			t = 0.3
			trim = Color(0.8, 0.77, 0.7)
		GameConst.Construction.STEEL_CONCRETE:
			wall_key = &"f_panel"
			t = 0.35
			trim = Color(0.22, 0.24, 0.27)
		GameConst.Construction.METAL_SHED:
			wall_key = &"f_metal"
			t = 0.2
			trim = Color(0.36, 0.37, 0.39)
		_:
			wall_key = &"f_siding"
			t = 0.22
			trim = Color(0.96, 0.96, 0.94) if rng.randf() < 0.75 else Color(0.93, 0.89, 0.8)
	if style == &"cabin" or style == &"barn":
		wall_key = &"f_plank"
		trim = Color(0.95, 0.95, 0.93) if style == &"barn" else Color(0.35, 0.25, 0.16)
	if style == &"apartment":
		wall_key = &"f_stucco"
	base_y = 0.3
	if style == &"farmhouse":
		base_y = 0.45
	elif style in [&"barn", &"shed", &"warehouse"]:
		base_y = 0.05
	elif not house:
		base_y = 0.15
	top_y = base_y + float(floors) * fh
	door_w = 1.3
	door_h = 2.3
	door_x = 0.0
	match style:
		&"shop", &"gas_station":
			door_w = 1.8
			door_h = 2.4
		&"barn":
			door_w = 3.4
			door_h = minf(3.8, fh - 0.6)
		&"warehouse", &"shed":
			door_w = 1.2
			door_h = 2.2
			door_x = hx - 1.6
		&"office_tower", &"apartment":
			door_w = 2.4 if style == &"office_tower" else 1.8
			door_h = 2.8 if style == &"office_tower" else 2.4
	win_w = rng.randf_range(0.9, 1.15)
	shutters = house and rng.randf() < 0.45
	var sh: Array[Color] = [Color(0.12, 0.22, 0.15), Color(0.08, 0.08, 0.09), Color(0.35, 0.12, 0.1), Color(0.15, 0.2, 0.35)]
	shutter_col = sh[rng.randi() % sh.size()]
	glass_key = &"glass_office" if style == &"office_tower" else &"glass"
	tiers = [[0, floors, 0.0]]
	if style == &"office_tower" and floors >= 12 and minf(fp.x, fp.y) >= 20.0:
		var split := int(float(floors) * rng.randf_range(0.55, 0.75))
		tiers = [[0, split, 0.0], [split, floors, minf(3.0, minf(fp.x, fp.y) * 0.12)]]
	stair_holes.resize(floors + 1)
	stair_holes.fill(null)


static func _bc(center: Vector3, size: Vector3, basis: Basis = Basis()) -> Dictionary:
	var s := BoxShape3D.new()
	s.size = size.max(Vector3(0.02, 0.02, 0.02))
	return {"shape": s, "transform": Transform3D(basis, center)}


func _use(mb: MeshBuilder, key: StringName, col: Color, p_wet: float = 1.0) -> void:
	b = mb
	b.set_surface(key)
	b.set_color(Color(col.r, col.g, col.b, p_wet))


func _tier_half(ti: int) -> Vector2:
	var inset := float((tiers[ti] as Array)[2])
	return Vector2(hx - inset, hz - inset)


func _facade_xf(side: int, h: Vector2) -> Transform3D:
	match side:
		1:
			return Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(h.x, 0.0, 0.0))
		2:
			return Transform3D(Basis(Vector3.UP, PI), Vector3(0.0, 0.0, -h.y))
		3:
			return Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-h.x, 0.0, 0.0))
	return Transform3D(Basis(), Vector3(0.0, 0.0, h.y))


## Wall slab in the current facade frame: outer face at z0 (+Z), inner face at z1 < z0.
func _slab(xa: float, xb: float, ya: float, yb: float, z0: float, z1: float, key: StringName, col: Color, in_key: StringName, in_col: Color, in_wet: float) -> void:
	if xb - xa < 0.004 or yb - ya < 0.004:
		return
	b.set_surface(key)
	b.set_color(Color(col.r, col.g, col.b, 1.0))
	b.quad(Vector3(xa, ya, z0), Vector3(xb, ya, z0), Vector3(xb, yb, z0), Vector3(xa, yb, z0))
	b.quad(Vector3(xa, yb, z0), Vector3(xb, yb, z0), Vector3(xb, yb, z1), Vector3(xa, yb, z1))
	b.quad(Vector3(xa, ya, z1), Vector3(xb, ya, z1), Vector3(xb, ya, z0), Vector3(xa, ya, z0))
	b.quad(Vector3(xa, ya, z1), Vector3(xa, ya, z0), Vector3(xa, yb, z0), Vector3(xa, yb, z1))
	b.quad(Vector3(xb, ya, z0), Vector3(xb, ya, z1), Vector3(xb, yb, z1), Vector3(xb, yb, z0))
	b.set_surface(in_key)
	b.set_color(Color(in_col.r, in_col.g, in_col.b, in_wet))
	b.quad(Vector3(xb, ya, z1), Vector3(xa, ya, z1), Vector3(xa, yb, z1), Vector3(xb, yb, z1))


# ------------------------------------------------------------------------------ facades
## Openings of one facade: [x0, x1, y0, y1, kind]; kinds 0 window, 1 door, 2 roller door,
## 3 shop window, 4 curtain glass, 5 loft door, 6 high window, 7 open arch.
func _openings(side: int, ln: float, ti: int) -> Array:
	var ops: Array = []
	var f0 := int((tiers[ti] as Array)[0])
	var f1 := int((tiers[ti] as Array)[1])
	var front := side == 0 and ti == 0
	var half := ln * 0.5
	match style:
		&"office_tower":
			for f in range(f0, f1):
				var y0 := base_y + float(f) * fh
				if f == 0:
					ops.append([-half + 0.6, half - 0.6, base_y + 0.05, y0 + fh - 0.35, 4])
				else:
					ops.append([-half + 0.5, half - 0.5, y0 + 0.85, y0 + fh - 0.05, 4])
		&"warehouse", &"shed":
			if front:
				var n := 1 if style == &"shed" else clampi(int((ln - 6.0) / 5.5), 1, 4)
				var dw := 3.2 if style == &"shed" else 4.0
				var span := ln - 5.0
				for k in n:
					var cx := -half + 1.5 + span * (float(k) + 0.5) / float(n)
					if style == &"shed":
						cx = -0.8
					ops.append([cx - dw * 0.5, cx + dw * 0.5, base_y, base_y + minf(4.2, fh - 0.8), 2])
				ops.append([door_x - door_w * 0.5, door_x + door_w * 0.5, base_y, base_y + door_h, 1])
			elif style == &"warehouse":
				var k := -half + 3.0
				while k < half - 3.0:
					ops.append([k - 1.2, k + 1.2, top_y - 1.7, top_y - 0.9, 6])
					k += 4.5
			else:
				ops.append([-0.5, 0.5, base_y + 1.6, base_y + 2.4, 0])
		&"barn":
			if front:
				ops.append([-door_w * 0.5, door_w * 0.5, base_y, base_y + door_h, 1])
				ops.append([-0.9, 0.9, minf(top_y - 1.6, base_y + door_h + 0.6), minf(top_y - 0.2, base_y + door_h + 2.0), 5])
			elif side % 2 == 1:
				var k := -half + 2.5
				while k < half - 2.0:
					ops.append([k - 0.4, k + 0.4, base_y + 1.7, base_y + 2.5, 0])
					k += 3.6
		&"pavilion":
			var n := maxi(int(ln / 2.6), 1)
			for k in n:
				var cx := -half + ln * (float(k) + 0.5) / float(n)
				var w := ln / float(n) - 0.7
				var y0 := base_y if (front and k == n / 2) else base_y + 0.9
				ops.append([cx - w * 0.5, cx + w * 0.5, y0, top_y - 0.45, 7])
		_:
			var shopfront := style in [&"shop", &"gas_station"]
			for f in range(f0, f1):
				var y0 := base_y + float(f) * fh
				if f == 0 and shopfront and side == 0:
					var top := y0 + minf(fh - 0.55, 2.9)
					ops.append([-half + 0.55, door_x - door_w * 0.5 - 0.25, y0 + 0.45, top, 3])
					ops.append([door_x + door_w * 0.5 + 0.25, half - 0.55, y0 + 0.45, top, 3])
					continue
				if f == 0 and shopfront:
					if side == 2:
						ops.append([-1.6, -0.4, y0 + 1.8, y0 + 2.4, 6])
						ops.append([0.4, 1.6, y0 + 1.8, y0 + 2.4, 6])
					continue
				var ww := win_w
				var wh := minf(1.45, fh - 1.3)
				var sill := 0.9
				var spacing := 2.9
				if style == &"office":
					ww = 1.4
					wh = minf(1.7, fh - 1.1)
					sill = 0.8
					spacing = 2.3
				elif style == &"apartment":
					ww = 1.4
					wh = minf(1.5, fh - 1.2)
					spacing = 3.0
				elif style == &"cabin":
					ww = 0.85
					wh = 1.0
					sill = 1.0
				elif not HOUSES.has(style):
					ww = 1.2
					wh = minf(1.5, fh - 1.2)
					spacing = 2.6
				var n := maxi(int((ln - 1.2) / spacing), 1)
				for k in n:
					var cx := -half + ln * (float(k) + 0.5) / float(n)
					if front and f == 0 and absf(cx - door_x) < door_w * 0.5 + ww * 0.5 + 0.35:
						continue
					if absf(cx) + ww * 0.5 > half - 0.35:
						continue
					ops.append([cx - ww * 0.5, cx + ww * 0.5, y0 + sill, y0 + sill + wh, 0])
	if front and not style in [&"barn", &"warehouse", &"shed"]:
		ops.append([door_x - door_w * 0.5, door_x + door_w * 0.5, base_y, base_y + door_h, 1])
	return ops


func _tier_walls(ti: int) -> void:
	var tr: Array = tiers[ti]
	var h := _tier_half(ti)
	var y_bot := 0.0 if ti == 0 else base_y + float(int(tr[0])) * fh
	var y_top := base_y + float(int(tr[1])) * fh
	var flat := roof_kind == &"flat" or style in [&"office_tower", &"apartment", &"shop", &"gas_station", &"office"] or ti < tiers.size() - 1
	var parapet := 0.0
	if flat and not style in [&"barn", &"house", &"farmhouse", &"cabin", &"pavilion"]:
		parapet = 0.9 if construction != GameConst.Construction.METAL_SHED else 0.5
	for side in 4:
		var ln := h.x * 2.0 if side % 2 == 0 else h.y * 2.0 - 2.0 * t
		var xf := _facade_xf(side, h)
		var ops := _openings(side, ln, ti)
		b = wb
		b.push(xf)
		_facade_body(ln, ops, y_bot, y_top)
		for op: Array in ops:
			_opening_detail(op, xf, side, ln)
		_facade_trim(side, ln, y_bot, y_top, ti)
		if parapet > 0.0:
			_slab(-ln * 0.5, ln * 0.5, y_top, y_top + parapet, 0.0, -t, wall_key, color, wall_key, color, 1.0)
			_use(wb, &"vc_paint", Color(0.72, 0.71, 0.68) if construction != GameConst.Construction.STEEL_CONCRETE else trim)
			b.box_mm(Vector3(-ln * 0.5 - 0.04, y_top + parapet, -t - 0.04), Vector3(ln * 0.5 + 0.04, y_top + parapet + 0.07, 0.05))
		b.pop()
		_facade_colliders(side, ln, xf, ops, y_bot, y_top + parapet, ti)
	if ti > 0:
		_flat_roof_at(_tier_half(ti - 1), base_y + float(int(tr[0])) * fh, 0.9)


## Wall boxes around the openings (vertical strips; each strip loses the y-ranges of its holes).
func _facade_body(ln: float, ops: Array, y_bot: float, y_top: float) -> void:
	var xs: Array[float] = [-ln * 0.5, ln * 0.5]
	for op: Array in ops:
		xs.append(clampf(float(op[0]), -ln * 0.5, ln * 0.5))
		xs.append(clampf(float(op[1]), -ln * 0.5, ln * 0.5))
	xs.sort()
	for i in xs.size() - 1:
		var xa := xs[i]
		var xb := xs[i + 1]
		if xb - xa < 0.005:
			continue
		var mid := (xa + xb) * 0.5
		var holes: Array = []
		for op: Array in ops:
			if float(op[0]) <= mid and float(op[1]) >= mid:
				holes.append(Vector2(float(op[2]), float(op[3])))
		holes.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.x < q.x)
		var y := y_bot
		for hv: Vector2 in holes:
			if hv.x > y:
				_slab(xa, xb, y, hv.x, 0.0, -t, wall_key, color, &"interior_wall", inner_col, 0.0)
			y = maxf(y, hv.y)
		if y < y_top:
			_slab(xa, xb, y, y_top, 0.0, -t, wall_key, color, &"interior_wall", inner_col, 0.0)


func _opening_detail(op: Array, xf: Transform3D, side: int, ln: float) -> void:
	var x0 := float(op[0])
	var x1 := float(op[1])
	var y0 := float(op[2])
	var y1 := float(op[3])
	var kind := int(op[4])
	var zg := -t * 0.5
	var house := HOUSES.has(style)
	match kind:
		0, 6, 3, 4:
			# glass + sash
			var tint := Color(1.0, 1.0, 1.0)
			if kind == 4:
				tint = [Color(0.85, 0.95, 1.0), Color(0.8, 1.0, 0.92), Color(1.0, 0.93, 0.85)][absi(hash(color.to_html())) % 3]
				zg = -0.06
			_use(gb, glass_key, tint)
			gb.push(xf)
			gb.quad(Vector3(x0, y0, zg), Vector3(x1, y0, zg), Vector3(x1, y1, zg), Vector3(x0, y1, zg))
			_use(gb, &"vc_paint", trim if kind != 4 else Color(0.12, 0.13, 0.15))
			var fw := 0.05
			gb.box_mm(Vector3(x0, y0, zg - 0.03), Vector3(x0 + fw, y1, zg + 0.03))
			gb.box_mm(Vector3(x1 - fw, y0, zg - 0.03), Vector3(x1, y1, zg + 0.03))
			gb.box_mm(Vector3(x0, y0, zg - 0.03), Vector3(x1, y0 + fw, zg + 0.03))
			gb.box_mm(Vector3(x0, y1 - fw, zg - 0.03), Vector3(x1, y1, zg + 0.03))
			if kind == 0 and house and lod == 0:
				gb.box_mm(Vector3((x0 + x1) * 0.5 - 0.015, y0, zg - 0.01), Vector3((x0 + x1) * 0.5 + 0.015, y1, zg + 0.02))
				gb.box_mm(Vector3(x0, (y0 + y1) * 0.5 - 0.02, zg - 0.01), Vector3(x1, (y0 + y1) * 0.5 + 0.02, zg + 0.03))
			if kind == 3 or kind == 4:
				var step := 1.6 if kind == 3 else 1.5
				var n := maxi(int((x1 - x0) / step), 1)
				for k in range(1, n):
					var mx := x0 + (x1 - x0) * float(k) / float(n)
					gb.box_mm(Vector3(mx - 0.035, y0, zg - 0.02), Vector3(mx + 0.035, y1, zg + (0.08 if kind == 4 else 0.04)))
			gb.pop()
			b = wb
			if kind == 4:
				_use(wb, &"vc_metal", Color(0.3, 0.32, 0.35))
				b.box_mm(Vector3(x0, y0 - 0.06, -0.08), Vector3(x1, y0, 0.06))
			else:
				var ext := 0.08 if house else 0.05
				_use(wb, &"vc_paint", trim)
				b.box_mm(Vector3(x0 - 0.06, y0 - 0.06, -0.03), Vector3(x1 + 0.06, y0, 0.07))
				if house:
					b.box_mm(Vector3(x0 - ext, y0, 0.0), Vector3(x0, y1, 0.03))
					b.box_mm(Vector3(x1, y0, 0.0), Vector3(x1 + ext, y1, 0.03))
					b.box_mm(Vector3(x0 - ext - 0.02, y1, 0.0), Vector3(x1 + ext + 0.02, y1 + 0.12, 0.04))
				elif construction == GameConst.Construction.BRICK:
					b.box_mm(Vector3(x0 - 0.08, y1, 0.0), Vector3(x1 + 0.08, y1 + 0.18, 0.025))
				if shutters and kind == 0:
					_use(wb, &"vc_paint", shutter_col)
					for sx: float in [-1.0, 1.0]:
						var xa := x0 - 0.46 if sx < 0.0 else x1 + 0.1
						b.box_mm(Vector3(xa, y0, 0.0), Vector3(xa + 0.36, y1, 0.035))
						if lod == 0:
							_use(wb, &"vc_paint", shutter_col.darkened(0.35))
							for k in 4:
								var yy := y0 + (y1 - y0) * (float(k) + 0.5) / 4.0
								b.box_mm(Vector3(xa + 0.04, yy - 0.012, 0.035), Vector3(xa + 0.32, yy + 0.012, 0.042))
							_use(wb, &"vc_paint", shutter_col)
			if kind != 4 or int(y0 / fh) % 2 == 0 or ln < 30.0:
				var c0 := xf * Vector3((x0 + x1) * 0.5, (y0 + y1) * 0.5, zg)
				if kind != 4 or (out["window_transforms"] as Array).size() < 160:
					(out["window_transforms"] as Array).append(Transform3D(xf.basis, c0))
		1:
			_use(wb, &"vc_paint", trim)
			b.box_mm(Vector3(x0 - 0.1, y0, -0.02), Vector3(x0, y1 + 0.1, 0.04))
			b.box_mm(Vector3(x1, y0, -0.02), Vector3(x1 + 0.1, y1 + 0.1, 0.04))
			b.box_mm(Vector3(x0 - 0.14, y1 + 0.1, -0.02), Vector3(x1 + 0.14, y1 + 0.22, 0.06))
			if style == &"barn":
				_use(wb, &"vc_paint", Color(0.55, 0.12, 0.09))
				for sx: float in [-1.0, 1.0]:
					var xa := x0 - 1.75 if sx < 0.0 else x1 + 0.05
					b.box_mm(Vector3(xa, y0 + 0.05, 0.04), Vector3(xa + 1.7, y1 - 0.05, 0.09))
					_use(wb, &"vc_paint", trim)
					b.beam(Vector3(xa + 0.1, y0 + 0.15, 0.1), Vector3(xa + 1.6, y1 - 0.15, 0.1), 0.12, 0.03, Vector3.BACK)
					b.beam(Vector3(xa + 1.6, y0 + 0.15, 0.1), Vector3(xa + 0.1, y1 - 0.15, 0.1), 0.12, 0.03, Vector3.BACK)
					_use(wb, &"vc_paint", Color(0.55, 0.12, 0.09))
				_use(wb, &"vc_metal", Color(0.3, 0.3, 0.32))
				b.box_mm(Vector3(x0 - 1.9, y1 + 0.25, 0.05), Vector3(x1 + 1.9, y1 + 0.33, 0.12))
			elif HOUSES.has(style) and side == 0:
				_porch(x0, x1, y1)
		2:
			_use(wb, &"vc_metal", Color(0.62, 0.64, 0.66) if rng.randf() < 0.6 else Color(0.75, 0.72, 0.6))
			b.box_mm(Vector3(x0, y0, -t * 0.6), Vector3(x1, y1, -t * 0.6 + 0.03))
			if lod == 0:
				_use(wb, &"vc_metal", Color(0.45, 0.46, 0.48))
				var yy := y0 + 0.12
				while yy < y1 - 0.05:
					b.box_mm(Vector3(x0, yy, -t * 0.6 + 0.03), Vector3(x1, yy + 0.02, -t * 0.6 + 0.045))
					yy += 0.15
			_use(wb, &"vc_paint", trim)
			b.box_mm(Vector3(x0 - 0.12, y1, -0.05), Vector3(x1 + 0.12, y1 + 0.35, 0.12))
			b.box_mm(Vector3(x0 - 0.12, y0, -0.02), Vector3(x0, y1, 0.08))
			b.box_mm(Vector3(x1, y0, -0.02), Vector3(x1 + 0.12, y1, 0.08))
		5:
			_use(wb, &"vc_paint", Color(0.5, 0.11, 0.08))
			b.box_mm(Vector3(x0, y0, -0.06), Vector3(x1, y1, -0.02))
			_use(wb, &"vc_paint", trim)
			b.box_mm(Vector3(x0 - 0.1, y0 - 0.1, -0.02), Vector3(x1 + 0.1, y0, 0.05))
			b.box_mm(Vector3(x0 - 0.1, y1, -0.02), Vector3(x1 + 0.1, y1 + 0.1, 0.05))
			b.box_mm(Vector3(x0 - 0.1, y0, -0.02), Vector3(x0, y1, 0.05))
			b.box_mm(Vector3(x1, y0, -0.02), Vector3(x1 + 0.1, y1, 0.05))
			b.beam(Vector3(x0 + 0.08, y0 + 0.08, -0.01), Vector3(x1 - 0.08, y1 - 0.08, -0.01), 0.1, 0.03, Vector3.BACK)
			b.beam(Vector3(x1 - 0.08, y0 + 0.08, -0.01), Vector3(x0 + 0.08, y1 - 0.08, -0.01), 0.1, 0.03, Vector3.BACK)
		7:
			_use(wb, &"vc_paint", trim)
			b.box_mm(Vector3(x0, y0 - 0.06, -t - 0.02), Vector3(x1, y0, 0.05))


func _porch(x0: float, x1: float, y1: float) -> void:
	var w := (x1 - x0) + 1.2
	var cx := (x0 + x1) * 0.5
	if style == &"farmhouse":
		_use(wb, &"vc_paint", trim)
		var ln := fp.x - 1.0
		var py := base_y + 2.7
		for k in 5:
			var px := -ln * 0.5 + ln * float(k) / 4.0
			b.cylinder(Vector3(px, 0.0, 2.2), Vector3(px, py, 2.2), 0.09, 0.08, sg(8), true, true)
		b.box_mm(Vector3(-ln * 0.5 - 0.1, py, 0.0), Vector3(ln * 0.5 + 0.1, py + 0.22, 2.45))
		_use(wb, &"f_shingle", Color(0.32, 0.3, 0.3))
		b.box_basis(Vector3(0.0, py + 0.42, 1.25), Vector3(ln + 0.4, 0.08, 2.8), Basis(Vector3.RIGHT, 0.22))
		return
	_use(wb, &"vc_paint", trim)
	for sx: float in [-1.0, 1.0]:
		b.beam(Vector3(cx + sx * (w * 0.5 - 0.15), y1 - 0.45, 0.0), Vector3(cx + sx * (w * 0.5 - 0.15), y1 + 0.18, 0.85), 0.07, 0.07, Vector3.UP)
	_use(wb, &"f_shingle", Color(0.3, 0.29, 0.29))
	b.box_basis(Vector3(cx, y1 + 0.32, 0.55), Vector3(w, 0.07, 1.2), Basis(Vector3.RIGHT, 0.28))
	_use(wb, &"vc_paint", trim)
	b.box_mm(Vector3(cx - w * 0.5, y1 + 0.05, 1.05), Vector3(cx + w * 0.5, y1 + 0.2, 1.12))


func _facade_trim(side: int, ln: float, y_bot: float, y_top: float, ti: int) -> void:
	var half := ln * 0.5
	if HOUSES.has(style) or style == &"barn":
		_use(wb, &"vc_paint", trim)
		if side % 2 == 0:
			for sx: float in [-1.0, 1.0]:
				b.box_mm(Vector3(sx * half - (0.14 if sx > 0.0 else 0.0), base_y - 0.05, 0.0), Vector3(sx * half + (0.0 if sx > 0.0 else 0.14), y_top, 0.035))
				b.box_mm(Vector3(sx * half - (0.0 if sx > 0.0 else 0.035), base_y - 0.05, -0.14), Vector3(sx * half + (0.035 if sx > 0.0 else 0.0), y_top, 0.0))
		b.box_mm(Vector3(-half, y_top - 0.28, 0.0), Vector3(half, y_top, 0.03))
		if floors > 1 and style != &"barn":
			for f in range(1, floors):
				var yy := base_y + float(f) * fh
				b.box_mm(Vector3(-half, yy - 0.06, 0.0), Vector3(half, yy + 0.08, 0.03))
	elif construction == GameConst.Construction.BRICK:
		_use(wb, &"vc_paint", trim)
		for f in range(1, floors):
			var yy := base_y + float(f) * fh
			b.box_mm(Vector3(-half, yy - 0.08, 0.0), Vector3(half, yy + 0.06, 0.04))
		b.box_mm(Vector3(-half - 0.05, y_top - 0.3, 0.0), Vector3(half + 0.05, y_top - 0.12, 0.1))
		if (style == &"shop" or style == &"gas_station") and side == 0 and ti == 0:
			_shopfront(ln)
	elif construction == GameConst.Construction.STEEL_CONCRETE:
		_use(wb, &"vc_metal", trim)
		for sx: float in [-1.0, 1.0]:
			b.box_mm(Vector3(sx * half - (0.45 if sx > 0.0 else 0.0), y_bot, -0.05), Vector3(sx * half + (0.0 if sx > 0.0 else 0.45), y_top, 0.08))
		if style == &"apartment" and side == 0:
			_balconies(ln, ti)
	else:
		_use(wb, &"vc_metal", trim)
		b.box_mm(Vector3(-half, y_top - 0.2, 0.0), Vector3(half, y_top, 0.06))
		for sx: float in [-1.0, 1.0]:
			b.box_mm(Vector3(sx * half - (0.1 if sx > 0.0 else 0.0), y_bot, 0.0), Vector3(sx * half + (0.0 if sx > 0.0 else 0.1), y_top, 0.05))


func _shopfront(ln: float) -> void:
	var top := base_y + minf(fh - 0.55, 2.9)
	var stripe_a := [Color(0.75, 0.12, 0.1), Color(0.1, 0.35, 0.2), Color(0.12, 0.25, 0.55), Color(0.85, 0.6, 0.1)][rng.randi() % 4] as Color
	var stripe_b := Color(0.93, 0.92, 0.88)
	var aw := ln - 1.0
	var n := maxi(int(aw / 0.5), 2)
	for k in n:
		var xa := -aw * 0.5 + aw * float(k) / float(n)
		var xb := -aw * 0.5 + aw * float(k + 1) / float(n)
		_use(wb, &"vc_fabric", stripe_a if k % 2 == 0 else stripe_b)
		b.quad(Vector3(xa, top + 0.15, 0.02), Vector3(xb, top + 0.15, 0.02), Vector3(xb, top + 0.6, 0.0), Vector3(xa, top + 0.6, 0.0))
		b.quad(Vector3(xa, top - 0.25, 1.4), Vector3(xb, top - 0.25, 1.4), Vector3(xb, top + 0.15, 0.02), Vector3(xa, top + 0.15, 0.02))
		b.quad(Vector3(xb, top - 0.25, 1.4), Vector3(xa, top - 0.25, 1.4), Vector3(xa, top + 0.15, 0.02), Vector3(xb, top + 0.15, 0.02))
		b.quad(Vector3(xa, top - 0.5, 1.4), Vector3(xb, top - 0.5, 1.4), Vector3(xb, top - 0.25, 1.4), Vector3(xa, top - 0.25, 1.4))
	var sign_y := minf(base_y + fh - 0.45, top + 1.0)
	var sign_col := [Color(0.1, 0.12, 0.2), Color(0.95, 0.93, 0.88), Color(0.45, 0.08, 0.08), Color(0.08, 0.25, 0.15)][rng.randi() % 4] as Color
	_use(wb, &"vc_paint", sign_col)
	b.box_mm(Vector3(-aw * 0.4, sign_y - 0.32, 0.0), Vector3(aw * 0.4, sign_y + 0.32, 0.08))
	_use(wb, &"vc_glow", Color(1.0, 0.85, 0.4) if sign_col.get_luminance() < 0.5 else Color(0.6, 0.1, 0.08))
	var word: String = "FUEL" if style == &"gas_station" else SIGNS[rng.randi() % SIGNS.size()]
	pixel_text(word, 0.0, sign_y, 0.085, minf(0.09, aw * 0.7 / maxf(float(word.length()) * 4.0, 1.0)))


func _balconies(ln: float, ti: int) -> void:
	var f0 := maxi(int((tiers[ti] as Array)[0]), 1)
	var f1 := int((tiers[ti] as Array)[1])
	var n := maxi(int((ln - 1.2) / 3.0), 1)
	for f in range(f0, f1):
		var y0 := base_y + float(f) * fh
		for k in range(0, n, 2):
			var cx := -ln * 0.5 + ln * (float(k) + 0.5) / float(n)
			_use(wb, &"f_slab", Color(0.75, 0.74, 0.72))
			b.box_mm(Vector3(cx - 1.1, y0 - 0.12, 0.0), Vector3(cx + 1.1, y0 + 0.02, 1.2))
			_use(wb, &"vc_metal", Color(0.25, 0.27, 0.3))
			b.box_mm(Vector3(cx - 1.1, y0 + 0.95, 1.15), Vector3(cx + 1.1, y0 + 1.0, 1.2))
			if lod == 0:
				var bx0 := cx - 1.05
				while bx0 < cx + 1.1:
					b.box_mm(Vector3(bx0, y0, 1.16), Vector3(bx0 + 0.02, y0 + 0.95, 1.18))
					bx0 += 0.15


func _facade_colliders(side: int, ln: float, xf: Transform3D, ops: Array, y_bot: float, y_top: float, ti: int) -> void:
	var cols: Array = out["wall_colliders"]
	var spans: Array[Vector2] = [Vector2(-ln * 0.5, ln * 0.5)]
	if side == 0 and ti == 0:
		var gaps: Array[Vector2] = []
		for op: Array in ops:
			var k := int(op[4])
			if k == 1 or (k == 7 and float(op[2]) <= base_y + 0.01):
				gaps.append(Vector2(float(op[0]), float(op[1])))
				var top := float(op[3])
				var c0 := xf * Vector3((float(op[0]) + float(op[1])) * 0.5, (top + y_top) * 0.5, -t * 0.5)
				cols.append(_bc(c0, Vector3(float(op[1]) - float(op[0]), y_top - top, t), xf.basis))
		gaps.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.x < q.x)
		spans.clear()
		var x := -ln * 0.5
		for g in gaps:
			if g.x > x:
				spans.append(Vector2(x, g.x))
			x = maxf(x, g.y)
		if x < ln * 0.5:
			spans.append(Vector2(x, ln * 0.5))
	if style == &"pavilion":
		var low := base_y + 0.9
		for op: Array in ops:
			if float(op[2]) > base_y + 0.01:
				var cl := xf * Vector3((float(op[0]) + float(op[1])) * 0.5, low * 0.5, -t * 0.5)
				cols.append(_bc(cl, Vector3(float(op[1]) - float(op[0]), low, t), xf.basis))
		var pxs: Array[float] = [-ln * 0.5]
		for op: Array in ops:
			pxs.append(float(op[0]))
			pxs.append(float(op[1]))
		pxs.append(ln * 0.5)
		for i in range(0, pxs.size() - 1, 2):
			if pxs[i + 1] - pxs[i] > 0.05:
				var cp := xf * Vector3((pxs[i] + pxs[i + 1]) * 0.5, (y_bot + y_top) * 0.5, -t * 0.5)
				cols.append(_bc(cp, Vector3(pxs[i + 1] - pxs[i], y_top - y_bot, t), xf.basis))
		var ct := xf * Vector3(0.0, top_y - 0.22, -t * 0.5)
		cols.append(_bc(ct, Vector3(ln, 0.45, t), xf.basis))
		return
	for sp in spans:
		if sp.y - sp.x < 0.02:
			continue
		var cc := xf * Vector3((sp.x + sp.y) * 0.5, (y_bot + y_top) * 0.5, -t * 0.5)
		cols.append(_bc(cc, Vector3(sp.y - sp.x, y_top - y_bot, t), xf.basis))


# ------------------------------------------------------------------------------ roofs
func _roof() -> void:
	var h := _tier_half(tiers.size() - 1)
	var house := HOUSES.has(style)
	if style == &"barn":
		var w := h.x
		var tan_lo := tan(deg_to_rad(58.0))
		var tan_hi := tan(deg_to_rad(24.0))
		var knee_x := w * 0.56
		var knee_y := top_y + (w - knee_x) * tan_lo
		var ridge := knee_y + knee_x * tan_hi
		_profile_roof(PackedVector2Array([Vector2(-w, top_y), Vector2(-knee_x, knee_y), Vector2(0.0, ridge), Vector2(knee_x, knee_y), Vector2(w, top_y)]), h.y, true, 0.45, 0.35, &"f_metal" if rng.randf() < 0.5 else &"f_shingle", Color(0.45, 0.46, 0.48))
		_cupola(ridge)
		out["_ridge"] = ridge + 1.6
		return
	var flat := roof_kind == &"flat" or style in [&"office_tower", &"apartment", &"shop", &"gas_station", &"office"]
	if flat:
		_flat_roof_at(h, top_y, 0.9 if construction != GameConst.Construction.METAL_SHED else 0.5)
		_rooftop(h)
		out["_ridge"] = top_y + 3.5
		return
	var pitch := deg_to_rad(rng.randf_range(28.0, 36.0) if house else (12.0 if construction == GameConst.Construction.METAL_SHED else 26.0))
	var key: StringName = &"f_shingle"
	var rcol := [Color(0.3, 0.29, 0.29), Color(0.38, 0.27, 0.2), Color(0.22, 0.26, 0.24), Color(0.35, 0.35, 0.37)][rng.randi() % 4] as Color
	if construction == GameConst.Construction.METAL_SHED or (style == &"cabin" and rng.randf() < 0.5):
		key = &"f_metal"
		rcol = [Color(0.55, 0.57, 0.6), Color(0.45, 0.15, 0.12), Color(0.2, 0.32, 0.25)][rng.randi() % 3] as Color
	var along_x := h.x >= h.y
	var wspan := h.y if along_x else h.x
	var lspan := h.x if along_x else h.y
	var ridge_y := top_y + wspan * tan(pitch)
	out["_ridge"] = ridge_y + 1.2
	if roof_kind == &"hip" or style == &"pavilion":
		_hip_roof(h, pitch, key, rcol)
	else:
		_profile_roof(PackedVector2Array([Vector2(-wspan, top_y), Vector2(0.0, ridge_y), Vector2(wspan, top_y)]), lspan, not along_x, 0.45, 0.32, key, rcol)
	if house and rng.randf() < 0.55:
		_use(rb, &"f_brick", Color(0.55, 0.27, 0.2))
		var cxz := Vector3(h.x * 0.45 * (1.0 if rng.randf() < 0.5 else -1.0), 0.0, -h.y * 0.3)
		b.box_mm(Vector3(cxz.x - 0.35, top_y - 0.5, cxz.z - 0.35), Vector3(cxz.x + 0.35, ridge_y + 0.7, cxz.z + 0.35))
		_use(rb, &"vc_rough", Color(0.45, 0.44, 0.42))
		b.box_mm(Vector3(cxz.x - 0.42, ridge_y + 0.7, cxz.z - 0.42), Vector3(cxz.x + 0.42, ridge_y + 0.8, cxz.z + 0.42))


## Extruded roof profile (gable / gambrel). prof = (across, y) eave → ridge → eave; the ridge runs
## along Z when `along_z`, else along X. Shingled top with explicit UVs, soffit, fascia + gutter,
## barge boards, ridge cap, gable / gambrel end walls with a vent; convex hull collider.
func _profile_roof(prof: PackedVector2Array, half_len: float, along_z: bool, eave: float, rake: float, key: StringName, rcol: Color) -> void:
	var basis := Basis(Vector3.UP, PI * 0.5) if along_z else Basis()
	rb.push(Transform3D(basis, Vector3.ZERO))
	b = rb
	var n := prof.size()
	var p0 := prof[0]
	var p1 := prof[1]
	var d0 := (p1 - p0).normalized()
	var pe := prof.duplicate()
	pe[0] = p0 - d0 * (eave / maxf(d0.x, 0.2))
	var pn := prof[n - 1]
	var dn := (prof[n - 2] - pn).normalized()
	pe[n - 1] = pn - dn * (eave / maxf(-dn.x, 0.2))
	var l0 := -half_len - rake
	var l1 := half_len + rake
	# local frame: x = along the ridge, z = across (profile x), y up; quads wound CCW around
	# their outward normal (shingles face up, the soffit below faces down)
	var v_acc := 0.0
	for i in n - 1:
		var a := pe[i]
		var c := pe[i + 1]
		var seg := a.distance_to(c)
		_use(rb, key, rcol)
		if a.x > c.x:
			b.quad_uv(Vector3(l0, a.y, a.x), Vector3(l1, a.y, a.x), Vector3(l1, c.y, c.x), Vector3(l0, c.y, c.x), Vector2(l0, v_acc), Vector2(l1, v_acc), Vector2(l1, v_acc + seg), Vector2(l0, v_acc + seg))
		else:
			b.quad_uv(Vector3(l1, a.y, a.x), Vector3(l0, a.y, a.x), Vector3(l0, c.y, c.x), Vector3(l1, c.y, c.x), Vector2(l1, v_acc), Vector2(l0, v_acc), Vector2(l0, v_acc + seg), Vector2(l1, v_acc + seg))
		v_acc += seg
		_use(rb, &"vc_paint", trim.darkened(0.05))
		var off := Vector3(0.0, -0.14, 0.0)
		if a.x > c.x:
			b.quad(Vector3(l1, a.y, a.x) + off, Vector3(l0, a.y, a.x) + off, Vector3(l0, c.y, c.x) + off, Vector3(l1, c.y, c.x) + off)
		else:
			b.quad(Vector3(l0, a.y, a.x) + off, Vector3(l1, a.y, a.x) + off, Vector3(l1, c.y, c.x) + off, Vector3(l0, c.y, c.x) + off)
		for lx: float in [l0, l1]:
			b.beam(Vector3(lx, a.y - 0.04, a.x), Vector3(lx, c.y - 0.04, c.x), 0.05, 0.24, Vector3.UP)
	# fascia + gutters along both eaves, ridge cap
	for e: Vector2 in [pe[0], pe[n - 1]]:
		_use(rb, &"vc_paint", trim)
		b.box_mm(Vector3(l0, e.y - 0.24, e.x - 0.03), Vector3(l1, e.y + 0.02, e.x + 0.03))
		if lod == 0:
			_use(rb, &"vc_metal", Color(0.75, 0.76, 0.78))
			var gx := e.x + (0.08 if e.x > 0.0 else -0.08)
			b.cylinder(Vector3(l0, e.y - 0.12, gx), Vector3(l1, e.y - 0.12, gx), 0.06, 0.06, 6, true, true)
	var top_i := 0
	for i in n:
		if prof[i].y > prof[top_i].y:
			top_i = i
	_use(rb, key, rcol.darkened(0.2))
	b.box_mm(Vector3(l0, prof[top_i].y - 0.02, prof[top_i].x - 0.12), Vector3(l1, prof[top_i].y + 0.07, prof[top_i].x + 0.12))
	# end walls (profile between the wall corners) at both ends
	var poly := PackedVector2Array()
	for i in n:
		poly.append(Vector2(prof[i].x, prof[i].y))
	for e2 in 2:
		var x_end := (half_len if e2 == 0 else -half_len)
		var dirx := 1.0 if e2 == 0 else -1.0
		b.push(Transform3D(Basis(Vector3.UP, -PI * 0.5) if e2 == 0 else Basis(Vector3.UP, PI * 0.5), Vector3(x_end, 0.0, 0.0)))
		_use(rb, wall_key, color)
		var mpoly := PackedVector2Array()
		for p in poly:
			mpoly.append(Vector2(p.x * dirx, p.y))
		b.prism(mpoly, -t, 0.0)
		if lod == 0:
			_use(rb, &"vc_paint", trim)
			var vy := prof[top_i].y - (prof[top_i].y - top_y) * 0.42
			b.box_mm(Vector3(-0.35, vy - 0.25, 0.0), Vector3(0.35, vy + 0.25, 0.04))
			_use(rb, &"vc_paint", trim.darkened(0.5))
			for k in 4:
				b.box_mm(Vector3(-0.28, vy - 0.18 + 0.11 * float(k), 0.04), Vector3(0.28, vy - 0.14 + 0.11 * float(k), 0.06))
		b.pop()
	rb.pop()
	# collider: convex hull of the roof volume
	var pts := PackedVector3Array()
	for p in pe:
		for lx: float in [l0, l1]:
			pts.append(basis * Vector3(lx, p.y, p.x))
	var hull := ConvexPolygonShape3D.new()
	hull.points = pts
	(out["roof_colliders"] as Array).append({"shape": hull, "transform": Transform3D.IDENTITY})


func _hip_roof(h: Vector2, pitch: float, key: StringName, rcol: Color) -> void:
	b = rb
	var o := 0.45
	var tp := tan(pitch)
	var aa := h.x + o
	var bb2 := h.y + o
	var swap := h.x < h.y
	var big := maxf(aa, bb2)
	var small := minf(aa, bb2)
	var r := big - small
	var ye := top_y - o * tp
	var yr := ye + small * tp
	out["_ridge"] = yr + 1.0
	rb.push(Transform3D(Basis(Vector3.UP, PI * 0.5) if swap else Basis(), Vector3.ZERO))
	_use(rb, key, rcol)
	var c00 := Vector3(-big, ye, -small)
	var c10 := Vector3(big, ye, -small)
	var c11 := Vector3(big, ye, small)
	var c01 := Vector3(-big, ye, small)
	var r0 := Vector3(-r, yr, 0.0)
	var r1 := Vector3(r, yr, 0.0)
	b.quad(c01, c11, r1, r0)
	b.quad(c10, c00, r0, r1)
	b.tri(c11, c10, r1)
	b.tri(c00, c01, r0)
	_use(rb, &"vc_paint", trim.darkened(0.05))
	var dn := Vector3(0.0, -0.14, 0.0)
	b.quad(c11 + dn, c01 + dn, r0 + dn, r1 + dn)
	b.quad(c00 + dn, c10 + dn, r1 + dn, r0 + dn)
	b.tri(c10 + dn, c11 + dn, r1 + dn)
	b.tri(c01 + dn, c00 + dn, r0 + dn)
	_use(rb, &"vc_paint", trim)
	b.box_mm(Vector3(-big, ye - 0.24, small - 0.03), Vector3(big, ye + 0.02, small + 0.03))
	b.box_mm(Vector3(-big, ye - 0.24, -small - 0.03), Vector3(big, ye + 0.02, -small + 0.03))
	b.box_mm(Vector3(big - 0.03, ye - 0.24, -small), Vector3(big + 0.03, ye + 0.02, small))
	b.box_mm(Vector3(-big - 0.03, ye - 0.24, -small), Vector3(-big + 0.03, ye + 0.02, small))
	_use(rb, key, rcol.darkened(0.2))
	if r > 0.05:
		b.box_mm(Vector3(-r, yr - 0.02, -0.12), Vector3(r, yr + 0.07, 0.12))
	for cn: Vector3 in [c00, c10, c11, c01]:
		b.beam(cn + Vector3(0.0, 0.03, 0.0), (r1 if cn.x > 0.0 else r0) + Vector3(0.0, 0.03, 0.0), 0.16, 0.06, Vector3.UP)
	if lod == 0 and HOUSES.has(style):
		_use(rb, &"vc_metal", Color(0.75, 0.76, 0.78))
		for sz: float in [-1.0, 1.0]:
			b.cylinder(Vector3(-big, ye - 0.12, sz * (small + 0.08)), Vector3(big, ye - 0.12, sz * (small + 0.08)), 0.06, 0.06, 6, true, true)
	rb.pop()
	var pts := PackedVector3Array()
	var rot := Basis(Vector3.UP, PI * 0.5) if swap else Basis()
	for p: Vector3 in [c00, c10, c11, c01, r0, r1]:
		pts.append(rot * p)
	var hull := ConvexPolygonShape3D.new()
	hull.points = pts
	(out["roof_colliders"] as Array).append({"shape": hull, "transform": Transform3D.IDENTITY})


func _flat_roof_at(h: Vector2, y: float, parapet: float) -> void:
	b = rb
	var ix := h.x - t
	var iz := h.y - t
	_use(rb, &"vc_rough", Color(0.3, 0.3, 0.31) if construction != GameConst.Construction.METAL_SHED else Color(0.55, 0.57, 0.6))
	face_y(-ix, -iz, ix, iz, y + 0.01)
	if lod == 0:
		_use(rb, &"vc_rough", Color(0.24, 0.24, 0.25))
		for k in 3:
			var zz := -iz + (iz * 2.0) * (float(k) + 0.5) / 3.0
			b.box_mm(Vector3(-ix, y + 0.01, zz - 0.04), Vector3(ix, y + 0.03, zz + 0.04))
	(out["roof_colliders"] as Array).append(_bc(Vector3(0.0, y - 0.12, 0.0), Vector3(ix * 2.0, 0.25, iz * 2.0)))
	if parapet > 0.0 and lod == 0:
		# membrane up-stand along the inner face of the parapet
		_use(rb, &"vc_rough", Color(0.2, 0.2, 0.21))
		var up := minf(parapet, 0.3)
		b.box_mm(Vector3(-ix, y, -iz), Vector3(ix, y + up, -iz + 0.03))
		b.box_mm(Vector3(-ix, y, iz - 0.03), Vector3(ix, y + up, iz))
		b.box_mm(Vector3(-ix, y, -iz), Vector3(-ix + 0.03, y + up, iz))
		b.box_mm(Vector3(ix - 0.03, y, -iz), Vector3(ix, y + up, iz))


func _rooftop(h: Vector2) -> void:
	b = rb
	var n := 1 + rng.randi() % 3
	if style == &"office_tower":
		n += 2
	for k in n:
		var p := Vector3(rng.randf_range(-h.x * 0.55, h.x * 0.55), top_y, rng.randf_range(-h.y * 0.55, h.y * 0.55))
		var s := Vector3(rng.randf_range(1.2, 2.4), rng.randf_range(0.9, 1.6), rng.randf_range(1.0, 2.0))
		if style == &"office_tower":
			s *= 1.8
		_use(rb, &"vc_metal", Color(0.72, 0.73, 0.74))
		b.box_mm(p - Vector3(s.x * 0.5, 0.0, s.z * 0.5), p + Vector3(s.x * 0.5, s.y, s.z * 0.5))
		if lod == 0:
			_use(rb, &"vc_plastic", Color(0.12, 0.12, 0.13))
			b.cylinder(p + Vector3(0.0, s.y, 0.0), p + Vector3(0.0, s.y + 0.06, 0.0), minf(s.x, s.z) * 0.32, minf(s.x, s.z) * 0.32, 12, false, true)
	if construction == GameConst.Construction.METAL_SHED and lod == 0:
		_use(rb, &"vc_glass", Color(0.8, 0.85, 0.88))
		var k := -h.x + 4.0
		while k < h.x - 3.0:
			b.box_mm(Vector3(k - 0.8, top_y, -h.y * 0.5), Vector3(k + 0.8, top_y + 0.25, h.y * 0.5))
			k += 6.0
	if style == &"office_tower":
		_use(rb, &"f_panel", color.darkened(0.15))
		b.box_mm(Vector3(-3.0, top_y, -2.5), Vector3(3.0, top_y + 3.2, 2.5))


func _cupola(ridge: float) -> void:
	b = rb
	_use(rb, &"vc_paint", trim)
	b.box_mm(Vector3(-0.6, ridge - 0.3, -0.6), Vector3(0.6, ridge + 0.9, 0.6))
	_use(rb, &"vc_paint", Color(0.2, 0.2, 0.2))
	for k in 4:
		b.push(Transform3D(Basis(Vector3.UP, PI * 0.5 * float(k)), Vector3.ZERO))
		b.box_mm(Vector3(-0.4, ridge + 0.15, 0.6), Vector3(0.4, ridge + 0.7, 0.62))
		b.pop()
	_use(rb, &"f_metal", Color(0.45, 0.46, 0.48))
	b.cylinder(Vector3(0.0, ridge + 0.9, 0.0), Vector3(0.0, ridge + 1.5, 0.0), 0.95, 0.02, 4, true, false)


# ------------------------------------------------------------------------------ floors, stairs
func _floors() -> void:
	var house := HOUSES.has(style)
	var top_key: StringName = &"floor_wood" if house or style == &"office" else (&"f_slab" if construction != GameConst.Construction.WOOD_FRAME else &"floor_wood")
	var st := 0.3 if construction == GameConst.Construction.STEEL_CONCRETE else 0.2
	var want_stairs := lod == 0 and floors > 1 and not style in [&"barn", &"warehouse", &"shed", &"pavilion"]
	for f in floors + 1:
		var ti := _tier_of(mini(f, floors - 1))
		var h := _tier_half(ti)
		var ix := h.x - t
		var iz := h.y - t
		var y := base_y + float(f) * fh
		var rects: Array[Rect2] = [Rect2(-ix, -iz, ix * 2.0, iz * 2.0)]
		var hole: Variant = stair_holes[f] if f < stair_holes.size() else null
		if f > 0 and f < floors and want_stairs and f <= _max_stair_floor():
			hole = _stair_rect(f - 1)
			stair_holes[f] = hole
		if hole is Rect2:
			rects = _subtract(rects[0], hole)
		for r in rects:
			if f < floors:
				_use(fb, top_key, Color(1.0, 1.0, 1.0) if top_key == &"floor_wood" else Color(0.62, 0.61, 0.6), 0.0)
				face_y(r.position.x, r.position.y, r.end.x, r.end.y, y)
			if f > 0:
				_use(fb, &"interior_wall", Color(1.0, 1.0, 1.0), 0.0)
				b.quad(Vector3(r.position.x, y - st, r.position.y), Vector3(r.end.x, y - st, r.position.y), Vector3(r.end.x, y - st, r.end.y), Vector3(r.position.x, y - st, r.end.y))
			if f < floors or style != &"house":
				(out["floor_colliders"] as Array).append(_bc(Vector3(r.get_center().x, y - st * 0.5, r.get_center().y), Vector3(r.size.x, st, r.size.y)))
		if hole is Rect2 and f > 0:
			_stairs(f - 1, hole)


func _tier_of(f: int) -> int:
	for i in tiers.size():
		var tr: Array = tiers[i]
		if f >= int(tr[0]) and f < int(tr[1]):
			return i
	return 0


func _max_stair_floor() -> int:
	return 6 if construction == GameConst.Construction.STEEL_CONCRETE else floors


## Stair flight footprint (xz) from floor f to f + 1: rises toward −Z.
func _stair_rect(f: int) -> Rect2:
	var run := clampf(ceilf(fh / 0.19) * 0.25, 3.0, 4.6)
	var h := _tier_half(_tier_of(f + 1))
	if construction == GameConst.Construction.STEEL_CONCRETE:
		return Rect2(-2.2, -run * 0.5, 1.1, run)
	if style in [&"shop", &"gas_station"]:
		return Rect2(h.x - t - 1.15, -h.y + t + 0.4, 1.05, run)
	var hall := 2.0
	var z0 := hz - t - 2.4
	z0 = minf(z0, h.y - t - 0.4)
	return Rect2(-hall * 0.5 + 0.05, z0 - run, 1.0, run)


static func _subtract(r: Rect2, hole: Rect2) -> Array[Rect2]:
	var o: Array[Rect2] = []
	var hh := r.intersection(hole)
	if hh.size.x <= 0.0 or hh.size.y <= 0.0:
		o.append(r)
		return o
	if hh.position.y > r.position.y:
		o.append(Rect2(r.position.x, r.position.y, r.size.x, hh.position.y - r.position.y))
	if hh.end.y < r.end.y:
		o.append(Rect2(r.position.x, hh.end.y, r.size.x, r.end.y - hh.end.y))
	if hh.position.x > r.position.x:
		o.append(Rect2(r.position.x, hh.position.y, hh.position.x - r.position.x, hh.size.y))
	if hh.end.x < r.end.x:
		o.append(Rect2(hh.end.x, hh.position.y, r.end.x - hh.end.x, hh.size.y))
	return o


func _stairs(f: int, rect: Rect2) -> void:
	var y0 := base_y + float(f) * fh
	var n := int(ceilf(fh / 0.19))
	var rise := fh / float(n)
	var tread := rect.size.y / float(n)
	var x0 := rect.position.x
	var x1 := rect.end.x
	var zs := rect.end.y
	var wood := HOUSES.has(style)
	_use(fb, &"vc_wood" if wood else &"f_slab", Color(0.6, 0.45, 0.3) if wood else Color(0.7, 0.69, 0.66), 0.0)
	for k in n:
		b.box_mm(Vector3(x0, y0 + rise * float(k), zs - tread * float(k + 1)), Vector3(x1, y0 + rise * float(k + 1), zs - tread * float(k)))
	_use(fb, &"vc_metal" if not wood else &"vc_wood", Color(0.3, 0.3, 0.32) if not wood else Color(0.45, 0.32, 0.2), 0.0)
	var rail_x := x1 - 0.03
	b.beam(Vector3(rail_x, y0 + 0.95, zs), Vector3(rail_x, y0 + fh + 0.95, rect.position.y), 0.05, 0.06, Vector3.UP)
	if lod == 0:
		for k in range(0, n, 3):
			var zz := zs - tread * (float(k) + 0.5)
			var yy := y0 + rise * float(k + 1)
			b.box_mm(Vector3(rail_x - 0.015, yy, zz - 0.015), Vector3(rail_x + 0.015, yy + 0.95 - rise * 0.5, zz + 0.015))
	# upper floor railing around the opening (open side)
	var y1 := y0 + fh
	b.box_mm(Vector3(x1, y1 + 0.95, rect.position.y), Vector3(x1 + 0.05, y1 + 1.0, zs))
	for k in 4:
		var zz := rect.position.y + rect.size.y * (float(k) + 0.5) / 4.0
		b.box_mm(Vector3(x1, y1, zz - 0.02), Vector3(x1 + 0.04, y1 + 0.95, zz + 0.02))
	var ang := atan2(fh, rect.size.y)
	var slope_len := sqrt(fh * fh + rect.size.y * rect.size.y)
	var basis := Basis(Vector3.RIGHT, ang)
	var mid := Vector3((x0 + x1) * 0.5, y0 + fh * 0.5, zs - rect.size.y * 0.5) - basis.y * 0.06
	(out["floor_colliders"] as Array).append(_bc(mid, Vector3(x1 - x0, 0.12, slope_len), basis))
	(out["wall_colliders"] as Array).append(_bc(Vector3(x1 + 0.025, y1 + 0.5, rect.get_center().y), Vector3(0.05, 1.0, rect.size.y)))


# ------------------------------------------------------------------------------ interior
func _interior() -> void:
	var slots: Array = out["interior_slots"]
	match style:
		&"pavilion":
			return
		&"barn", &"warehouse", &"shed":
			var ix := hx - t
			var iz := hz - t
			slots.append({"transform": Transform3D(Basis(), Vector3(0.0, base_y, 0.0)), "room": &"barn" if style == &"barn" else &"warehouse", "size": Vector2(ix * 2.0 - 1.0, iz * 2.0 - 1.0), "floor": 0})
			if style == &"barn":
				var k := -iz + 3.0
				while k < iz - 3.5:
					for sx: float in [-1.0, 1.0]:
						_partition(Vector3(sx * ix, 0.0, k), Vector3(sx * (ix - 3.0), 0.0, k), base_y, base_y + 1.4, [])
					k += 3.2
			elif style == &"warehouse" and ix > 8.0:
				var ox := -ix + 6.0
				var oz := -iz + 5.0
				_partition(Vector3(ox, 0.0, -iz), Vector3(ox, 0.0, oz), base_y, base_y + 2.8, [Vector2(1.0, 2.0)])
				_partition(Vector3(-ix, 0.0, oz), Vector3(ox, 0.0, oz), base_y, base_y + 2.8, [])
				slots.append({"transform": Transform3D(Basis(), Vector3((ox - ix) * 0.5, base_y, (oz - iz) * 0.5)), "room": &"office", "size": Vector2(5.4, 4.4), "floor": 0})
			return
	for f in floors:
		var ti := _tier_of(f)
		var h := _tier_half(ti)
		var ix := h.x - t
		var iz := h.y - t
		var y := base_y + float(f) * fh
		var yt := y + fh - (0.3 if construction == GameConst.Construction.STEEL_CONCRETE else 0.2)
		if construction == GameConst.Construction.STEEL_CONCRETE:
			_core(f, y, yt, ix, iz)
			continue
		if style in [&"shop", &"gas_station"] and f == 0:
			var zp := -iz + minf(3.6, iz * 0.7)
			_partition(Vector3(-ix, 0.0, zp), Vector3(ix, 0.0, zp), y, yt, [Vector2(-ix + 1.2, -ix + 2.2)])
			slots.append({"transform": Transform3D(Basis(), Vector3(0.0, y, (zp + iz) * 0.5)), "room": &"shop", "size": Vector2(ix * 2.0 - 0.6, iz - zp - 0.6), "floor": f})
			slots.append({"transform": Transform3D(Basis(), Vector3(-0.6, y, (zp - iz) * 0.5)), "room": &"storage", "size": Vector2(ix * 2.0 - 3.0, zp + iz - 0.4), "floor": f})
			continue
		_house_floor(f, y, yt, ix, iz)


## Hall along Z through the door, rooms left / right split front / back, door gaps into the hall.
func _house_floor(f: int, y: float, yt: float, ix: float, iz: float) -> void:
	var slots: Array = out["interior_slots"]
	var hall := 2.0 if floors > 1 else 1.6
	var hw := hall * 0.5
	var zdiv := rng.randf_range(-0.6, 0.6) if iz > 3.5 else 99.0
	var srect: Rect2 = _stair_rect(f) if floors > 1 else Rect2(0.0, 0.0, 0.0, 0.0)
	var names_g: Array[StringName] = [&"living", &"kitchen", &"living", &"bathroom"]
	var names_u: Array[StringName] = [&"bedroom", &"bathroom", &"bedroom", &"bedroom"]
	if style == &"office":
		names_g = [&"office", &"office", &"lobby", &"office"]
		names_u = [&"office", &"office", &"office", &"bathroom"]
	elif style == &"cabin":
		names_g = [&"living", &"bedroom", &"kitchen", &"bathroom"]
	var names := names_g if f == 0 else names_u
	if ix - hw < 2.0:
		slots.append({"transform": Transform3D(Basis(), Vector3(0.0, y, 0.0)), "room": names[0], "size": Vector2(ix * 2.0 - 0.6, iz * 2.0 - 0.6), "floor": f})
		return
	for side in 2:
		var sx := -1.0 if side == 0 else 1.0
		var wall_x := sx * hw
		var gaps: Array[Vector2] = []
		var front_door := Vector2(iz - 2.3, iz - 1.4)
		if side == 0 and floors > 1:
			front_door = Vector2(srect.end.y + 0.15, minf(srect.end.y + 1.05, iz - 0.2))
		gaps.append(front_door)
		if zdiv < 50.0:
			var back_door := Vector2(-iz + 0.5, -iz + 1.4)
			if side == 0 and floors > 1 and srect.position.y - 1.0 < -iz + 0.3:
				back_door = Vector2(zdiv - 1.1, zdiv - 0.2) if zdiv - 1.1 > srect.position.y else Vector2(-iz + 0.3, -iz + 1.2)
			gaps.append(back_door)
		_partition(Vector3(wall_x, 0.0, iz), Vector3(wall_x, 0.0, -iz), y, yt, _local_gaps(gaps, iz))
		var x_in := wall_x + sx * 0.06
		var x_out := sx * ix
		var cx := (x_in + x_out) * 0.5
		var w := absf(x_out - x_in)
		if zdiv < 50.0:
			_partition(Vector3(x_in, 0.0, zdiv), Vector3(x_out, 0.0, zdiv), y, yt, [])
			slots.append({"transform": Transform3D(Basis(), Vector3(cx, y, (zdiv + iz) * 0.5)), "room": names[side * 2], "size": Vector2(w - 0.5, iz - zdiv - 0.5), "floor": f})
			slots.append({"transform": Transform3D(Basis(), Vector3(cx, y, (zdiv - iz) * 0.5)), "room": names[side * 2 + 1], "size": Vector2(w - 0.5, zdiv + iz - 0.5), "floor": f})
		else:
			slots.append({"transform": Transform3D(Basis(), Vector3(cx, y, 0.0)), "room": names[side * 2], "size": Vector2(w - 0.5, iz * 2.0 - 0.5), "floor": f})


## Door gaps given in building z → distances along a wall that runs from +iz to −iz.
static func _local_gaps(gaps: Array[Vector2], iz: float) -> Array:
	var o: Array = []
	for g in gaps:
		o.append(Vector2(iz - maxf(g.x, g.y), iz - minf(g.x, g.y)))
	return o


## Partition wall from p0 to p1 (xz) between heights y0..y1 with door gaps (distances from p0).
func _partition(p0: Vector3, p1: Vector3, y0: float, y1: float, gaps: Array) -> void:
	var d := Vector3(p1.x - p0.x, 0.0, p1.z - p0.z)
	var ln := d.length()
	if ln < 0.2:
		return
	var dir := d / ln
	var basis := Basis(dir, Vector3.UP, dir.cross(Vector3.UP))
	var th := 0.12
	var spans: Array[Vector2] = []
	var x := 0.0
	var sorted := gaps.duplicate()
	sorted.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.x < q.x)
	for g: Vector2 in sorted:
		if g.x > x:
			spans.append(Vector2(x, g.x))
		x = maxf(x, g.y)
	if x < ln:
		spans.append(Vector2(x, ln))
	b = ib
	b.push(Transform3D(basis, Vector3(p0.x, 0.0, p0.z)))
	for sp in spans:
		if sp.y - sp.x < 0.05:
			continue
		_slab(sp.x, sp.y, y0, y1, th * 0.5, -th * 0.5, &"interior_wall", inner_col, &"interior_wall", inner_col, 0.0)
		var c := Transform3D(basis, Vector3(p0.x, 0.0, p0.z)) * Vector3((sp.x + sp.y) * 0.5, (y0 + y1) * 0.5, 0.0)
		(out["wall_colliders"] as Array).append(_bc(c, Vector3(sp.y - sp.x, y1 - y0, th), basis))
	for g: Vector2 in sorted:
		var gx0 := clampf(g.x, 0.0, ln)
		var gx1 := clampf(g.y, 0.0, ln)
		if gx1 - gx0 < 0.3 or y1 - y0 < 2.3:
			continue
		var dt := y0 + 2.1
		_slab(gx0, gx1, dt, y1, th * 0.5, -th * 0.5, &"interior_wall", inner_col, &"interior_wall", inner_col, 0.0)
		_use(ib, &"vc_wood" if HOUSES.has(style) else &"vc_paint", Color(0.92, 0.9, 0.86), 0.0)
		b.box_mm(Vector3(gx0 - 0.06, y0, -th * 0.5 - 0.015), Vector3(gx0, dt + 0.06, th * 0.5 + 0.015))
		b.box_mm(Vector3(gx1, y0, -th * 0.5 - 0.015), Vector3(gx1 + 0.06, dt + 0.06, th * 0.5 + 0.015))
		b.box_mm(Vector3(gx0 - 0.06, dt, -th * 0.5 - 0.015), Vector3(gx1 + 0.06, dt + 0.06, th * 0.5 + 0.015))
	b.pop()


## Tower floor: central stair core (walls with a door gap) + four zones around it.
func _core(f: int, y: float, yt: float, ix: float, iz: float) -> void:
	var slots: Array = out["interior_slots"]
	var cw := 2.6
	var cd := 2.6
	if f <= _max_stair_floor():
		_partition(Vector3(-cw, 0.0, cd), Vector3(cw, 0.0, cd), y, yt, [Vector2(0.6, 1.6)])
		_partition(Vector3(cw, 0.0, -cd), Vector3(-cw, 0.0, -cd), y, yt, [])
		_partition(Vector3(cw, 0.0, cd), Vector3(cw, 0.0, -cd), y, yt, [])
		_partition(Vector3(-cw, 0.0, -cd), Vector3(-cw, 0.0, cd), y, yt, [])
	var room: StringName = &"office" if style == &"office_tower" else &"living"
	var kinds: Array[StringName] = [room, room, room, room]
	if style == &"apartment":
		kinds = [&"living", &"bedroom", &"kitchen", &"bedroom"]
	var qx := (ix + cw) * 0.5
	var qz := (iz + cd) * 0.5
	var zones: Array[Vector3] = [Vector3(-qx, 0.0, qz), Vector3(qx, 0.0, qz), Vector3(-qx, 0.0, -qz), Vector3(qx, 0.0, -qz)]
	for k in 4:
		slots.append({"transform": Transform3D(Basis(), Vector3(zones[k].x, y, zones[k].z)), "room": kinds[k], "size": Vector2(maxf(ix - cw - 0.6, 1.5), maxf(iz - cd - 0.6, 1.5)), "floor": f})


# ------------------------------------------------------------------------------ foundation, basement
func _foundation() -> void:
	_use(ob, &"concrete", Color(1.0, 1.0, 1.0))
	var e := 0.06
	b.box_mm(Vector3(-hx - e, -0.25, -hz - e), Vector3(hx + e, base_y, hz + e))
	out["foundation_collider"] = _bc(Vector3(0.0, (base_y - 0.25) * 0.5, 0.0), Vector3(fp.x + e * 2.0, base_y + 0.25, fp.y + e * 2.0))


func _basement() -> void:
	var by0 := GameConst.BASEMENT_FLOOR_Y
	var bh := 3.0
	var bw := clampf(fp.x - 1.0, 3.0, 8.0)
	var bd := clampf(fp.y - 1.0, 3.0, 8.0)
	var parts: Array = [
		[Vector3(0, by0 - 0.15, 0), Vector3(bw, 0.3, bd)], [Vector3(0, by0 + bh + 0.15, 0), Vector3(bw, 0.3, bd)],
		[Vector3(0, by0 + bh * 0.5, -bd * 0.5), Vector3(bw, bh, 0.3)], [Vector3(0, by0 + bh * 0.5, bd * 0.5), Vector3(bw, bh, 0.3)],
		[Vector3(-bw * 0.5, by0 + bh * 0.5, 0), Vector3(0.3, bh, bd)], [Vector3(bw * 0.5, by0 + bh * 0.5, 0), Vector3(0.3, bh, bd)],
	]
	_use(bb, &"concrete", Color(0.9, 0.9, 0.88), 0.0)
	for p: Array in parts:
		b.box(p[0], p[1])
		(out["basement_colliders"] as Array).append(_bc(p[0], p[1]))
	if lod == 0:
		var ix := bw * 0.5 - 0.15
		var iz := bd * 0.5 - 0.15
		_use(bb, &"vc_wood", Color(0.6, 0.46, 0.3), 0.0)
		for k in 3:
			b.box_mm(Vector3(-ix + 0.1, by0 + 0.4 + 0.6 * float(k), -iz), Vector3(-ix + 1.9, by0 + 0.44 + 0.6 * float(k), -iz + 0.45))
		for px: float in [-ix + 0.12, -ix + 1.86]:
			b.box_mm(Vector3(px - 0.03, by0, -iz + 0.02), Vector3(px + 0.03, by0 + 1.7, -iz + 0.08))
		_use(bb, &"vc_metal", Color(0.75, 0.76, 0.77), 0.0)
		b.cylinder(Vector3(ix - 0.45, by0, -iz + 0.45), Vector3(ix - 0.45, by0 + 1.5, -iz + 0.45), 0.3, 0.3, 12, false, true)
		_use(bb, &"vc_glow", Color(1.0, 0.85, 0.6), 0.0)
		b.ellipsoid(Vector3(0.0, by0 + bh - 0.15, 0.0), Vector3(0.06, 0.08, 0.06), 8, 5)
	var hatch := Vector3(door_x, base_y, hz - 1.9)
	var inner := AABB(Vector3(-bw * 0.5 + 0.9, by0, -bd * 0.5 + 0.9), Vector3(bw - 1.8, 0.0, bd - 1.8))
	out["basement_hatch"] = Transform3D(Basis(), Vector3(clampf(hatch.x, inner.position.x, inner.end.x), by0 + 0.1, clampf(hatch.z, inner.position.z, inner.end.z)))


# ------------------------------------------------------------------------------ extras, LOD
func _extras() -> void:
	var ex: Array = out["extras"]
	if style == &"gas_station":
		var eb := MeshBuilder.new()
		b = eb
		_use(eb, &"vc_metal", Color(0.3, 0.31, 0.33))
		for sx: float in [-0.7, 0.7]:
			b.box_mm(Vector3(sx - 0.12, 0.0, -0.12), Vector3(sx + 0.12, 5.2, 0.12))
		_use(eb, &"vc_paint", Color(0.85, 0.12, 0.1))
		b.box_mm(Vector3(-1.2, 5.2, -0.25), Vector3(1.2, 6.8, 0.25))
		_use(eb, &"vc_glow", Color(1.0, 1.0, 0.95))
		pixel_text("GAS", 0.0, 6.35, 0.26, 0.12)
		_use(eb, &"vc_paint", Color(0.05, 0.05, 0.06))
		b.box_mm(Vector3(-1.1, 3.6, -0.2), Vector3(1.1, 5.1, 0.2))
		_use(eb, &"vc_glow", Color(1.0, 0.55, 0.1))
		pixel_text("345", 0.0, 4.6, 0.21, 0.1)
		pixel_text("326", 0.0, 4.0, 0.21, 0.1)
		var xf := Transform3D(Basis(), Vector3(hx + 2.0, 0.0, hz + 2.5))
		var cols: Array = [_bc(xf * Vector3(0.0, 3.4, 0.0), Vector3(2.4, 6.8, 0.5))]
		ex.append({"mesh": eb.commit(mats), "transform": xf, "colliders": cols, "hide_at_stage": 3, "aabb": AABB(Vector3(-1.2, 0.0, -0.25), Vector3(2.4, 6.8, 0.5))})
		(out["wall_colliders"] as Array).append_array(cols)
	elif style == &"office_tower" or (style == &"apartment" and rng.randf() < 0.6):
		var eb2 := MeshBuilder.new()
		b = eb2
		var mast := 9.0 if style == &"office_tower" else 0.0
		if mast > 0.0:
			_use(eb2, &"vc_metal", Color(0.7, 0.7, 0.72))
			b.cylinder(Vector3.ZERO, Vector3(0.0, mast, 0.0), 0.18, 0.06, 8, true, true)
			_use(eb2, &"vc_emissive", Color(1.0, 0.1, 0.05))
			b.ellipsoid(Vector3(0.0, mast + 0.1, 0.0), Vector3(0.15, 0.15, 0.15), 8, 5)
		else:
			_use(eb2, &"vc_wood", Color(0.45, 0.33, 0.22))
			b.cylinder(Vector3(0.0, 1.4, 0.0), Vector3(0.0, 3.6, 0.0), 1.3, 1.3, 14, true, false)
			b.cylinder(Vector3(0.0, 3.6, 0.0), Vector3(0.0, 4.4, 0.0), 1.35, 0.1, 14, false, false)
			_use(eb2, &"vc_metal", Color(0.3, 0.3, 0.32))
			for k in 4:
				var a := TAU * float(k) / 4.0 + 0.4
				b.cylinder(Vector3(cos(a) * 1.0, 0.0, sin(a) * 1.0), Vector3(cos(a) * 1.0, 1.45, sin(a) * 1.0), 0.06, 0.06, 6, false, false)
		var tp := _tier_half(tiers.size() - 1)
		var xf2 := Transform3D(Basis(), Vector3(tp.x * 0.5, top_y + (3.2 if style == &"office_tower" else 0.0), -tp.y * 0.4))
		var cols2: Array = [_bc(xf2 * Vector3(0.0, maxf(mast, 4.4) * 0.5, 0.0), Vector3(0.4 if mast > 0.0 else 2.7, maxf(mast, 4.4), 0.4 if mast > 0.0 else 2.7))]
		ex.append({"mesh": eb2.commit(mats), "transform": xf2, "colliders": cols2, "hide_at_stage": 2, "aabb": AABB(Vector3(-1.4, 0.0, -1.4), Vector3(2.8, maxf(mast, 4.4) + 0.3, 2.8))})
		(out["wall_colliders"] as Array).append_array(cols2)


## One-surface far LOD: walls with window bands, simplified roof.
func _lod_mesh() -> void:
	b = lb
	for ti in tiers.size():
		var tr: Array = tiers[ti]
		var h := _tier_half(ti)
		var y0 := 0.0 if ti == 0 else base_y + float(int(tr[0])) * fh
		var y1 := base_y + float(int(tr[1])) * fh
		_use(lb, &"vc_lod", color)
		b.box_mm(Vector3(-h.x, y0, -h.y), Vector3(h.x, y1, h.y))
		_use(lb, &"vc_lod", Color(0.16, 0.19, 0.23) if style != &"office_tower" else Color(0.2, 0.28, 0.36))
		for f in range(int(tr[0]), int(tr[1])):
			var ya := base_y + float(f) * fh + (0.9 if style != &"office_tower" else 0.8)
			var yb := ya + minf(1.4, fh - 1.2) if style != &"office_tower" else base_y + float(f + 1) * fh - 0.1
			for side in 4:
				var xf := _facade_xf(side, h)
				var ln := (h.x if side % 2 == 0 else h.y) * 2.0 - 1.0
				b.push(xf)
				b.quad(Vector3(-ln * 0.5, ya, 0.02), Vector3(ln * 0.5, ya, 0.02), Vector3(ln * 0.5, yb, 0.02), Vector3(-ln * 0.5, yb, 0.02))
				b.pop()
	var h2 := _tier_half(tiers.size() - 1)
	var ridge := float(out.get("_ridge", top_y + 1.0)) - 1.0
	_use(lb, &"vc_lod", Color(0.3, 0.29, 0.29))
	if ridge > top_y + 0.5 and roof_kind != &"flat":
		var along_x := h2.x >= h2.y
		var poly := PackedVector2Array([Vector2(-(h2.y if along_x else h2.x) - 0.3, top_y - 0.1), Vector2((h2.y if along_x else h2.x) + 0.3, top_y - 0.1), Vector2(0.0, ridge)])
		var half := (h2.x if along_x else h2.y) + 0.3
		b.push(Transform3D(Basis(Vector3.UP, -PI * 0.5) if along_x else Basis(), Vector3.ZERO))
		b.prism(poly, -half, half)
		b.pop()
	else:
		b.box_mm(Vector3(-h2.x, top_y, -h2.y), Vector3(h2.x, top_y + 0.4, h2.y))

class_name DistrictDresser
extends RefCounted
## District-specific ground paint + dense dressing (props, vehicles, fences, crop rows).
## Runs on worker threads through ChunkPlanner; writes only into the ChunkContext.

const CURB_H := ChunkContext.CURB_H
const D := GameConst.District


static func base_ground(district: int) -> StringName:
	match district:
		D.DOWNTOWN:
			return &"paving"
		D.INDUSTRIAL:
			return &"concrete"
		_:
			return &"grass"


static func dress(ctx: ChunkContext) -> void:
	match ctx.district:
		D.DOWNTOWN:
			_downtown(ctx)
		D.COMMERCIAL:
			_commercial(ctx)
		D.RESIDENTIAL:
			_residential(ctx)
		D.INDUSTRIAL:
			_industrial(ctx)
		D.PARK:
			_park(ctx)
		D.RURAL_FARM:
			_farm(ctx)
		_:
			_forest(ctx)


static func _fp(ctx: ChunkContext, side: StringName, u: float, v: float, y := 0.0) -> Vector3:
	var p := BuildingPlanner.frame_point(ctx.build, side, u, v)
	p.y = y
	return p


static func _scatter_trees(ctx: ChunkContext, r: Rect2, cell: float, chance: float, pine: float) -> void:
	var nx := floori(r.size.x / cell)
	var nz := floori(r.size.y / cell)
	for ix in nx:
		for iz in nz:
			if ctx.rng.randf() > chance:
				continue
			var p := Vector3(r.position.x + (ix + 0.5) * cell + ctx.rng.randf_range(-cell, cell) * 0.35, 0.0,
				r.position.y + (iz + 0.5) * cell + ctx.rng.randf_range(-cell, cell) * 0.35)
			ctx.tree(p, pine)


static func _scatter(ctx: ChunkContext, id: StringName, r: Rect2, count: int, radius := 0.6, s_min := 1.0, s_max := 1.0) -> void:
	for i in count:
		var p := ctx.rand_in(r, radius)
		if ctx.occ_free_at(p, radius):
			ctx.prop(id, p, ctx.rng.randf() * TAU, ctx.rng.randf_range(s_min, s_max))


# ================================================================== RESIDENTIAL
static func _residential(ctx: ChunkContext) -> void:
	for z: Dictionary in ctx.zones:
		if z["kind"] == &"res_lot":
			_res_lot(ctx, z)
	for z: Dictionary in ctx.zones:
		if z["kind"] == &"green":
			_green(ctx, z["rect"])


static func _res_lot(ctx: ChunkContext, z: Dictionary) -> void:
	var side: StringName = z["side"]
	var u0: float = z["u0"]
	var u1: float = z["u1"]
	var depth: float = z["depth"]
	var uc: float = z["uc"]
	var w: float = z["w"]
	var d: float = z["d"]
	var sb: float = z["setback"]
	var drive: float = z["drive"]
	var front := BuildingPlanner.frame_front(side)
	var yaw_f := ChunkContext.yaw_of(front)
	var rng := ctx.rng
	# driveway + walkway (paint, and keep sidewalk/parking lane in front of the driveway clear)
	var ud := clampf(uc + drive * (w * 0.5 + 2.2), u0 + 1.8, u1 - 1.8)
	var drect := BuildingPlanner.frame_rect(ctx.build, side, ud - 1.6, ud + 1.6, 0.0, sb + d * 0.75)
	ctx.paint(drect, &"concrete")
	ctx.occ_mark(drect)
	ctx.occ_mark(BuildingPlanner.frame_rect(ctx.build, side, ud - 1.9, ud + 1.9, -(ChunkContext.SW + 7.5), 0.0))
	var wrect := BuildingPlanner.frame_rect(ctx.build, side, uc - 0.6, uc + 0.6, 0.0, sb)
	ctx.paint(wrect, &"paving")
	ctx.occ_mark(wrect)
	if rng.randf() < 0.75:
		ctx.vehicle(_fp(ctx, side, ud, sb + 0.4), yaw_f)
	ctx.prop(&"mailbox", _fp(ctx, side, ud + drive * 2.4, 0.5), yaw_f, 1.0, true)
	for k in rng.randi_range(1, 2):
		ctx.prop(&"trash_can", _fp(ctx, side, ud - drive * (2.4 + k * 0.75), 0.7), yaw_f + rng.randf_range(-0.3, 0.3))
	# front garden
	var nb := rng.randi_range(2, 4)
	for k in nb:
		var bu := lerpf(uc - w * 0.5 + 0.9, uc + w * 0.5 - 0.9, (k + 0.5) / nb)
		if absf(bu - uc) < 1.3:
			continue
		ctx.prop(&"bush", _fp(ctx, side, bu, sb - 0.9), rng.randf() * TAU, rng.randf_range(0.7, 1.1))
	if rng.randf() < 0.65:
		ctx.prop(&"flower_bed", _fp(ctx, side, uc - drive * 2.6, sb - 2.2), yaw_f, 1.0, true)
	if rng.randf() < 0.8:
		ctx.tree(_fp(ctx, side, uc - drive * rng.randf_range(w * 0.25, w * 0.5), rng.randf_range(2.0, maxf(sb - 2.5, 2.1))), 0.15)
	if rng.randf() < 0.3:
		ctx.prop(&"bicycle", _fp(ctx, side, ud - drive * 1.9, sb + d * 0.6), yaw_f + PI * 0.5 + rng.randf_range(-0.3, 0.3))
	# back yard
	var bv0 := sb + d + 1.5
	var bv1 := depth - 1.2
	if bv1 - bv0 > 3.5:
		var yard := BuildingPlanner.frame_rect(ctx.build, side, u0 + 1.0, u1 - 1.0, bv0, bv1)
		if rng.randf() < 0.55:
			var g := _fp(ctx, side, uc + rng.randf_range(-w * 0.3, w * 0.3), bv0 + 1.4)
			ctx.prop(&"bbq_grill", g, yaw_f + PI + rng.randf_range(-0.4, 0.4))
			for k in rng.randi_range(0, 3):
				ctx.prop(&"lawn_chair", g + Vector3(rng.randf_range(-2.5, 2.5), 0.0, rng.randf_range(-2.5, 2.5)), rng.randf() * TAU)
		if rng.randf() < 0.22:
			_scatter(ctx, &"picnic_table", yard, 1, 1.2)
		for k in rng.randi_range(1, 3):
			ctx.tree(ctx.rand_in(yard, 1.5), 0.25)
		if rng.randf() < 0.5:
			_scatter(ctx, &"bush", yard, rng.randi_range(1, 3), 0.8, 0.7, 1.2)
		if rng.randf() < 0.4:
			_scatter(ctx, &"puddle", yard, 1, 1.0, 0.7, 1.2)
		_scatter(ctx, &"leaf_pile", yard, rng.randi_range(0, 2), 0.7)
		# fences (rear + one side, last lot closes the other side)
		var fv0 := sb + d + 0.6
		ctx.fence_line(_fp(ctx, side, u0, depth - 0.15), _fp(ctx, side, u1, depth - 0.15))
		ctx.fence_line(_fp(ctx, side, u0 + 0.15, fv0), _fp(ctx, side, u0 + 0.15, depth - 0.3))
		if bool(z["last"]):
			ctx.fence_line(_fp(ctx, side, u1 - 0.15, fv0), _fp(ctx, side, u1 - 0.15, depth - 0.3))


static func _green(ctx: ChunkContext, r: Rect2) -> void:
	_scatter_trees(ctx, r, 8.0, 0.55, 0.2)
	_scatter(ctx, &"picnic_table", r, 2, 1.2)
	_scatter(ctx, &"bench", r, 2, 1.0)
	_scatter(ctx, &"bush", r, 4, 0.8, 0.7, 1.2)
	_scatter(ctx, &"leaf_pile", r, 2, 0.7)


# ================================================================== DOWNTOWN
static func _downtown(ctx: ChunkContext) -> void:
	for z: Dictionary in ctx.zones:
		if z["kind"] == &"plaza":
			_plaza(ctx, z["rect"])
		elif z["kind"] == &"tower_lot":
			_tower_surround(ctx, ctx.lots[int(z["building"])], z["rect"])
	if ctx.rng.randf() < 0.5:
		var side: StringName = ChunkContext.SIDES[ctx.rng.randi() % 4]
		var ur := BuildingPlanner.frame_u_range(ctx.build, side)
		var p := _fp(ctx, side, ctx.rng.randf_range(ur.x + 10.0, ur.y - 10.0), 1.0)
		if ctx.occ_free_at(p, 2.0):
			ctx.prop(&"billboard", p, ChunkContext.yaw_of(BuildingPlanner.frame_front(side)), 1.0, true)


static func _plaza(ctx: ChunkContext, r: Rect2) -> void:
	var lawn := r.grow(-8.0)
	if lawn.size.x > 6.0 and lawn.size.y > 6.0:
		ctx.paint(lawn, &"grass")
	var inner := r.grow(-3.0)
	var step := 9.0
	var x := inner.position.x
	while x <= inner.end.x + 0.01:
		for zz in [inner.position.y, inner.end.y]:
			var p := Vector3(x, 0.0, float(zz))
			if ctx.occ_free_at(p, 1.0):
				ctx.prop(&"flower_bed", p, 0.0, 1.0, true)
				ctx.prop(&"tree_deciduous", p, ctx.rng.randf() * TAU, ctx.rng.randf_range(0.75, 1.0))
				ctx.occ_mark(Rect2(p.x - 1.2, p.z - 1.2, 2.4, 2.4), ChunkContext.OCC_OBJECT)
		x += step
	if lawn.size.x > 6.0:
		for k in 3:
			var bx := lerpf(lawn.position.x + 2.0, lawn.end.x - 2.0, (k + 0.5) / 3.0)
			ctx.prop(&"bench", Vector3(bx, 0.0, lawn.position.y - 1.0), PI)
			ctx.prop(&"bench", Vector3(bx, 0.0, lawn.end.y + 1.0), 0.0)
		ctx.prop(&"trash_can", Vector3(lawn.position.x - 1.0, 0.0, lawn.position.y - 1.0), 0.0)
		ctx.prop(&"trash_can", Vector3(lawn.end.x + 1.0, 0.0, lawn.end.y + 1.0), 0.0)
		for cp in [lawn.position, Vector2(lawn.end.x, lawn.position.y), lawn.end, Vector2(lawn.position.x, lawn.end.y)]:
			var v: Vector2 = cp
			ctx.prop(&"street_lamp", Vector3(v.x, 0.0, v.y), ctx.rng.randf() * TAU, 1.0, true)
		_scatter(ctx, &"newspaper_box", r.grow(-1.0), 1, 0.5)


static func _tower_surround(ctx: ChunkContext, d: Dictionary, cell: Rect2) -> void:
	var side: StringName = d["side"]
	var p: Vector3 = d["pos"]
	var fp: Vector2 = d["footprint"]
	var front: Vector3 = d["front"]
	var al := BuildingPlanner.frame_along(side)
	var yaw_f := ChunkContext.yaw_of(front)
	var door := p + front * (fp.y * 0.5 + 1.6)
	for sgn in [-1.0, 1.0]:
		ctx.prop(&"flower_bed", door + al * (3.2 * float(sgn)), yaw_f, 1.0, true)
	ctx.prop(&"trash_can", door + al * 5.0, yaw_f)
	if ctx.rng.randf() < 0.6:
		for k in ctx.rng.randi_range(2, 4):
			ctx.prop(&"cardboard_box", door + al * ctx.rng.randf_range(-7.0, -4.5) + front * ctx.rng.randf_range(-0.5, 0.5), ctx.rng.randf() * TAU)
	# trees between the facade and the sidewalk when there is room
	var gap := _gap_to_street(ctx, d)
	if gap > 3.6:
		var t := 0.0
		var half := fp.x * 0.5
		t = -half + 3.0
		while t < half - 2.0:
			if absf(t) > 4.5:
				ctx.tree(p + front * (fp.y * 0.5 + gap * 0.5) + al * t, 0.0)
			t += 8.0
	var back := p - front * (fp.y * 0.5 + 1.7)
	if cell.has_point(Vector2(back.x, back.z)) and ctx.occ_free_at(back, 1.0):
		ctx.prop(&"dumpster", back, yaw_f + PI)
		ctx.prop(&"cardboard_box", back + al * 1.6, ctx.rng.randf() * TAU)


static func _gap_to_street(ctx: ChunkContext, d: Dictionary) -> float:
	var side: StringName = d["side"]
	var p: Vector3 = d["pos"]
	var fp: Vector2 = d["footprint"]
	var r := ctx.build
	match side:
		&"south":
			return p.z - fp.y * 0.5 - r.position.y
		&"north":
			return r.end.y - p.z - fp.y * 0.5
		&"west":
			return p.x - fp.y * 0.5 - r.position.x
		_:
			return r.end.x - p.x - fp.y * 0.5


# ================================================================== COMMERCIAL
static func _commercial(ctx: ChunkContext) -> void:
	for z: Dictionary in ctx.zones:
		match z["kind"]:
			&"parking":
				_parking(ctx, z)
			&"walkway":
				var wr := BuildingPlanner.frame_rect(ctx.build, z["side"], z["u0"], z["u1"], z["v0"], z["v1"])
				ctx.paint(wr, &"paving")
				ctx.occ_mark(wr)
			&"shop":
				_shop_front(ctx, z)
			&"service":
				_service(ctx, z)
			&"gas":
				_gas(ctx, z)
	var r := ctx.build
	for i in 10:
		var p := ctx.rand_in(r, 2.0)
		if ctx.occ_free_at(p, 2.0):
			if ctx.rng.randf() < 0.5:
				ctx.tree(p, 0.2)
			else:
				ctx.prop(&"bush", p, ctx.rng.randf() * TAU, ctx.rng.randf_range(0.8, 1.2))


static func _parking(ctx: ChunkContext, z: Dictionary) -> void:
	var side: StringName = z["side"]
	var u0: float = z["u0"]
	var u1: float = z["u1"]
	var v1: float = z["v1"]
	var r := BuildingPlanner.frame_rect(ctx.build, side, u0, u1, 0.0, v1)
	ctx.paint(r, &"asphalt")
	ctx.occ_mark(r)
	var front := BuildingPlanner.frame_front(side)
	var row_a := v1 - 2.9
	var row_b := 3.2
	var u := u0 + 1.0
	var stall := 0
	while u + 2.7 <= u1 - 1.0:
		for row_v in [row_a, row_b]:
			var lc := _fp(ctx, side, u, float(row_v), 0.025)
			ctx.marks.add_hrect_oriented(&"parking_paint", lc, front, 2.6, 0.06)
			if ctx.rng.randf() < 0.5:
				var yaw := ChunkContext.yaw_of(-front if float(row_v) == row_a else front)
				ctx.vehicle(_fp(ctx, side, u + 1.35, float(row_v)), yaw)
		u += 2.7
		stall += 1
	var lu := u0 + 8.0
	while lu < u1 - 4.0:
		ctx.prop(&"street_lamp", _fp(ctx, side, lu, 0.5), ChunkContext.yaw_of(-front), 1.0, true)
		lu += 24.0
	for k in ctx.rng.randi_range(2, 6):
		ctx.prop(&"shopping_cart", _fp(ctx, side, ctx.rng.randf_range(u0 + 2.0, u1 - 2.0), ctx.rng.randf_range(6.5, maxf(v1 - 6.5, 6.6))), ctx.rng.randf() * TAU)
	if ctx.rng.randf() < 0.5:
		ctx.prop(&"puddle", _fp(ctx, side, ctx.rng.randf_range(u0 + 3.0, u1 - 3.0), v1 * 0.5, 0.02), ctx.rng.randf() * TAU, ctx.rng.randf_range(1.0, 1.8))


static func _shop_front(ctx: ChunkContext, z: Dictionary) -> void:
	var side: StringName = z["side"]
	var u: float = z["u"]
	var v0: float = z["v0"]
	var yaw_f := ChunkContext.yaw_of(BuildingPlanner.frame_front(side))
	var rng := ctx.rng
	ctx.prop(&"vending_machine", _fp(ctx, side, u + 3.3, v0 - 0.8), yaw_f)
	ctx.prop(&"trash_can", _fp(ctx, side, u - 2.6, v0 - 0.7), yaw_f)
	if rng.randf() < 0.45:
		ctx.prop(&"bench", _fp(ctx, side, u + 5.8, v0 - 0.8), yaw_f)
	if rng.randf() < 0.35:
		ctx.prop(&"newspaper_box", _fp(ctx, side, u - 4.0, v0 - 0.6), yaw_f)
	if rng.randf() < 0.55:
		for k in rng.randi_range(2, 4):
			ctx.prop(&"cardboard_box", _fp(ctx, side, u + rng.randf_range(-5.5, -4.5) - k * 0.6, v0 - 0.5), rng.randf() * TAU)
	if rng.randf() < 0.6:
		for k in rng.randi_range(1, 3):
			ctx.prop(&"shopping_cart", _fp(ctx, side, u - 6.0 - k * 0.7, v0 - 1.3), yaw_f + PI * 0.5)


static func _service(ctx: ChunkContext, z: Dictionary) -> void:
	var side: StringName = z["side"]
	var u0: float = z["u0"]
	var u1: float = z["u1"]
	var v0: float = z["v0"]
	var v1: float = z["v1"]
	var r := BuildingPlanner.frame_rect(ctx.build, side, u0, u1, v0, v1)
	ctx.paint(r, &"concrete")
	var front := BuildingPlanner.frame_front(side)
	for s: Dictionary in ctx.zones:
		if s["kind"] != &"shop":
			continue
		var own: bool = s["side"] == side
		var v := v0 + 1.6 if own else v1 - 1.6
		var su: float = s["u"]
		var p := _fp(ctx, side, su + ctx.rng.randf_range(-3.0, 3.0), v)
		if not ctx.occ_free_at(p, 1.0):
			continue
		ctx.prop(&"dumpster", p, ChunkContext.yaw_of(-front if own else front))
		ctx.occ_mark(Rect2(p.x - 1.2, p.z - 1.2, 2.4, 2.4), ChunkContext.OCC_OBJECT)
		var q := _fp(ctx, side, su + ctx.rng.randf_range(3.5, 5.5), v)
		for k in ctx.rng.randi_range(1, 4):
			ctx.prop(&"pallet", q + Vector3(0.0, k * 0.15 - 0.15, 0.0), ctx.rng.randf_range(-0.1, 0.1))
		for k in ctx.rng.randi_range(0, 3):
			ctx.prop(&"cardboard_box", p + Vector3(ctx.rng.randf_range(-2.0, 2.0), 0.0, ctx.rng.randf_range(-1.0, 1.0)) + front * 0.0, ctx.rng.randf() * TAU)
		if ctx.rng.randf() < 0.4:
			ctx.prop(&"barrel", _fp(ctx, side, su - 4.0, v), 0.0)


static func _gas(ctx: ChunkContext, z: Dictionary) -> void:
	var side: StringName = z["side"]
	var u0: float = z["u0"]
	var u1: float = z["u1"]
	var v1: float = z["v1"]
	var r := BuildingPlanner.frame_rect(ctx.build, side, u0, u1, 0.0, v1)
	ctx.paint(r, &"concrete")
	ctx.occ_mark(r)
	var canopy: Dictionary = ctx.lots[int(z["canopy"])]
	var cp: Vector3 = canopy["pos"]
	var fp: Vector2 = canopy["footprint"]
	var basis := Basis(Vector3.UP, float(canopy["yaw"]))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var lp := Vector3(float(sx) * fp.x * 0.25, 0.18, float(sz) * fp.y * 0.17)
			ctx.prop(&"gas_pump", cp + basis * lp, float(canopy["yaw"]) + PI * 0.5 * float(sx), 1.0, true)
		if ctx.rng.randf() < 0.55:
			ctx.vehicle(cp + basis * Vector3(float(sx) * (fp.x * 0.25 + 2.3), 0.0, 0.0), float(canopy["yaw"]))
	var yaw_f := ChunkContext.yaw_of(BuildingPlanner.frame_front(side))
	ctx.prop(&"road_sign", _fp(ctx, side, u0 + 2.0, 0.8), yaw_f, 1.0, true)
	ctx.prop(&"trash_can", cp + basis * Vector3(0.0, 0.0, fp.y * 0.5 + 0.8), yaw_f)
	ctx.prop(&"vending_machine", _fp(ctx, side, u0 + 25.0, v1 - 10.8), yaw_f)


# ================================================================== INDUSTRIAL
static func _industrial(ctx: ChunkContext) -> void:
	var r := ctx.build
	var rng := ctx.rng
	for i in rng.randi_range(2, 4):
		var g := Rect2(ctx.rand_in(r, 12.0).x - 8.0, ctx.rand_in(r, 12.0).z - 6.0, rng.randf_range(10.0, 22.0), rng.randf_range(8.0, 16.0))
		ctx.paint(g, &"gravel")
	for z: Dictionary in ctx.zones:
		if z["kind"] != &"truck_court":
			continue
		var side: StringName = z["side"]
		var cr := BuildingPlanner.frame_rect(r, side, z["u0"], z["u1"], z["v0"], z["v1"])
		ctx.paint(cr, &"asphalt")
		ctx.occ_mark(cr)
		var front := BuildingPlanner.frame_front(side)
		var u0: float = z["u0"]
		var u1: float = z["u1"]
		for k in rng.randi_range(2, 4):
			ctx.vehicle(_fp(ctx, side, lerpf(u0 + 4.0, u1 - 4.0, rng.randf()), 9.0), ChunkContext.yaw_of(front), [&"van", &"pickup", &"pickup"][rng.randi() % 3])
		for k in rng.randi_range(3, 7):
			ctx.prop(&"traffic_cone", _fp(ctx, side, lerpf(u0, u1, rng.randf()), rng.randf_range(1.0, 3.0)), rng.randf() * TAU)
		for k in rng.randi_range(1, 3):
			ctx.prop(&"road_barrier", _fp(ctx, side, lerpf(u0, u1, rng.randf()), 1.5), ChunkContext.yaw_of(front))
	# storage clutter on free yard cells
	for i in 14:
		var p := ctx.rand_in(r, 3.0)
		if not ctx.occ_free_at(p, 1.6):
			continue
		ctx.occ_mark(Rect2(p.x - 1.6, p.z - 1.6, 3.2, 3.2), ChunkContext.OCC_OBJECT)
		match rng.randi() % 6:
			0, 1:
				for k in rng.randi_range(2, 6):
					ctx.prop(&"pallet", p + Vector3(0.0, k * 0.15, 0.0), rng.randf_range(-0.08, 0.08))
			2:
				for k in rng.randi_range(3, 8):
					ctx.prop(&"barrel", p + Vector3(rng.randf_range(-1.1, 1.1), 0.0, rng.randf_range(-1.1, 1.1)), rng.randf() * TAU)
			3:
				for k in rng.randi_range(3, 7):
					ctx.prop(&"tire", p + Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)), rng.randf() * TAU)
			4:
				ctx.prop(&"dumpster", p, rng.randf() * TAU)
			_:
				ctx.prop(&"water_tank", p, 0.0, 1.0, true)
	var sides := [&"west", &"east"] if rng.randf() < 0.5 else [&"south", &"north"]
	for s in sides:
		var sd: StringName = s
		var ur := BuildingPlanner.frame_u_range(r, sd)
		ctx.fence_line(_fp(ctx, sd, ur.x + 1.0, 0.3), _fp(ctx, sd, ur.y - 1.0, 0.3))
	_scatter_trees(ctx, r, 14.0, 0.18, 0.3)


# ================================================================== PARK
static func _park(ctx: ChunkContext) -> void:
	var r := ctx.build
	var cx := r.get_center()
	var pw := 3.2
	var paths: Array[Rect2] = [
		Rect2(r.position.x, cx.y - pw * 0.5, r.size.x, pw), Rect2(cx.x - pw * 0.5, r.position.y, pw, r.size.y),
	]
	var inset := 7.0
	var rw := 2.4
	var ring := r.grow(-inset)
	if ring.size.x > 20.0 and ring.size.y > 20.0:
		paths.append(Rect2(ring.position.x, ring.position.y, ring.size.x, rw))
		paths.append(Rect2(ring.position.x, ring.end.y - rw, ring.size.x, rw))
		paths.append(Rect2(ring.position.x, ring.position.y, rw, ring.size.y))
		paths.append(Rect2(ring.end.x - rw, ring.position.y, rw, ring.size.y))
	for p in paths:
		ctx.paint(p, &"paving")
		ctx.occ_mark(p)
	# benches, bins and lamps along the two main paths
	var x := r.position.x + 8.0
	var flip := false
	while x < r.end.x - 6.0:
		if absf(x - cx.x) > 6.0:
			ctx.prop(&"bench", Vector3(x, 0.0, cx.y - pw * 0.5 - 0.8), PI if flip else 0.0)
			ctx.prop(&"bench", Vector3(x, 0.0, cx.y + pw * 0.5 + 0.8), 0.0 if flip else PI)
			ctx.prop(&"trash_can", Vector3(x + 1.6, 0.0, cx.y + pw * 0.5 + 0.7), 0.0)
			ctx.prop(&"street_lamp", Vector3(x + 6.0, 0.0, cx.y - pw * 0.5 - 0.6), 0.0, 1.0, true)
		x += 14.0
		flip = not flip
	var z := r.position.y + 8.0
	while z < r.end.y - 6.0:
		if absf(z - cx.y) > 6.0:
			ctx.prop(&"bench", Vector3(cx.x - pw * 0.5 - 0.8, 0.0, z), PI * 0.5)
			ctx.prop(&"bench", Vector3(cx.x + pw * 0.5 + 0.8, 0.0, z), -PI * 0.5)
			ctx.prop(&"street_lamp", Vector3(cx.x + pw * 0.5 + 0.6, 0.0, z + 6.0), 0.0, 1.0, true)
		z += 14.0
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var fb := Vector3(cx.x + float(sx) * 4.2, 0.0, cx.y + float(sz) * 4.2)
			ctx.prop(&"flower_bed", fb, 0.0, 1.0, true)
			ctx.occ_mark(Rect2(fb.x - 1.2, fb.z - 1.0, 2.4, 2.0), ChunkContext.OCC_OBJECT)
	for i in ctx.rng.randi_range(4, 8):
		var p := ctx.rand_in(r, 4.0)
		if ctx.occ_free_at(p, 1.6):
			ctx.prop(&"picnic_table", p, ctx.rng.randf() * TAU)
			ctx.occ_mark(Rect2(p.x - 1.4, p.z - 1.4, 2.8, 2.8), ChunkContext.OCC_OBJECT)
	_scatter_trees(ctx, r, 7.5, 0.8, 0.25)
	_scatter(ctx, &"bush", r, 18, 0.9, 0.7, 1.3)
	_scatter(ctx, &"leaf_pile", r, 4, 0.7)


# ================================================================== FARM
static func _farm(ctx: ChunkContext) -> void:
	for z: Dictionary in ctx.zones:
		if z["kind"] == &"farmyard":
			_farmyard(ctx, z)
	for z: Dictionary in ctx.zones:
		if z["kind"] == &"field":
			_field(ctx, z)


static func _farmyard(ctx: ChunkContext, z: Dictionary) -> void:
	var rect: Rect2 = z["rect"]
	var side: StringName = z["side"]
	var uc: float = z["uc"]
	var rng := ctx.rng
	ctx.paint(rect, &"dirt")
	var front := BuildingPlanner.frame_front(side)
	var al := BuildingPlanner.frame_along(side)
	var yaw_f := ChunkContext.yaw_of(front)
	var drive := BuildingPlanner.frame_rect(ctx.build, side, uc + 1.0, uc + 5.0, 0.0, 30.0)
	ctx.paint(drive, &"gravel")
	ctx.occ_mark(drive)
	var house: Dictionary = ctx.lots[int(z["house"])]
	var barn: Dictionary = ctx.lots[int(z["barn"])]
	var bp: Vector3 = barn["pos"]
	var bfp: Vector2 = barn["footprint"]
	var hp: Vector3 = house["pos"]
	var hfp: Vector2 = house["footprint"]
	for k in rng.randi_range(1, 2):
		ctx.prop(&"silo", bp + al * (bfp.x * 0.5 + 3.8 + k * 5.6) - front * 4.0, 0.0, 1.0, true)
	for k in rng.randi_range(3, 8):
		var hb := bp - al * (bfp.x * 0.5 + 2.5) + front * rng.randf_range(-6.0, 6.0)
		ctx.prop(&"hay_bale", hb + Vector3(0.0, 1.2 * float(k % 2), 0.0), rng.randf() * TAU)
	ctx.prop(&"tractor", bp + front * (bfp.y * 0.5 + 4.0) + al * rng.randf_range(-3.0, 3.0), yaw_f + rng.randf_range(-0.5, 0.5), 1.0, true)
	ctx.prop(&"water_tank", hp - al * (hfp.x * 0.5 + 3.0) - front * 2.0, 0.0, 1.0, true)
	ctx.vehicle(hp + al * (hfp.x * 0.5 + 3.2), yaw_f, &"pickup")
	if float(ctx.edges[side]) > 0.0:
		ctx.prop(&"mailbox", _fp(ctx, side, uc + 6.0, 0.6), yaw_f, 1.0, true)
	ctx.prop(&"bbq_grill", hp - front * (hfp.y * 0.5 + 2.5), yaw_f + PI)
	for k in rng.randi_range(1, 3):
		ctx.prop(&"lawn_chair", hp - front * (hfp.y * 0.5 + 3.5) + al * rng.randf_range(-3.0, 3.0), rng.randf() * TAU)
	for k in rng.randi_range(2, 6):
		ctx.prop(&"barrel", bp - al * (bfp.x * 0.5 + 1.2) - front * (bfp.y * 0.5 - 1.0 - k * 0.8), rng.randf() * TAU)
	_scatter(ctx, &"puddle", rect, 3, 1.0, 0.8, 1.6)
	for k in rng.randi_range(3, 6):
		ctx.tree(hp - al * (hfp.x * 0.5 + 6.0 + k * 3.0) + front * rng.randf_range(-3.0, 6.0), 0.3)
	# perimeter fence (not along the road side)
	var ur := Vector2(uc - 30.0, uc + 30.0)
	ctx.fence_line(_fp(ctx, side, ur.x, 57.5), _fp(ctx, side, ur.y, 57.5))
	ctx.fence_line(_fp(ctx, side, ur.x, 6.0), _fp(ctx, side, ur.x, 57.5))
	ctx.fence_line(_fp(ctx, side, ur.y, 6.0), _fp(ctx, side, ur.y, 57.5))


static func _field(ctx: ChunkContext, z: Dictionary) -> void:
	var r: Rect2 = (z["rect"] as Rect2).grow(-1.0)
	if r.size.x < 4.0 or r.size.y < 4.0:
		return
	var crop: StringName = z["crop"]
	var along_x: bool = z["along_x"]
	var rng := ctx.rng
	var mat: StringName = &"crop_corn"
	var spacing := 0.95
	var height := 1.7
	var width := 0.55
	var ground_mat: StringName = &"soil"
	match crop:
		&"wheat":
			mat = &"crop_wheat"
			spacing = 0.55
			height = 0.75
			width = 0.5
			ground_mat = &"crop_wheat"
		&"soy":
			mat = &"crop_soy"
			spacing = 0.75
			height = 0.45
			width = 0.5
		&"plowed":
			mat = &"soil"
			spacing = 0.9
			height = 0.18
			width = 0.6
		&"pasture":
			ground_mat = &"lawn_dry" if rng.randf() < 0.5 else &"grass"
	ctx.paint(r, ground_mat)
	if crop == &"pasture":
		_scatter(ctx, &"hay_bale", r, rng.randi_range(5, 12), 1.0)
		_scatter_trees(ctx, r, 30.0, 0.15, 0.2)
	else:
		var across := r.size.y if along_x else r.size.x
		var rows := floori(across / spacing)
		for i in rows:
			var o := (i + 0.5) * spacing
			var a: Vector3
			var b: Vector3
			if along_x:
				a = Vector3(r.position.x + 0.5, 0.0, r.position.y + o)
				b = Vector3(r.end.x - 0.5, 0.0, r.position.y + o)
			else:
				a = Vector3(r.position.x + o, 0.0, r.position.y + 0.5)
				b = Vector3(r.position.x + o, 0.0, r.end.y - 0.5)
			ctx.ground.add_ridge(mat, a, b, width, height)
		ctx.occ_mark(r, ChunkContext.OCC_PAVED)
	if rng.randf() < 0.35:
		var x := r.position.x + 2.0
		while x < r.end.x - 1.0:
			ctx.tree(Vector3(x, 0.0, r.end.y + 0.6), 0.85, false)
			x += 5.5


# ================================================================== FOREST
static func _forest(ctx: ChunkContext) -> void:
	var r := ctx.build.grow(-1.5)
	var rng := ctx.rng
	var ring := maxf(absf(ctx.c.x - CityLayout.CENTER.x), absf(ctx.c.y - CityLayout.CENTER.y))
	var pine := 0.65 if ring >= 15.0 else 0.45
	for z: Dictionary in ctx.zones:
		if z["kind"] == &"clearing":
			ctx.occ_mark(z["rect"], ChunkContext.OCC_PAVED)
	for i in rng.randi_range(0, 2):
		var cc := ctx.rand_in(r, 12.0)
		var rad := rng.randf_range(5.0, 9.0)
		ctx.occ_mark(Rect2(cc.x - rad, cc.z - rad, rad * 2.0, rad * 2.0), ChunkContext.OCC_PAVED)
		ctx.paint(Rect2(cc.x - rad * 0.6, cc.z - rad * 0.6, rad * 1.2, rad * 1.2), &"lawn_dry")
	for i in rng.randi_range(3, 6):
		var dp := ctx.rand_in(r, 6.0)
		ctx.paint(Rect2(dp.x - 3.0, dp.z - 2.0, rng.randf_range(3.0, 8.0), rng.randf_range(2.0, 6.0)), &"dirt")
	_scatter_trees(ctx, r, 6.5, 0.82, pine)
	_scatter(ctx, &"bush", r, 70, 0.8, 0.7, 1.4)
	_scatter(ctx, &"branch", r, rng.randi_range(12, 25), 0.5)
	_scatter(ctx, &"rock", r, rng.randi_range(6, 14), 0.8, 0.6, 1.6)
	_scatter(ctx, &"leaf_pile", r, rng.randi_range(8, 16), 0.6)

class_name ChunkPlanner
extends RefCounted
## Plans one chunk completely on a worker thread: ground/road/sidewalk meshes, static colliders,
## buildings (Assets.build_building + furniture), dormant props, parked vehicles, power lines.
## Deterministic: CityLayout.chunk_rng(c, salt) + BuildingPlanner. No scene-tree access.

const CHUNK := GameConst.CHUNK_SIZE
const SW := GameConst.SIDEWALK_WIDTH
const CURB_H := ChunkContext.CURB_H
const MARK_Y := 0.025
const D := GameConst.District

static var _sirens: Array[Vector3] = []
static var _prepared := false


## Main thread, once: caches data that is expensive or lazily initialised.
static func prepare() -> void:
	if _prepared:
		return
	_sirens = CityLayout.get_siren_positions()
	_prepared = true


static func plan_chunk(coord: Vector2i, menu_mode: bool) -> ChunkPlan:
	var t0 := Time.get_ticks_usec()
	var ctx := ChunkContext.new(coord, menu_mode)
	var bp := BuildingPlanner.plan(coord)
	ctx.lots = bp["buildings"]
	ctx.zones = bp["zones"]
	for d: Dictionary in ctx.lots:
		ctx.occ_mark(ctx.building_rect(d).grow(0.8), ChunkContext.OCC_BUILDING)
	ctx.pieces = [[ctx.build, DistrictDresser.base_ground(ctx.district)]]
	_roads(ctx)
	_sidewalks(ctx)
	DistrictDresser.dress(ctx)
	_street_furniture(ctx)
	_sirens_in(ctx)
	_power(ctx)
	_road_puddles(ctx)
	ctx.flush_ground()
	ctx.plan.colliders.append({"box": Vector3(CHUNK, 0.45, CHUNK), "xform": Transform3D(Basis(), Vector3(CHUNK * 0.5, -0.225, CHUNK * 0.5))})
	var mats := WorldAssets.materials()
	ctx.plan.ground_mesh = ctx.ground.commit(mats)
	ctx.plan.markings_mesh = ctx.marks.commit(mats)
	var ai := ctx.ground.surface_index_of(&"asphalt")
	if ai >= 0:
		ctx.plan.asphalt_surfaces.append(ai)
	var t1 := Time.get_ticks_usec()
	_buildings(ctx)
	ctx.plan.assets_usec = Time.get_ticks_usec() - t1
	ctx.plan.plan_usec = Time.get_ticks_usec() - t0
	return ctx.plan


# ================================================================== roads
static func _road_kind(w: float) -> StringName:
	if CityLayout.is_highway_width(w):
		return &"highway"
	if absf(w - CityLayout.RURAL_ROAD_WIDTH) < 0.1:
		return &"rural"
	return &"city"


static func _roads(ctx: ChunkContext) -> void:
	for side in ChunkContext.SIDES:
		var w: float = ctx.edges[side]
		if w <= 0.0:
			continue
		var hw := w * 0.5
		var s0 := ctx.corner_extent(side, true)
		var s1 := CHUNK - ctx.corner_extent(side, false)
		var kind := _road_kind(w)
		match kind:
			&"highway":
				ctx.ground.add_hrect(&"concrete", ctx.rrect(side, s0, s1, 0.0, 1.5), 0.0)
				ctx.ground.add_hrect(&"asphalt", ctx.rrect(side, s0, s1, 1.5, hw), 0.0)
			&"rural":
				ctx.ground.add_hrect(&"asphalt", ctx.rrect(side, s0, s1, 0.0, 3.5), 0.0)
				ctx.ground.add_hrect(&"gravel", ctx.rrect(side, s0, s1, 3.5, hw), 0.0)
			_:
				ctx.ground.add_hrect(&"asphalt", ctx.rrect(side, s0, s1, 0.0, hw), 0.0)
		_markings(ctx, side, kind, hw, s0, s1)
	for key: StringName in [&"sw", &"se", &"nw", &"ne"]:
		var cv: Vector2 = ctx.corner[key]
		if cv == Vector2.ZERO:
			continue
		var r := ctx.corner_rect(key)
		ctx.ground.add_hrect(&"asphalt", r, 0.0)
		ctx.carve(r)
		ctx.occ_mark(r)


static func _markings(ctx: ChunkContext, side: StringName, kind: StringName, hw: float, s0: float, s1: float) -> void:
	var start_cross := ctx.corner_at(side, true) != Vector2.ZERO
	var end_cross := ctx.corner_at(side, false) != Vector2.ZERO
	var m := ctx.marks
	var a := s0 + (1.0 if start_cross else 0.0)
	var b := s1 - (1.0 if end_cross else 0.0)
	var approach := ctx.approach_start(side)
	match kind:
		&"city":
			var cs_start := ctx.crossing_side(side, true)
			var cs_end := ctx.crossing_side(side, false)
			var ch_s := ctx.hw(cs_start)
			var ch_e := ctx.hw(cs_end)
			if start_cross and ctx.urban and bool(ctx.sidewalk[cs_start]):
				_crosswalk(ctx, side, ch_s, ch_s + SW, hw)
				a = maxf(a, ch_s + SW + 1.4)
			if end_cross and ctx.urban and bool(ctx.sidewalk[cs_end]):
				_crosswalk(ctx, side, CHUNK - ch_e - SW, CHUNK - ch_e, hw)
				b = minf(b, CHUNK - ch_e - SW - 1.4)
			if approach and start_cross:
				m.add_hrect(&"road_marking", ctx.rrect(side, a - 0.95, a - 0.5, 0.2, minf(3.5, hw)), MARK_Y)
			elif not approach and end_cross:
				m.add_hrect(&"road_marking", ctx.rrect(side, b + 0.5, b + 0.95, 0.2, minf(3.5, hw)), MARK_Y)
			_dashes(ctx, side, a, b, 0.08, 0.2, &"marking_yellow", 3.0, 9.0)
			if hw >= 6.5:
				m.add_hrect(&"road_marking", ctx.rrect(side, a, b, 3.5, 3.62), MARK_Y)
		&"rural":
			_dashes(ctx, side, a, b, 0.06, 0.18, &"marking_yellow", 3.0, 9.0)
			m.add_hrect(&"road_marking", ctx.rrect(side, a, b, 3.28, 3.4), MARK_Y)
			if approach and start_cross:
				m.add_hrect(&"road_marking", ctx.rrect(side, a + 0.3, a + 0.75, 0.2, 3.3), MARK_Y)
			elif not approach and end_cross:
				m.add_hrect(&"road_marking", ctx.rrect(side, b - 0.75, b - 0.3, 0.2, 3.3), MARK_Y)
		_:
			m.add_hrect(&"marking_yellow", ctx.rrect(side, a, b, 3.35, 3.5), MARK_Y)
			_dashes(ctx, side, a, b, 6.94, 7.06, &"road_marking", 3.0, 12.0)
			m.add_hrect(&"road_marking", ctx.rrect(side, a, b, 10.4, 10.55), MARK_Y)
			var bl := b - a
			if bl > 1.0:
				var center := ctx.rp(side, (a + b) * 0.5, 0.15, 0.425)
				var size := Vector3(0.3, 0.85, bl) if side == &"west" or side == &"east" else Vector3(bl, 0.85, 0.3)
				ctx.ground.add_box(&"concrete", Transform3D(Basis(), center), size)
				ctx.plan.colliders.append({"box": size, "xform": Transform3D(Basis(), center)})


static func _dashes(ctx: ChunkContext, side: StringName, a: float, b: float, t0: float, t1: float, mat: StringName, dash: float, period: float) -> void:
	var off := ctx.along_world(side)
	var w0 := a + off
	var w1 := b + off
	for k in range(floori(w0 / period), ceili(w1 / period) + 1):
		var d0 := maxf(k * period, w0)
		var d1 := minf(k * period + dash, w1)
		if d1 - d0 > 0.2:
			ctx.marks.add_hrect(mat, ctx.rrect(side, d0 - off, d1 - off, t0, t1), MARK_Y)


static func _crosswalk(ctx: ChunkContext, side: StringName, s_a: float, s_b: float, hw: float) -> void:
	var t := 0.45
	while t + 0.5 < hw - 0.3:
		ctx.marks.add_hrect(&"road_marking", ctx.rrect(side, s_a + 0.25, s_b - 0.25, t, t + 0.5), MARK_Y)
		t += 1.1


# ================================================================== sidewalks + curbs
static func _sidewalks(ctx: ChunkContext) -> void:
	if not ctx.urban:
		return
	var any := false
	for s in ChunkContext.SIDES:
		if bool(ctx.sidewalk[s]):
			any = true
	if not any:
		return
	var bk := ctx.block
	var bd := ctx.build
	var bands: Array[Rect2] = []
	var inner: Array = []   # [p0, p1, normal]
	if bd.position.y > bk.position.y + 0.01:
		bands.append(Rect2(bk.position.x, bk.position.y, bk.size.x, bd.position.y - bk.position.y))
		inner.append([Vector3(bd.position.x, 0.0, bd.position.y), Vector3(bd.end.x, 0.0, bd.position.y), Vector3(0.0, 0.0, 1.0)])
	if bk.end.y > bd.end.y + 0.01:
		bands.append(Rect2(bk.position.x, bd.end.y, bk.size.x, bk.end.y - bd.end.y))
		inner.append([Vector3(bd.position.x, 0.0, bd.end.y), Vector3(bd.end.x, 0.0, bd.end.y), Vector3(0.0, 0.0, -1.0)])
	if bd.position.x > bk.position.x + 0.01:
		bands.append(Rect2(bk.position.x, bd.position.y, bd.position.x - bk.position.x, bd.size.y))
		inner.append([Vector3(bd.position.x, 0.0, bd.position.y), Vector3(bd.position.x, 0.0, bd.end.y), Vector3(1.0, 0.0, 0.0)])
	if bk.end.x > bd.end.x + 0.01:
		bands.append(Rect2(bd.end.x, bd.position.y, bk.end.x - bd.end.x, bd.size.y))
		inner.append([Vector3(bd.end.x, 0.0, bd.position.y), Vector3(bd.end.x, 0.0, bd.end.y), Vector3(-1.0, 0.0, 0.0)])
	for r in bands:
		ctx.ground.add_hrect(&"sidewalk", r, CURB_H)
		ctx.occ_mark(r)
		ctx.plan.colliders.append({"hull": _frustum(r, CURB_H, 0.4)})
	for e: Array in inner:
		ctx.ground.add_vstrip(&"curb", e[0], e[1], 0.0, CURB_H, e[2])
	for side in ChunkContext.SIDES:
		if float(ctx.edges[side]) <= 0.0:
			continue
		var hw := ctx.hw(side)
		var ar := ctx.block_along(side)
		ctx.ground.add_vstrip(&"curb", ctx.rp(side, ar.x, hw), ctx.rp(side, ar.y, hw), 0.0, CURB_H, -ctx.inward(side))


## Convex frustum (ramped curb collision so characters and cars can step onto sidewalks).
static func _frustum(r: Rect2, h: float, inset: float) -> PackedVector3Array:
	var ix := minf(inset, r.size.x * 0.45)
	var iz := minf(inset, r.size.y * 0.45)
	var pts := PackedVector3Array()
	pts.append(Vector3(r.position.x, 0.0, r.position.y))
	pts.append(Vector3(r.end.x, 0.0, r.position.y))
	pts.append(Vector3(r.end.x, 0.0, r.end.y))
	pts.append(Vector3(r.position.x, 0.0, r.end.y))
	pts.append(Vector3(r.position.x + ix, h, r.position.y + iz))
	pts.append(Vector3(r.end.x - ix, h, r.position.y + iz))
	pts.append(Vector3(r.end.x - ix, h, r.end.y - iz))
	pts.append(Vector3(r.position.x + ix, h, r.end.y - iz))
	return pts


# ================================================================== street furniture
static func _free(ctx: ChunkContext, side: StringName, s: float, t: float) -> bool:
	return ctx.occ_at(ctx.rp(side, s, t)) != ChunkContext.OCC_OBJECT and not _driveway(ctx, side, s, t)


static func _driveway(ctx: ChunkContext, side: StringName, s: float, t: float) -> bool:
	# driveways mark the sidewalk band with OCC_PAVED before the sidewalk itself is marked;
	# their marks also reach into the parking lane (t < hw), where nothing else marks.
	var p := ctx.rp(side, s, minf(t, ctx.hw(side) - 1.0))
	return ctx.occ_at(p) == ChunkContext.OCC_PAVED and t > 0.0 and not ctx.block.has_point(Vector2(p.x, p.z))


static func _street_furniture(ctx: ChunkContext) -> void:
	if not ctx.urban:
		return
	var dist := ctx.district
	var rng := ctx.rng
	for side in ChunkContext.SIDES:
		var w: float = ctx.edges[side]
		if w <= 0.0:
			continue
		var hw := w * 0.5
		var ar := ctx.block_along(side)
		var sa := ar.x + 1.0
		var sb := ar.y - 1.0
		var at_start := ctx.approach_start(side)
		if bool(ctx.sidewalk[side]):
			var face := ChunkContext.yaw_of(-ctx.inward(side))
			var curb_t := hw + 0.55
			var back_t := hw + SW - 0.55
			var y := CURB_H
			var lamp_step := 40.0 if dist == D.RESIDENTIAL or dist == D.INDUSTRIAL else 30.0
			var s := sa + 9.0
			while s < sb - 5.0:
				if _free(ctx, side, s, curb_t):
					ctx.prop(&"street_lamp", ctx.rp(side, s, curb_t, y), face, 1.0, true)
				s += lamp_step
			var hs := sa + rng.randf_range(14.0, 30.0)
			if _free(ctx, side, hs, hw + 0.45):
				ctx.prop(&"fire_hydrant", ctx.rp(side, hs, hw + 0.45, y), face, 1.0, true)
			var has_cross := ctx.corner_at(side, at_start) != Vector2.ZERO
			if has_cross:
				var cs := sa + 0.9 if at_start else sb - 0.9
				if dist == D.DOWNTOWN or dist == D.COMMERCIAL:
					ctx.prop(&"traffic_light", ctx.rp(side, cs, hw + 0.5, y), face, 1.0, true)
				else:
					var toward := ctx.along(side) * (1.0 if at_start else -1.0)
					ctx.prop(&"stop_sign", ctx.rp(side, cs + (0.5 if at_start else -0.5), hw + 0.45, y), ChunkContext.yaw_of(toward), 1.0, true)
			match dist:
				D.DOWNTOWN:
					_downtown_walk(ctx, side, sa, sb, hw, curb_t, back_t, face)
				D.COMMERCIAL:
					_commercial_walk(ctx, side, sa, sb, hw, curb_t, back_t, face)
				D.PARK:
					s = sa + 15.0
					while s < sb - 8.0:
						ctx.prop(&"trash_can", ctx.rp(side, s, curb_t, y), face)
						s += 30.0
				D.INDUSTRIAL:
					ctx.prop(&"road_sign", ctx.rp(side, sb - 12.0, hw + 0.45, y), face, 1.0, true)
					for k in rng.randi_range(1, 4):
						ctx.prop(&"traffic_cone", ctx.rp(side, rng.randf_range(sa + 6.0, sb - 6.0), hw + 0.4, y), rng.randf() * TAU)
		# kerbside parking on city streets
		if _road_kind(w) == &"city" and hw >= 6.5:
			var chance := 0.12
			match dist:
				D.DOWNTOWN:
					chance = 0.55
				D.COMMERCIAL:
					chance = 0.35
				D.RESIDENTIAL:
					chance = 0.3
			var car_yaw := ChunkContext.yaw_of(ctx.along(side) * (-1.0 if at_start else 1.0))
			var ps := ar.x + 12.0
			while ps < ar.y - 12.0:
				if rng.randf() < chance and _free(ctx, side, ps, hw + 0.5) and ctx.occ_at(ctx.rp(side, ps, 5.3)) == 0:
					ctx.vehicle(ctx.rp(side, ps, 5.3), car_yaw)
				ps += 6.6


static func _downtown_walk(ctx: ChunkContext, side: StringName, sa: float, sb: float, hw: float, curb_t: float, back_t: float, face: float) -> void:
	var rng := ctx.rng
	var y := CURB_H
	if rng.randf() < 0.55:
		var bus_s := (sa + sb) * 0.5 + rng.randf_range(-12.0, 12.0)
		ctx.prop(&"bus_stop", ctx.rp(side, bus_s, hw + 1.45, y), face, 1.0, true)
		ctx.prop(&"bench", ctx.rp(side, bus_s + 3.2, back_t, y), face)
		var keep := ctx.rrect(side, bus_s - 7.0, bus_s + 7.0, hw - 3.5, hw + 2.6)
		ctx.occ_mark(keep, ChunkContext.OCC_OBJECT)
	var s := sa + 8.0
	while s < sb - 8.0:
		if _free(ctx, side, s, hw + 0.35):
			ctx.prop(&"parking_meter", ctx.rp(side, s, hw + 0.35, y), face)
		s += 6.6
	for k in rng.randi_range(1, 3):
		ctx.prop(&"newspaper_box", ctx.rp(side, sa + 3.0 + k * 0.62, back_t, y), face)
	s = sa + 18.0
	while s < sb - 6.0:
		if _free(ctx, side, s, curb_t):
			ctx.prop(&"trash_can", ctx.rp(side, s, curb_t, y), face)
		s += 26.0
	for k in 2:
		var bs := lerpf(sa + 20.0, sb - 20.0, (k + 0.5) * 0.5)
		if _free(ctx, side, bs, back_t):
			ctx.prop(&"bench", ctx.rp(side, bs, back_t, y), face)
	for k in 2:
		var ps := lerpf(sa + 12.0, sb - 12.0, (k + 0.3) * 0.5)
		ctx.prop(&"flower_bed", ctx.rp(side, ps, back_t - 0.1, y), face, 1.0, true)


static func _commercial_walk(ctx: ChunkContext, side: StringName, sa: float, sb: float, hw: float, curb_t: float, back_t: float, face: float) -> void:
	var rng := ctx.rng
	var y := CURB_H
	var s := sa + 12.0
	while s < sb - 6.0:
		if _free(ctx, side, s, curb_t):
			ctx.prop(&"trash_can", ctx.rp(side, s, curb_t, y), face)
		s += 30.0
	ctx.prop(&"road_sign", ctx.rp(side, sa + 5.0, hw + 0.45, y), face, 1.0, true)
	if rng.randf() < 0.5:
		ctx.prop(&"road_sign", ctx.rp(side, sb - 22.0, hw + 0.45, y), face, 1.0, true)
	if rng.randf() < 0.6:
		ctx.prop(&"newspaper_box", ctx.rp(side, sa + 3.2, back_t, y), face)
	if rng.randf() < 0.3:
		var bus_s := (sa + sb) * 0.5
		ctx.prop(&"bus_stop", ctx.rp(side, bus_s, hw + 1.45, y), face, 1.0, true)
		ctx.occ_mark(ctx.rrect(side, bus_s - 7.0, bus_s + 7.0, hw - 3.5, hw + 2.6), ChunkContext.OCC_OBJECT)
	if rng.randf() < 0.5:
		var bs := (sa + sb) * 0.5 + 9.0
		if _free(ctx, side, bs, back_t):
			ctx.prop(&"bench", ctx.rp(side, bs, back_t, y), face)


static func _sirens_in(ctx: ChunkContext) -> void:
	for p in _sirens:
		var lp := p - ctx.origin
		if lp.x < 0.0 or lp.z < 0.0 or lp.x >= CHUNK or lp.z >= CHUNK:
			continue
		var on_walk := ctx.block.has_point(Vector2(lp.x, lp.z)) and not ctx.build.has_point(Vector2(lp.x, lp.z))
		lp.y = CURB_H if on_walk else 0.0
		ctx.prop(&"siren_pole", lp, 0.0, 1.0, true)


static func _road_puddles(ctx: ChunkContext) -> void:
	for side in ChunkContext.SIDES:
		var w: float = ctx.edges[side]
		if w <= 0.0 or ctx.rng.randf() > 0.6:
			continue
		var ar := ctx.block_along(side)
		var s := ctx.rng.randf_range(ar.x + 6.0, ar.y - 6.0)
		ctx.prop(&"puddle", ctx.rp(side, s, w * 0.5 - ctx.rng.randf_range(0.6, 1.4), 0.03), ctx.rng.randf() * TAU, ctx.rng.randf_range(0.8, 1.6))


# ================================================================== power lines
static func _line_powered(kind: int, k: int) -> bool:
	return CityLayout.hash3(kind * 7 + 3, k, 55) % 5 < 2


static func _pole_offset(c: Vector2i, side: StringName, w: float) -> Vector2:
	# returns (t, y) of the pole row for that chunk edge
	var walk := CityLayout.edge_has_sidewalk(c, w)
	return Vector2(w * 0.5 + (SW - 0.45 if walk else 1.6), CURB_H if walk else 0.0)


static func _power(ctx: ChunkContext) -> void:
	var c := ctx.c
	for side in ChunkContext.SIDES:
		var w: float = ctx.edges[side]
		if w <= 0.0 or CityLayout.is_highway_width(w):
			continue
		var x_line := side == &"west" or side == &"east"
		var kind := 0 if x_line else 1
		var k := c.x if side == &"west" else (c.x + 1 if side == &"east" else (c.y if side == &"south" else c.y + 1))
		if not _line_powered(kind, k):
			continue
		var plus := (CityLayout.hash3(kind, k, 57) & 1) == 0
		var this_plus := side == &"west" or side == &"south"
		if plus != this_plus:
			continue
		var off := _pole_offset(c, side, w)
		var yaw := 0.0 if x_line else PI * 0.5
		var idx: Array[int] = []
		var pts: Array[Vector3] = []
		for s in [16.0, 48.0, 80.0, 112.0]:
			var p := ctx.rp(side, float(s), off.x, off.y)
			pts.append(p)
			idx.append(ctx.prop(&"power_pole", p, yaw, 1.0, true))
		for i in 3:
			ctx.plan.power_spans.append({"a": idx[i], "b": idx[i + 1], "p0": pts[i], "p1": pts[i + 1], "yaw": yaw})
		var nc := c + (Vector2i(0, 1) if x_line else Vector2i(1, 0))
		var nw := CityLayout.road_segment_x(k, c.y + 1) if x_line else CityLayout.road_segment_z(k, c.x + 1)
		if nw > 0.0 and not CityLayout.is_highway_width(nw) and CityLayout.is_valid_chunk(nc):
			var noff := _pole_offset(nc, side, nw)
			var np := ctx.rp(side, CHUNK + 16.0, noff.x, noff.y)
			ctx.plan.power_spans.append({"a": idx[3], "b": -1, "p0": pts[3], "p1": np, "yaw": yaw})


# ================================================================== buildings (Assets)
static func _buildings(ctx: ChunkContext) -> void:
	for d: Dictionary in ctx.lots:
		var fp: Vector2 = d["footprint"]
		var parts: Dictionary
		if d["style"] == &"gas_canopy":
			parts = _canopy_parts(fp, 5.2)
		else:
			parts = Assets.build_building({
				"seed": d["seed"], "construction": d["construction"], "style": d["style"], "footprint": fp,
				"floors": d["floors"], "floor_height": d["floor_height"], "roof": d["roof"],
				"has_basement": d["has_basement"], "color": d["color"], "lod": 0,
			})
		d["parts"] = parts
		var door: Transform3D = parts.get("door_transform", Transform3D(Basis(), Vector3(0.0, 0.3, fp.y * 0.5)))
		var keep: Array[Vector3] = []
		if bool(d["has_basement"]):
			keep.append(door.origin - door.basis.z * 1.9)
		var irng := RandomNumberGenerator.new()
		irng.seed = int(d["seed"])
		var cap := clampi(14 + int(d["floors"]) * 10, 18, 150)
		var items := InteriorFurnisher.furnish(parts.get("interior_slots", []), door, keep, irng, 1.0, cap)
		for it: Dictionary in items:
			it["rank"] = 0.0 if PropCatalog.get_mass(it["id"]) >= 30.0 else irng.randf()
		d["interior"] = items
		ctx.plan.buildings.append(d)


static func _box_col(center: Vector3, size: Vector3) -> Dictionary:
	var b := BoxShape3D.new()
	b.size = size
	return {"shape": b, "transform": Transform3D(Basis(), center)}


## Gas-station canopy as Building parts (pillars = walls, slab = roof) so it is destructible too.
static func _canopy_parts(fp: Vector2, h: float) -> Dictionary:
	var mats := WorldAssets.materials()
	var walls := MeshBatch.new()
	var roof := MeshBatch.new()
	var found := MeshBatch.new()
	var wall_cols: Array = []
	var px := fp.x * 0.5 - 1.2
	var pz := fp.y * 0.5 - 1.0
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var c := Vector3(float(sx) * px, h * 0.5, float(sz) * pz)
			walls.add_box(&"canopy_white", Transform3D(Basis(), c), Vector3(0.45, h, 0.45))
			wall_cols.append(_box_col(c, Vector3(0.45, h, 0.45)))
	roof.add_box(&"canopy_red", Transform3D(Basis(), Vector3(0.0, h + 0.2, 0.0)), Vector3(fp.x, 0.4, fp.y), false)
	roof.add_box(&"canopy_white", Transform3D(Basis(), Vector3(0.0, h + 0.55, 0.0)), Vector3(fp.x + 0.1, 0.3, fp.y + 0.1), false)
	found.add_box(&"concrete", Transform3D(Basis(), Vector3(0.0, 0.03, 0.0)), Vector3(fp.x + 2.0, 0.06, fp.y + 2.0))
	for sx in [-1.0, 1.0]:
		found.add_box(&"curb", Transform3D(Basis(), Vector3(float(sx) * fp.x * 0.25, 0.09, 0.0)), Vector3(1.2, 0.18, fp.y * 0.6))
	return {
		"walls": walls.commit(mats), "windows": null, "roof": roof.commit(mats), "floors": null,
		"foundation": found.commit(mats), "basement": null,
		"wall_colliders": wall_cols, "roof_colliders": [_box_col(Vector3(0.0, h + 0.35, 0.0), Vector3(fp.x, 0.7, fp.y))],
		"floor_colliders": [], "basement_colliders": [], "window_transforms": [],
		"door_transform": Transform3D(Basis(), Vector3(0.0, 0.0, fp.y * 0.5)), "interior_slots": [],
		"aabb": AABB(Vector3(-fp.x * 0.5, 0.0, -fp.y * 0.5), Vector3(fp.x, h + 0.7, fp.y)),
	}

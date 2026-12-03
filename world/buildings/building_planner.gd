class_name BuildingPlanner
extends RefCounted
## Deterministic building lots + dressing zones for one chunk (pure data, thread-safe).
##
## Shared by the full chunk planner (ChunkPlanner) and the far-LOD skyline (FarSkyline), so the
## silhouettes on the horizon always match the buildings that stream in later.
## All coordinates are CHUNK-LOCAL (origin = CityLayout.chunk_origin(c), x/z in [0, 128]).
##
## "Frame" helpers address a street side of the buildable rect I: u runs along the street,
## v is the depth measured from the street-side edge of I towards the block interior.

const SALT := 101
const SIDES: Array[StringName] = [&"south", &"north", &"west", &"east"]

const HOUSE_COLORS: Array[Color] = [
	Color(0.92, 0.92, 0.88), Color(0.93, 0.87, 0.72), Color(0.63, 0.73, 0.83), Color(0.62, 0.71, 0.6),
	Color(0.64, 0.65, 0.66), Color(0.91, 0.83, 0.55), Color(0.79, 0.69, 0.56), Color(0.85, 0.78, 0.8),
	Color(0.55, 0.62, 0.7), Color(0.95, 0.95, 0.95),
]
const BRICK_COLORS: Array[Color] = [Color(0.56, 0.27, 0.2), Color(0.46, 0.31, 0.24), Color(0.63, 0.5, 0.4), Color(0.7, 0.62, 0.52)]
const TOWER_COLORS: Array[Color] = [Color(0.66, 0.68, 0.71), Color(0.42, 0.5, 0.58), Color(0.56, 0.56, 0.53), Color(0.35, 0.4, 0.46), Color(0.74, 0.72, 0.66)]
const BARN_RED := Color(0.55, 0.13, 0.1)
const SHED_GREY := Color(0.62, 0.64, 0.66)


# ------------------------------------------------------------------ frame helpers
static func local_buildable(c: Vector2i) -> Rect2:
	var r := CityLayout.get_buildable_rect(c)
	var o := CityLayout.chunk_origin(c)
	return Rect2(r.position.x - o.x, r.position.y - o.z, r.size.x, r.size.y)


static func frame_point(rect: Rect2, side: StringName, u: float, v: float) -> Vector3:
	match side:
		&"south":
			return Vector3(u, 0.0, rect.position.y + v)
		&"north":
			return Vector3(u, 0.0, rect.end.y - v)
		&"west":
			return Vector3(rect.position.x + v, 0.0, u)
		_:
			return Vector3(rect.end.x - v, 0.0, u)


static func frame_front(side: StringName) -> Vector3:
	match side:
		&"south":
			return Vector3(0.0, 0.0, -1.0)
		&"north":
			return Vector3(0.0, 0.0, 1.0)
		&"west":
			return Vector3(-1.0, 0.0, 0.0)
		_:
			return Vector3(1.0, 0.0, 0.0)


## Unit vector of increasing u for a side.
static func frame_along(side: StringName) -> Vector3:
	return Vector3(1.0, 0.0, 0.0) if side == &"south" or side == &"north" else Vector3(0.0, 0.0, 1.0)


static func frame_u_range(rect: Rect2, side: StringName) -> Vector2:
	if side == &"south" or side == &"north":
		return Vector2(rect.position.x, rect.end.x)
	return Vector2(rect.position.y, rect.end.y)


static func frame_depth(rect: Rect2, side: StringName) -> float:
	return rect.size.y if side == &"south" or side == &"north" else rect.size.x


static func frame_rect(rect: Rect2, side: StringName, u0: float, u1: float, v0: float, v1: float) -> Rect2:
	var a := frame_point(rect, side, u0, v0)
	var b := frame_point(rect, side, u1, v1)
	var mn := Vector2(minf(a.x, b.x), minf(a.z, b.z))
	var mx := Vector2(maxf(a.x, b.x), maxf(a.z, b.z))
	return Rect2(mn, mx - mn)


static func yaw_of(dir: Vector3) -> float:
	return atan2(dir.x, dir.z)


## Footprint expressed in building space (x = along the front, y = depth) from world-axis sizes.
static func footprint_for(side: StringName, size_x: float, size_z: float) -> Vector2:
	if side == &"south" or side == &"north":
		return Vector2(size_x, size_z)
	return Vector2(size_z, size_x)


static func rect_subtract(a: Rect2, b: Rect2) -> Array[Rect2]:
	var out: Array[Rect2] = []
	if not a.intersects(b):
		out.append(a)
		return out
	var i := a.intersection(b)
	if i.position.y > a.position.y + 0.001:
		out.append(Rect2(a.position.x, a.position.y, a.size.x, i.position.y - a.position.y))
	if i.end.y < a.end.y - 0.001:
		out.append(Rect2(a.position.x, i.end.y, a.size.x, a.end.y - i.end.y))
	if i.position.x > a.position.x + 0.001:
		out.append(Rect2(a.position.x, i.position.y, i.position.x - a.position.x, i.size.y))
	if i.end.x < a.end.x - 0.001:
		out.append(Rect2(i.end.x, i.position.y, a.end.x - i.end.x, i.size.y))
	return out


static func building_height(floors: int, floor_height: float, roof: StringName, footprint: Vector2) -> float:
	var h := floors * floor_height + 0.3
	if roof == &"gable" or roof == &"hip":
		h += minf(footprint.x, footprint.y) * 0.28
	else:
		h += 0.5
	return h


static func _make(pos: Vector3, side: StringName, fp: Vector2, floors: int, fh: float, construction: int, style: StringName, roof: StringName, basement: bool, color: Color) -> Dictionary:
	var front := frame_front(side)
	return {
		"pos": pos, "yaw": yaw_of(front), "front": front, "side": side, "footprint": fp,
		"floors": floors, "floor_height": fh, "construction": construction, "style": style,
		"roof": roof, "has_basement": basement, "color": color,
		"height": building_height(floors, fh, roof, fp), "far": true,
	}


# ------------------------------------------------------------------ entry point
## Returns {"buildings": Array[Dictionary], "zones": Array[Dictionary]} (chunk-local data).
static func plan(c: Vector2i) -> Dictionary:
	var rng := CityLayout.chunk_rng(c, SALT)
	var district := CityLayout.get_district(c)
	var rect := local_buildable(c)
	var b: Array = []
	var z: Array = []
	match district:
		GameConst.District.DOWNTOWN:
			_downtown(c, rect, rng, b, z)
		GameConst.District.COMMERCIAL:
			_commercial(c, rect, rng, b, z)
		GameConst.District.RESIDENTIAL:
			_residential(rect, rng, b, z)
		GameConst.District.INDUSTRIAL:
			_industrial(c, rect, rng, b, z)
		GameConst.District.PARK:
			_park(rect, rng, b, z)
		GameConst.District.RURAL_FARM:
			_farm(c, rect, rng, b, z)
		_:
			_forest(c, rect, rng, b, z)
	for i in b.size():
		var d: Dictionary = b[i]
		d["uid"] = "%d_%d_%d" % [c.x, c.y, i]
		d["seed"] = CityLayout.hash3(c.x, c.y, 1000 + i)
		d["index"] = i
	return {"buildings": b, "zones": z}


static func _road_sides(c: Vector2i) -> Array[StringName]:
	var e := CityLayout.chunk_road_edges(c)
	var out: Array[StringName] = []
	for s in SIDES:
		if float(e[String(s)]) > 0.0:
			out.append(s)
	return out


static func _nearest_side(rect: Rect2, p: Vector2) -> StringName:
	var ds := [p.y - rect.position.y, rect.end.y - p.y, p.x - rect.position.x, rect.end.x - p.x]
	var best := 0
	for i in 4:
		if float(ds[i]) < float(ds[best]):
			best = i
	return SIDES[best]


# ------------------------------------------------------------------ districts
static func _residential(rect: Rect2, rng: RandomNumberGenerator, b: Array, z: Array) -> void:
	var depth_z := clampf(rect.size.y * 0.34, 22.0, 38.0)
	var depth_x := clampf(rect.size.x * 0.34, 22.0, 38.0)
	for side in SIDES:
		var ur := frame_u_range(rect, side)
		var dd := depth_z if side == &"south" or side == &"north" else depth_x
		var u0 := ur.x
		var u1 := ur.y
		if side == &"west" or side == &"east":
			u0 += depth_z
			u1 -= depth_z
		var length := u1 - u0
		if length < 17.0:
			continue
		var n := maxi(1, floori(length / 18.0))
		var lw := length / n
		for i in n:
			var lu0 := u0 + i * lw
			var lu1 := lu0 + lw
			var w := rng.randf_range(9.0, minf(13.0, lw - 5.0))
			var d := rng.randf_range(8.0, minf(11.0, dd - 13.0))
			var setback := rng.randf_range(6.0, 8.0)
			var drive := 1.0 if rng.randf() < 0.5 else -1.0
			var uc := (lu0 + lu1) * 0.5 - drive * 1.7 + rng.randf_range(-0.6, 0.6)
			var floors := 1 if rng.randf() < 0.55 else 2
			var roof: StringName = &"gable" if rng.randf() < 0.62 else &"hip"
			var col: Color = HOUSE_COLORS[rng.randi() % HOUSE_COLORS.size()]
			var pos := frame_point(rect, side, uc, setback + d * 0.5)
			b.append(_make(pos, side, Vector2(w, d), floors, rng.randf_range(2.9, 3.15), GameConst.Construction.WOOD_FRAME, &"house", roof, rng.randf() < 0.5, col))
			z.append({"kind": &"res_lot", "side": side, "u0": lu0, "u1": lu1, "depth": dd, "uc": uc, "w": w, "d": d,
				"setback": setback, "drive": drive, "building": b.size() - 1, "last": i == n - 1})
	var green := Rect2(rect.position.x + depth_x, rect.position.y + depth_z, rect.size.x - depth_x * 2.0, rect.size.y - depth_z * 2.0)
	if green.size.x > 8.0 and green.size.y > 8.0:
		z.append({"kind": &"green", "rect": green})


static func _downtown(c: Vector2i, rect: Rect2, rng: RandomNumberGenerator, b: Array, z: Array) -> void:
	var ring := maxf(absf(c.x - CityLayout.CENTER.x), absf(c.y - CityLayout.CENTER.y))
	var layout := rng.randi() % 3
	var cols := 2
	var rows := 2
	if layout == 1:
		cols = 3
	elif layout == 2:
		if rng.randf() < 0.5:
			rows = 1
		else:
			cols = 1
	var gap := 4.0
	var cw := (rect.size.x - gap * (cols - 1)) / cols
	var ch := (rect.size.y - gap * (rows - 1)) / rows
	var plazas := 0
	var cells := cols * rows
	for ix in cols:
		for iz in rows:
			var cell := Rect2(rect.position.x + ix * (cw + gap), rect.position.y + iz * (ch + gap), cw, ch)
			if cells > 2 and plazas == 0 and rng.randf() < 0.22:
				plazas += 1
				z.append({"kind": &"plaza", "rect": cell})
				continue
			var margin := rng.randf_range(2.5, 5.0)
			var sx := clampf(cell.size.x - margin * 2.0, 14.0, 46.0)
			var sz := clampf(cell.size.y - margin * 2.0, 14.0, 46.0)
			var center := cell.get_center() + Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
			var side := _nearest_side(rect, center)
			var floors := rng.randi_range(16, 30) if ring < 1.0 else rng.randi_range(8, 20)
			var style: StringName = &"office_tower" if rng.randf() < 0.75 else &"apartment"
			var col: Color = TOWER_COLORS[rng.randi() % TOWER_COLORS.size()]
			var d := _make(Vector3(center.x, 0.0, center.y), side, footprint_for(side, sx, sz), floors, 3.6,
				GameConst.Construction.STEEL_CONCRETE, style, &"flat", rng.randf() < 0.35, col)
			b.append(d)
			z.append({"kind": &"tower_lot", "rect": cell, "building": b.size() - 1})


static func _commercial(c: Vector2i, rect: Rect2, rng: RandomNumberGenerator, b: Array, z: Array) -> void:
	var axis_x := rng.randf() < 0.5
	var sides: Array[StringName] = []
	sides.assign([&"south", &"north"] if axis_x else [&"west", &"east"])
	var road := _road_sides(c)
	if not road.has(sides[0]) and not road.has(sides[1]):
		axis_x = not axis_x
		sides.assign([&"south", &"north"] if axis_x else [&"west", &"east"])
	var total := frame_depth(rect, sides[0])
	var park_depth := clampf(total * 0.22, 20.0, 27.0)
	var shop_depth := rng.randf_range(14.0, 18.0)
	var strips: Array[StringName] = [sides[0]]
	if total >= (park_depth + shop_depth) * 2.0 + 6.0:
		strips.append(sides[1])
	var gas_side: StringName = strips[0] if rng.randf() < 0.42 else &""
	for side in strips:
		var ur := frame_u_range(rect, side)
		var u0 := ur.x + 2.0
		var u1 := ur.y - 2.0
		if side == gas_side and u1 - u0 > 60.0:
			var g0 := u1 - 36.0
			var canopy := _make(frame_point(rect, side, g0 + 18.0, 9.5), side, Vector2(18.0, 10.0), 1, 5.2,
				GameConst.Construction.METAL_SHED, &"gas_canopy", &"flat", false, Color(0.92, 0.92, 0.92))
			canopy["far"] = false
			b.append(canopy)
			var canopy_index := b.size() - 1
			b.append(_make(frame_point(rect, side, g0 + 18.0, park_depth + 5.0), side, Vector2(12.0, 9.0), 1, 3.6,
				GameConst.Construction.BRICK, &"gas_station", &"flat", false, BRICK_COLORS[rng.randi() % BRICK_COLORS.size()]))
			z.append({"kind": &"gas", "side": side, "u0": g0, "u1": u1, "v1": park_depth + 10.0, "canopy": canopy_index})
			u1 = g0 - 2.0
		var u := u0
		var row_start := u0
		while u1 - u >= 12.0:
			var w := rng.randf_range(12.0, 22.0)
			if u1 - (u + w) < 12.0:
				w = minf(u1 - u, 34.0)
			var floors := 1 if rng.randf() < 0.65 else 2
			var col: Color = BRICK_COLORS[rng.randi() % BRICK_COLORS.size()]
			b.append(_make(frame_point(rect, side, u + w * 0.5, park_depth + shop_depth * 0.5), side, Vector2(w - 0.6, shop_depth),
				floors, 3.8, GameConst.Construction.BRICK, &"shop", &"flat", rng.randf() < 0.25, col))
			z.append({"kind": &"shop", "side": side, "u": u + w * 0.5, "w": w, "building": b.size() - 1, "v0": park_depth, "v1": park_depth + shop_depth})
			u += w
		z.append({"kind": &"parking", "side": side, "u0": row_start, "u1": u, "v0": 0.0, "v1": park_depth - 3.0})
		z.append({"kind": &"walkway", "side": side, "u0": row_start, "u1": u, "v0": park_depth - 3.0, "v1": park_depth})
	var back := strips[0]
	var v0 := park_depth + shop_depth
	var v1 := total - (park_depth + shop_depth if strips.size() > 1 else 0.0)
	if v1 - v0 > 4.0:
		var ur2 := frame_u_range(rect, back)
		z.append({"kind": &"service", "side": back, "u0": ur2.x, "u1": ur2.y, "v0": v0, "v1": v1})


static func _industrial(c: Vector2i, rect: Rect2, rng: RandomNumberGenerator, b: Array, z: Array) -> void:
	var road := _road_sides(c)
	var side: StringName = road[rng.randi() % road.size()] if not road.is_empty() else &"south"
	var ur := frame_u_range(rect, side)
	var ulen := ur.y - ur.x
	var total := frame_depth(rect, side)
	var court := 15.0
	var office := rng.randf() < 0.6
	var start := ur.x + (17.0 if office else 3.0)
	var w := clampf(rng.randf_range(0.6, 0.85) * (ur.y - start - 3.0), 24.0, 60.0)
	var d := clampf(rng.randf_range(24.0, 40.0), 16.0, total * 0.55)
	var roof: StringName = &"flat" if rng.randf() < 0.7 else &"gable"
	b.append(_make(frame_point(rect, side, start + w * 0.5, court + d * 0.5), side, Vector2(w, d), 1, rng.randf_range(6.5, 8.0),
		GameConst.Construction.METAL_SHED, &"warehouse", roof, false, SHED_GREY))
	z.append({"kind": &"truck_court", "side": side, "u0": start, "u1": start + w, "v0": 0.0, "v1": court})
	if office:
		b.append(_make(frame_point(rect, side, ur.x + 8.5, 6.0 + 5.0), side, Vector2(12.0, 10.0), 2, 3.4,
			GameConst.Construction.BRICK, &"office", &"flat", rng.randf() < 0.4, BRICK_COLORS[rng.randi() % BRICK_COLORS.size()]))
	var rest := total - (court + d) - 6.0
	if rest > 30.0 and ulen > 40.0:
		var back := frame_front(side) * -1.0
		var back_side: StringName = _nearest_side(rect, Vector2(rect.get_center().x + back.x * 60.0, rect.get_center().y + back.z * 60.0))
		var w2 := clampf(rng.randf_range(0.4, 0.7) * ulen, 22.0, 48.0)
		var d2 := clampf(rest - 14.0, 14.0, 30.0)
		var ur2 := frame_u_range(rect, back_side)
		var uc2 := rng.randf_range(ur2.x + w2 * 0.5 + 3.0, ur2.y - w2 * 0.5 - 3.0)
		b.append(_make(frame_point(rect, back_side, uc2, 10.0 + d2 * 0.5), back_side, Vector2(w2, d2), 1, rng.randf_range(5.5, 7.0),
			GameConst.Construction.METAL_SHED, &"warehouse", &"flat", false, SHED_GREY.darkened(0.1)))
	z.append({"kind": &"yard", "rect": rect})


static func _park(rect: Rect2, rng: RandomNumberGenerator, b: Array, z: Array) -> void:
	z.append({"kind": &"park", "rect": rect})
	if rng.randf() < 0.45 and rect.size.x > 40.0:
		var p := rect.get_center() + Vector2(rng.randf_range(-20.0, 20.0), 14.0)
		b.append(_make(Vector3(p.x, 0.0, p.y), &"north", Vector2(8.0, 6.0), 1, 3.2, GameConst.Construction.BRICK, &"pavilion", &"hip", false, BRICK_COLORS[rng.randi() % BRICK_COLORS.size()]))


static func _farm(c: Vector2i, rect: Rect2, rng: RandomNumberGenerator, b: Array, z: Array) -> void:
	var yard := Rect2()
	if rng.randf() < 0.62:
		var road := _road_sides(c)
		var side: StringName = road[rng.randi() % road.size()] if not road.is_empty() else SIDES[rng.randi() % 4]
		var ur := frame_u_range(rect, side)
		var uc := clampf((ur.x + ur.y) * 0.5 + rng.randf_range(-22.0, 22.0), ur.x + 32.0, ur.y - 32.0)
		var hw := rng.randf_range(11.0, 14.0)
		var hd := rng.randf_range(9.0, 11.0)
		var house_col: Color = HOUSE_COLORS[[0, 1, 9][rng.randi() % 3]]
		b.append(_make(frame_point(rect, side, uc - 9.0, 10.0 + hd * 0.5), side, Vector2(hw, hd), 2, 3.0,
			GameConst.Construction.WOOD_FRAME, &"farmhouse", &"gable", true, house_col))
		b.append(_make(frame_point(rect, side, uc + 14.0, 40.0), side, Vector2(14.0, 22.0), 1, 6.5,
			GameConst.Construction.WOOD_FRAME, &"barn", &"gable", false, BARN_RED))
		var shed := rng.randf() < 0.5
		if shed:
			b.append(_make(frame_point(rect, side, uc - 17.0, 42.0), side, Vector2(12.0, 16.0), 1, 4.6,
				GameConst.Construction.METAL_SHED, &"shed", &"gable", false, SHED_GREY))
		yard = frame_rect(rect, side, uc - 30.0, uc + 30.0, 0.0, 58.0)
		z.append({"kind": &"farmyard", "rect": yard, "side": side, "uc": uc, "house": b.size() - (3 if shed else 2), "barn": b.size() - (2 if shed else 1), "shed": b.size() - 1 if shed else -1})
	var fields: Array[Rect2] = [rect]
	if yard.size.x > 0.0:
		fields = rect_subtract(rect, yard.grow(2.0))
	var crops: Array[StringName] = [&"corn", &"wheat", &"soy", &"plowed", &"pasture"]
	for f in fields:
		if f.size.x < 6.0 or f.size.y < 6.0:
			continue
		# split big fields in two along their longer axis for patchwork variety
		if maxf(f.size.x, f.size.y) > 70.0 and rng.randf() < 0.6:
			var t := rng.randf_range(0.35, 0.65)
			var f1: Rect2
			var f2: Rect2
			if f.size.x >= f.size.y:
				f1 = Rect2(f.position, Vector2(f.size.x * t - 1.5, f.size.y))
				f2 = Rect2(f.position.x + f.size.x * t + 1.5, f.position.y, f.size.x * (1.0 - t) - 1.5, f.size.y)
			else:
				f1 = Rect2(f.position, Vector2(f.size.x, f.size.y * t - 1.5))
				f2 = Rect2(f.position.x, f.position.y + f.size.y * t + 1.5, f.size.x, f.size.y * (1.0 - t) - 1.5)
			z.append({"kind": &"field", "rect": f1, "crop": crops[rng.randi() % crops.size()], "along_x": rng.randf() < 0.5})
			z.append({"kind": &"field", "rect": f2, "crop": crops[rng.randi() % crops.size()], "along_x": rng.randf() < 0.5})
		else:
			z.append({"kind": &"field", "rect": f, "crop": crops[rng.randi() % crops.size()], "along_x": rng.randf() < 0.5})


static func _forest(c: Vector2i, rect: Rect2, rng: RandomNumberGenerator, b: Array, z: Array) -> void:
	z.append({"kind": &"forest", "rect": rect})
	var road := _road_sides(c)
	if not road.is_empty() and rng.randf() < 0.1:
		var side: StringName = road[rng.randi() % road.size()]
		var ur := frame_u_range(rect, side)
		var uc := rng.randf_range(ur.x + 20.0, ur.y - 20.0)
		b.append(_make(frame_point(rect, side, uc, 12.0), side, Vector2(8.0, 6.5), 1, 2.9, GameConst.Construction.WOOD_FRAME, &"cabin", &"gable", rng.randf() < 0.5, Color(0.55, 0.4, 0.28)))
		z.append({"kind": &"clearing", "rect": frame_rect(rect, side, uc - 12.0, uc + 12.0, 0.0, 24.0)})

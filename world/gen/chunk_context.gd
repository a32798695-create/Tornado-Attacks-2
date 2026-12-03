class_name ChunkContext
extends RefCounted
## Mutable working state while planning ONE chunk on a worker thread (never touches the scene tree).
## Chunk-local coordinates: x/z in [0, 128], origin = CityLayout.chunk_origin(c).
##
## Road frame for an edge side: s = coordinate along the road (local z for west/east, local x for
## south/north), t = distance from the road centre line (the chunk border) into the chunk.

const CHUNK := GameConst.CHUNK_SIZE
const SW := GameConst.SIDEWALK_WIDTH
const CURB_H := 0.15
const GRID := 128
const SIDES: Array[StringName] = [&"west", &"east", &"south", &"north"]
const CAR_TYPES: Array[StringName] = [&"sedan", &"sedan", &"sedan", &"hatchback", &"hatchback", &"suv", &"suv", &"pickup", &"pickup", &"van"]
const CAR_COLORS: Array[Color] = [
	Color(0.92, 0.92, 0.92), Color(0.7, 0.71, 0.73), Color(0.08, 0.08, 0.09), Color(0.3, 0.31, 0.33),
	Color(0.62, 0.08, 0.07), Color(0.12, 0.25, 0.55), Color(0.12, 0.3, 0.18), Color(0.72, 0.66, 0.52),
	Color(0.4, 0.08, 0.12), Color(0.1, 0.14, 0.3),
]
## Occupancy codes.
const OCC_PAVED := 1
const OCC_BUILDING := 2
const OCC_OBJECT := 3
## No props this close to the player spawn: the third-person camera starts right behind the player.
const SPAWN_CLEAR_RADIUS := 5.0

var c := Vector2i.ZERO
var origin := Vector3.ZERO
var district := 0
var urban := false
var menu := false
var rng: RandomNumberGenerator
var ground := MeshBatch.new()
var marks := MeshBatch.new()
var plan := ChunkPlan.new()
var occ := PackedByteArray()
var block := Rect2()       ## inside the road strips (roads excluded)
var build := Rect2()       ## buildable rect (roads + sidewalks excluded)
var edges := {}            ## side -> road width (0 = none)
var sidewalk := {}         ## side -> bool
var corner := {}           ## &"sw"/&"se"/&"nw"/&"ne" -> Vector2(hx, hz) half extents of the asphalt corner square (ZERO = none)
var pieces: Array = []     ## ground paint pieces [[Rect2, StringName]]
var lots: Array = []       ## BuildingPlanner building dicts
var spawn_local := Vector2.INF  ## player spawn in chunk-local XZ when it lies in this chunk (game mode)
var zones: Array = []      ## BuildingPlanner zone dicts


func _init(coord: Vector2i, menu_mode: bool) -> void:
	c = coord
	menu = menu_mode
	origin = CityLayout.chunk_origin(coord)
	district = CityLayout.get_district(coord)
	urban = CityLayout.is_urban(coord)
	rng = CityLayout.chunk_rng(coord, 202)
	if not menu_mode:
		var sp := CityLayout.get_player_spawn()
		if CityLayout.world_to_chunk(sp) == coord:
			spawn_local = Vector2(sp.x - origin.x, sp.z - origin.z)
	ground.uv_offset = Vector2(origin.x, origin.z)
	marks.uv_offset = ground.uv_offset
	occ.resize(GRID * GRID)
	plan.coord = coord
	plan.district = district
	plan.origin = origin
	var e := CityLayout.chunk_road_edges(coord)
	for s in SIDES:
		var w := float(e[String(s)])
		edges[s] = w
		sidewalk[s] = CityLayout.edge_has_sidewalk(coord, w)
	block = Rect2(hw(&"west"), hw(&"south"), CHUNK - hw(&"west") - hw(&"east"), CHUNK - hw(&"south") - hw(&"north"))
	build = BuildingPlanner.local_buildable(coord)
	corner[&"sw"] = _corner(coord.x, coord.y)
	corner[&"se"] = _corner(coord.x + 1, coord.y)
	corner[&"nw"] = _corner(coord.x, coord.y + 1)
	corner[&"ne"] = _corner(coord.x + 1, coord.y + 1)


static func _corner(kx: int, kz: int) -> Vector2:
	var hx := 0.5 * maxf(CityLayout.road_segment_x(kx, kz - 1), CityLayout.road_segment_x(kx, kz))
	var hz := 0.5 * maxf(CityLayout.road_segment_z(kz, kx - 1), CityLayout.road_segment_z(kz, kx))
	return Vector2(hx, hz) if hx > 0.0 and hz > 0.0 else Vector2.ZERO


func corner_rect(key: StringName) -> Rect2:
	var v: Vector2 = corner[key]
	match key:
		&"sw":
			return Rect2(0.0, 0.0, v.x, v.y)
		&"se":
			return Rect2(CHUNK - v.x, 0.0, v.x, v.y)
		&"nw":
			return Rect2(0.0, CHUNK - v.y, v.x, v.y)
		_:
			return Rect2(CHUNK - v.x, CHUNK - v.y, v.x, v.y)


# ------------------------------------------------------------------ road frame
func hw(side: StringName) -> float:
	return float(edges[side]) * 0.5


func rp(side: StringName, s: float, t: float, y := 0.0) -> Vector3:
	match side:
		&"west":
			return Vector3(t, y, s)
		&"east":
			return Vector3(CHUNK - t, y, s)
		&"south":
			return Vector3(s, y, t)
		_:
			return Vector3(s, y, CHUNK - t)


func rrect(side: StringName, s0: float, s1: float, t0: float, t1: float) -> Rect2:
	var a := rp(side, s0, t0)
	var b := rp(side, s1, t1)
	var mn := Vector2(minf(a.x, b.x), minf(a.z, b.z))
	var mx := Vector2(maxf(a.x, b.x), maxf(a.z, b.z))
	return Rect2(mn, mx - mn)


func inward(side: StringName) -> Vector3:
	match side:
		&"west":
			return Vector3(1.0, 0.0, 0.0)
		&"east":
			return Vector3(-1.0, 0.0, 0.0)
		&"south":
			return Vector3(0.0, 0.0, 1.0)
		_:
			return Vector3(0.0, 0.0, -1.0)


func along(side: StringName) -> Vector3:
	return Vector3(0.0, 0.0, 1.0) if side == &"west" or side == &"east" else Vector3(1.0, 0.0, 0.0)


## World offset of s = 0 (keeps dashed lines continuous across chunks).
func along_world(side: StringName) -> float:
	return origin.z if side == &"west" or side == &"east" else origin.x


func s_of(side: StringName, p: Vector3) -> float:
	return p.z if side == &"west" or side == &"east" else p.x


func corner_key(side: StringName, at_start: bool) -> StringName:
	match side:
		&"west":
			return &"sw" if at_start else &"nw"
		&"east":
			return &"se" if at_start else &"ne"
		&"south":
			return &"sw" if at_start else &"se"
		_:
			return &"nw" if at_start else &"ne"


func corner_at(side: StringName, at_start: bool) -> Vector2:
	return corner[corner_key(side, at_start)]


## Extent of the corner square along this side's s axis.
func corner_extent(side: StringName, at_start: bool) -> float:
	var v := corner_at(side, at_start)
	return v.y if side == &"west" or side == &"east" else v.x


## The edge of THIS chunk that the crossing road at that end borders.
func crossing_side(side: StringName, at_start: bool) -> StringName:
	if side == &"west" or side == &"east":
		return &"south" if at_start else &"north"
	return &"west" if at_start else &"east"


## True when traffic in this chunk's half of the road drives towards s = 0 (right-hand traffic).
func approach_start(side: StringName) -> bool:
	return side == &"west" or side == &"north"


## Range of s covered by the block (between the crossing road strips).
func block_along(side: StringName) -> Vector2:
	if side == &"west" or side == &"east":
		return Vector2(block.position.y, block.end.y)
	return Vector2(block.position.x, block.end.x)


static func yaw_of(dir: Vector3) -> float:
	return atan2(dir.x, dir.z)


# ------------------------------------------------------------------ placement
## Adds a dormant prop; returns its index. `essential` props ignore the density setting.
func prop(id: StringName, p: Vector3, yaw: float, s := 1.0, essential := false) -> int:
	if spawn_local != Vector2.INF and Vector2(p.x, p.z).distance_to(spawn_local) < SPAWN_CLEAR_RADIUS:
		return -1
	var basis := Basis(Vector3.UP, yaw)
	if not is_equal_approx(s, 1.0):
		basis = basis.scaled(Vector3(s, s, s))
	plan.prop_ids.append(id)
	plan.prop_variants.append(rng.randi() % WorldAssets.prop_variant_count(id))
	plan.prop_xforms.append(Transform3D(basis, p))
	plan.prop_ranks.append(0.0 if essential else rng.randf())
	return plan.prop_ids.size() - 1


func vehicle(p: Vector3, yaw: float, type: StringName = &"") -> void:
	var t := type if type != &"" else CAR_TYPES[rng.randi() % CAR_TYPES.size()]
	plan.vehicles.append({"type": t, "color": CAR_COLORS[rng.randi() % CAR_COLORS.size()],
		"xform": Transform3D(Basis(Vector3.UP, yaw), p), "slot": plan.vehicles.size()})


func tree(p: Vector3, pine_chance := 0.3, check := true) -> bool:
	if check and not occ_free(Rect2(p.x - 1.2, p.z - 1.2, 2.4, 2.4)):
		return false
	if p.x < 0.5 or p.z < 0.5 or p.x > CHUNK - 0.5 or p.z > CHUNK - 0.5:
		return false
	var id: StringName = &"tree_pine" if rng.randf() < pine_chance else &"tree_deciduous"
	prop(id, p, rng.randf() * TAU, rng.randf_range(0.8, 1.25))
	occ_mark(Rect2(p.x - 1.0, p.z - 1.0, 2.0, 2.0), OCC_OBJECT)
	return true


## Fence segments (2.5 m) from a to b; skips cells occupied by buildings.
func fence_line(a: Vector3, b: Vector3) -> void:
	var d := b - a
	d.y = 0.0
	var length := d.length()
	if length < 2.4:
		return
	var dir := d / length
	var n := floori(length / 2.5)
	var yaw := atan2(-dir.z, dir.x)
	var start := a + dir * ((length - n * 2.5) * 0.5)
	for k in n:
		var p := start + dir * (2.5 * (k + 0.5))
		if occ_at(p) == OCC_BUILDING or occ_at(p) == OCC_PAVED:
			continue
		prop(&"fence_segment", p, yaw, 1.0, true)


func building_rect(d: Dictionary) -> Rect2:
	var p: Vector3 = d["pos"]
	var fp: Vector2 = d["footprint"]
	var side: StringName = d["side"]
	var sx := fp.x if side == &"south" or side == &"north" else fp.y
	var sz := fp.y if side == &"south" or side == &"north" else fp.x
	return Rect2(p.x - sx * 0.5, p.z - sz * 0.5, sx, sz)


# ------------------------------------------------------------------ ground paint
## Paints a ground material over a rect (clipped to the buildable area); later paints win.
func paint(r: Rect2, mat: StringName) -> void:
	var clipped := r.intersection(build)
	if clipped.size.x <= 0.01 or clipped.size.y <= 0.01:
		return
	carve(clipped)
	pieces.append([clipped, mat])


func carve(r: Rect2) -> void:
	var next: Array = []
	for pc: Array in pieces:
		var pr: Rect2 = pc[0]
		if not pr.intersects(r):
			next.append(pc)
			continue
		for sub in BuildingPlanner.rect_subtract(pr, r):
			if sub.size.x > 0.01 and sub.size.y > 0.01:
				next.append([sub, pc[1]])
	pieces = next


func flush_ground() -> void:
	for pc: Array in pieces:
		ground.add_hrect(pc[1], pc[0], 0.0)
	pieces.clear()


# ------------------------------------------------------------------ occupancy (1 m grid)
func occ_mark(r: Rect2, v := OCC_PAVED) -> void:
	var x0 := clampi(floori(r.position.x), 0, GRID - 1)
	var x1 := clampi(ceili(r.end.x) - 1, 0, GRID - 1)
	var z0 := clampi(floori(r.position.y), 0, GRID - 1)
	var z1 := clampi(ceili(r.end.y) - 1, 0, GRID - 1)
	for z in range(z0, z1 + 1):
		var row := z * GRID
		for x in range(x0, x1 + 1):
			if occ[row + x] != OCC_BUILDING:
				occ[row + x] = v


func occ_free(r: Rect2) -> bool:
	var x0 := clampi(floori(r.position.x), 0, GRID - 1)
	var x1 := clampi(ceili(r.end.x) - 1, 0, GRID - 1)
	var z0 := clampi(floori(r.position.y), 0, GRID - 1)
	var z1 := clampi(ceili(r.end.y) - 1, 0, GRID - 1)
	for z in range(z0, z1 + 1):
		var row := z * GRID
		for x in range(x0, x1 + 1):
			if occ[row + x] != 0:
				return false
	return true


func occ_free_at(p: Vector3, radius := 0.5) -> bool:
	return occ_free(Rect2(p.x - radius, p.z - radius, radius * 2.0, radius * 2.0))


func occ_at(p: Vector3) -> int:
	var x := clampi(floori(p.x), 0, GRID - 1)
	var z := clampi(floori(p.z), 0, GRID - 1)
	return occ[z * GRID + x]


func in_build(p: Vector3, margin := 0.0) -> bool:
	return build.grow(-margin).has_point(Vector2(p.x, p.z))


func rand_in(r: Rect2, margin := 0.0) -> Vector3:
	var g := r.grow(-margin)
	return Vector3(rng.randf_range(g.position.x, g.end.x), 0.0, rng.randf_range(g.position.y, g.end.y))

class_name LaneGraph
extends RefCounted
## Traffic lane graph derived from CityLayout (right-hand traffic, nothing baked).
##
## Nodes are grid intersections Vector2i(kx, kz); a directed edge a→b exists where the road segment
## between the two neighbouring intersections has width > 0 (road_segment_x / road_segment_z).
## Lane centre = road centre line + right(dir) · LANE_WIDTH · (0.5 + lane); highways have 2 lanes
## per direction. Edge end points are pulled back from the junction box (stop lines).

const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const CITY_SPEED := 13.0
const RURAL_SPEED := 20.0
const HIGHWAY_SPEED := 28.0


static func node_pos(p: Vector2i) -> Vector3:
	return CityLayout.intersection_position(p.x, p.y)


static func segment_width(a: Vector2i, b: Vector2i) -> float:
	if a.x == b.x and absi(a.y - b.y) == 1:
		return CityLayout.road_segment_x(a.x, mini(a.y, b.y))
	if a.y == b.y and absi(a.x - b.x) == 1:
		return CityLayout.road_segment_z(a.y, mini(a.x, b.x))
	return 0.0


static func exits(p: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for d in DIRS:
		if segment_width(p, p + d) > 0.0:
			out.append(p + d)
	return out


## Half-size of the junction box at p (distance from the intersection centre to the stop line).
static func junction_clearance(p: Vector2i) -> float:
	var w := 0.0
	for d in DIRS:
		w = maxf(w, segment_width(p, p + d))
	return w * 0.5 + 1.0


static func lane_count(width: float) -> int:
	return 2 if CityLayout.is_highway_width(width) else 1


static func lane_offset(lane: int) -> float:
	return GameConst.LANE_WIDTH * (0.5 + float(lane))


static func right_of(dir: Vector3) -> Vector3:
	return Vector3(-dir.z, 0.0, dir.x)


static func edge_dir(a: Vector2i, b: Vector2i) -> Vector3:
	return Vector3(float(b.x - a.x), 0.0, float(b.y - a.y)).normalized()


## [start, end] of lane `lane` on edge a→b (stop lines included).
static func edge_points(a: Vector2i, b: Vector2i, lane: int) -> PackedVector3Array:
	var dir := edge_dir(a, b)
	var off := right_of(dir) * lane_offset(lane)
	var pa := node_pos(a) + dir * junction_clearance(a) + off
	var pb := node_pos(b) - dir * junction_clearance(b) + off
	return PackedVector3Array([pa, pb])


static func speed_limit(a: Vector2i, b: Vector2i) -> float:
	var w := segment_width(a, b)
	if CityLayout.is_highway_width(w):
		return HIGHWAY_SPEED
	if is_equal_approx(w, CityLayout.RURAL_ROAD_WIDTH):
		return RURAL_SPEED
	return CITY_SPEED


## Road segment under/near `pos`: {ok, a, b, lane}; a→b points along `heading` when given.
static func nearest_edge(pos: Vector3, heading: Vector3 = Vector3.ZERO) -> Dictionary:
	var rp := CityLayout.nearest_road_point(pos)
	var half := CityLayout.HALF
	var ch := CityLayout.CHUNK
	var kx := roundi((rp.x + half) / ch)
	var kz := roundi((rp.z + half) / ch)
	var a := Vector2i.ZERO
	var b := Vector2i.ZERO
	if absf(rp.x - CityLayout.grid_line_coord(kx)) < 0.05:
		var j := clampi(floori((rp.z + half) / ch), 0, CityLayout.N - 1)
		a = Vector2i(kx, j)
		b = Vector2i(kx, j + 1)
	elif absf(rp.z - CityLayout.grid_line_coord(kz)) < 0.05:
		var i := clampi(floori((rp.x + half) / ch), 0, CityLayout.N - 1)
		a = Vector2i(i, kz)
		b = Vector2i(i + 1, kz)
	else:
		return {"ok": false}
	if segment_width(a, b) <= 0.0:
		return {"ok": false}
	if heading.length_squared() > 0.0001 and edge_dir(a, b).dot(heading) < 0.0:
		var t := a
		a = b
		b = t
	return {"ok": true, "a": a, "b": b, "lane": 0, "road_point": rp}


## Random lane spot between rmin and rmax from center: {ok, pos, dir, a, b, lane}.
static func random_spot(rng: RandomNumberGenerator, center: Vector3, rmin: float, rmax: float) -> Dictionary:
	for attempt in 8:
		var ang := rng.randf() * TAU
		var q := center + Vector3(cos(ang), 0.0, sin(ang)) * rng.randf_range(rmin, rmax)
		if not CityLayout.is_inside_world(q):
			continue
		var e := nearest_edge(q, Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)))
		if not e.get("ok", false):
			continue
		var a: Vector2i = e["a"]
		var b: Vector2i = e["b"]
		var lane := rng.randi_range(0, lane_count(segment_width(a, b)) - 1)
		var pts := edge_points(a, b, lane)
		var seg := pts[1] - pts[0]
		if seg.dot(edge_dir(a, b)) < 10.0:
			continue
		var t := clampf((Vector3(q.x, 0.0, q.z) - pts[0]).dot(edge_dir(a, b)) / seg.length(), 0.08, 0.85)
		var p := pts[0] + seg * t
		var dc := p.distance_to(center)
		if dc < rmin * 0.8 or dc > rmax * 1.2:
			continue
		return {"ok": true, "pos": p, "dir": edge_dir(a, b), "a": a, "b": b, "lane": lane}
	return {"ok": false}

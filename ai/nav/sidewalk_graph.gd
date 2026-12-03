class_name SidewalkGraph
extends RefCounted
## Pedestrian navigation graph derived from CityLayout — no navmesh, nothing baked at runtime.
##
## Every urban chunk (city block) has a sidewalk ring: 4 corner nodes inset from the chunk edges
## by half the road width + half the sidewalk. Ring edges run along the sidewalks; crosswalk edges
## join a corner to the facing corner of the neighbouring block across the road (at intersections).
## A node is Vector3i(chunk_x, chunk_z, corner) with corner 0 = SW (−X −Z), 1 = SE, 2 = NE, 3 = NW.

const NONE := Vector3i(-9999, -9999, 0)
const CORNER_SIGNS: Array[Vector2i] = [Vector2i(-1, -1), Vector2i(1, -1), Vector2i(1, 1), Vector2i(-1, 1)]
const NO_ROAD_INSET := 2.5


static func corner_index(sx: int, sz: int) -> int:
	if sz < 0:
		return 0 if sx < 0 else 1
	return 3 if sx < 0 else 2


static func edge_inset(c: Vector2i, width: float) -> float:
	if width <= 0.0:
		return NO_ROAD_INSET
	if CityLayout.edge_has_sidewalk(c, width):
		return width * 0.5 + GameConst.SIDEWALK_WIDTH * 0.5
	return width * 0.5 + 1.2


## Sidewalk ring of a chunk as a world-XZ rectangle (position = SW corner, size along X/Z).
static func ring_rect(c: Vector2i) -> Rect2:
	var e := CityLayout.chunk_road_edges(c)
	var r := CityLayout.chunk_rect(c)
	var w := edge_inset(c, e["west"])
	var ea := edge_inset(c, e["east"])
	var s := edge_inset(c, e["south"])
	var n := edge_inset(c, e["north"])
	return Rect2(r.position.x + w, r.position.y + s, r.size.x - w - ea, r.size.y - s - n)


static func corner_position(node: Vector3i) -> Vector3:
	var rr := ring_rect(Vector2i(node.x, node.y))
	var sg := CORNER_SIGNS[node.z]
	return Vector3(rr.position.x if sg.x < 0 else rr.end.x, 0.0, rr.position.y if sg.y < 0 else rr.end.y)


static func has_ring(c: Vector2i) -> bool:
	return CityLayout.is_valid_chunk(c) and CityLayout.is_urban(c)


## Neighbouring nodes: the two ring neighbours + crosswalks to the blocks across the roads.
static func neighbors(node: Vector3i, allow_highway: bool = false) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var c := Vector2i(node.x, node.y)
	out.append(Vector3i(c.x, c.y, (node.z + 1) % 4))
	out.append(Vector3i(c.x, c.y, (node.z + 3) % 4))
	var sg := CORNER_SIGNS[node.z]
	var cz := c + Vector2i(0, sg.y)
	var wz := CityLayout.road_segment_z(c.y + (1 if sg.y > 0 else 0), c.x)
	if has_ring(cz) and (allow_highway or not CityLayout.is_highway_width(wz)):
		out.append(Vector3i(cz.x, cz.y, corner_index(sg.x, -sg.y)))
	var cx := c + Vector2i(sg.x, 0)
	var wx := CityLayout.road_segment_x(c.x + (1 if sg.x > 0 else 0), c.y)
	if has_ring(cx) and (allow_highway or not CityLayout.is_highway_width(wx)):
		out.append(Vector3i(cx.x, cx.y, corner_index(-sg.x, sg.y)))
	return out


## Closest corner node of an urban block near `pos` (NONE when the area is rural).
static func nearest_node(pos: Vector3) -> Vector3i:
	var c0 := CityLayout.world_to_chunk(pos)
	var best := NONE
	var best_d := INF
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var c := c0 + Vector2i(dx, dz)
			if not has_ring(c):
				continue
			for k in 4:
				var n := Vector3i(c.x, c.y, k)
				var d := corner_position(n).distance_squared_to(pos)
				if d < best_d:
					best_d = d
					best = n
	return best


## Next corner for a wandering pedestrian (prefers not to turn back, crosses streets sometimes).
static func pick_next(node: Vector3i, prev: Vector3i, rng: RandomNumberGenerator) -> Vector3i:
	var opts := neighbors(node)
	var weights: Array[float] = []
	var total := 0.0
	for i in opts.size():
		var o := opts[i]
		var w := 3.0 if (o.x == node.x and o.y == node.y) else 1.2
		if o == prev:
			w = 0.15
		weights.append(w)
		total += w
	var r := rng.randf() * total
	for i in opts.size():
		r -= weights[i]
		if r <= 0.0:
			return opts[i]
	return opts[0]


## Point on the sidewalk ring of chunk c closest to p.
static func snap_to_ring(c: Vector2i, p: Vector3) -> Vector3:
	var rr := ring_rect(c)
	var x := clampf(p.x, rr.position.x, rr.end.x)
	var z := clampf(p.z, rr.position.y, rr.end.y)
	var dw := absf(x - rr.position.x)
	var de := absf(rr.end.x - x)
	var ds := absf(z - rr.position.y)
	var dn := absf(rr.end.y - z)
	var m := minf(minf(dw, de), minf(ds, dn))
	if m == dw:
		x = rr.position.x
	elif m == de:
		x = rr.end.x
	elif m == ds:
		z = rr.position.y
	else:
		z = rr.end.y
	return Vector3(x, 0.0, z)


## Random spawn point on a sidewalk (or a park lawn) between rmin and rmax from `center`.
## Returns {ok, pos, node}.
static func random_point_near(rng: RandomNumberGenerator, center: Vector3, rmin: float, rmax: float) -> Dictionary:
	for attempt in 8:
		var ang := rng.randf() * TAU
		var dist := rng.randf_range(rmin, rmax)
		var q := center + Vector3(cos(ang), 0.0, sin(ang)) * dist
		var c := CityLayout.world_to_chunk(q)
		if not has_ring(c):
			continue
		var p := snap_to_ring(c, q)
		if CityLayout.get_district(c) == GameConst.District.PARK and rng.randf() < 0.4:
			var br := CityLayout.get_buildable_rect(c).grow(-4.0)
			if br.size.x > 1.0 and br.size.y > 1.0:
				p = Vector3(clampf(q.x, br.position.x, br.end.x), 0.0, clampf(q.z, br.position.y, br.end.y))
		var dc := p.distance_to(center)
		if dc < rmin * 0.8 or dc > rmax * 1.15:
			continue
		return {"ok": true, "pos": p, "node": nearest_node(p)}
	return {"ok": false, "pos": center, "node": NONE}

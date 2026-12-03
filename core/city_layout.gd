class_name CityLayout
extends RefCounted
## Deterministic macro layout of the whole 4 x 4 km world (FROZEN CONTRACT — owned by the Lead).
##
## Pure functions only: no nodes, no state except the seed and a cached noise.
## World X/Z range: [-WORLD_HALF_EXTENT, +WORLD_HALF_EXTENT]. Ground is flat at y = 0.
## Chunk (cx, cz), 0 <= cx, cz < WORLD_CHUNKS, covers
##   x in [cx * CHUNK - HALF, (cx + 1) * CHUNK - HALF), z likewise.
##
## Roads run along chunk borders ("grid lines"). Grid line k (0..WORLD_CHUNKS) lies at
##   x = k * CHUNK - HALF  (an "X line", the road runs north-south along Z)   and
##   z = k * CHUNK - HALF  (a "Z line", the road runs east-west along X).
## A road SEGMENT is the piece of a grid line between two neighbouring intersections.
## Half of every road's width lies inside each of the two chunks it borders.

const CHUNK := GameConst.CHUNK_SIZE
const N := GameConst.WORLD_CHUNKS
const HALF := GameConst.WORLD_HALF_EXTENT
const CITY_ROAD_WIDTH := GameConst.ROAD_WIDTH
const HIGHWAY_WIDTH := GameConst.HIGHWAY_WIDTH
const RURAL_ROAD_WIDTH := 9.0
const RURAL_GRID_STEP := 4               ## rural "section-line" roads every 4 chunks (512 m)
const HIGHWAY_X_LINE := 10               ## north-south interstate
const HIGHWAY_Z_LINE := 21               ## east-west interstate
const CENTER := Vector2(15.5, 15.5)      ## chunk-space centre of downtown

static var world_seed: int = 1337
static var _noise: FastNoiseLite = null


static func set_seed(new_seed: int) -> void:
	world_seed = new_seed
	_noise = null


## Drops the cached district noise (called by GameState at shutdown so it does not leak).
static func release_cache() -> void:
	_noise = null


# ---------------------------------------------------------------------------
# Coordinates
# ---------------------------------------------------------------------------
static func world_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(floori((pos.x + HALF) / CHUNK), floori((pos.z + HALF) / CHUNK))


static func is_valid_chunk(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < N and c.y < N


## Minimum (south-west) corner of the chunk on the ground.
static func chunk_origin(c: Vector2i) -> Vector3:
	return Vector3(c.x * CHUNK - HALF, 0.0, c.y * CHUNK - HALF)


static func chunk_center(c: Vector2i) -> Vector3:
	return chunk_origin(c) + Vector3(CHUNK * 0.5, 0.0, CHUNK * 0.5)


static func chunk_rect(c: Vector2i) -> Rect2:
	var o := chunk_origin(c)
	return Rect2(o.x, o.z, CHUNK, CHUNK)


static func grid_line_coord(k: int) -> float:
	return k * CHUNK - HALF


static func is_inside_world(pos: Vector3) -> bool:
	return absf(pos.x) < HALF and absf(pos.z) < HALF


# ---------------------------------------------------------------------------
# Deterministic randomness
# ---------------------------------------------------------------------------
static func hash3(x: int, y: int, salt: int) -> int:
	var h: int = (x * 73856093) ^ (y * 19349663) ^ (salt * 83492791) ^ (world_seed * 2654435761)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return h & 0x7fffffff


static func chunk_rng(c: Vector2i, salt: int = 0) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash3(c.x, c.y, salt)
	return rng


static func _get_noise() -> FastNoiseLite:
	if _noise == null:
		_noise = FastNoiseLite.new()
		_noise.seed = world_seed
		_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_noise.frequency = 0.12
	return _noise


# ---------------------------------------------------------------------------
# Districts
# ---------------------------------------------------------------------------
static func get_district(c: Vector2i) -> int:
	if not is_valid_chunk(c):
		return GameConst.District.FOREST
	var d := maxf(absf(c.x - CENTER.x), absf(c.y - CENTER.y))   # Chebyshev ring distance
	var n := _get_noise().get_noise_2d(c.x, c.y)                # -1..1
	var h := hash3(c.x, c.y, 7) % 100
	if d <= 2.0:
		return GameConst.District.DOWNTOWN
	if d <= 3.0:
		return GameConst.District.PARK if h < 18 else GameConst.District.COMMERCIAL
	# industrial sector: east side of the city
	if c.x >= 20 and c.x <= 25 and c.y >= 9 and c.y <= 15:
		return GameConst.District.INDUSTRIAL
	# commercial strip along the interstates
	if d <= 9.0 and (c.x == HIGHWAY_X_LINE or c.x == HIGHWAY_X_LINE - 1 or c.y == HIGHWAY_Z_LINE or c.y == HIGHWAY_Z_LINE - 1):
		return GameConst.District.COMMERCIAL
	if d <= 9.0:
		if h < 9:
			return GameConst.District.PARK
		return GameConst.District.RESIDENTIAL
	# countryside
	if n > 0.25 or d >= 15.0:
		return GameConst.District.FOREST
	return GameConst.District.RURAL_FARM


static func district_at(pos: Vector3) -> int:
	return get_district(world_to_chunk(pos))


static func is_urban(c: Vector2i) -> bool:
	var d := get_district(c)
	return d != GameConst.District.RURAL_FARM and d != GameConst.District.FOREST


# ---------------------------------------------------------------------------
# Roads
# ---------------------------------------------------------------------------
## Road along X line k (runs along Z) between Z lines j and j + 1. Returns width or 0.
static func road_segment_x(k: int, j: int) -> float:
	if k < 0 or k > N or j < 0 or j >= N:
		return 0.0
	if k == HIGHWAY_X_LINE:
		return HIGHWAY_WIDTH
	if k == 0 or k == N:
		return 0.0
	if is_urban(Vector2i(k - 1, j)) or is_urban(Vector2i(k, j)):
		return CITY_ROAD_WIDTH
	if k % RURAL_GRID_STEP == 0:
		return RURAL_ROAD_WIDTH
	return 0.0


## Road along Z line k (runs along X) between X lines i and i + 1. Returns width or 0.
static func road_segment_z(k: int, i: int) -> float:
	if k < 0 or k > N or i < 0 or i >= N:
		return 0.0
	if k == HIGHWAY_Z_LINE:
		return HIGHWAY_WIDTH
	if k == 0 or k == N:
		return 0.0
	if is_urban(Vector2i(i, k - 1)) or is_urban(Vector2i(i, k)):
		return CITY_ROAD_WIDTH
	if k % RURAL_GRID_STEP == 0:
		return RURAL_ROAD_WIDTH
	return 0.0


static func is_highway_width(w: float) -> bool:
	return w >= HIGHWAY_WIDTH - 0.01


## Road widths on the four edges of a chunk (0 = no road on that edge).
## west = -X edge, east = +X edge, south = -Z edge, north = +Z edge.
static func chunk_road_edges(c: Vector2i) -> Dictionary:
	return {
		"west": road_segment_x(c.x, c.y),
		"east": road_segment_x(c.x + 1, c.y),
		"south": road_segment_z(c.y, c.x),
		"north": road_segment_z(c.y + 1, c.x),
	}


## Has an urban sidewalk along that edge (urban roads only).
static func edge_has_sidewalk(c: Vector2i, edge_width: float) -> bool:
	return edge_width > 0.0 and is_urban(c) and not is_equal_approx(edge_width, RURAL_ROAD_WIDTH)


## Area inside the chunk that is free of roads and sidewalks (world XZ).
static func get_buildable_rect(c: Vector2i) -> Rect2:
	var e := chunk_road_edges(c)
	var r := chunk_rect(c)
	var sw := GameConst.SIDEWALK_WIDTH
	var west: float = e["west"] * 0.5 + (sw if edge_has_sidewalk(c, e["west"]) else 0.0)
	var east: float = e["east"] * 0.5 + (sw if edge_has_sidewalk(c, e["east"]) else 0.0)
	var south: float = e["south"] * 0.5 + (sw if edge_has_sidewalk(c, e["south"]) else 0.0)
	var north: float = e["north"] * 0.5 + (sw if edge_has_sidewalk(c, e["north"]) else 0.0)
	return Rect2(r.position.x + west, r.position.y + south, r.size.x - west - east, r.size.y - south - north)


static func intersection_position(kx: int, kz: int) -> Vector3:
	return Vector3(grid_line_coord(kx), 0.0, grid_line_coord(kz))


## True if any road meets at grid point (kx, kz).
static func is_intersection(kx: int, kz: int) -> bool:
	return road_segment_x(kx, kz) > 0.0 or road_segment_x(kx, kz - 1) > 0.0 \
		or road_segment_z(kz, kx) > 0.0 or road_segment_z(kz, kx - 1) > 0.0


## Is the world position on a road surface (not sidewalk)?
static func is_on_road(pos: Vector3) -> bool:
	var kx := roundi((pos.x + HALF) / CHUNK)
	var kz := roundi((pos.z + HALF) / CHUNK)
	var dx := absf(pos.x - grid_line_coord(kx))
	var dz := absf(pos.z - grid_line_coord(kz))
	var j := floori((pos.z + HALF) / CHUNK)
	var i := floori((pos.x + HALF) / CHUNK)
	var wx := road_segment_x(kx, j)
	var wz := road_segment_z(kz, i)
	return (wx > 0.0 and dx <= wx * 0.5) or (wz > 0.0 and dz <= wz * 0.5)


## Closest point on the centre line of any existing road.
static func nearest_road_point(pos: Vector3) -> Vector3:
	var best := pos
	var best_d := INF
	var cx := floori((pos.x + HALF) / CHUNK)
	var cz := floori((pos.z + HALF) / CHUNK)
	for k in range(cx - 1, cx + 3):
		for j in range(cz - 1, cz + 2):
			if road_segment_x(k, j) > 0.0:
				var p := Vector3(grid_line_coord(k), 0.0, clampf(pos.z, grid_line_coord(j), grid_line_coord(j + 1)))
				var d := p.distance_squared_to(pos)
				if d < best_d:
					best_d = d
					best = p
	for k in range(cz - 1, cz + 3):
		for i in range(cx - 1, cx + 2):
			if road_segment_z(k, i) > 0.0:
				var p := Vector3(clampf(pos.x, grid_line_coord(i), grid_line_coord(i + 1)), 0.0, grid_line_coord(k))
				var d := p.distance_squared_to(pos)
				if d < best_d:
					best_d = d
					best = p
	return best


# ---------------------------------------------------------------------------
# Points of interest
# ---------------------------------------------------------------------------
## Civil-defence siren poles: every 3rd urban intersection on a diagonal pattern.
static func get_siren_positions() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for kx in range(1, N):
		for kz in range(1, N):
			if (kx + kz * 2) % 5 != 0 or kx % 3 != 0:
				continue
			if not is_urban(Vector2i(kx, kz)) and not is_urban(Vector2i(kx - 1, kz - 1)):
				continue
			if is_intersection(kx, kz):
				# pole stands on the corner sidewalk, not in the road
				var p := intersection_position(kx, kz) + Vector3(CITY_ROAD_WIDTH * 0.5 + 1.5, 0.0, CITY_ROAD_WIDTH * 0.5 + 1.5)
				out.append(p)
	return out


## Where the player starts: a sidewalk in the residential ring west of downtown.
static func get_player_spawn() -> Vector3:
	var c := Vector2i(11, 15)
	var o := chunk_origin(c)
	var e := chunk_road_edges(c)
	# stand on the south sidewalk, facing north-east towards downtown
	return Vector3(o.x + CHUNK * 0.5, 0.0, o.z + e["south"] * 0.5 + GameConst.SIDEWALK_WIDTH * 0.5)


## A good camera spot for the main-menu background (city edge looking at downtown + horizon).
static func get_menu_camera_transform() -> Transform3D:
	var from := chunk_center(Vector2i(9, 18)) + Vector3(0.0, 22.0, 0.0)
	var target := chunk_center(Vector2i(15, 14)) + Vector3(0.0, 30.0, 0.0)
	return Transform3D(Basis.looking_at(target - from, Vector3.UP), from)

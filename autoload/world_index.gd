extends Node
## Autoload `WorldIndex` — spatial registry of everything the world streams in.
## OWNER: Agent 2 (World). Consumers: A4 (destruction), A6 (player), A7 (NPC/traffic), A8 (audio/VFX).
##
## * Buildings (Agent 2 `Building`, group "building") register on enter, unregister on exit.
## * ShelterZones register themselves (core/shelter_zone.gd).
## * Prop fields (Agent 2 `PropField`, MultiMesh-backed dormant props) register for wind promotion.
## * Destruction state survives chunk unload/reload: `building_states[uid]`.

const CELL := 64.0

var _buildings := {}     # Vector2i -> Array[Node3D]
var _shelters := {}      # Vector2i -> Array[ShelterZone]
var _prop_fields: Array[Node3D] = []
## uid (String) -> {"stage": int, "integrity": float}
var building_states := {}
## Loaded chunk coords -> chunk Node3D (maintained by the WorldStreamer, Agent 2).
var loaded_chunks := {}
var _by_uid := {}        # uid (String) -> Building node currently in the tree


func clear() -> void:
	_by_uid.clear()
	_buildings.clear()
	_shelters.clear()
	_prop_fields.clear()
	building_states.clear()
	loaded_chunks.clear()


## New game session: forget the destruction state of the previous one (called by the
## non-menu WorldStreamer when it enters the tree).
func clear_session_state() -> void:
	building_states.clear()


static func cell_of(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / CELL), floori(pos.z / CELL))


func get_ground_height(_x: float, _z: float) -> float:
	return GameConst.GROUND_Y


# ------------------------------------------------------------------ buildings
func register_building(b: Node3D) -> void:
	var c := cell_of(b.global_position)
	if not _buildings.has(c):
		_buildings[c] = []
	_buildings[c].append(b)
	b.set_meta(&"_wi_cell", c)
	var uid: Variant = b.get(&"uid")
	if uid is String and not (uid as String).is_empty():
		_by_uid[uid] = b


func unregister_building(b: Node3D) -> void:
	var c: Vector2i = b.get_meta(&"_wi_cell", cell_of(b.global_position))
	if _buildings.has(c):
		_buildings[c].erase(b)
		if _buildings[c].is_empty():
			_buildings.erase(c)
	var uid: Variant = b.get(&"uid")
	if uid is String and _by_uid.get(uid) == b:
		_by_uid.erase(uid)


## Loaded building by its persistent uid ("cx_cz_index"), or null.
func get_building(uid: String) -> Node3D:
	var b: Node3D = _by_uid.get(uid)
	return b if is_instance_valid(b) else null


## Buildings whose origin lies within `radius` (+ a margin for big footprints).
func get_buildings_in_radius(pos: Vector3, radius: float) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var margin := 40.0
	var r := radius + margin
	var c0 := cell_of(pos - Vector3(r, 0, r))
	var c1 := cell_of(pos + Vector3(r, 0, r))
	for x in range(c0.x, c1.x + 1):
		for z in range(c0.y, c1.y + 1):
			var arr: Array = _buildings.get(Vector2i(x, z), [])
			for b: Node3D in arr:
				if is_instance_valid(b) and b.global_position.distance_to(pos) <= radius + margin * 0.5:
					out.append(b)
	return out


func get_building_state(uid: String) -> Dictionary:
	return building_states.get(uid, {"stage": GameConst.DamageStage.INTACT, "integrity": 1.0})


func set_building_state(uid: String, stage: int, integrity: float) -> void:
	building_states[uid] = {"stage": stage, "integrity": integrity}


# ------------------------------------------------------------------ shelters
func register_shelter(s: ShelterZone) -> void:
	var c := cell_of(s.global_position)
	if not _shelters.has(c):
		_shelters[c] = []
	_shelters[c].append(s)
	s.set_meta(&"_wi_cell", c)


func unregister_shelter(s: ShelterZone) -> void:
	var c: Vector2i = s.get_meta(&"_wi_cell", cell_of(s.global_position))
	if _shelters.has(c):
		_shelters[c].erase(s)
		if _shelters[c].is_empty():
			_shelters.erase(c)


func get_shelters_in_radius(pos: Vector3, radius: float) -> Array[ShelterZone]:
	var out: Array[ShelterZone] = []
	var c0 := cell_of(pos - Vector3(radius, 0, radius))
	var c1 := cell_of(pos + Vector3(radius, 0, radius))
	for x in range(c0.x, c1.x + 1):
		for z in range(c0.y, c1.y + 1):
			for s: ShelterZone in _shelters.get(Vector2i(x, z), []):
				if is_instance_valid(s) and s.global_position.distance_to(pos) <= radius:
					out.append(s)
	return out


## Highest protection (0..1) of any shelter containing `pos`.
func get_protection_at(pos: Vector3) -> float:
	var best := 0.0
	var c := cell_of(pos)
	for x in range(c.x - 1, c.x + 2):
		for z in range(c.y - 1, c.y + 2):
			for s: ShelterZone in _shelters.get(Vector2i(x, z), []):
				if is_instance_valid(s) and s.contains_point(pos):
					best = maxf(best, s.get_protection())
	return best


## Best reachable shelter: scores protection against distance; avoids shelters closer to `threat`.
func find_nearest_shelter(pos: Vector3, max_dist: float = 200.0, min_protection: float = 0.3, threat: Vector3 = Vector3.INF) -> ShelterZone:
	var best: ShelterZone = null
	var best_score := -INF
	for s in get_shelters_in_radius(pos, max_dist):
		if not s.has_room() or s.get_protection() < min_protection:
			continue
		var d := s.entry_point.distance_to(pos)
		var score := s.get_protection() * 100.0 - d
		if threat != Vector3.INF:
			var toward_threat := (threat - pos).normalized().dot((s.entry_point - pos).normalized())
			score -= maxf(toward_threat, 0.0) * 40.0
		if score > best_score:
			best_score = score
			best = s
	return best


# ------------------------------------------------------------------ dormant prop fields
func register_prop_field(f: Node3D) -> void:
	if not _prop_fields.has(f):
		_prop_fields.append(f)


func unregister_prop_field(f: Node3D) -> void:
	_prop_fields.erase(f)


## Prop fields whose bounds intersect the sphere. Fields expose `get_bounds_world() -> AABB`.
func get_prop_fields_in_radius(pos: Vector3, radius: float) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for f in _prop_fields:
		if not is_instance_valid(f):
			continue
		var bb: AABB = f.get_bounds_world()
		var closest := Vector3(clampf(pos.x, bb.position.x, bb.end.x), clampf(pos.y, bb.position.y, bb.end.y), clampf(pos.z, bb.position.z, bb.end.z))
		if closest.distance_to(pos) <= radius:
			out.append(f)
	return out


## Dormant props (MultiMesh-backed, not yet detached) within `radius`, optionally only one id.
## Each entry: {index: int, id: StringName, transform: Transform3D (world), field: Node3D} —
## call `field.detach(index)` to take one over as a physics body.
func get_props_in_radius(pos: Vector3, radius: float, id: StringName = &"") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in get_prop_fields_in_radius(pos, radius):
		var hits: Array = f.call(&"query_radius", pos, radius)
		for h: Dictionary in hits:
			if id != &"" and h["id"] != id:
				continue
			h["field"] = f
			out.append(h)
	return out


# ------------------------------------------------------------------ chunks
## The loaded chunk node (WorldChunk) at chunk coord `c`, or null.
func get_chunk(c: Vector2i) -> Node3D:
	var ch: Node3D = loaded_chunks.get(c)
	return ch if is_instance_valid(ch) else null


func is_chunk_loaded(c: Vector2i) -> bool:
	return get_chunk(c) != null


func is_position_loaded(pos: Vector3) -> bool:
	return is_chunk_loaded(CityLayout.world_to_chunk(pos))

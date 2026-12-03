class_name WorldStreamer
extends Node3D
## World streaming (Agent 2). Keeps the 128 m chunks around the focus node loaded.
##
## Pipeline: ChunkJob (WorkerThreadPool) → ChunkPlanner.plan_chunk builds every mesh array, collider
## shape, Assets.build_building() result and prop list off the main thread; the main thread only
## creates nodes, time-sliced by WorldChunk.build_step() under a per-frame budget (≈3.5 ms in game,
## more behind the loading screen). Chunks beyond radius + 1 are torn down gradually.
## Far LOD: FarSkyline (one MultiMesh of building silhouettes beyond the streamed chunks).
## Menu mode: radius 1–2 around the menu camera, no physics vehicles, no interiors, wet streets.
##
## Contract: `menu_mode`, `initial_load_finished`, `set_focus(node)`, `load_initial_area(center)`.
## Emits Events.loading_progress (initial load only), Events.world_ready, Events.chunk_loaded /
## chunk_unloaded and maintains WorldIndex.loaded_chunks (coord → WorldChunk, finished chunks only).

signal initial_load_finished

@export var menu_mode := false

const GAME_BUDGET_USEC := 3500
const MENU_BUDGET_USEC := 3000
const LOADING_BUDGET_USEC := 14000
const INITIAL_RADIUS_MAX := 2
const MENU_RADIUS_MAX := 2
const MAX_PENDING_BUILDS := 4
const INTERIOR_RADIUS := 80.0
const REAL_VEHICLE_RADIUS := 45.0
const TORNADO_VEHICLE_RADIUS := 110.0
const MAX_REAL_VEHICLES := 40
const MAX_NEW_VEHICLES_PER_FRAME := 2
const SLOW_INTERVAL := 0.25
const INTERIOR_DETAIL_SCALE: Array[float] = [0.6, 0.8, 1.0, 1.0]
## [construction, style, roof] combos generated once on the main thread to fill Assets' caches.
const WARM_BUILDINGS: Array[Array] = [
	[GameConst.Construction.WOOD_FRAME, &"house", &"gable"],
	[GameConst.Construction.BRICK, &"house", &"hip"],
	[GameConst.Construction.WOOD_FRAME, &"farmhouse", &"gable"],
	[GameConst.Construction.WOOD_FRAME, &"barn", &"gable"],
	[GameConst.Construction.WOOD_FRAME, &"cabin", &"gable"],
	[GameConst.Construction.BRICK, &"apartment", &"flat"],
	[GameConst.Construction.STEEL_CONCRETE, &"apartment", &"flat"],
	[GameConst.Construction.STEEL_CONCRETE, &"office_tower", &"flat"],
	[GameConst.Construction.BRICK, &"shop", &"flat"],
	[GameConst.Construction.BRICK, &"gas_station", &"flat"],
	[GameConst.Construction.BRICK, &"office", &"flat"],
	[GameConst.Construction.METAL_SHED, &"warehouse", &"gable"],
	[GameConst.Construction.METAL_SHED, &"shed", &"gable"],
	[GameConst.Construction.WOOD_FRAME, &"pavilion", &"hip"],
]

enum Warm { NONE, PROPS, BUILDINGS, DONE }

## Current streaming radius in chunks (Settings.q(&"chunk_radius"); 1–2 in menu mode).
var chunk_radius := 2
var initial_loaded := false
var loading := false

var _focus: Node3D = null
var _focus_pos := Vector3.ZERO
var _has_focus_pos := false
var _center := Vector2i(-100000, -100000)
var _radius_applied := -1
var _chunks := {}                       # Vector2i -> WorldChunk (building or finished)
var _jobs := {}                         # Vector2i -> ChunkJob
var _building: Array[WorldChunk] = []
var _unloading: Array[WorldChunk] = []
var _wanted := {}                       # Vector2i -> true
var _initial := {}                      # Vector2i -> true, awaited by load_initial_area
var _initial_center := Vector3.ZERO
var _initial_pending := false
var _consumed := {}                     # parked-vehicle slots whose car moved / was driven
var _chunk_root: Node3D = null
var _vehicles: Node3D = null
var _far: FarSkyline = null
var _far_dirty := true
var _wet := false
var _slow := 0.0
var _warm := Warm.NONE
var _warm_ids: Array[StringName] = []
var _warm_i := 0
var _max_jobs := 3
## False in headless runs: chunk planning creates meshes, and the dummy renderer is not thread-safe.
var _threaded := true
var _prop_density := 1.0
var _foliage_density := 1.0
var _view_distance := 650.0
var _far_enabled := true
var _interior_density := 1.0
var _tornadoes: Array[Node3D] = []
var _stat := {
	"chunks_built": 0, "plan_usec": 0, "assets_usec": 0, "build_usec": 0, "max_build_usec": 0,
	"max_frame_usec": 0, "unloaded": 0, "initial_msec": 0, "start_msec": 0,
}


func _ready() -> void:
	if not menu_mode:
		WorldIndex.clear_session_state()
	_max_jobs = clampi(OS.get_processor_count() - 1, 1, 3)
	_threaded = DisplayServer.get_name() != "headless"
	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	_chunk_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_chunk_root)
	_vehicles = Node3D.new()
	_vehicles.name = "Vehicles"
	_vehicles.top_level = true
	add_child(_vehicles)
	_read_quality()
	_wet = menu_mode or Disaster.phase != GameConst.DisasterPhase.CALM
	Events.quality_changed.connect(_on_quality_changed)
	Events.disaster_phase_changed.connect(_on_phase_changed)
	Events.tornado_spawned.connect(func(t: Node3D) -> void:
		if not _tornadoes.has(t):
			_tornadoes.append(t))
	Events.tornado_dissipated.connect(func(t: Node3D) -> void: _tornadoes.erase(t))


func _exit_tree() -> void:
	for c: Vector2i in _jobs:
		var job: ChunkJob = _jobs[c]
		if job.task_id >= 0:
			WorkerThreadPool.wait_for_task_completion(job.task_id)
	_jobs.clear()
	for c: Vector2i in _chunks:
		if WorldIndex.loaded_chunks.get(c) == _chunks[c]:
			WorldIndex.loaded_chunks.erase(c)


# ================================================================== contract
## The node the world streams around (player, vehicle, camera). Null keeps the last position.
func set_focus(node: Node3D) -> void:
	_focus = node
	if node != null and is_instance_valid(node):
		_focus_pos = node.global_position if node.is_inside_tree() else node.position
		_has_focus_pos = true


## Generates the area around `center` (time-sliced, Events.loading_progress), then emits
## `initial_load_finished` + Events.world_ready. Awaitable; callers may also just connect the signal.
func load_initial_area(center: Vector3) -> void:
	if _focus == null or not is_instance_valid(_focus):
		_focus_pos = center
		_has_focus_pos = true
	_initial_center = center
	_initial_pending = true
	_initial.clear()
	loading = true
	initial_loaded = false
	_stat["start_msec"] = Time.get_ticks_msec()
	Events.loading_progress.emit(0.0, "Подготовка материалов…")
	await initial_load_finished


# ================================================================== queries
func is_initial_load_done() -> bool:
	return initial_loaded


func get_chunk(c: Vector2i) -> WorldChunk:
	return _chunks.get(c)


## Coords of fully built chunks.
func get_loaded_chunk_coords() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Vector2i in _chunks:
		if (_chunks[c] as WorldChunk).finished:
			out.append(c)
	return out


func get_focus_position() -> Vector3:
	return _focus_pos


## Parent of real (physics) parked vehicles; they survive chunk unloading while driven.
func get_vehicle_container() -> Node3D:
	return _vehicles


func get_stats() -> Dictionary:
	var finished := 0
	var buildings := 0
	var props := 0
	var parked := 0
	var real := 0
	for c: Vector2i in _chunks:
		var ch: WorldChunk = _chunks[c]
		if ch.finished:
			finished += 1
		buildings += ch.get_building_count()
		if ch.prop_field != null:
			props += ch.prop_field.get_prop_count()
		if ch.parked != null:
			parked += ch.parked.get_count()
			real += ch.parked.get_real_count()
	var n := float(maxi(int(_stat["chunks_built"]), 1))
	return {
		"chunks_loaded": finished, "chunks_building": _building.size(), "jobs": _jobs.size(),
		"unloading": _unloading.size(), "buildings": buildings, "props": props, "parked": parked,
		"real_vehicles": real, "far_instances": _far.get_instance_count() if _far != null else 0,
		"chunks_built_total": int(_stat["chunks_built"]), "chunks_unloaded_total": int(_stat["unloaded"]),
		"avg_plan_ms": float(_stat["plan_usec"]) / n / 1000.0,
		"avg_assets_ms": float(_stat["assets_usec"]) / n / 1000.0,
		"avg_build_ms": float(_stat["build_usec"]) / n / 1000.0,
		"max_build_ms": float(_stat["max_build_usec"]) / 1000.0,
		"max_frame_ms": float(_stat["max_frame_usec"]) / 1000.0,
		"initial_load_ms": int(_stat["initial_msec"]),
	}


# ================================================================== main loop
func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	var budget := LOADING_BUDGET_USEC if loading else (MENU_BUDGET_USEC if menu_mode else GAME_BUDGET_USEC)
	var deadline := t0 + budget
	_update_focus()
	if not _has_focus_pos:
		return
	if _warm != Warm.DONE:
		_warm_step(deadline)
		return
	if _initial_pending:
		_begin_initial()
	_refresh_wanted()
	_poll_jobs()
	_dispatch_jobs()
	_build(deadline)
	_teardown(deadline)
	_slow += delta
	if _slow >= SLOW_INTERVAL or loading:
		_slow = 0.0
		_slow_update(deadline)
	if not menu_mode:
		_vehicle_update(deadline)
	if loading:
		_check_initial()
	elif initial_loaded:
		_stat["max_frame_usec"] = maxi(int(_stat["max_frame_usec"]), Time.get_ticks_usec() - t0)


func _update_focus() -> void:
	var f := _focus
	if f == null or not is_instance_valid(f):
		f = GameState.focus_node if is_instance_valid(GameState.focus_node) else null
	if f != null and f.is_inside_tree():
		_focus_pos = f.global_position
		_has_focus_pos = true


func _progress(ratio: float, label: String) -> void:
	if loading:
		Events.loading_progress.emit(clampf(ratio, 0.0, 1.0), label)


# ------------------------------------------------------------------ warm-up (main thread, once per run)
func _warm_step(deadline: int) -> void:
	match _warm:
		Warm.NONE:
			WorldAssets.warmup_materials()
			ChunkPlanner.prepare()
			if WorldAssets.is_warm:
				_finish_warmup()
				return
			_warm_ids = WorldAssets.placeable_ids()
			_warm_i = 0
			_warm = Warm.PROPS
			_progress(0.02, "Подготовка материалов…")
		Warm.PROPS:
			while _warm_i < _warm_ids.size():
				WorldAssets.warmup_prop(_warm_ids[_warm_i])
				_warm_i += 1
				if Time.get_ticks_usec() >= deadline:
					break
			_progress(0.02 + 0.13 * float(_warm_i) / float(maxi(_warm_ids.size(), 1)), "Подготовка моделей…")
			if _warm_i >= _warm_ids.size():
				_warm = Warm.BUILDINGS
				_warm_i = 0
		Warm.BUILDINGS:
			while _warm_i < WARM_BUILDINGS.size():
				var w: Array = WARM_BUILDINGS[_warm_i]
				Assets.build_building({
					"seed": 7 + _warm_i, "construction": w[0], "style": w[1], "footprint": Vector2(8.0, 8.0),
					"floors": 1, "floor_height": 3.0, "roof": w[2], "has_basement": true,
					"color": Color(0.8, 0.78, 0.72), "lod": 0,
				})
				_warm_i += 1
				if Time.get_ticks_usec() >= deadline:
					break
			_progress(0.15 + 0.05 * float(_warm_i) / float(WARM_BUILDINGS.size()), "Подготовка зданий…")
			if _warm_i >= WARM_BUILDINGS.size():
				_finish_warmup()


func _finish_warmup() -> void:
	WorldAssets.finish_warmup()
	_warm = Warm.DONE
	_far = FarSkyline.new()
	add_child(_far)
	_far_dirty = true


# ------------------------------------------------------------------ initial load
func _begin_initial() -> void:
	_initial_pending = false
	_initial.clear()
	var cc := CityLayout.world_to_chunk(_initial_center)
	var r := mini(chunk_radius, INITIAL_RADIUS_MAX)
	var lim := (float(r) + 0.5) * (float(r) + 0.5)
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var c := cc + Vector2i(dx, dz)
			if float(dx * dx + dz * dz) <= lim and CityLayout.is_valid_chunk(c):
				_initial[c] = true


func _check_initial() -> void:
	var done := 0
	for c: Vector2i in _initial:
		var ch: WorldChunk = _chunks.get(c)
		if (ch != null and ch.finished) or not _wanted.has(c):
			done += 1
	var total := _initial.size()
	_progress(0.2 + 0.8 * float(done) / float(maxi(total, 1)), "Генерация кварталов: %d из %d" % [done, total])
	if done < total or _initial_pending:
		return
	loading = false
	initial_loaded = true
	_stat["initial_msec"] = Time.get_ticks_msec() - int(_stat["start_msec"])
	Events.loading_progress.emit(1.0, "Город готов")
	initial_load_finished.emit()
	Events.world_ready.emit()


# ------------------------------------------------------------------ streaming
func _refresh_wanted() -> void:
	var cc := CityLayout.world_to_chunk(_focus_pos)
	if cc == _center and _radius_applied == chunk_radius:
		return
	_center = cc
	_radius_applied = chunk_radius
	_wanted.clear()
	var r := chunk_radius
	var lim := (float(r) + 0.5) * (float(r) + 0.5)
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var c := cc + Vector2i(dx, dz)
			if float(dx * dx + dz * dz) <= lim and CityLayout.is_valid_chunk(c):
				_wanted[c] = true
	var lim_out := (float(r) + 1.5) * (float(r) + 1.5)
	for c: Vector2i in _chunks.keys():
		var d := c - cc
		if float(d.x * d.x + d.y * d.y) > lim_out:
			_unload(c)
	_far_dirty = true


func _chunk_dist2(c: Vector2i, fp: Vector2) -> float:
	var cc := CityLayout.chunk_center(c)
	return Vector2(cc.x, cc.z).distance_squared_to(fp)


## Distance from `fp` (x, z) to the chunk's square (0 inside).
func _rect_dist(c: Vector2i, fp: Vector2) -> float:
	var r := CityLayout.chunk_rect(c)
	var dx := maxf(maxf(r.position.x - fp.x, fp.x - r.end.x), 0.0)
	var dz := maxf(maxf(r.position.y - fp.y, fp.y - r.end.y), 0.0)
	return sqrt(dx * dx + dz * dz)


func _poll_jobs() -> void:
	if _jobs.is_empty():
		return
	for c: Vector2i in _jobs.keys():
		var job: ChunkJob = _jobs[c]
		if job.task_id >= 0:
			if not WorkerThreadPool.is_task_completed(job.task_id):
				continue
			WorkerThreadPool.wait_for_task_completion(job.task_id)
		_jobs.erase(c)
		if job.plan == null or not _wanted.has(c) or _chunks.has(c):
			continue
		var ch := WorldChunk.new()
		ch.setup(job.plan, _consumed, _vehicles, menu_mode)
		ch.set_wet(_wet)
		_chunk_root.add_child(ch)
		_chunks[c] = ch
		_building.append(ch)


func _dispatch_jobs() -> void:
	if _jobs.size() >= _max_jobs or _building.size() >= MAX_PENDING_BUILDS:
		return
	var cand: Array[Vector2i] = []
	for c: Vector2i in _wanted:
		if not _chunks.has(c) and not _jobs.has(c):
			cand.append(c)
	if cand.is_empty():
		return
	var fp := Vector2(_focus_pos.x, _focus_pos.z)
	cand.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _chunk_dist2(a, fp) < _chunk_dist2(b, fp))
	for c in cand:
		if _jobs.size() >= _max_jobs or _building.size() + _jobs.size() >= MAX_PENDING_BUILDS + _max_jobs:
			break
		var job := ChunkJob.new(c, menu_mode)
		if _threaded:
			job.task_id = WorkerThreadPool.add_task(job.execute, false, "ChunkJob")
			_jobs[c] = job
		else:
			# headless (dummy renderer): its RID owners are not thread-safe → plan on the main
			# thread, one chunk per frame.
			job.execute()
			_jobs[c] = job
			break


func _build(deadline: int) -> void:
	if _building.is_empty():
		return
	if _building.size() > 1:
		var fp := Vector2(_focus_pos.x, _focus_pos.z)
		_building.sort_custom(func(a: WorldChunk, b: WorldChunk) -> bool: return _chunk_dist2(a.coord, fp) < _chunk_dist2(b.coord, fp))
	while not _building.is_empty():
		var ch := _building[0]
		if ch.build_step(deadline):
			_building.remove_at(0)
			_on_chunk_finished(ch)
		if Time.get_ticks_usec() >= deadline:
			break


func _on_chunk_finished(ch: WorldChunk) -> void:
	WorldIndex.loaded_chunks[ch.coord] = ch
	_stat["chunks_built"] = int(_stat["chunks_built"]) + 1
	_stat["plan_usec"] = int(_stat["plan_usec"]) + ch.plan.plan_usec
	_stat["assets_usec"] = int(_stat["assets_usec"]) + ch.plan.assets_usec
	_stat["build_usec"] = int(_stat["build_usec"]) + ch.build_usec
	_stat["max_build_usec"] = maxi(int(_stat["max_build_usec"]), ch.build_usec)
	_far_dirty = true
	_slow = SLOW_INTERVAL
	Events.chunk_loaded.emit(ch.coord)


func _unload(c: Vector2i) -> void:
	var ch: WorldChunk = _chunks.get(c)
	if ch == null:
		return
	_chunks.erase(c)
	_building.erase(ch)
	if ch.finished:
		if WorldIndex.loaded_chunks.get(c) == ch:
			WorldIndex.loaded_chunks.erase(c)
		Events.chunk_unloaded.emit(c)
	ch.begin_unload()
	_unloading.append(ch)
	_stat["unloaded"] = int(_stat["unloaded"]) + 1
	_far_dirty = true


func _teardown(deadline: int) -> void:
	while not _unloading.is_empty():
		var ch := _unloading[0]
		if not is_instance_valid(ch) or ch.teardown_step(deadline):
			_unloading.remove_at(0)
		else:
			break
		if Time.get_ticks_usec() >= deadline:
			break


# ------------------------------------------------------------------ periodic updates
func _slow_update(deadline: int) -> void:
	if _far != null and _far_dirty and not _far.is_busy():
		_far_dirty = false
		_far.request(_center, _chunks, _view_distance, _far_enabled)
	if menu_mode:
		return
	var fp := Vector2(_focus_pos.x, _focus_pos.z)
	var dl := maxi(deadline, Time.get_ticks_usec() + 1500)
	for c: Vector2i in _chunks:
		var ch: WorldChunk = _chunks[c]
		if ch.unloading or not ch.finished:
			continue
		if ch.interiors_on or _rect_dist(c, fp) <= INTERIOR_RADIUS + 10.0:
			if not ch.update_interiors(_focus_pos, INTERIOR_RADIUS, _interior_density, dl):
				break


## Real (physics) parked cars only near the focus and near live tornadoes (so they can be thrown);
## everything else stays a static proxy. Capped in total and per frame.
func _vehicle_update(deadline: int) -> void:
	if ParkedVehicles.vehicle_scene() == null:
		return
	var pts := PackedVector3Array([_focus_pos])
	var radii := PackedFloat32Array([REAL_VEHICLE_RADIUS])
	for t in _tornadoes:
		if is_instance_valid(t) and t.is_inside_tree():
			pts.append(t.global_position)
			radii.append(TORNADO_VEHICLE_RADIUS)
	var real := 0
	for c: Vector2i in _chunks:
		var ch: WorldChunk = _chunks[c]
		if ch.parked != null:
			real += ch.parked.get_real_count()
	var budget := mini(MAX_NEW_VEHICLES_PER_FRAME, MAX_REAL_VEHICLES - real)
	var dl := maxi(deadline, Time.get_ticks_usec() + 1200)
	for c: Vector2i in _chunks:
		var ch: WorldChunk = _chunks[c]
		if not ch.finished or ch.parked == null:
			continue
		if not ch.parked.real_mode and not _chunk_near(c, pts, radii):
			continue
		budget -= ch.parked.update_near(pts, radii, dl, maxi(budget, 0))


func _chunk_near(c: Vector2i, pts: PackedVector3Array, radii: PackedFloat32Array) -> bool:
	for k in pts.size():
		if _rect_dist(c, Vector2(pts[k].x, pts[k].z)) <= radii[k]:
			return true
	return false


# ------------------------------------------------------------------ settings / weather
func _read_quality() -> void:
	var r := maxi(int(Settings.q(&"chunk_radius")), 1)
	chunk_radius = mini(r, MENU_RADIUS_MAX) if menu_mode else r
	_prop_density = float(Settings.q(&"prop_density"))
	_foliage_density = float(Settings.q(&"foliage_density"))
	_view_distance = float(Settings.q(&"view_distance"))
	_far_enabled = bool(Settings.q(&"far_lod"))
	var detail := clampi(int(Settings.q(&"interior_detail")), 0, INTERIOR_DETAIL_SCALE.size() - 1)
	_interior_density = clampf(_prop_density * INTERIOR_DETAIL_SCALE[detail], 0.2, 1.0)


func _on_quality_changed(_preset: int) -> void:
	_read_quality()
	for c: Vector2i in _chunks:
		(_chunks[c] as WorldChunk).apply_quality(_prop_density, _foliage_density, _view_distance)
	_far_dirty = true


func _on_phase_changed(phase: int, _previous: int) -> void:
	var wet := menu_mode or phase != GameConst.DisasterPhase.CALM
	if wet == _wet:
		return
	_wet = wet
	for c: Vector2i in _chunks:
		(_chunks[c] as WorldChunk).set_wet(_wet)

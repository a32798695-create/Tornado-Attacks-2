extends Node3D
## Agent 2 world test. Streams the city around a camera at the player spawn, prints RUN_LOG lines
## (per-chunk generation timings, counts), exercises the Building / PropField / WorldIndex
## contracts, then flies the camera east to test streaming + unloading.
##   tools/validate.sh --run res://tools/tests/agent2_test.tscn 600
## Screenshot views (static camera, no contract checks): `-- --view=street` or `-- --view=aerial`.

var streamer: WorldStreamer
var cam: Camera3D
var _view := ""
var _frame := 0
var _loaded_frame := -1
var _chunk_logs := 0
var _loaded_events := 0
var _unloaded_events := 0
var _sparks := 0
var _moving := false
var _done := false


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--view="):
			_view = a.substr(7)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.32, 0.45, 0.62)
	sm.sky_horizon_color = Color(0.66, 0.7, 0.74)
	sky.sky_material = sm
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.8
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.fog_enabled = true
	e.fog_density = 0.0016
	e.fog_light_color = Color(0.68, 0.72, 0.76)
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.light_energy = 1.25
	add_child(sun)
	Settings.apply_directional_light(sun)
	cam = Camera3D.new()
	cam.fov = 70.0
	add_child(cam)
	var spawn := CityLayout.get_player_spawn()
	match _view:
		"aerial":
			cam.global_transform = _look(spawn + Vector3(-60.0, 75.0, 95.0), spawn + Vector3(150.0, 0.0, -90.0))
		_:
			cam.global_transform = _look(spawn + Vector3(-4.0, 3.2, 1.5), spawn + Vector3(40.0, 1.0, -14.0))
	cam.current = true
	Settings.apply_camera(cam)
	GameState.focus_node = cam
	Events.chunk_loaded.connect(_on_chunk_loaded)
	Events.chunk_unloaded.connect(func(_c: Vector2i) -> void: _unloaded_events += 1)
	Events.power_line_sparked.connect(func(_p: Vector3) -> void: _sparks += 1)
	Events.world_ready.connect(func() -> void: _log("Events.world_ready received"))
	var ps := load("res://world/world_streamer.tscn") as PackedScene
	streamer = ps.instantiate() as WorldStreamer
	add_child(streamer)
	streamer.set_focus(cam)
	streamer.initial_load_finished.connect(_on_initial_loaded)
	streamer.load_initial_area(cam.global_position)


func _look(from: Vector3, to: Vector3) -> Transform3D:
	return Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


func _log(text: String) -> void:
	print("RUN_LOG agent2 ", text)


func _on_chunk_loaded(c: Vector2i) -> void:
	_loaded_events += 1
	if _chunk_logs >= 24 or streamer == null:
		return
	var ch := streamer.get_chunk(c)
	if ch == null:
		return
	_chunk_logs += 1
	_log("chunk %s district=%d plan=%.1fms assets=%.1fms main=%.1fms buildings=%d props=%d cars=%d" % [
		c, ch.district, ch.plan.plan_usec / 1000.0, ch.plan.assets_usec / 1000.0, ch.build_usec / 1000.0,
		ch.get_building_count(), ch.prop_field.get_prop_count() if ch.prop_field != null else 0,
		ch.parked.get_count() if ch.parked != null else 0])


func _on_initial_loaded() -> void:
	_loaded_frame = _frame
	_log("initial load finished at frame %d" % _frame)
	_print_stats("after initial load")
	if _view.is_empty():
		_check_contracts.call_deferred()


func _process(_delta: float) -> void:
	_frame += 1
	if _moving:
		cam.global_position += Vector3(3.0, 0.0, 0.4)
		if (_frame - _loaded_frame) % 100 == 0:
			_print_stats("moving, cam x=%.0f" % cam.global_position.x)
	if not _done and _loaded_frame >= 0 and _view.is_empty() and _frame >= 585:
		_done = true
		_print_stats("final")
		_log("events: chunk_loaded=%d chunk_unloaded=%d power_line_sparked=%d WorldIndex.loaded_chunks=%d" % [
			_loaded_events, _unloaded_events, _sparks, WorldIndex.loaded_chunks.size()])


func _print_stats(tag: String) -> void:
	var s := streamer.get_stats()
	_log("%s: chunks=%d building=%d jobs=%d unloading=%d buildings=%d props=%d parked=%d real_cars=%d far=%d built_total=%d unloaded_total=%d" % [
		tag, s["chunks_loaded"], s["chunks_building"], s["jobs"], s["unloading"], s["buildings"], s["props"],
		s["parked"], s["real_vehicles"], s["far_instances"], s["chunks_built_total"], s["chunks_unloaded_total"]])
	_log("%s: avg plan=%.1fms avg assets=%.1fms avg main-thread build=%.1fms max chunk build=%.1fms max frame=%.2fms initial=%dms" % [
		tag, s["avg_plan_ms"], s["avg_assets_ms"], s["avg_build_ms"], s["max_build_ms"], s["max_frame_ms"], s["initial_load_ms"]])


func _check_contracts() -> void:
	var spawn := CityLayout.get_player_spawn()
	var near := WorldIndex.get_buildings_in_radius(spawn, 160.0)
	_log("buildings within 160 m of spawn: %d" % near.size())
	var victim: Building = null
	var other: Building = null
	var shown := 0
	for n in near:
		var b := n as Building
		if b == null:
			continue
		if shown < 3:
			shown += 1
			var kids: Array[String] = []
			for k in ["Foundation", "Walls", "Windows", "Roof", "Floors", "Interior", "Basement", "Shelters"]:
				if b.get_node_or_null(NodePath(k)) != null:
					kids.append(k)
			_log("building %s style=%s constr=%d floors=%d h=%.1f fp=%s windows=%d interior=%d shelters=%d nodes=%s aabb=%s" % [
				b.uid, b.style, b.construction, b.floors, b.height, b.footprint, b.get_window_world_transforms().size(),
				b.get_interior_props().size(), b.get_shelters().size(), ",".join(kids), b.get_world_aabb().size])
		if victim == null and b.get_node_or_null(^"Basement") != null:
			victim = b
		elif other == null and not b.get_interior_props().is_empty():
			other = b
	# ---- damage stages, basement survival, persistence
	if victim != null:
		var seen: Array[int] = []
		victim.stage_changed.connect(func(_o: int, s: int) -> void: seen.append(s))
		var hatch_text := ""
		for h in get_tree().get_nodes_in_group(&"interactable"):
			if h is BasementHatch and (h as BasementHatch).building == victim and (h as BasementHatch).going_down:
				hatch_text = (h as BasementHatch).get_interaction_text(null)
		var down := victim.global_transform * Vector3(0.0, -2.0, 0.0)
		var prot_before := WorldIndex.get_protection_at(down)
		for s in [1, 2, 3, 4]:
			victim.set_damage_stage(s)
		await get_tree().process_frame
		await get_tree().process_frame
		var st := WorldIndex.get_building_state(victim.uid)
		_log("damage %s: signals=%s walls=%s roof=%s basement=%s rubble=%s windows=%d state=%s basement protection %.2f -> %.2f hatch='%s'" % [
			victim.uid, seen, victim.get_node_or_null(^"Walls") != null, victim.get_node_or_null(^"Roof") != null,
			victim.get_node_or_null(^"Basement") != null, victim.get_node_or_null(^"Rubble") != null,
			victim.get_window_world_transforms().size(), st, prot_before, WorldIndex.get_protection_at(down), hatch_text])
	else:
		_log("no building with basement near spawn")
	if other != null:
		var before := other.get_interior_props().size()
		var taken := other.take_interior_props().size()
		_log("take_interior_props %s: before=%d taken=%d after=%d interior_built=%s" % [
			other.uid, before, taken, other.get_interior_props().size(), other.is_interior_built()])
	var shelter := WorldIndex.find_nearest_shelter(spawn, 200.0, 0.3)
	_log("nearest shelter: %s" % ("none" if shelter == null else "protection %.2f basement=%s at %s" % [shelter.get_protection(), shelter.is_basement, shelter.global_position.round()]))
	# ---- prop fields
	var props := WorldIndex.get_props_in_radius(spawn, 60.0)
	var counts := {}
	for h in WorldIndex.get_props_in_radius(spawn, 200.0):
		counts[h["id"]] = int(counts.get(h["id"], 0)) + 1
	var keys := counts.keys()
	keys.sort_custom(func(a: StringName, b: StringName) -> bool: return int(counts[a]) > int(counts[b]))
	var top: Array[String] = []
	for k: StringName in keys.slice(0, 16):
		top.append("%s:%d" % [k, counts[k]])
	_log("props within 200 m: %d kinds, top: %s" % [keys.size(), " ".join(top)])
	if not props.is_empty():
		var h: Dictionary = props[0]
		var f := h["field"] as PropField
		var d1 := f.detach(int(h["index"]))
		var d2 := f.detach(int(h["index"]))
		_log("PropField detach %s: first=%s second_empty=%s count60 %d -> %d bounds=%s" % [
			h["id"], d1.keys(), d2.is_empty(), props.size(), WorldIndex.get_props_in_radius(spawn, 60.0).size(), f.get_bounds_world().size.round()])
	var poles := WorldIndex.get_props_in_radius(spawn, 300.0, &"power_pole")
	var spans := 0
	for c: Vector2i in WorldIndex.loaded_chunks:
		var ch := WorldIndex.get_chunk(c) as WorldChunk
		if ch != null and ch.power_lines != null:
			spans += ch.power_lines.get_span_count()
	_log("power poles within 300 m: %d, wire spans loaded: %d" % [poles.size(), spans])
	# ---- interiors / basements / shelters registered around the spawn
	var interiors := 0
	var basements := 0
	var total := 0
	for n in get_tree().get_nodes_in_group(&"building"):
		var b := n as Building
		if b == null:
			continue
		total += 1
		if b.is_interior_built():
			interiors += 1
		if b.get_node_or_null(^"Basement") != null:
			basements += 1
	var shelters := WorldIndex.get_shelters_in_radius(spawn, 2000.0)
	var basement_shelters := 0
	for s in shelters:
		if s.is_basement:
			basement_shelters += 1
	_log("buildings in tree=%d interiors built (<=80 m)=%d with basement=%d ShelterZones registered=%d (basement %d)" % [
		total, interiors, basements, shelters.size(), basement_shelters])
	_district_sweep()
	await _promoter_check(spawn)
	_moving = true


## Live check with Agent 4's PropPromoter (loaded at runtime): storm-force ambient wind must turn
## dormant PropField props into physics bodies through query_radius() + detach().
func _promoter_check(spawn: Vector3) -> void:
	if not ResourceLoader.exists("res://destruction/prop_promoter.gd") or not ResourceLoader.exists("res://tornado/tornado.gd"):
		_log("PropPromoter not present - skipped")
		return
	var promoter: RefCounted = (load("res://destruction/prop_promoter.gd") as GDScript).new()
	var no_tornadoes := Array([], TYPE_OBJECT, &"Node3D", load("res://tornado/tornado.gd"))
	var before := 0
	for f in WorldIndex.get_prop_fields_in_radius(spawn, 120.0):
		before += (f as PropField).get_active_count()
	Wind.set_ambient(Vector3(1.0, 0.0, 0.3), 42.0, 8.0, 0.0)
	for k in 40:
		promoter.call(&"tick", 0.1, no_tornadoes, spawn)
		await get_tree().process_frame
	var after := 0
	for f in WorldIndex.get_prop_fields_in_radius(spawn, 120.0):
		after += (f as PropField).get_active_count()
	Wind.set_ambient(Vector3(0.8, 0.0, -0.6), 2.5, 1.0, 0.0)
	_log("PropPromoter with 42 m/s ambient wind: stats=%s dormant props within 120 m %d -> %d" % [promoter.get(&"stats"), before, after])


## Plans one chunk of every district on the main thread (catches errors in every code path) and
## runs BuildingPlanner over the whole map.
func _district_sweep() -> void:
	var found := {}
	var t0 := Time.get_ticks_usec()
	var nb := 0
	for x in GameConst.WORLD_CHUNKS:
		for z in GameConst.WORLD_CHUNKS:
			var c := Vector2i(x, z)
			var d := CityLayout.get_district(c)
			if not found.has(d) and not WorldIndex.loaded_chunks.has(c):
				found[d] = c
			nb += (BuildingPlanner.plan(c)["buildings"] as Array).size()
	_log("BuildingPlanner over all %d chunks: %d buildings in %.0f ms" % [
		GameConst.WORLD_CHUNKS * GameConst.WORLD_CHUNKS, nb, (Time.get_ticks_usec() - t0) / 1000.0])
	for d: int in found:
		var c: Vector2i = found[d]
		var p := ChunkPlanner.plan_chunk(c, false)
		var ids := {}
		for id in p.prop_ids:
			ids[id] = true
		_log("district %d %s chunk %s: buildings=%d props=%d (%d kinds) cars=%d colliders=%d wire spans=%d plan=%.1fms assets=%.1fms" % [
			d, GameConst.DISTRICT_NAMES[d], c, p.buildings.size(), p.get_prop_count(), ids.size(), p.vehicles.size(),
			p.colliders.size(), p.power_spans.size(), p.plan_usec / 1000.0, p.assets_usec / 1000.0])

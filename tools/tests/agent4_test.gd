extends Node3D
## Agent 4 integration test: an EF5 vortex crosses a small town built from test-only helpers
## (Building contract, PropField-like field, duck-typed vehicles, a player stand-in).
## Also checks TornadoDirector (phase-driven spawn, catch-up spawn, menu mode) and the damage swath.
##   tools/validate.sh --run res://tools/tests/agent4_test.tscn 900
##   tools/screenshot.sh res://tools/tests/agent4_test.tscn /tmp/agent4_x.png 400 mobile 1280x720

const TestBuilding := preload("res://tools/tests/agent4_test_building.gd")
const TestField := preload("res://tools/tests/agent4_test_prop_field.gd")
const TestVehicle := preload("res://tools/tests/agent4_test_vehicle.gd")
const TestObserver := preload("res://tools/tests/agent4_test_observer.gd")
const TORNADO_SCENE := preload("res://tornado/tornado.tscn")
const DIRECTOR_SCENE := preload("res://tornado/tornado_director.tscn")
const DESTRUCTION_SCENE := preload("res://destruction/destruction_manager.tscn")
const PathAI := preload("res://tornado/tornado_path_ai.gd")

const TEST_VMAX := 105.0
const TEST_CORE := 45.0
const TEST_SPEED := 18.0
const TRACK_Z := -20.0
const START_X := -300.0
const COLUMNS: Array[float] = [-100.0, -64.0, -28.0, 28.0, 64.0, 100.0]
const ROWS: Array[float] = [-90.0, -50.0, 30.0, 70.0]
const OBSERVER_POS := Vector3(150.0, 0.0, 105.0)
const REPORT_FRAMES: Array[int] = [150, 300, 450, 600, 750, 880]
const SWATH_FRAME := 760
const ROPE_OUT_FRAME := 700

var _frame := 0
var _tornado: Tornado
var _director: TornadoDirector
var _catchup_director: TornadoDirector
var _menu_director: TornadoDirector
var _dm: DestructionManager
var _observer: CharacterBody3D
var _field: Node3D
var _buildings: Array[Node3D] = []
var _vehicles: Array[RigidBody3D] = []
var _events := {}
var _orbit := {}
var _max_orbit_deg := 0.0
var _max_climb := 0.0
var _max_probe_wind := 0.0
var _asym_right := 0.0
var _asym_left := 0.0
var _swath_building: Node3D
var _swath_field: Node3D
var _director_spawn_dist := -1.0


func _ready() -> void:
	Engine.max_fps = 60
	Engine.time_scale = 2.0
	_build_environment()
	_build_town()
	_observer = TestObserver.new()
	_observer.name = "Observer"
	_observer.position = OBSERVER_POS
	add_child(_observer)
	GameState.player = _observer
	GameState.focus_node = _observer
	var cam := Camera3D.new()
	cam.name = "Camera"
	cam.far = 4000.0
	add_child(cam)
	cam.global_position = Vector3(175.0, 55.0, 205.0)
	cam.look_at(Vector3(-25.0, 18.0, -25.0))
	cam.current = true
	GameState.active_camera = cam
	Wind.set_ambient(Vector3(1.0, 0.0, -0.3), 13.0, 6.0)
	for sig: String in ["building_damaged", "building_destroyed", "window_shattered", "debris_impact", "prop_detached", "tree_uprooted", "pole_snapped", "power_line_sparked", "camera_shake", "tornado_spawned", "tornado_touchdown", "tornado_path_changed", "tornado_size_changed", "tornado_dissipated", "debris_spawned", "vehicle_wrecked"]:
		_events[sig] = 0
		Events.connect(sig, _count_event.bind(sig).unbind(Events.get_signal_list().filter(func(s: Dictionary) -> bool: return s["name"] == sig)[0]["args"].size()))
	_dm = DESTRUCTION_SCENE.instantiate() as DestructionManager
	add_child(_dm)
	_director = DIRECTOR_SCENE.instantiate() as TornadoDirector
	add_child(_director)
	Disaster.start_session()
	_tornado = TORNADO_SCENE.instantiate() as Tornado
	_tornado.name = "TestTornado"
	_tornado.path_enabled = false
	add_child(_tornado)
	_tornado.setup(Vector3(START_X, 0.0, TRACK_Z), Vector3(400.0, 0.0, TRACK_Z), 4242)
	_tornado.set_profile(TEST_VMAX, TEST_CORE)
	_tornado.set_manual_motion(Vector3(TEST_SPEED, 0.0, 0.0))
	_tornado.begin_formation(0.5)
	_simulate_path_ai()
	_simulate_growth()
	print("RUN_LOG setup buildings=%d props=%d vehicles=%d budget=%d preset=%d" % [_buildings.size(), _field.call(&"get_prop_count"), _vehicles.size(), Pools.get_budget(), Settings.preset])


func _count_event(sig: String) -> void:
	_events[sig] = int(_events[sig]) + 1


func _physics_process(_delta: float) -> void:
	_frame += 1
	match _frame:
		3:
			Disaster.force_phase(GameConst.DisasterPhase.TORNADO_ACTIVE)
		6:
			var t := _director.get_active_tornado()
			_director_spawn_dist = t.global_position.distance_to(OBSERVER_POS) if t != null else -1.0
			print("RUN_LOG director phase_spawn tornado=%s dist_to_player=%.0f stage=%d ef=%d intensity=%.2f" % [t != null, _director_spawn_dist, t.stage if t != null else -1, t.get_ef_rating() if t != null else -1, t.get_intensity() if t != null else 0.0])
			_catchup_director = DIRECTOR_SCENE.instantiate() as TornadoDirector
			add_child(_catchup_director)
			_menu_director = DIRECTOR_SCENE.instantiate() as TornadoDirector
			_menu_director.menu_mode = true
			add_child(_menu_director)
		12:
			var ct := _catchup_director.tornado
			var mt := _menu_director.tornado
			var mt_registered := mt != null and Wind.get_sources().has(mt)
			print("RUN_LOG director catch_up spawned=%s stage=%s | menu spawned=%s visual_only=%s wind_source=%s dist_cam=%.0f influence=%.0f" % [ct != null, ct.stage if ct != null else -1, mt != null, mt.visual_only if mt != null else false, mt_registered, mt.global_position.distance_to(GameState.active_camera.global_position) if mt != null else -1.0, mt.get_influence_radius() if mt != null else -1.0])
			_catchup_director.queue_free()
			_menu_director.queue_free()
		ROPE_OUT_FRAME:
			_tornado.begin_dissipation(4.0)
		SWATH_FRAME:
			_spawn_swath_probe()
		SWATH_FRAME + 30:
			_report_swath()
	if _frame % 5 == 0:
		_track_debris()
	if _frame % 30 == 0:
		_probe_wind()
	if REPORT_FRAMES.has(_frame):
		_report()


func _probe_wind() -> void:
	if _tornado == null or not _tornado.is_damaging():
		return
	var c := _tornado.global_position
	var rc := _tornado.get_core_radius()
	for k in 8:
		var a := TAU * float(k) / 8.0
		var w := Wind.get_wind(c + Vector3(cos(a) * rc, 10.0, sin(a) * rc)).length()
		_max_probe_wind = maxf(_max_probe_wind, w)
	# right side of the track (+Z for motion along +X) vs. left side
	_asym_right = maxf(_asym_right, Wind.get_wind(c + Vector3(0.0, 10.0, rc)).length())
	_asym_left = maxf(_asym_left, Wind.get_wind(c + Vector3(0.0, 10.0, -rc)).length())


func _track_debris() -> void:
	if _tornado == null or not _tornado.is_damaging():
		return
	var c := _tornado.global_position
	var reach := _tornado.get_core_radius() * 2.5
	for b in Pools.get_active_bodies():
		if b.freeze:
			continue
		var key := b.get_instance_id()
		var d := Vector2(b.global_position.x - c.x, b.global_position.z - c.z)
		var az := atan2(d.y, d.x)
		if not _orbit.has(key):
			if d.length() < reach and _orbit.size() < 64:
				_orbit[key] = [az, 0.0, b.global_position.y]
			continue
		var o: Array = _orbit[key]
		o[1] = float(o[1]) + wrapf(az - float(o[0]), -PI, PI)
		o[0] = az
		_max_orbit_deg = maxf(_max_orbit_deg, absf(rad_to_deg(float(o[1]))))
		_max_climb = maxf(_max_climb, b.global_position.y - float(o[2]))


func _report() -> void:
	var stages := [0, 0, 0, 0, 0]
	for b in _buildings:
		stages[int(b.get(&"damage_stage"))] += 1
	var ps := Pools.get_stats()
	var ds := _dm.get_stats()
	var bs: Dictionary = ds["buildings"]
	var pr: Dictionary = ds["props"]
	var ej: Dictionary = ds["ejector"]
	var vh: Dictionary = ds["vehicles"]
	var wrecked := 0
	for v in _vehicles:
		if v.call(&"is_wrecked"):
			wrecked += 1
	var vis := _tornado.visual
	if vis != null:
		var vs: Script = vis.get_script()
		print("RUN_LOG f=%d visual=%s visible=%s core=%s intensity=%s formation=%s layers=%s ground_debris=%s" % [_frame, vs.resource_path.get_file() if vs != null else vis.get_class(), vis.visible, vis.get(&"core_radius"), vis.get(&"intensity"), vis.get(&"formation"), vis.get(&"layers"), vis.get(&"ground_debris")])
	print("RUN_LOG f=%d tornado_x=%.0f stages_now[intact,win,roof,walls,razed]=%s stage_events=%s windows=%d destroyed=%d bld_debris=%d furniture=%d" % [_frame, _tornado.global_position.x, stages, bs["stage_counts"], bs["windows"], bs["destroyed"], bs["debris"], bs["furniture"]])
	print("RUN_LOG f=%d pools active=%d/%d spawned_debris=%d spawned_props=%d recycled=%d rejected=%d settled=%d frozen=%d remnants=%d ballistic=%d impacts=%d hits=%d max_h=%.0f max_v=%.0f" % [_frame, ps["active"], ps["budget"], ps["spawned_debris"], ps["spawned_props"], ps["recycled"], ps["rejected"], ps["settled"], ps["frozen"], ps["remnants_visible"], ps["ballistic"], ps["impacts"], ps["hits"], ps["max_height"], ps["max_speed"]])
	print("RUN_LOG f=%d destruction ticks=%d ms_avg=%.3f ms_max=%.3f bld_evals=%d max_bld_wind=%.1f props promoted=%d ambient=%d uprooted=%d snapped_trees=%d bent=%d snapped_poles=%d sparks=%d detached=%d" % [_frame, ds["ticks"], ds["tick_ms_avg"], ds["tick_ms_max"], bs["evaluations"], bs["max_wind"], pr["promoted"], pr["ambient_promoted"], pr["uprooted"], pr["snapped_trees"], pr["bent"], pr["snapped_poles"], pr["sparks"], _field.call(&"get_detached_count")])
	print("RUN_LOG f=%d ejected=%d road_targets=%d max_range=%.0f vehicles wrecked=%d(woken %d) scour=%d probe_max_wind=%.1f right=%.1f left=%.1f orbit_max_deg=%.0f climb_max=%.1f player_hits=%d" % [_frame, ej["ejected"], ej["road_targets"], ej["max_range"], wrecked, vh["woken"], ds["scour_marks"], _max_probe_wind, _asym_right, _asym_left, _max_orbit_deg, _max_climb, _observer.get(&"hits")])
	print("RUN_LOG f=%d events=%s" % [_frame, _events])
	if _frame == REPORT_FRAMES[REPORT_FRAMES.size() - 1]:
		var dt := _director.get_active_tornado()
		print("RUN_LOG director final tornado=%s pos=%s heading=%s speed=%.1f core=%.0f vmax_eff=%.1f ef=%d path_changes=%d size_changes=%d" % [dt != null, dt.global_position if dt != null else Vector3.ZERO, dt.get_heading() if dt != null else Vector3.ZERO, dt.get_velocity().length() if dt != null else 0.0, dt.get_core_radius() if dt != null else 0.0, dt.get_effective_vmax() if dt != null else 0.0, dt.get_ef_rating() if dt != null else -1, dt.path.sudden_change_count if dt != null else -1, dt.size_change_count if dt != null else -1])
		for prof in [[Tornado.VMAX_TOUCHDOWN, Tornado.CORE_TOUCHDOWN], [112.0, 100.0], [Tornado.VMAX_PEAK, Tornado.CORE_WEDGE]]:
			var vm: float = prof[0]
			var rc: float = prof[1]
			var infl := Tornado.influence_for_core(rc)
			var kd := 0.0
			var car := 0.0
			for i in 200:
				var r := rc + float(i) * 5.0
				var taper := 1.0
				if r > infl * 0.55:
					var q := clampf((r - infl * 0.55) / (infl * 0.45), 0.0, 1.0)
					taper = 1.0 - q * q * (3.0 - 2.0 * q)
				var v := (Tornado.profile_ground_speed(r, vm, rc) + 18.0 * Tornado.TRANSLATION_COUPLING) * taper
				if v >= GameConst.KNOCKDOWN_WIND_SPEED:
					kd = r
				if v >= 45.0:
					car = r
			print("RUN_LOG profile Vmax=%.0f Rc=%.0f influence=%.0f: knockdown(>30 m/s) out to %.0f m, cars pushed(>45 m/s) out to %.0f m (right side, 18 m/s motion)" % [vm, rc, infl, kd, car])


# ------------------------------------------------------------------ pure model simulations
## Full-session ground track (spawn → 300 s active) against a stationary player at the real
## player spawn: speed limits, sudden changes, stalls/loops, world bounds, closest approach.
func _simulate_path_ai() -> void:
	var rng := RandomNumberGenerator.new()
	var player := CityLayout.get_player_spawn()
	var lim := GameConst.WORLD_HALF_EXTENT
	var totals := [0, 0, 0]
	var worst_edge := INF
	var max_speed := 0.0
	var max_dev := 0.0
	var closest := INF
	var spawn_min := INF
	var spawn_max := 0.0
	var edge_turns := 0
	for run in 6:
		rng.seed = 1000 + run
		var pos := TornadoDirector.pick_spawn_position(player, Vector3(0.8, 0.0, -0.6), rng)
		var d0 := pos.distance_to(player)
		spawn_min = minf(spawn_min, d0)
		spawn_max = maxf(spawn_max, d0)
		var ai := PathAI.new()
		ai.setup(rng.randi(), pos, player)
		var motion0 := ai.storm_motion
		var turned := false
		var t := 0.0
		while t < 312.0:
			var vel := ai.step(0.1, pos, player, 0.6 if t < 12.0 else 1.0)
			pos = PathAI.clamp_to_world(pos + vel * 0.1)
			max_speed = maxf(max_speed, vel.length())
			if ai.mode != PathAI.Mode.LOOP:
				max_dev = maxf(max_dev, rad_to_deg(absf(ai.storm_motion.signed_angle_to(ai.heading, Vector3.UP))))
			turned = turned or absf(motion0.signed_angle_to(ai.storm_motion, Vector3.UP)) > 0.01
			worst_edge = minf(worst_edge, minf(lim - absf(pos.x), lim - absf(pos.z)))
			closest = minf(closest, Vector2(pos.x - player.x, pos.z - player.z).length())
			t += 0.1
		totals[0] += ai.sudden_change_count
		totals[1] += ai.stall_count
		totals[2] += ai.loop_count
		if turned:
			edge_turns += 1
	print("RUN_LOG path_ai 6x312s spawn_dist=%.0f..%.0f sudden_changes=%d stalls=%d loops=%d max_speed=%.1f max_heading_vs_storm_motion(no loop)=%.0fdeg storm_turned_at_edge=%d/6 min_edge_dist=%.0f closest_to_static_player=%.0f" % [spawn_min, spawn_max, totals[0], totals[1], totals[2], max_speed, max_dev, edge_turns, worst_edge, closest])


## Growth and width events of an unregistered (off-field) tornado over 300 s of active life.
func _simulate_growth() -> void:
	var t := TORNADO_SCENE.instantiate() as Tornado
	t.stage = Tornado.LifeStage.ACTIVE
	var cmin := INF
	var cmax := 0.0
	var v_end := 0.0
	var c_at := [0.0, 0.0, 0.0]
	for i in 3000:
		t.age += 0.1
		t._advance_profile(0.1)
		cmin = minf(cmin, t.core_radius)
		cmax = maxf(cmax, t.core_radius)
		if i == 0:
			c_at[0] = t.core_radius
		elif i == 1500:
			c_at[1] = t.core_radius
		v_end = t.vmax
	c_at[2] = t.core_radius
	print("RUN_LOG growth 300s: core start=%.0f mid=%.0f end=%.0f range=%.0f..%.0f vmax_end=%.0f size_changes=%d" % [c_at[0], c_at[1], c_at[2], cmin, cmax, v_end, t.size_change_count])
	t.free()


# ------------------------------------------------------------------ damage swath (unloaded chunk)
func _spawn_swath_probe() -> void:
	var pos := Vector3(-260.0, 0.0, TRACK_Z + 25.0)
	_swath_building = _add_building(pos, GameConst.Construction.BRICK, 2, Vector2(12.0, 10.0), "swath_probe")
	_swath_field = TestField.new()
	_swath_field.name = "SwathField"
	_swath_field.call(&"add_prop", &"tree_deciduous", Transform3D(Basis(), pos + Vector3(14.0, 0.0, 8.0)))
	_swath_field.call(&"add_prop", &"street_lamp", Transform3D(Basis(), pos + Vector3(-12.0, 0.0, -10.0)))
	_swath_field.call(&"add_prop", &"trash_can", Transform3D(Basis(), pos + Vector3(4.0, 0.0, -14.0)))
	add_child(_swath_field)
	Events.chunk_loaded.emit(CityLayout.world_to_chunk(pos))


func _report_swath() -> void:
	var ss: Dictionary = _dm.get_stats()["swath"]
	print("RUN_LOG swath samples=%d chunks=%d buildings=%d props=%d probe_stage=%d probe_field_detached=%d/3 est_wind=%.1f" % [ss["samples"], ss["chunks"], ss["buildings"], ss["props"], int(_swath_building.get(&"damage_stage")), _swath_field.call(&"get_detached_count"), _dm.swath.estimate(_swath_building.global_position)])


# ------------------------------------------------------------------ world
func _build_environment() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	var sky := ProceduralSkyMaterial.new()
	sky.sky_top_color = Color(0.22, 0.24, 0.27)
	sky.sky_horizon_color = Color(0.45, 0.47, 0.48)
	sky.ground_horizon_color = Color(0.35, 0.36, 0.36)
	e.sky.sky_material = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.fog_enabled = true
	e.fog_light_color = Color(0.4, 0.42, 0.44)
	e.fog_density = 0.0006
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 30.0, 0.0)
	sun.light_energy = 0.8
	add_child(sun)
	Settings.apply_directional_light(sun)
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	ground.collision_layer = GameConst.LAYER_WORLD
	ground.collision_mask = 0
	var gcs := CollisionShape3D.new()
	gcs.shape = WorldBoundaryShape3D.new()
	ground.add_child(gcs)
	var gm := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(3000.0, 3000.0)
	gm.mesh = plane
	gm.material_override = Assets.get_material(&"grass")
	ground.add_child(gm)
	for road in [[Vector3(0.0, 0.02, 0.0), Vector2(1200.0, GameConst.ROAD_WIDTH)], [Vector3(0.0, 0.02, 0.0), Vector2(GameConst.ROAD_WIDTH, 1200.0)], [Vector3(0.0, 0.02, -128.0), Vector2(1200.0, GameConst.ROAD_WIDTH)], [Vector3(0.0, 0.02, 128.0), Vector2(1200.0, GameConst.ROAD_WIDTH)], [Vector3(128.0, 0.02, 0.0), Vector2(GameConst.ROAD_WIDTH, 1200.0)], [Vector3(-128.0, 0.02, 0.0), Vector2(GameConst.ROAD_WIDTH, 1200.0)]]:
		var rm := MeshInstance3D.new()
		var rp := PlaneMesh.new()
		rp.size = road[1]
		rm.mesh = rp
		rm.position = road[0]
		rm.material_override = Assets.get_material(&"asphalt")
		ground.add_child(rm)
	add_child(ground)


func _add_building(pos: Vector3, construction: int, floors: int, fp: Vector2, uid: String) -> Node3D:
	var styles := {GameConst.Construction.WOOD_FRAME: &"house", GameConst.Construction.BRICK: &"shop", GameConst.Construction.STEEL_CONCRETE: &"office_tower", GameConst.Construction.METAL_SHED: &"warehouse"}
	var spec := {"seed": hash(uid), "construction": construction, "style": styles[construction], "footprint": fp, "floors": floors, "floor_height": 3.0, "roof": &"gable", "has_basement": construction == GameConst.Construction.WOOD_FRAME, "color": Color(0.75, 0.78, 0.9)}
	var b := TestBuilding.new()
	b.name = "B_%s" % uid
	b.call(&"configure", spec, uid)
	b.position = pos
	add_child(b)
	return b


func _build_town() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var kinds := [
		[GameConst.Construction.WOOD_FRAME, 2, Vector2(12.0, 10.0)],
		[GameConst.Construction.BRICK, 3, Vector2(14.0, 12.0)],
		[GameConst.Construction.STEEL_CONCRETE, 5, Vector2(18.0, 14.0)],
		[GameConst.Construction.METAL_SHED, 1, Vector2(16.0, 12.0)],
	]
	var n := 0
	for zi in ROWS.size():
		for xi in COLUMNS.size():
			var k: Array = kinds[(xi + zi * 2) % kinds.size()]
			_buildings.append(_add_building(Vector3(COLUMNS[xi], 0.0, ROWS[zi]), int(k[0]), int(k[1]), k[2], "a4_%d" % n))
			n += 1
	_field = TestField.new()
	_field.name = "PropField"
	var loose: Array[StringName] = [&"cardboard_box", &"traffic_cone", &"trash_can", &"shopping_cart", &"lawn_chair", &"newspaper_box", &"barrel", &"tire", &"pallet", &"dumpster", &"bench", &"mailbox", &"picnic_table"]
	for i in 17:
		var x := -120.0 + float(i) * 15.0
		_field.call(&"add_prop", &"tree_deciduous" if i % 2 == 0 else &"tree_pine", Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(x, 0.0, 50.0)))
		_field.call(&"add_prop", &"street_lamp", Transform3D(Basis(), Vector3(x, 0.0, -9.0)))
	for i in 9:
		var x := -110.0 + float(i) * 27.0
		_field.call(&"add_prop", &"power_pole", Transform3D(Basis(), Vector3(x, 0.0, 9.0)))
		_field.call(&"add_prop", &"stop_sign" if i % 2 == 0 else &"road_sign", Transform3D(Basis(), Vector3(x + 6.0, 0.0, -35.0)))
	for i in 90:
		var id: StringName = loose[rng.randi() % loose.size()]
		_field.call(&"add_prop", id, Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(rng.randf_range(-125.0, 125.0), 0.0, rng.randf_range(-115.0, 115.0))))
	for i in 18:
		var id: StringName = [&"cardboard_box", &"traffic_cone", &"lawn_chair", &"shopping_cart"][i % 4]
		_field.call(&"add_prop", id, Transform3D(Basis(Vector3.UP, rng.randf() * TAU), OBSERVER_POS + Vector3(rng.randf_range(-25.0, 25.0), 0.0, rng.randf_range(-25.0, 25.0))))
	add_child(_field)
	var colors := [Color(0.7, 0.1, 0.1), Color(0.15, 0.3, 0.6), Color(0.85, 0.85, 0.8), Color(0.1, 0.1, 0.12)]
	var types: Array[StringName] = [&"sedan", &"suv", &"pickup", &"hatchback"]
	for i in 4:
		var v := TestVehicle.new()
		v.name = "Vehicle%d" % i
		v.set(&"vehicle_type", types[i])
		v.set(&"paint_color", colors[i])
		v.position = Vector3(-90.0 + float(i) * 55.0, 0.36, -4.0 if i % 2 == 0 else 4.0)
		v.rotation.y = PI * 0.5
		add_child(v)
		_vehicles.append(v)

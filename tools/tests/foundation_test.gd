extends Node3D
## Smoke test of the Lead's foundation contracts (run headless or via tools/screenshot.sh).

func _ready() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	add_child(sun)
	Settings.apply_directional_light(sun)
	var ground := StaticBody3D.new()
	var gcs := CollisionShape3D.new()
	gcs.shape = WorldBoundaryShape3D.new()
	ground.add_child(gcs)
	var gm := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(200, 200)
	gm.mesh = plane
	gm.material_override = Assets.get_material(&"grass")
	ground.add_child(gm)
	add_child(ground)
	# building via contract
	var spec := {"seed": 1, "construction": GameConst.Construction.WOOD_FRAME, "style": &"house", "footprint": Vector2(10, 8), "floors": 2, "floor_height": 3.0, "roof": &"gable", "has_basement": true, "color": Color(0.7, 0.75, 0.9)}
	var parts := Assets.build_building(spec)
	for key in ["walls", "windows", "roof", "floors", "foundation"]:
		var mi := MeshInstance3D.new()
		mi.mesh = parts[key]
		add_child(mi)
	print("RUN_LOG building windows=%d rooms=%d colliders=%d" % [parts["window_transforms"].size(), parts["interior_slots"].size(), parts["wall_colliders"].size()])
	# props
	var x := -12.0
	for id in [&"trash_can", &"bench", &"dumpster", &"street_lamp", &"cardboard_box"]:
		var mi := MeshInstance3D.new()
		mi.mesh = Assets.get_mesh(id)
		mi.position = Vector3(x, 0, 8)
		add_child(mi)
		x += 4.0
	# layout
	var c := CityLayout.world_to_chunk(CityLayout.get_player_spawn())
	print("RUN_LOG spawn chunk=%s district=%s edges=%s" % [c, GameConst.DISTRICT_NAMES[CityLayout.get_district(c)], CityLayout.chunk_road_edges(c)])
	var counts := {}
	for cx in GameConst.WORLD_CHUNKS:
		for cz in GameConst.WORLD_CHUNKS:
			var d := CityLayout.get_district(Vector2i(cx, cz))
			counts[GameConst.DISTRICT_NAMES[d]] = counts.get(GameConst.DISTRICT_NAMES[d], 0) + 1
	print("RUN_LOG districts=%s sirens=%d" % [counts, CityLayout.get_siren_positions().size()])
	# wind + pools
	Wind.set_ambient(Vector3(1, 0, 0), 25.0, 8.0)
	for i in 10:
		Pools.spawn_prop(&"cardboard_box", Transform3D(Basis(), Vector3(i - 5.0, 1.0, 14.0)))
	print("RUN_LOG pools active=%d budget=%d" % [Pools.get_active_count(), Pools.get_budget()])
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(14, 9, 22)
	cam.look_at(Vector3(0, 2, 0))
	GameState.focus_node = cam

var _t := 0.0
func _physics_process(delta: float) -> void:
	_t += delta
	if absf(_t - 2.0) < delta * 0.5:
		var b := Pools.get_active_bodies()
		print("RUN_LOG after 2s first box pos=%s wind=%s" % [b[0].global_position if not b.is_empty() else Vector3.ZERO, Wind.get_wind(Vector3.ZERO)])

extends Node3D
## Agent 8 integration test: re-synthesises the whole sound bank on worker threads and prints
## per-sound generation time and size (RUN_LOG), plays a sequence through every Audio entry point,
## fires every VFX event in front of the camera, runs a fake moving tornado (debris swirl, roar,
## Doppler-free follower), shows the PerfMonitor overlay with adaptive resolution enabled and checks
## PhysicsLOD.retire_far_bodies() on pooled debris.
##   tools/validate.sh --run res://tools/tests/agent8_test.tscn 600
##   tools/screenshot.sh res://tools/tests/agent8_test.tscn /tmp/agent8_x.png 150 mobile 1280x720

const SOUND_DIRECTOR := "res://audio/sound_director.tscn"
const VFX_DIRECTOR := "res://vfx/vfx_director.tscn"
const PERF_MONITOR := "res://optimization/perf_monitor.tscn"
const SOUND_SEQUENCE: Array[StringName] = [
	&"ui_click", &"glass_shatter", &"metal_impact", &"wood_crack", &"concrete_impact", &"thunder_far",
	&"car_horn", &"npc_scream", &"power_spark", &"building_collapse", &"tree_crack", &"car_crash",
	&"body_impact", &"footstep_concrete", &"wiper", &"emergency_alert",
]


class FakeTornado extends Node3D:
	var t := 0.0

	func _ready() -> void:
		add_to_group(GameConst.GROUP_TORNADO)

	func _physics_process(delta: float) -> void:
		t += delta
		position = Vector3(-45.0 + 25.0 * sin(t * 0.2), 0.0, -130.0 + 15.0 * cos(t * 0.15))

	func get_core_radius() -> float:
		return 35.0

	func get_intensity() -> float:
		return 0.9

	func get_influence_radius() -> float:
		return 320.0

	func get_ef_rating() -> int:
		return 5

	func get_velocity() -> Vector3:
		return Vector3(5.0 * cos(t * 0.2), 0.0, -2.25 * sin(t * 0.15))

	func sample_wind(pos: Vector3) -> Vector3:
		var d := Vector3(pos.x - global_position.x, 0.0, pos.z - global_position.z)
		var r := maxf(d.length(), 0.5)
		var rc := get_core_radius()
		var vt := 90.0 * (r / rc if r < rc else rc / r)
		var tangent := Vector3(-d.z, 0.0, d.x) / r
		return tangent * vt - d / r * vt * 0.3 + Vector3.UP * vt * 0.25 * exp(-r / rc)


class FakeBuilding extends Node3D:
	func get_center() -> Vector3:
		return global_position + Vector3(0, 6, 0)

	func get_world_aabb() -> AABB:
		return AABB(global_position - Vector3(8, 0, 6), Vector3(16, 12, 12))


var _t := 0.0
var _fx_timer := 0.3
var _fx_round := 0
var _bank_state := 0          # 0 wait initial load, 1 regenerating, 2 done
var _seq_index := 0
var _seq_timer := 0.0
var _played := 0
var _failed := 0
var _tornado: FakeTornado
var _building: FakeBuilding
var _sound: Node
var _vfx: Node
var _perf: Node
var _lod_checked := false
var _summary_done := false
var _bank_t0 := 0


func _ready() -> void:
	Engine.max_fps = 60
	_build_world()
	Wind.set_ambient(Vector3(1.0, 0.0, -0.4), 21.0, 8.0, 0.5)
	RenderingServer.global_shader_parameter_set(&"rain_intensity", 0.7)
	_sound = _spawn(SOUND_DIRECTOR)
	_vfx = _spawn(VFX_DIRECTOR)
	_perf = _spawn(PERF_MONITOR)
	if _perf != null:
		_perf.call(&"set_overlay_visible", true)
		_perf.call(&"set_adaptive_enabled", true)
	_tornado = FakeTornado.new()
	_tornado.name = "FakeTornado"
	add_child(_tornado)
	_tornado.position = Vector3(-45, 0, -115)
	Wind.register_source(_tornado)
	Events.tornado_spawned.emit(_tornado)
	_building = FakeBuilding.new()
	add_child(_building)
	_building.position = Vector3(14, 0, -18)
	_spawn_far_debris()
	var bench := load("res://optimization/benchmark.gd") as GDScript
	print("RUN_LOG agent8 benchmark.should_run() under test = %s (expected false)" % str(bench.call(&"should_run")))
	print("RUN_LOG agent8 sound ids: %d, preset %s, particle_scale %.2f" % [SoundBank.all_ids().size(), Settings.get_preset_name(Settings.preset), float(Settings.q(&"particle_scale"))])


func _spawn(path: String) -> Node:
	var ps := load(path) as PackedScene
	if ps == null:
		push_error("agent8_test: cannot load %s" % path)
		return null
	var n := ps.instantiate()
	add_child(n)
	return n


func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.17, 0.19, 0.22)
	sky_mat.sky_horizon_color = Color(0.42, 0.44, 0.42)
	sky_mat.ground_horizon_color = Color(0.32, 0.33, 0.3)
	sky_mat.ground_bottom_color = Color(0.12, 0.12, 0.11)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.fog_enabled = true
	env.fog_light_color = Color(0.4, 0.42, 0.42)
	env.fog_density = 0.0025
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38, -30, 0)
	sun.light_energy = 0.7
	add_child(sun)
	var ground := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	ground.add_child(cs)
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1200, 1200)
	mi.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.34, 0.24)
	gm.roughness = 1.0
	mi.material_override = gm
	ground.add_child(mi)
	add_child(ground)
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color(0.55, 0.5, 0.45)
	for i in 6:
		var box := MeshInstance3D.new()
		var bx := BoxMesh.new()
		bx.size = Vector3(10, 6.0 + i * 3.0, 9)
		box.mesh = bx
		box.material_override = bm
		box.position = Vector3(-30.0 + i * 13.0, bx.size.y * 0.5, -40.0 - (i % 2) * 14.0)
		add_child(box)
	var cam := Camera3D.new()
	cam.name = "TestCamera"
	cam.fov = 70.0
	cam.far = 2000.0
	add_child(cam)
	cam.position = Vector3(0, 5, 24)
	cam.look_at(Vector3(-4, 9, -30))
	cam.current = true


func _spawn_far_debris() -> void:
	var ids := PropCatalog.ids_in_category(PropCatalog.CAT_DEBRIS)
	if ids.is_empty():
		print("RUN_LOG agent8 physics LOD: no debris ids in PropCatalog, check skipped")
		_lod_checked = true
		return
	for i in 4:
		Pools.spawn_debris(ids[i % ids.size()], Transform3D(Basis(), Vector3(-6.0 + i * 4.0, 1.2, 430.0)))


func _process(delta: float) -> void:
	_t += delta
	_update_bank(delta)
	_fx_timer -= delta
	if _fx_timer <= 0.0:
		_fx_timer = 1.2
		_fire_vfx()
	if not _lod_checked and _t > 4.0:
		_lod_checked = true
		var before := Pools.get_remnant_count()
		var n := PhysicsLOD.retire_far_bodies(Vector3.ZERO, 100.0, 10)
		print("RUN_LOG agent8 physics LOD: retired %d far bodies, remnants %d -> %d, active %d" % [n, before, Pools.get_remnant_count(), Pools.get_active_count()])
	if not _summary_done and _t > 8.5 and _bank_state == 2:
		_summary_done = true
		_print_summary()


func _update_bank(delta: float) -> void:
	match _bank_state:
		0:
			if Audio.bank_loaded:
				# always measure a real synthesis run, even when the cache served the startup load
				_bank_t0 = Time.get_ticks_msec()
				Audio.regenerate_bank()
				_bank_state = 1
		1:
			if Audio.bank_loaded:
				_bank_state = 2
				_print_bank()
		2:
			_seq_timer -= delta
			if _seq_index < SOUND_SEQUENCE.size() and _seq_timer <= 0.0:
				_seq_timer = 0.35
				_play(SOUND_SEQUENCE[_seq_index])
				_seq_index += 1


func _print_bank() -> void:
	var stats := Audio.bank_stats
	var per: Dictionary = stats.get("per_id_ms", {})
	var ids := SoundBank.all_ids()
	ids.sort_custom(func(a: StringName, b: StringName) -> bool: return float(per.get(a, 0.0)) > float(per.get(b, 0.0)))
	var total_kb := 0.0
	for id in ids:
		var s := Audio.get_stream(id) as AudioStreamWAV
		if s == null:
			print("RUN_LOG sound %-22s MISSING" % id)
			_failed += 1
			continue
		var kb := s.data.size() / 1024.0
		total_kb += kb
		var secs := float(s.data.size()) / 2.0 / float(s.mix_rate)
		print("RUN_LOG sound %-22s %7.1f ms  %5.2f s  %6.1f kB  %5d Hz%s" % [id, float(per.get(id, 0.0)), secs, kb, s.mix_rate, "  loop" if s.loop_mode != AudioStreamWAV.LOOP_DISABLED else ""])
	print("RUN_LOG agent8 bank: %d sounds synthesised in %.0f ms on worker threads (wall %d ms, %d cores), %.0f kB total" % [
		int(stats.get("count", 0)), float(stats.get("ms", 0.0)), Time.get_ticks_msec() - _bank_t0, OS.get_processor_count(), total_kb])


func _play(id: StringName) -> void:
	var p: Node = null
	match id:
		&"ui_click":
			Audio.play_ui(id)
			_played += 1
			return
		&"thunder_far", &"emergency_alert":
			p = Audio.play_2d(id, -6.0)
		_:
			p = Audio.play_3d(id, Vector3(randf_range(-8, 8), 1.0, randf_range(-4, 12)))
	if p == null:
		_failed += 1
		push_warning("agent8_test: %s did not play" % id)
	else:
		_played += 1


func _fire_vfx() -> void:
	_fx_round += 1
	var k := float(_fx_round % 3) - 1.0
	Events.window_shattered.emit(Vector3(-7 + k * 2.0, 4.0, 6.0), Vector3(0.3, 0, 1).normalized(), 6)
	Events.debris_impact.emit(Vector3(-3, 0.3, 9), 1600.0, GameConst.MAT_CONCRETE)
	Events.debris_impact.emit(Vector3(2, 0.3, 11), 900.0, GameConst.MAT_WOOD)
	Events.debris_impact.emit(Vector3(6, 0.3, 4), 5200.0, GameConst.MAT_METAL)
	Events.power_line_sparked.emit(Vector3(4, 6.5, 6))
	match _fx_round % 4:
		0:
			Events.tree_uprooted.emit(Vector3(-10, 0, 0))
		1:
			Events.building_destroyed.emit(_building)
		2:
			Events.pole_snapped.emit(Vector3(9, 0, 2))
			Events.vehicle_horn.emit(Vector3(5, 0, 10), 1.5)
		3:
			Events.debris_impact.emit(Vector3(-1, 0.2, 7), 1200.0, GameConst.MAT_DIRT)
			Events.npc_scream.emit(Vector3(-4, 0, 12))
	if _fx_round == 2:
		Events.sirens_started.emit()
		Events.lightning_strike.emit(Vector3(260, 0, -420), 1.0)
		Events.player_health_changed.emit(22.0, 100.0)
	if _fx_round == 4:
		Events.lightning_flash.emit(0.8)


func _print_summary() -> void:
	var sd: Dictionary = _sound.call(&"get_debug_counts") if _sound != null else {}
	var vd: Dictionary = _vfx.call(&"get_debug_counts") if _vfx != null else {}
	var pd: Dictionary = _perf.call(&"get_stats") if _perf != null else {}
	print("RUN_LOG agent8 sound director: %s" % str(sd))
	print("RUN_LOG agent8 vfx director: %s" % str(vd))
	print("RUN_LOG agent8 perf monitor: fps %.1f, frame %.1f ms, scale %.2f (preset %.2f, min %.2f), changes %d, adaptive %s" % [
		float(pd.get("fps", 0.0)), float(pd.get("frame_ms", 0.0)), float(pd.get("scale", 0.0)), float(pd.get("preset_scale", 0.0)),
		float(pd.get("min_scale", 0.0)), int(pd.get("scale_changes", 0)), str(pd.get("adaptive", false))])
	print("RUN_LOG agent8 sounds played %d, failed %d; listener %s" % [_played, _failed, str(Audio.get_listener_position())])
	print("RUN_LOG agent8 %s" % ("PASS" if _failed == 0 and _sound != null and _vfx != null and _perf != null else "FAIL"))

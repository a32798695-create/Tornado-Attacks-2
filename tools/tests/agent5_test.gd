extends Node3D
## Agent 5 test: weather timeline, wind field, lightning and rain on a tiny set.
##
## Headless (tools/validate.sh --run ... 600): runs at 60 fps, accelerates the timeline, forces
## every phase (forward and backward), fires a scripted strike, benchmarks Wind.get_wind() and
## prints RUN_LOG lines.
## Rendered (tools/screenshot.sh ... -- --phase=N [--strike-frame=K]): static camera; GameState
## applies --phase when Events.game_session_started is emitted (done deferred after
## Disaster.start_session()); --strike-frame=K fires a strike in front of the camera at frame K.

const WEATHER_SCENE := "res://weather/weather_system.tscn"
const FAKE_TORNADO := "res://tools/tests/agent5_fake_tornado.gd"
const FAKE_BUILDING := "res://tools/tests/agent5_fake_building.gd"

var _weather: Node3D = null
var _cam: Camera3D = null
var _tornado: Node3D = null
var _frame: int = 0
var _headless: bool = false
var _scripted: bool = false
var _strikes: int = 0
var _flashes: int = 0
var _sirens: int = 0
var _strike_frame: int = -1


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	_scripted = _headless and not _has_user_arg("phase")
	if _headless:
		Engine.max_fps = 60
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--strike-frame="):
			_strike_frame = int(a.get_slice("=", 1))
	_build_set()
	_cam = Camera3D.new()
	_cam.name = "TestCamera"
	add_child(_cam)
	_cam.position = Vector3(0.0, 6.0, 30.0)
	_cam.look_at(Vector3(0.0, 40.0, -300.0))
	_cam.current = true
	Settings.apply_camera(_cam)
	print("RUN_LOG preset=%d renderer=%s far=%.0f" % [Settings.preset, Settings.get_running_renderer(), _cam.far])
	GameState.active_camera = _cam
	GameState.focus_node = _cam
	_weather = (load(WEATHER_SCENE) as PackedScene).instantiate() as Node3D
	add_child(_weather)
	Events.disaster_phase_changed.connect(_on_phase_changed)
	Events.lightning_strike.connect(func(p: Vector3, i: float) -> void:
		_strikes += 1
		print("RUN_LOG lightning_strike at=(%.0f, %.0f, %.0f) dist=%.0f intensity=%.2f" % [p.x, p.y, p.z, p.distance_to(_cam.global_position), i]))
	Events.lightning_flash.connect(func(_i: float) -> void: _flashes += 1)
	Events.sirens_started.connect(func() -> void: _sirens += 1)
	Events.sirens_stopped.connect(func() -> void: _sirens -= 1)
	Disaster.start_session()
	_emit_session_started.call_deferred()


func _emit_session_started() -> void:
	Events.game_session_started.emit()


func _has_user_arg(key: String) -> bool:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--" + key + "="):
			return true
	return false


func _build_set() -> void:
	var ground := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	ground.add_child(cs)
	var gm := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(2400.0, 2400.0)
	gm.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.32, 0.42, 0.24)
	gmat.roughness = 0.95
	gm.material_override = gmat
	ground.add_child(gm)
	add_child(ground)
	var road := MeshInstance3D.new()
	var rp := PlaneMesh.new()
	rp.size = Vector2(14.0, 2400.0)
	road.mesh = rp
	road.position = Vector3(0.0, 0.02, 0.0)
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(0.16, 0.16, 0.17)
	rmat.roughness = 0.6
	road.material_override = rmat
	add_child(road)
	var colors: Array[Color] = [Color(0.8, 0.78, 0.7), Color(0.6, 0.3, 0.25), Color(0.55, 0.65, 0.8), Color(0.85, 0.85, 0.8), Color(0.7, 0.6, 0.4)]
	for i in 10:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var h := 5.0 + float(i % 4) * 4.0
		bm.size = Vector3(9.0, h, 9.0)
		mi.mesh = bm
		var side := -1.0 if i % 2 == 0 else 1.0
		mi.position = Vector3(side * (16.0 + float(i % 3) * 6.0), h * 0.5, -float(i) * 24.0)
		var m := StandardMaterial3D.new()
		m.albedo_color = colors[i % colors.size()]
		mi.material_override = m
		add_child(mi)
	for i in 4:
		var pillar := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.25
		cm.bottom_radius = 0.3
		cm.height = 9.0
		pillar.mesh = cm
		pillar.position = Vector3(8.0, 4.5, 10.0 - float(i) * 30.0)
		add_child(pillar)
	var tall := Node3D.new()
	tall.set_script(load(FAKE_BUILDING))
	tall.position = Vector3(-60.0, 0.0, -90.0)
	add_child(tall)


func _on_phase_changed(phase: int, previous: int) -> void:
	print("RUN_LOG phase %s -> %s at t=%.1f forcing=%s sirens=%s" % [Disaster.get_phase_name(previous), Disaster.get_phase_name(phase), Disaster.elapsed, Disaster.is_forcing, Disaster.sirens_active])
	if phase >= GameConst.DisasterPhase.TORNADO_FORMING and phase <= GameConst.DisasterPhase.DISSIPATING:
		if not is_instance_valid(_tornado):
			_spawn_tornado()
	elif is_instance_valid(_tornado):
		_tornado.queue_free()
		_tornado = null


func _spawn_tornado() -> void:
	_tornado = Node3D.new()
	_tornado.set_script(load(FAKE_TORNADO))
	var fwd := -_cam.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var dist := minf(700.0, _cam.far * 0.55)
	var side := fwd.cross(Vector3.UP)
	_tornado.position = _cam.global_position + fwd * dist + side * dist * 0.25
	_tornado.position.y = GameConst.GROUND_Y
	add_child(_tornado)


func _process(_delta: float) -> void:
	_frame += 1
	if _scripted:
		_run_script()
	if _frame == _strike_frame:
		var gp := _cam.global_position - _cam.global_basis.z * 220.0 + _cam.global_basis.x * 60.0
		gp.y = GameConst.GROUND_Y
		_weather.call(&"strike", gp, 1.0)
	if _frame % 30 == 0:
		_log_state()


func _run_script() -> void:
	match _frame:
		20:
			Disaster.time_scale = 4.0
		60:
			Disaster.force_phase(GameConst.DisasterPhase.STORM_WARNING)
		100:
			_benchmark_wind()
		300:
			var lt: Node = _weather.call(&"get_lightning")
			var target: Vector3 = lt.call(&"_pick_tall_target", _cam.global_position)
			print("RUN_LOG tall_target=%s" % [target])
			var gp := _cam.global_position + Vector3(40.0, 0.0, -160.0)
			gp.y = GameConst.GROUND_Y
			_weather.call(&"strike", gp, 1.0)
		420:
			Disaster.force_phase(GameConst.DisasterPhase.DISSIPATING)
		500:
			Disaster.force_phase(GameConst.DisasterPhase.AFTERMATH)
		560:
			Disaster.force_phase(GameConst.DisasterPhase.CALM)
		590:
			print("RUN_LOG summary strikes=%d flashes=%d sirens_balance=%d phase=%s wetness=%.2f" % [_strikes, _flashes, _sirens, Disaster.get_phase_name(), float(_weather.get(&"wetness"))])


func _benchmark_wind() -> void:
	var n := 20000
	var acc := Vector3.ZERO
	var t0 := Time.get_ticks_usec()
	for i in n:
		acc += Wind.get_wind(Vector3(float(i % 200) * 3.0 - 300.0, 1.0, floorf(float(i) / 200.0) * 3.0 - 150.0))
	var us := float(Time.get_ticks_usec() - t0) / float(n)
	print("RUN_LOG wind_perf calls=%d us_per_call=%.2f mean=(%.1f, %.1f, %.1f)" % [n, us, acc.x / n, acc.y / n, acc.z / n])


func _log_state() -> void:
	var p := _cam.global_position
	var w := Wind.get_wind(p)
	print("RUN_LOG f=%d phase=%s t=%.1f storm=%.2f sky=%.2f rain=%.2f hail=%.2f wet=%.2f flash=%.2f | wind=%.1f m/s amb=%.1f gust=%.1f outflow=%s | strikes=%d flashes=%d" % [
		_frame, Disaster.get_phase_name(), Disaster.elapsed,
		float(_weather.get(&"storm")), float(_weather.get(&"sky_storm")), float(_weather.get(&"rain_amount")),
		float(_weather.get(&"hail_amount")), float(_weather.get(&"wetness")), float(_weather.get(&"flash")),
		w.length(), Wind.ambient_speed, Wind.gust_amplitude, Wind.is_outflow_active(), _strikes, _flashes])

extends Node3D
## Agent 1 HUD test: storm backdrop + fake EF tornado wind source + the real HUD with forced
## touch controls. Feeds HUD events and injects real InputEventScreenTouch/Drag through
## Input.parse_input_event to exercise the multi-touch dispatch.
##   tools/screenshot.sh res://tools/tests/agent1_hud_test.tscn /abs/out.png 150 mobile 1280x720


class FakeTornado:
	extends Node3D

	var core: float = 120.0
	var vmax: float = 95.0

	func sample_wind(pos: Vector3) -> Vector3:
		var d := Vector3(pos.x - global_position.x, 0.0, pos.z - global_position.z)
		var r := maxf(d.length(), 0.1)
		var tangential := vmax * (r / core if r < core else core / r)
		var tan_dir := Vector3(-d.z, 0.0, d.x) / r
		return tan_dir * tangential - d / r * tangential * 0.35

	func get_influence_radius() -> float:
		return 700.0

	func get_core_radius() -> float:
		return core

	func get_intensity() -> float:
		return 0.9


var _hud: HUD
var _frame: int = 0
var _tornado: FakeTornado


func _ready() -> void:
	GameState.debug_args["touch"] = "1"
	_build_backdrop()
	_tornado = FakeTornado.new()
	_tornado.position = Vector3(260.0, 0.0, -330.0)
	add_child(_tornado)
	Wind.register_source(_tornado)
	Wind.set_ambient(Vector3(0.8, 0.0, -0.6), 16.0, 8.0)
	GameState.prepare_session()
	_hud = (load("res://ui/hud/hud.tscn") as PackedScene).instantiate() as HUD
	add_child(_hud)
	GameState.begin_play()
	PlayerInput.context = PlayerInput.Context.ON_FOOT
	Settings.show_fps = true
	Settings.preferences_changed.emit()
	_hud.set_session_active(true)
	Disaster.start_session()
	Disaster.force_phase(GameConst.DisasterPhase.STORM_WARNING)
	Events.player_health_changed.emit(64.0, 100.0)
	Events.player_shelter_changed.emit(0.35)
	Events.interaction_available.emit("Спуститься в подвал")
	Events.hud_message.emit("Сирены! Бегите в укрытие", 8.0)


func _build_backdrop() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.08, 0.09, 0.1)
	sky_mat.sky_horizon_color = Color(0.3, 0.32, 0.31)
	sky_mat.ground_horizon_color = Color(0.2, 0.21, 0.2)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.fog_enabled = true
	env.fog_density = 0.0025
	env.fog_light_color = Color(0.25, 0.27, 0.27)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35.0, -150.0, 0.0)
	sun.light_energy = 0.6
	add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(3000.0, 3000.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.2, 0.24, 0.17)
	ground.material_override = gm
	add_child(ground)
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color(0.55, 0.5, 0.45)
	for i in 14:
		var b := MeshInstance3D.new()
		var box := BoxMesh.new()
		var h := 6.0 + float((i * 7) % 5) * 4.0
		box.size = Vector3(12.0, h, 10.0)
		b.mesh = box
		b.material_override = bm
		b.position = Vector3(-90.0 + float(i % 7) * 30.0, h * 0.5, -40.0 - float(i / 7) * 45.0)
		add_child(b)
	var funnel := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 170.0
	cyl.bottom_radius = 35.0
	cyl.height = 650.0
	funnel.mesh = cyl
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.22, 0.23, 0.24)
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.albedo_color.a = 0.85
	funnel.material_override = fm
	funnel.position = Vector3(260.0, 325.0, -330.0)
	add_child(funnel)
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 1.7, 30.0)
	add_child(cam)
	cam.look_at(Vector3(120.0, 25.0, -200.0), Vector3.UP)
	cam.make_current()
	GameState.active_camera = cam
	GameState.focus_node = cam


func _process(_delta: float) -> void:
	_frame += 1
	var xf := get_viewport().get_final_transform()
	if _frame == 20:
		_send_touch(0, xf * Vector2(330.0, 820.0), true)
		_send_touch(1, xf * Vector2(1300.0, 500.0), true)
	elif _frame > 20 and _frame <= 40:
		var k := float(_frame - 20) / 20.0
		_send_drag(0, xf * Vector2(330.0 + 95.0 * k, 820.0 - 80.0 * k), xf.basis_xform(Vector2(4.75, -4.0)))
		_send_drag(1, xf * Vector2(1300.0 + 6.0 * float(_frame - 20), 500.0), xf.basis_xform(Vector2(6.0, 0.0)))
	elif _frame == 45:
		var look := PlayerInput.consume_look_delta()
		print("RUN_LOG touch_move=%s look_delta=%s context=%d" % [PlayerInput.touch_move, look, PlayerInput.context])
		_send_touch(1, xf * Vector2(1420.0, 500.0), false)


func _send_touch(index: int, pos: Vector2, pressed: bool) -> void:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.position = pos
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _send_drag(index: int, pos: Vector2, rel: Vector2) -> void:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = pos
	ev.relative = rel
	Input.parse_input_event(ev)

extends Node3D
## Agent 6 test scene: Player + CameraRig + three vehicles + test-only wind sources (Wind-source contract).
##
## Headless checks (`tools/validate.sh --run res://tools/tests/agent6_test.tscn 900`) print RUN_LOG lines:
##   ride height & parked sleep, car moves toward +Z under positive throttle, steering sign, brakes,
##   AI-style enter/exit, player enter → drive by PlayerInput → exit through the interactable API,
##   headlights + wipers in a storm with rain, first/third-person toggle in the car, stagger →
##   knockdown → recovery, debris hit → alarm, wreck(), sprint vs headwind, hut shelter and storm
##   cellar (basement) → player_shelter_changed, parked car enter/exit via interact, parked SUV
##   pushed by a vortex.
##   Any failed check also push_error()s, so the validator fails.
## Screenshots: `tools/screenshot.sh res://tools/tests/agent6_test.tscn /abs/out.png 120 mobile 1280x720`
##   default view = third person on foot in a stiff breeze; `-- --agent6_view=vehicle_fp` = driver's seat.

const PlayerScene := preload("res://actors/player/player.tscn")
const CameraRigScene := preload("res://actors/player/camera_rig.tscn")
const VehicleScene := preload("res://vehicles/vehicle.tscn")
const WindSource := preload("res://tools/tests/agent6_wind_source.gd")

var player: Player
var rig: CameraRig
var car_a: Vehicle
var car_b: Vehicle
var car_c: Vehicle
var car_d: Vehicle
var wind_a: Node3D
var wind_b: Node3D
var dummy_driver: Node3D

var _t := 0.0
var _step := 0
var _passed := 0
var _failed := 0
var _view := ""
var rain_amount := 0.0
var _start_pos := Vector3.ZERO
var _start_z := Vector3.ZERO
var _b_start := Vector3.ZERO
var _b_max_disp := 0.0
var _b_max_height := 0.0
var _b_woke := false
var _b_slide_wind := -1.0
var _knock_time := -1.0
var _knock_wind := 0.0
var _recover_time := -1.0
var _stagger_logged := false
var _last_interaction := ""
var _c_health := 0.0
var _cam_events := 0
var _last_shelter := -1.0
var _d_was_asleep := false
var _step_t := 0.0
var _sprint_dir := Vector3.RIGHT
var _v_acc := 0.0
var _v_n := 0
var _v_calm := 0.0
var _done := false

const CELLAR := Vector3(-20.0, 0.0, -35.0)
const SPRINT_SPOT := Vector3(35.0, 0.0, 20.0)
const HEADWIND := 16.0


func _ready() -> void:
	Engine.max_fps = 30
	# GameState parses the user args deferred, after this _ready: read them directly
	var shot := false
	var view := "tp_foot"
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--screenshot="):
			shot = true
		elif a.begins_with("--agent6_view="):
			view = a.substr(14)
	_view = view if shot else ""
	_build_world()
	dummy_driver = Node3D.new()
	dummy_driver.name = "DummyAIDriver"
	add_child(dummy_driver)
	car_a = _spawn_car(&"sedan", Color(0.7, 0.08, 0.06), Vector3(5.0, 0.55, -6.0), PI if _view == "vehicle_fp" else 0.0, false)
	car_b = _spawn_car(&"suv", Color(0.15, 0.3, 0.2), Vector3(-250.0, 0.55, 0.0), PI * 0.5, true)
	car_c = _spawn_car(&"pickup", Color(0.12, 0.25, 0.6), Vector3(-4.5, 0.55, -12.0), PI * 0.5, true)
	car_d = _spawn_car(&"hatchback", Color(0.85, 0.75, 0.2), Vector3(25.0, 0.55, -45.0), 0.3, true)
	player = PlayerScene.instantiate() as Player
	add_child(player)
	rig = CameraRigScene.instantiate() as CameraRig
	add_child(rig)
	wind_a = WindSource.new()
	wind_a.set(&"radius", 15.0)
	add_child(wind_a)
	wind_b = WindSource.new()
	wind_b.set(&"mode", 1)
	wind_b.set(&"radius", 20.0)
	add_child(wind_b)
	wind_b.global_position = Vector3(-270.0, 0.0, 0.0)
	Events.interaction_available.connect(func(text: String) -> void: _last_interaction = text)
	Events.camera_mode_changed.connect(func(_fp: bool) -> void: _cam_events += 1)
	Events.player_shelter_changed.connect(func(p: float) -> void: _last_shelter = p)
	Events.player_knocked_down.connect(func() -> void: print("RUN_LOG event player_knocked_down t=%.2f" % _t))
	Events.player_recovered.connect(func() -> void:
		_recover_time = _t
		print("RUN_LOG event player_recovered t=%.2f health=%.1f" % [_t, player.health]))
	if _view == "tp_foot":
		wind_a.set(&"speed", 23.0)
		wind_a.set(&"direction", Vector3(1.0, 0.0, 0.3))
	elif _view == "vehicle_fp":
		# this scene plays the weather director for the shot: Vehicle reads rain_amount from the group
		rain_amount = 0.6
		add_to_group(&"weather_system")
		RenderingServer.global_shader_parameter_set(&"rain_intensity", rain_amount)


func _spawn_car(type: StringName, color: Color, pos: Vector3, yaw: float, is_parked: bool) -> Vehicle:
	var v := VehicleScene.instantiate() as Vehicle
	v.vehicle_type = type
	v.paint_color = color
	v.parked = is_parked
	v.transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	add_child(v)
	return v


func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.38, 0.46)
	sky_mat.sky_horizon_color = Color(0.55, 0.58, 0.6)
	e.sky.sky_material = sky_mat
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 150.0, 0.0)
	sun.light_energy = 1.1
	add_child(sun)
	Settings.apply_directional_light(sun)
	var ground := StaticBody3D.new()
	ground.collision_layer = GameConst.LAYER_WORLD
	ground.collision_mask = 0
	# four slabs around a storm-cellar pit (a basement reached through a ground hatch)
	var p0 := Vector2(CELLAR.x - 2.0, CELLAR.z - 2.0)
	var p1 := Vector2(CELLAR.x + 2.0, CELLAR.z + 2.0)
	for r: Rect2 in [Rect2(-350.0, -350.0, p0.x + 350.0, 700.0), Rect2(p1.x, -350.0, 350.0 - p1.x, 700.0),
			Rect2(p0.x, -350.0, 4.0, p0.y + 350.0), Rect2(p0.x, p1.y, 4.0, 350.0 - p1.y)]:
		var gcs := CollisionShape3D.new()
		var slab := BoxShape3D.new()
		slab.size = Vector3(r.size.x, 1.0, r.size.y)
		gcs.shape = slab
		gcs.position = Vector3(r.position.x + r.size.x * 0.5, -0.5, r.position.y + r.size.y * 0.5)
		ground.add_child(gcs)
	var grass := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(700.0, 700.0)
	grass.mesh = plane
	grass.material_override = Assets.get_material(&"grass")
	ground.add_child(grass)
	var road := MeshInstance3D.new()
	var strip := PlaneMesh.new()
	strip.size = Vector2(9.0, 200.0)
	road.mesh = strip
	road.position = Vector3(5.0, 0.01, 40.0)
	road.material_override = Assets.get_material(&"asphalt")
	ground.add_child(road)
	add_child(ground)
	# obstacles and a ramp (static world)
	_static_box(Vector3(-7.0, 0.5, 4.0), Vector3(1.0, 1.0, 1.0), 0.0, &"concrete", GameConst.LAYER_WORLD)
	_static_box(Vector3(9.5, 0.6, -14.0), Vector3(2.0, 1.2, 1.0), 0.4, &"wood", GameConst.LAYER_WORLD)
	_static_box(Vector3(14.0, 0.6, 30.0), Vector3(4.0, 0.4, 7.0), -0.18, &"concrete", GameConst.LAYER_WORLD)
	# a small shelter hut with a door gap and a ShelterZone inside
	var hut := Vector3(-10.0, 0.0, -20.0)
	_static_box(hut + Vector3(0.0, 1.4, -2.0), Vector3(4.2, 2.8, 0.2), 0.0, &"brick_red", GameConst.LAYER_BUILDING)
	_static_box(hut + Vector3(-2.0, 1.4, 0.0), Vector3(0.2, 2.8, 4.2), 0.0, &"brick_red", GameConst.LAYER_BUILDING)
	_static_box(hut + Vector3(2.0, 1.4, 0.0), Vector3(0.2, 2.8, 4.2), 0.0, &"brick_red", GameConst.LAYER_BUILDING)
	_static_box(hut + Vector3(-1.35, 1.4, 2.0), Vector3(1.5, 2.8, 0.2), 0.0, &"brick_red", GameConst.LAYER_BUILDING)
	_static_box(hut + Vector3(1.35, 1.4, 2.0), Vector3(1.5, 2.8, 0.2), 0.0, &"brick_red", GameConst.LAYER_BUILDING)
	_static_box(hut + Vector3(0.0, 2.9, 0.0), Vector3(4.6, 0.2, 4.6), 0.0, &"roof_metal", GameConst.LAYER_BUILDING)
	var zone := ShelterZone.new()
	zone.size = Vector3(3.6, 2.7, 3.6)
	zone.base_protection = 0.85
	zone.position = hut + Vector3(0.0, 1.35, 0.0)
	add_child(zone)
	# storm cellar: floor at BASEMENT_FLOOR_Y, concrete walls up to the ground slabs
	var fy := GameConst.BASEMENT_FLOOR_Y
	_static_box(CELLAR + Vector3(0.0, fy - 0.1, 0.0), Vector3(4.4, 0.2, 4.4), 0.0, &"concrete", GameConst.LAYER_WORLD)
	var wall_h := -fy
	for k: int in 4:
		var side := Vector3.RIGHT.rotated(Vector3.UP, k * PI * 0.5)
		var along := Vector3(absf(side.z), 0.0, absf(side.x))
		_static_box(CELLAR + side * 2.1 + Vector3(0.0, fy + wall_h * 0.5, 0.0), along * 4.4 + side.abs() * 0.2 + Vector3(0.0, wall_h, 0.0), 0.0, &"concrete", GameConst.LAYER_WORLD)
	var cellar_zone := ShelterZone.new()
	cellar_zone.size = Vector3(3.8, 3.2, 3.8)
	cellar_zone.is_basement = true
	cellar_zone.base_protection = 0.95
	cellar_zone.position = CELLAR + Vector3(0.0, fy + 1.6, 0.0)
	add_child(cellar_zone)


func _static_box(pos: Vector3, size: Vector3, tilt: float, mat: StringName, layer: int) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.transform = Transform3D(Basis(Vector3.RIGHT, tilt), pos)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = Assets.get_material(mat)
	body.add_child(mi)
	add_child(body)


func _check(name: String, ok: bool, details: String) -> void:
	if ok:
		_passed += 1
		print("RUN_LOG PASS %s: %s" % [name, details])
	else:
		_failed += 1
		print("RUN_LOG FAIL %s: %s" % [name, details])
		push_error("agent6_test check failed: %s (%s)" % [name, details])


func _physics_process(delta: float) -> void:
	_t += delta
	if _view != "":
		_update_screenshot_view()
		return
	_track_car_b()
	match _step:
		0:
			if _t > 1.0:
				_check("ride_height", absf(car_a.global_position.y - 0.55) < 0.08, "sedan origin y=%.3f (asset 0.55)" % car_a.global_position.y)
				_check("parked_sleep", car_b.sleeping and absf(car_b.global_position.y - 0.55) < 0.05 and not car_c.sleeping,
					"far SUV sleeping=%s y=%.3f, pickup 13 m from the player woke=%s" % [car_b.sleeping, car_b.global_position.y, not car_c.sleeping])
				_check("ai_enter", car_a.enter(dummy_driver) and car_a.has_driver(), "dummy driver took the wheel")
				car_a.set_controls(1.0, 0.0, 0.0, false)
				_start_pos = car_a.global_position
				_start_z = car_a.global_basis.z
				_step = 1
		1:
			if _t > 4.0:
				var d := car_a.global_position - _start_pos
				var along := d.dot(_start_z)
				_check("car_forward_plus_z", along > 8.0 and absf(d.x) < 1.5, "3 s full throttle: along +Z=%.2f m lateral=%.2f speed=%.1f km/h gear=%d rpm=%.0f" % [along, d.x, car_a.get_speed_kmh(), car_a.gear, car_a.rpm])
				car_a.set_controls(0.5, 1.0, 0.0, false)
				_start_z = car_a.global_basis.z
				_step = 2
		2:
			if _t > 5.5:
				var cross := _start_z.cross(car_a.global_basis.z).y
				_check("steer_right", cross < -0.05, "steer +1 → heading cross.y=%.3f (negative = turned right)" % cross)
				car_a.set_controls(0.0, 0.0, 1.0, false)
				_step = 3
		3:
			if _t > 7.5:
				_check("brakes", car_a.linear_velocity.length() < 2.0, "speed after 2 s braking=%.2f m/s" % car_a.linear_velocity.length())
				var spot := car_a.exit()
				_check("ai_exit", not car_a.has_driver() and spot.distance_to(car_a.global_position) < 4.0, "exit spot %.2f m from car centre, y=%.2f" % [spot.distance_to(car_a.global_position), spot.y])
				player.teleport_to(Transform3D(Basis(), car_a.global_transform * Vector3(2.0, -0.53, 0.0)))
				_step = 4
		4:
			if _t > 8.3:
				_check("interaction_text", _last_interaction == "Сесть в машину", "HUD text='%s'" % _last_interaction)
				# storm with rain: automatic headlights and wipers once someone drives
				Disaster.force_phase(GameConst.DisasterPhase.STORM_WARNING)
				rain_amount = 0.6
				add_to_group(&"weather_system")
				car_a.interact(player)
				rig.toggle_camera()
				_check("player_enter", player.is_in_vehicle() and PlayerInput.context == PlayerInput.Context.IN_VEHICLE and GameState.focus_node == car_a,
					"in_vehicle=%s context=%d focus=%s" % [player.is_in_vehicle(), PlayerInput.context, GameState.focus_node.name if GameState.focus_node else "null"])
				PlayerInput.throttle_axis = 1.0
				_start_pos = car_a.global_position
				_step = 5
		5:
			if _t > 10.5:
				var head := car_a.get_global_transform_interpolated() * car_a.driver_head_local
				_check("storm_lights_wipers", car_a.are_lights_on() and car_a.are_wipers_on(), "storm=%s rain=%.2f lights=%s wipers=%s" % [Disaster.is_storm(), Vehicle.get_rain_intensity(), car_a.are_lights_on(), car_a.are_wipers_on()])
				_check("camera_first_person", rig.is_first_person() and _cam_events >= 1 and (rig.camera.cull_mask & Player.AVATAR_LAYER) == 0 and rig.camera.global_position.distance_to(head) < 0.5,
					"fp=%s events=%d avatar hidden=%s eye→head %.2f m" % [rig.is_first_person(), _cam_events, (rig.camera.cull_mask & Player.AVATAR_LAYER) == 0, rig.camera.global_position.distance_to(head)])
				rig.toggle_camera()
				var moved := car_a.global_position.distance_to(_start_pos)
				_check("player_drives", moved > 4.0 and _last_interaction == "Выйти", "moved %.1f m by PlayerInput, HUD text='%s'" % [moved, _last_interaction])
				PlayerInput.throttle_axis = -1.0
				_step = 6
		6:
			if _t > 11.4:
				PlayerInput.throttle_axis = 0.0
			if _t > 12.3:
				car_a.interact(player)
				var dist := player.global_position.distance_to(car_a.global_position)
				_check("player_exit", not player.is_in_vehicle() and PlayerInput.context == PlayerInput.Context.ON_FOOT and GameState.focus_node == player and dist < 4.0,
					"in_vehicle=%s context=%d dist=%.2f m knocked=%s" % [player.is_in_vehicle(), PlayerInput.context, dist, player.is_knocked_down()])
				_check("camera_third_person", not rig.is_first_person() and _cam_events >= 2 and (rig.camera.cull_mask & Player.AVATAR_LAYER) != 0,
					"fp=%s events=%d avatar visible=%s" % [rig.is_first_person(), _cam_events, (rig.camera.cull_mask & Player.AVATAR_LAYER) != 0])
				Disaster.force_phase(GameConst.DisasterPhase.CALM)
				rain_amount = 0.0
				wind_a.global_position = player.global_position
				wind_a.set(&"direction", Vector3(1.0, 0.0, 0.25))
				_step = 7
		7:
			wind_a.global_position = player.global_position if not player.is_knocked_down() else wind_a.global_position
			var ws := clampf((_t - 13.0) * 12.0, 0.0, 44.0)
			wind_a.set(&"speed", ws)
			if not _stagger_logged and player.effective_wind.length() > 24.0:
				_stagger_logged = true
				_check("stagger", player.stagger > 0.2 and not player.is_knocked_down(), "effective wind %.1f m/s → stagger=%.2f" % [player.effective_wind.length(), player.stagger])
			if player.is_knocked_down() and _knock_time < 0.0:
				_knock_time = _t
				_knock_wind = player.effective_wind.length()
			if _t > 17.5:
				_check("knockdown", _knock_time > 0.0 and _knock_wind > GameConst.STAGGER_WIND_SPEED,
					"knocked at t=%.2f with effective wind %.1f m/s (threshold %.0f), health=%.1f" % [_knock_time, _knock_wind, GameConst.KNOCKDOWN_WIND_SPEED, player.health])
				wind_a.set(&"speed", 0.0)
				_step = 8
		8:
			var tb := player.get_tumble_body()
			if tb != null and fmod(_t, 1.0) < delta:
				print("RUN_LOG tumble t=%.1f v=%.2f w=%.2f eff_wind=%.1f pos=%s" % [_t, tb.linear_velocity.length(), tb.angular_velocity.length(), player.effective_wind.length(), tb.global_position])
			if _recover_time > 0.0 or _t > 24.0:
				_check("recover", _recover_time > 0.0 and not player.is_knocked_down() and PlayerInput.context == PlayerInput.Context.ON_FOOT,
					"recovered at t=%.2f (wind off at 17.5), health=%.1f" % [_recover_time, player.health])
				_c_health = car_c.health
				car_c.apply_debris_hit(900.0, car_c.global_position + Vector3(0.0, 0.3, 1.0), Vector3(0.0, 0.0, -30.0))
				_step = 9
		9:
			_check("debris_alarm", car_c.is_alarm_active() and car_c.health < _c_health, "alarm=%s health %.1f → %.1f" % [car_c.is_alarm_active(), _c_health, car_c.health])
			car_c.wreck()
			_check("wreck", car_c.is_wrecked() and not car_c.is_drivable() and car_c.get_interaction_text(player) == "", "wrecked=%s drivable=%s" % [car_c.is_wrecked(), car_c.is_drivable()])
			player.teleport_to(Transform3D(Basis(), SPRINT_SPOT))
			_step_t = _t
			_step = 10
		10, 11:
			# sprint toward _sprint_dir: 1.6 s calm, then 1.8 s into a headwind (camera-relative input)
			var cam := get_viewport().get_camera_3d()
			var cr := Vector3(cam.global_basis.x.x, 0.0, cam.global_basis.x.z).normalized()
			var cf := Vector3(-cam.global_basis.z.x, 0.0, -cam.global_basis.z.z).normalized()
			PlayerInput.touch_move = Vector2(_sprint_dir.dot(cr), _sprint_dir.dot(cf))
			Input.action_press(&"sprint")
			var el := _t - _step_t
			if el > 1.0:
				_v_acc += player.velocity.dot(_sprint_dir)
				_v_n += 1
			if _step == 11:
				wind_a.global_position = player.global_position
			if _step == 10 and el > 1.6:
				_v_calm = _v_acc / maxf(_v_n, 1)
				_v_acc = 0.0
				_v_n = 0
				wind_a.set(&"direction", -_sprint_dir)
				wind_a.set(&"speed", HEADWIND)
				_step_t = _t
				_step = 11
			elif _step == 11 and el > 1.8:
				var v_head := _v_acc / maxf(_v_n, 1)
				_check("sprint_headwind", _v_calm > 6.8 and v_head < _v_calm * 0.8 and v_head > 1.5 and not player.is_knocked_down(),
					"sprint calm %.2f m/s, into a %.0f m/s headwind %.2f m/s, stamina %.0f" % [_v_calm, HEADWIND, v_head, player.stamina])
				Input.action_release(&"sprint")
				PlayerInput.touch_move = Vector2.ZERO
				wind_a.set(&"speed", 0.0)
				player.teleport_to(Transform3D(Basis(), Vector3(-10.0, 0.05, -20.0)))
				_step_t = _t
				_step = 12
		12:
			if _t - _step_t > 0.5:
				_check("shelter_building", _last_shelter >= 0.8 and player.get_protection() >= 0.8 and not player.is_in_basement(),
					"hut: event protection=%.2f player=%.2f basement=%s" % [_last_shelter, player.get_protection(), player.is_in_basement()])
				# down the hatch into the storm cellar
				player.teleport_to(Transform3D(Basis(), CELLAR + Vector3(0.0, GameConst.BASEMENT_FLOOR_Y + 0.05, 0.0)))
				_step_t = _t
				_step = 13
		13:
			if _t - _step_t > 0.8:
				var muffle := float(rig.get(&"_muffle"))
				_check("shelter_basement", player.is_in_basement() and _last_shelter >= 0.9 and player.global_position.y < -3.0 and muffle > 0.5,
					"cellar: basement=%s event protection=%.2f y=%.2f muffle=%.2f" % [player.is_in_basement(), _last_shelter, player.global_position.y, muffle])
				player.teleport_to(Transform3D(Basis(), car_d.global_transform * Vector3(2.0, -0.53, 0.0)))
				_step_t = _t
				_step = 14
		14:
			if _t - _step_t > 0.5:
				var hud := _last_interaction
				car_d.interact(player)
				_check("parked_enter", _d_was_asleep and hud == "Сесть в машину" and player.is_in_vehicle() and player.current_vehicle == car_d and not car_d.is_alarm_active(),
					"parked hatchback slept=%s, HUD text '%s', in_vehicle=%s alarm=%s" % [_d_was_asleep, hud, player.is_in_vehicle(), car_d.is_alarm_active()])
				_step_t = _t
				_step = 15
		15:
			if _t - _step_t > 0.6:
				car_d.interact(player)
				_check("parked_exit", not player.is_in_vehicle() and PlayerInput.context == PlayerInput.Context.ON_FOOT and player.global_position.distance_to(car_d.global_position) < 4.0,
					"in_vehicle=%s context=%d dist=%.2f m" % [player.is_in_vehicle(), PlayerInput.context, player.global_position.distance_to(car_d.global_position)])
				_step = 16
		16:
			if _t < 27.0:
				return
			_check("wind_push", _b_max_disp > 2.0 and _b_woke, "parked SUV at the radius of maximum wind of a 90 m/s vortex: slid from %.1f m/s, max displacement %.1f m, max height %.1f m, woke=%s" % [_b_slide_wind, _b_max_disp, _b_max_height, _b_woke])
			wind_b.set(&"speed", 0.0)
			print("RUN_LOG stats max_wind=%.1f closest=%.1f distance=%.1f" % [float(GameState.stats.get("max_wind_survived", 0.0)), float(GameState.stats.get("closest_approach", -1.0)), float(GameState.stats.get("distance_travelled", 0.0))])
			print("RUN_LOG SUMMARY passed=%d failed=%d" % [_passed, _failed])
			_done = true
			_step = 17


func _track_car_b() -> void:
	if car_d.sleeping:
		_d_was_asleep = true
	if not _done:
		wind_b.set(&"speed", clampf((_t - 13.0) * 15.0, 0.0, 90.0))
	if not car_b.sleeping:
		_b_woke = true
	if _b_slide_wind < 0.0 and _b_max_disp > 0.5:
		_b_slide_wind = Wind.get_wind(car_b.global_position).length()
		print("RUN_LOG suv starts sliding at t=%.2f wind=%.1f m/s" % [_t, _b_slide_wind])
	if _b_start == Vector3.ZERO and _t > 0.5:
		_b_start = car_b.global_position
	if _t > 1.0 and _t < 1.1 and not car_b.sleeping:
		print("RUN_LOG note: far SUV awake at t=%.2f" % _t)
	if _b_start != Vector3.ZERO:
		_b_max_disp = maxf(_b_max_disp, Vector2(car_b.global_position.x - _b_start.x, car_b.global_position.z - _b_start.z).length())
		_b_max_height = maxf(_b_max_height, car_b.global_position.y - _b_start.y)


func _update_screenshot_view() -> void:
	if _view == "vehicle_fp" and _step == 0 and _t > 0.4 and player.is_inside_tree():
		car_a.interact(player)
		car_a.set_lights(true)
		rig.set_first_person(true)
		_step = 1
	elif _view == "tp_foot":
		wind_a.global_position = player.global_position

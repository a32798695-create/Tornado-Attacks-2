extends Node3D
## Gameplay scene composer (ARCHITECTURE §4).
##
## Instances every subsystem by path at runtime (no hard dependencies between agents), shows a
## world-generation overlay fed by `Events.loading_progress` until the WorldStreamer reports
## `initial_load_finished`, spawns the player at `CityLayout.get_player_spawn()`, hands it to the
## CameraRig, announces the session and starts the disaster clock. Missing subsystems only cost a
## warning (a flat ground + light keep the session playable for tests). Handles pause (Esc, HUD
## button, Android back, app focus loss) and the result screen.
## Works when run directly: `godot res://game/game.tscn`.

const SUBSYSTEMS: Array[Array] = [
	[&"WeatherSystem", "res://weather/weather_system.tscn"],
	[&"WorldStreamer", "res://world/world_streamer.tscn"],
	[&"DestructionManager", "res://destruction/destruction_manager.tscn"],
	[&"TornadoDirector", "res://tornado/tornado_director.tscn"],
	[&"NPCDirector", "res://ai/npc_director.tscn"],
	[&"TrafficDirector", "res://ai/traffic_director.tscn"],
	[&"SoundDirector", "res://audio/sound_director.tscn"],
	[&"VFXDirector", "res://vfx/vfx_director.tscn"],
	[&"PerfMonitor", "res://optimization/perf_monitor.tscn"],
	[&"CameraRig", "res://actors/player/camera_rig.tscn"],
]
const PLAYER_SCENE := "res://actors/player/player.tscn"
const HUD_SCENE := preload("res://ui/hud/hud.tscn")
const PAUSE_SCENE := preload("res://ui/pause/pause_menu.tscn")
const RESULT_SCENE := preload("res://ui/result/result_screen.tscn")
const WORLD_LOAD_TIMEOUT := 120.0
const LOADING_RANGE_START := 0.25
const RESULT_DELAY_DEFEAT := 2.2
const RESULT_DELAY_VICTORY := 1.0

var hud: HUD
var player: Node3D = null
var _systems := {}
var _spawn_focus: Node3D
var _loading_layer: CanvasLayer
var _loading_view: LoadingView
var _pause_layer: CanvasLayer
var _pause_menu: PauseMenu
var _result_layer: CanvasLayer
var _result_screen: ResultScreen
var _fallback_camera: Camera3D = null
var _world_ready: bool = false
var _session_started: bool = false
var _player_announced: bool = false
var _load_timer: float = 0.0


func _ready() -> void:
	GameState.prepare_session()
	Disaster.stop_session()
	Pools.clear_all()
	WorldIndex.building_states.clear()
	PlayerInput.context = PlayerInput.Context.MENU
	_build_ui_layers()
	Events.loading_progress.connect(_on_loading_progress)
	Events.world_ready.connect(_on_world_ready)
	Events.player_spawned.connect(_on_player_spawned_event)
	Events.game_session_ended.connect(_on_session_ended)
	Events.player_entered_vehicle.connect(func(v: Node3D) -> void: _set_streamer_focus(v))
	Events.player_exited_vehicle.connect(func(_v: Node3D) -> void: _set_streamer_focus(player))
	var spawn := CityLayout.get_player_spawn()
	_spawn_focus = Node3D.new()
	_spawn_focus.name = "SpawnFocus"
	_spawn_focus.position = spawn
	add_child(_spawn_focus)
	GameState.focus_node = _spawn_focus
	for entry in SUBSYSTEMS:
		_spawn_subsystem(entry[0], entry[1])
	if not _systems.has(&"WeatherSystem"):
		_build_fallback_lighting()
	var streamer: Node = _systems.get(&"WorldStreamer")
	if streamer != null and streamer.has_method(&"load_initial_area"):
		if streamer.has_signal(&"initial_load_finished"):
			streamer.connect(&"initial_load_finished", _on_world_ready, CONNECT_ONE_SHOT)
		if streamer.has_method(&"set_focus"):
			streamer.call(&"set_focus", _spawn_focus)
		_loading_view.set_status("Генерация города…")
		streamer.call(&"load_initial_area", spawn)
	else:
		_build_fallback_ground()
		_loading_view.set_status("Подготовка…")
		_on_world_ready.call_deferred()


# ------------------------------------------------------------------ composition
func _spawn_subsystem(node_name: StringName, path: String) -> Node:
	if not ResourceLoader.exists(path):
		push_warning("Game: %s not found (%s) — skipped" % [node_name, path])
		return null
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("Game: %s failed to load (%s) — skipped" % [node_name, path])
		return null
	var inst := ps.instantiate()
	if inst == null:
		push_warning("Game: %s failed to instantiate — skipped" % node_name)
		return null
	inst.name = node_name
	add_child(inst)
	_systems[node_name] = inst
	return inst


## Returns a composed subsystem by node name (e.g. &"WorldStreamer") or null.
func get_subsystem(node_name: StringName) -> Node:
	var n: Node = _systems.get(node_name)
	return n if is_instance_valid(n) else null


func _build_ui_layers() -> void:
	hud = HUD_SCENE.instantiate() as HUD
	add_child(hud)
	_pause_layer = CanvasLayer.new()
	_pause_layer.name = "PauseLayer"
	_pause_layer.layer = 50
	_pause_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_pause_layer)
	_pause_menu = PAUSE_SCENE.instantiate() as PauseMenu
	_pause_layer.add_child(_pause_menu)
	_result_layer = CanvasLayer.new()
	_result_layer.name = "ResultLayer"
	_result_layer.layer = 60
	_result_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_result_layer)
	_result_screen = RESULT_SCENE.instantiate() as ResultScreen
	_result_layer.add_child(_result_screen)
	_loading_layer = CanvasLayer.new()
	_loading_layer.name = "LoadingLayer"
	_loading_layer.layer = 90
	_loading_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_loading_layer)
	_loading_view = LoadingView.new()
	_loading_layer.add_child(_loading_view)
	_loading_view.set_range(LOADING_RANGE_START, 1.0)


func _build_fallback_lighting() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.48, 0.7)
	sky_mat.sky_horizon_color = Color(0.66, 0.72, 0.78)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_density = 0.0009
	env.fog_light_color = Color(0.6, 0.66, 0.72)
	var we := WorldEnvironment.new()
	we.name = "FallbackEnvironment"
	we.environment = env
	add_child(we)
	Settings.register_environment(env)
	var sun := DirectionalLight3D.new()
	sun.name = "FallbackSun"
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.light_energy = 1.1
	add_child(sun)
	Settings.register_light(sun)
	Wind.set_ambient(Vector3(0.8, 0.0, -0.6), 3.0, 1.5)


func _build_fallback_ground() -> void:
	var ground := StaticBody3D.new()
	ground.name = "FallbackGround"
	ground.collision_layer = GameConst.LAYER_WORLD
	ground.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	ground.add_child(cs)
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000.0, 4000.0)
	mi.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.3, 0.38, 0.24)
	mat.roughness = 0.9
	mi.material_override = mat
	ground.add_child(mi)
	ground.position = Vector3(_spawn_focus.position.x, GameConst.GROUND_Y, _spawn_focus.position.z)
	add_child(ground)


# ------------------------------------------------------------------ loading → session start
func _process(delta: float) -> void:
	if _world_ready:
		return
	_load_timer += delta
	if _load_timer > WORLD_LOAD_TIMEOUT:
		push_warning("Game: world streamer did not finish the initial load in %d s — starting anyway" % int(WORLD_LOAD_TIMEOUT))
		_on_world_ready()


func _on_loading_progress(ratio: float, label: String) -> void:
	if _loading_view != null and is_instance_valid(_loading_view) and not _world_ready:
		_loading_view.set_progress(ratio, label)


func _on_world_ready() -> void:
	if _world_ready:
		return
	_world_ready = true
	_loading_view.set_progress(1.0, "Город готов")
	await _spawn_player()
	_start_session()


func _spawn_player() -> void:
	var spawn := CityLayout.get_player_spawn() + Vector3(0.0, 0.05, 0.0)
	var downtown := CityLayout.chunk_center(Vector2i(15, 15))
	var look := Vector3(downtown.x - spawn.x, 0.0, downtown.z - spawn.z)
	if not ResourceLoader.exists(PLAYER_SCENE):
		push_warning("Game: player scene not found (%s) — spectator camera only" % PLAYER_SCENE)
		_ensure_camera(spawn, look)
		return
	var ps := load(PLAYER_SCENE) as PackedScene
	var inst: Node = ps.instantiate() if ps != null else null
	if not (inst is Node3D):
		push_warning("Game: player scene could not be instantiated — spectator camera only")
		if inst != null:
			inst.free()
		_ensure_camera(spawn, look)
		return
	player = inst as Node3D
	player.name = "Player"
	player.position = spawn
	if look.length_squared() > 0.01:
		player.basis = Basis.looking_at(look.normalized(), Vector3.UP)
	add_child(player)
	GameState.player = player
	GameState.focus_node = player
	_set_streamer_focus(player)
	var rig: Node = get_subsystem(&"CameraRig")
	if rig != null and rig.has_method(&"set_target"):
		rig.call(&"set_target", player)
	# the player may announce itself in _ready or deferred; give it one frame
	await get_tree().process_frame
	if not _player_announced and is_instance_valid(player):
		Events.player_spawned.emit(player)
	await get_tree().process_frame
	if get_viewport().get_camera_3d() == null:
		push_warning("Game: no active camera after spawning the player — using a fallback camera")
		_ensure_camera(spawn, look)


func _ensure_camera(spawn: Vector3, look: Vector3) -> void:
	if _fallback_camera != null:
		return
	_fallback_camera = Camera3D.new()
	_fallback_camera.name = "FallbackCamera"
	_fallback_camera.position = spawn + Vector3(0.0, 1.7, 0.0) - look.normalized() * 4.0 + Vector3(0.0, 1.5, 0.0)
	add_child(_fallback_camera)
	var target := spawn + look.normalized() * 60.0 + Vector3(0.0, 8.0, 0.0)
	_fallback_camera.look_at(target, Vector3.UP)
	_fallback_camera.make_current()
	Settings.register_camera(_fallback_camera)
	GameState.active_camera = _fallback_camera
	if not is_instance_valid(player):
		GameState.focus_node = _fallback_camera


func _on_player_spawned_event(p: Node3D) -> void:
	if p == player or player == null:
		_player_announced = true


func _start_session() -> void:
	if _session_started:
		return
	_session_started = true
	if is_instance_valid(GameState.active_camera):
		Settings.register_camera(GameState.active_camera)
	Settings.apply_all()
	GameState.begin_play()
	if PlayerInput.context == PlayerInput.Context.MENU:
		PlayerInput.context = PlayerInput.Context.ON_FOOT
	hud.set_session_active(true)
	Events.game_session_started.emit()
	Disaster.start_session()
	_loading_view.finish_and_fade(0.7)


func _set_streamer_focus(target: Node3D) -> void:
	var streamer: Node = get_subsystem(&"WorldStreamer")
	if streamer != null and is_instance_valid(target) and streamer.has_method(&"set_focus"):
		streamer.call(&"set_focus", target)


# ------------------------------------------------------------------ pause / back / focus
func _unhandled_input(event: InputEvent) -> void:
	if GameState.mode == GameState.Mode.PLAYING and event.is_action_pressed(&"pause"):
		GameState.set_paused(true)
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_GO_BACK_REQUEST:
			_handle_back()
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			if GameState.mode == GameState.Mode.PLAYING and _session_started:
				GameState.set_paused(true)


func _handle_back() -> void:
	match GameState.mode:
		GameState.Mode.PLAYING:
			GameState.set_paused(true)
		GameState.Mode.PAUSED:
			_pause_menu.handle_back()
		GameState.Mode.RESULT:
			if _result_screen.visible:
				GameState.go_to_main_menu()
		_:
			GameState.go_to_main_menu()


# ------------------------------------------------------------------ result
func _on_session_ended(victory: bool, stats: Dictionary) -> void:
	hud.set_session_active(false)
	var delay := RESULT_DELAY_VICTORY if victory else RESULT_DELAY_DEFEAT
	get_tree().create_timer(delay, true, false, true).timeout.connect(func() -> void:
		if is_instance_valid(_result_screen) and GameState.mode == GameState.Mode.RESULT:
			_result_screen.show_result(victory, stats))


func _exit_tree() -> void:
	if Disaster.running:
		Disaster.stop_session()
	if GameState.mode != GameState.Mode.LOADING:
		PlayerInput.context = PlayerInput.Context.MENU

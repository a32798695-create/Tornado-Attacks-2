extends Node
## Autoload `GameState` — session flow, scene switching, global references, run statistics.
## OWNER: Agent 1 (Core). Public API below is a contract.

const SCENE_MAIN_MENU := "res://ui/main_menu/main_menu.tscn"
const SCENE_GAME := "res://game/game.tscn"
const SCENE_LOADING := "res://ui/loading/loading_screen.tscn"
const STATS_INTERVAL := 0.2          ## seconds between survival-statistics samples
const TELEPORT_DISTANCE := 40.0      ## displacement per sample above this is not "travelled"

enum Mode { MENU, LOADING, PLAYING, PAUSED, RESULT }

var mode: int = Mode.MENU
## The active player controller (Agent 6 `Player`) or null.
var player: Node3D = null
## The node the camera/streaming follows: the player or the vehicle being driven.
var focus_node: Node3D = null
## Active gameplay camera (Agent 6 CameraRig sets this).
var active_camera: Camera3D = null
## Session time in seconds since gameplay started (driven by Disaster).
var session_time: float = 0.0
## Run statistics shown on the result screen (see `reset_stats()` for the keys).
var stats: Dictionary = {}
## Result of the last finished session (true = survived).
var last_victory: bool = false


## Debug/automation user args (after `--` on the command line):
##   --screenshot=/abs/path.png --frames=N   capture the viewport after N frames, then quit
##   --phase=N        jump the disaster timeline to GameConst.DisasterPhase N when a session starts
##   --time-scale=X   Disaster.time_scale
##   --preset=N       force a graphics preset (no save)
##   --touch          force the on-screen touch controls on desktop (no mouse capture)
##   --menu=settings  open the settings screen right away in the main menu
##   --face-tornado   keep the gameplay camera turned toward the nearest tornado (screenshots)
var debug_args := {}
var _frame_counter: int = 0
var _stats_timer: float = 0.0
var _last_stats_pos: Vector3 = Vector3.INF


func _parse_debug_args() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			debug_args[kv[0]] = kv[1]
		elif a.begins_with("--"):
			debug_args[a.substr(2)] = "1"


## Side effects of the debug args; deferred so every autoload has finished `_ready` first.
func _apply_debug_args() -> void:
	if debug_args.has("preset"):
		Settings.set_preset(int(debug_args["preset"]), false)
	if debug_args.has("time-scale"):
		Disaster.time_scale = float(debug_args["time-scale"])


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Android back / iOS gestures are handled per screen (menu closes overlays, game pauses).
	get_tree().quit_on_go_back = false
	reset_stats()
	# Parsed right away so scenes can read `debug_args` in their own `_ready`.
	_parse_debug_args()
	_apply_debug_args.call_deferred()
	Events.game_session_started.connect(func() -> void:
		if debug_args.has("phase"):
			Disaster.force_phase.call_deferred(int(debug_args["phase"])))
	Events.player_spawned.connect(_on_player_spawned)
	Events.player_entered_vehicle.connect(func(v: Node3D) -> void: focus_node = v)
	Events.player_exited_vehicle.connect(func(_v: Node3D) -> void: focus_node = player)
	Events.player_died.connect(_on_player_died)
	Events.disaster_phase_changed.connect(_on_phase_changed)
	Events.building_destroyed.connect(func(_b: Node3D) -> void: _stat_add("buildings_destroyed", 1))
	Events.npc_died.connect(func(_n: Node3D) -> void: _stat_add("casualties", 1))


func _process(delta: float) -> void:
	if mode == Mode.PLAYING:
		_sample_stats(delta)
		if debug_args.has("face-tornado"):
			_face_tornado()
	if not debug_args.has("screenshot"):
		return
	_frame_counter += 1
	if _frame_counter == int(debug_args.get("frames", "90")):
		var img := get_viewport().get_texture().get_image()
		var path: String = debug_args["screenshot"]
		var err := img.save_png(path)
		print("screenshot saved: %s (%s) err=%d" % [path, img.get_size(), err])
		get_tree().quit()


## Scripts whose static caches hold objects; each exposes `static func release_cache()`.
const STATIC_CACHE_SCRIPTS: Array[String] = ["res://ui/common/ui_theme.gd", "res://core/city_layout.gd"]


func _exit_tree() -> void:
	# Static caches (UI theme and system fonts, the district noise) would otherwise outlive the
	# ObjectDB at shutdown. Loaded at runtime on purpose: a compile-time reference from this
	# autoload would keep those scripts alive past cleanup.
	for path in STATIC_CACHE_SCRIPTS:
		var script := load(path) as GDScript
		if script != null:
			script.call(&"release_cache")


func _face_tornado() -> void:
	if not is_instance_valid(active_camera) or not is_instance_valid(focus_node):
		return
	var src := Wind.get_nearest_source(focus_node.global_position)
	var rig := active_camera.get_parent()
	if src != null and rig != null and rig.has_method(&"look_toward"):
		rig.call(&"look_toward", src.global_position)


func reset_stats() -> void:
	stats = {
		"survival_time": 0.0,
		"buildings_destroyed": 0,
		"casualties": 0,
		"distance_travelled": 0.0,
		"max_wind_survived": 0.0,
		"closest_approach": INF,
		"death_cause": &"",
		"victory": false,
	}
	_last_stats_pos = Vector3.INF
	_stats_timer = 0.0


func _stat_add(key: String, amount: float) -> void:
	if mode != Mode.PLAYING and mode != Mode.PAUSED:
		return
	stats[key] = stats.get(key, 0.0) + amount


func record_stat_max(key: String, value: float) -> void:
	stats[key] = maxf(stats.get(key, 0.0), value)


func record_stat_min(key: String, value: float) -> void:
	stats[key] = minf(stats.get(key, INF), value)


## Samples wind at the player, closest approach to the funnel and distance travelled.
func _sample_stats(delta: float) -> void:
	_stats_timer -= delta
	if _stats_timer > 0.0:
		return
	_stats_timer = STATS_INTERVAL
	var target: Node3D = focus_node if is_instance_valid(focus_node) else player
	if not is_instance_valid(target):
		return
	var pos := target.global_position
	record_stat_max("max_wind_survived", Wind.get_wind(pos + Vector3(0.0, 1.0, 0.0)).length())
	var src := Wind.get_nearest_source(pos)
	if src != null:
		var d := Vector2(src.global_position.x - pos.x, src.global_position.z - pos.z).length()
		record_stat_min("closest_approach", d)
	if _last_stats_pos != Vector3.INF:
		var step := _last_stats_pos.distance_to(pos)
		if step < TELEPORT_DISTANCE:
			stats["distance_travelled"] = float(stats.get("distance_travelled", 0.0)) + step
	_last_stats_pos = pos


func start_new_game() -> void:
	reset_stats()
	session_time = 0.0
	mode = Mode.LOADING
	_leave_session()
	if ResourceLoader.exists(SCENE_LOADING):
		get_tree().change_scene_to_file(SCENE_LOADING)
	else:
		get_tree().change_scene_to_file(SCENE_GAME)


## «Ещё раз» on the result screen.
func restart_game() -> void:
	start_new_game()


func go_to_main_menu() -> void:
	mode = Mode.MENU
	_leave_session()
	get_tree().change_scene_to_file(SCENE_MAIN_MENU)


## Desktop «Выход».
func quit_game() -> void:
	Settings.save_settings()
	get_tree().quit()


## Called by the gameplay scene when it prepares a session (also when it is run directly).
func prepare_session() -> void:
	if mode != Mode.LOADING:
		reset_stats()
	mode = Mode.LOADING
	session_time = 0.0
	player = null
	focus_node = null
	get_tree().paused = false


## Called by the gameplay scene once the world is ready and the player (if any) exists.
func begin_play() -> void:
	mode = Mode.PLAYING
	_last_stats_pos = Vector3.INF


func set_paused(paused: bool) -> void:
	if mode != Mode.PLAYING and mode != Mode.PAUSED:
		return
	mode = Mode.PAUSED if paused else Mode.PLAYING
	get_tree().paused = paused
	PlayerInput.reset_touch()
	PlayerInput.set_mouse_captured(not paused and not PlayerInput.use_touch_controls())
	Events.pause_changed.emit(paused)


func end_session(victory: bool) -> void:
	if mode == Mode.RESULT or mode == Mode.MENU:
		return
	if mode == Mode.PAUSED:
		get_tree().paused = false
	mode = Mode.RESULT
	last_victory = victory
	stats["survival_time"] = session_time
	stats["victory"] = victory
	PlayerInput.reset_touch()
	PlayerInput.set_mouse_captured(false)
	Events.game_session_ended.emit(victory, stats)


func is_playing() -> bool:
	return mode == Mode.PLAYING


func is_in_session() -> bool:
	return mode == Mode.PLAYING or mode == Mode.PAUSED or mode == Mode.RESULT


## Tears down global state that would otherwise leak from a gameplay session into the next scene.
func _leave_session() -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	Disaster.stop_session()
	Pools.clear_all()
	player = null
	focus_node = null
	active_camera = null
	PlayerInput.context = PlayerInput.Context.MENU
	PlayerInput.reset_touch()
	PlayerInput.set_mouse_captured(false)


func _on_player_spawned(p: Node3D) -> void:
	player = p
	focus_node = p
	if mode == Mode.LOADING or mode == Mode.MENU:
		begin_play()


func _on_player_died(cause: StringName) -> void:
	stats["death_cause"] = cause
	end_session(false)


func _on_phase_changed(phase: int, _previous: int) -> void:
	if phase == GameConst.DisasterPhase.AFTERMATH and mode == Mode.PLAYING:
		end_session(true)

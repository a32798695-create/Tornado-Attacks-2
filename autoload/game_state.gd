extends Node
## Autoload `GameState` — session flow, scene switching, global references, run statistics.
## OWNER: Agent 1 (Core). Public API below is a contract.

const SCENE_MAIN_MENU := "res://ui/main_menu/main_menu.tscn"
const SCENE_GAME := "res://game/game.tscn"
const SCENE_LOADING := "res://ui/loading/loading_screen.tscn"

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
## Run statistics shown on the result screen.
var stats: Dictionary = {}


## Debug/automation user args (after `--` on the command line):
##   --screenshot=/abs/path.png --frames=N   capture the viewport after N frames, then quit
##   --phase=N        jump the disaster timeline to GameConst.DisasterPhase N when a session starts
##   --time-scale=X   Disaster.time_scale
##   --preset=N       force a graphics preset (no save)
var debug_args := {}
var _frame_counter: int = 0


func _parse_debug_args() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			debug_args[kv[0]] = kv[1]
	if debug_args.has("preset"):
		Settings.set_preset(int(debug_args["preset"]), false)
	if debug_args.has("time-scale"):
		Disaster.time_scale = float(debug_args["time-scale"])


func _process(_delta: float) -> void:
	if not debug_args.has("screenshot"):
		return
	_frame_counter += 1
	if _frame_counter == int(debug_args.get("frames", "90")):
		var img := get_viewport().get_texture().get_image()
		var path: String = debug_args["screenshot"]
		var err := img.save_png(path)
		print("screenshot saved: %s (%s) err=%d" % [path, img.get_size(), err])
		get_tree().quit()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_parse_debug_args.call_deferred()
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


func reset_stats() -> void:
	stats = {
		"survival_time": 0.0,
		"buildings_destroyed": 0,
		"casualties": 0,
		"distance_travelled": 0.0,
		"max_wind_survived": 0.0,
		"closest_approach": INF,
	}


func _stat_add(key: String, amount: float) -> void:
	stats[key] = stats.get(key, 0.0) + amount


func record_stat_max(key: String, value: float) -> void:
	stats[key] = maxf(stats.get(key, 0.0), value)


func record_stat_min(key: String, value: float) -> void:
	stats[key] = minf(stats.get(key, INF), value)


func start_new_game() -> void:
	reset_stats()
	session_time = 0.0
	mode = Mode.LOADING
	get_tree().paused = false
	if ResourceLoader.exists(SCENE_LOADING):
		get_tree().change_scene_to_file(SCENE_LOADING)
	else:
		get_tree().change_scene_to_file(SCENE_GAME)


func go_to_main_menu() -> void:
	mode = Mode.MENU
	player = null
	focus_node = null
	active_camera = null
	get_tree().paused = false
	get_tree().change_scene_to_file(SCENE_MAIN_MENU)


func set_paused(paused: bool) -> void:
	if mode != Mode.PLAYING and mode != Mode.PAUSED:
		return
	mode = Mode.PAUSED if paused else Mode.PLAYING
	get_tree().paused = paused
	Events.pause_changed.emit(paused)


func end_session(victory: bool) -> void:
	if mode == Mode.RESULT:
		return
	mode = Mode.RESULT
	stats["survival_time"] = session_time
	Events.game_session_ended.emit(victory, stats)


func is_playing() -> bool:
	return mode == Mode.PLAYING


func _on_player_spawned(p: Node3D) -> void:
	player = p
	focus_node = p
	mode = Mode.PLAYING


func _on_player_died(_cause: StringName) -> void:
	end_session(false)


func _on_phase_changed(phase: int, _previous: int) -> void:
	if phase == GameConst.DisasterPhase.AFTERMATH and mode == Mode.PLAYING:
		end_session(true)

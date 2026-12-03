extends Node
## Agent 7 probe: runs res://game/game.tscn headless and prints NPC / traffic statistics as RUN_LOG
## lines every 2 s (counts near the focus and in the camera view, state histogram, ragdolls, AI cost,
## knock-down causes, event counters). The disaster clock runs ×3 once the session has started so
## the sirens and the tornado arrive within a 1500-frame run:
##   tools/validate.sh res://ai --run res://tools/tests/agent7_game_probe.tscn 1500
## Duck-typed on purpose (groups + get_stats()), like game.gd: no compile-time AI class references.

const CLOCK_SCALE := 3.0
## A test vortex (agent7_test_wind_source.gd) appears at VORTEX_AT s, 170 m from the player, and
## crosses the street 60 m beside them at 12 m/s, so near-tornado behaviour (U-turns, ragdolls,
## injuries, abandoned cars) is exercised in the real city. `-- --no_vortex` disables it.
const VORTEX_AT := 30.0
const VORTEX_SCRIPT := "res://tools/tests/agent7_test_wind_source.gd"

var _t: float = 0.0
var _log_timer: float = 1.0
var _ev := {"panicked": 0, "ragdolled": 0, "died": 0, "screams": 0, "horns": 0, "abandoned": 0, "wrecked": 0}
var _peak_in_view: int = 0
var _peak_cars_in_view: int = 0
var _shot_done: bool = false
# AI cars seen inside the camera view (≤ 70 m), sampled every 0.25 s: ids per 2 s window and
# how often at least one is in the picture (window and whole calm phase).
var _view_sample_timer: float = 0.0
var _seen_cars := {}
var _win_samples: int = 0
var _win_hits: int = 0
var _calm_samples: int = 0
var _calm_hits: int = 0
var _vortex: Node3D = null


func _ready() -> void:
	Engine.max_fps = 30
	Events.npc_panicked.connect(_on_npc_event.bind("panicked"))
	Events.npc_ragdolled.connect(_on_npc_event.bind("ragdolled"))
	Events.npc_died.connect(_on_npc_event.bind("died"))
	Events.npc_scream.connect(_on_scream)
	Events.vehicle_horn.connect(_on_horn)
	Events.vehicle_abandoned.connect(_on_npc_event.bind("abandoned"))
	Events.vehicle_wrecked.connect(_on_wrecked)
	Events.sirens_started.connect(_on_sirens)
	var game := (load("res://game/game.tscn") as PackedScene).instantiate()
	add_child(game)


func _on_npc_event(_n: Node3D, key: String) -> void:
	_ev[key] += 1


func _on_scream(_p: Vector3) -> void:
	_ev["screams"] += 1


func _on_horn(_p: Vector3, _d: float) -> void:
	_ev["horns"] += 1


func _on_sirens() -> void:
	print("RUN_LOG event sirens_started t=%.1f" % _t)


func _on_wrecked(v: Node3D) -> void:
	_ev["wrecked"] += 1
	var drv := v.get_node_or_null(^"AIDriver")
	var mode: StringName = drv.call(&"get_mode_name") if drv != null else &"none"
	var body := v as RigidBody3D
	print("RUN_LOG event wrecked t=%.1f driver=%s speed=%.1f wind=%.1f" % [_t, mode,
		body.linear_velocity.length() if body != null else 0.0, Wind.get_wind(v.global_position).length()])


func _physics_process(delta: float) -> void:
	_t += delta
	if Disaster.elapsed > 0.5 and Disaster.time_scale < CLOCK_SCALE:
		Disaster.time_scale = CLOCK_SCALE
	if _vortex == null and _t >= VORTEX_AT and not GameState.debug_args.has("no_vortex") and is_instance_valid(GameState.focus_node):
		_spawn_vortex()
	if _vortex != null and is_instance_valid(GameState.player) and GameState.player.get("health") != null:
		GameState.player.set(&"health", 100.0)
	_view_sample_timer -= delta
	if _view_sample_timer <= 0.0:
		_view_sample_timer = 0.25
		_sample_view_cars()
	_log_timer -= delta
	if _log_timer <= 0.0:
		_log_timer = 2.0
		_report()
	# `-- --screenshot=/abs.png --frames=99999 --shot_at=<game seconds>`: capture at a game time;
	# with `--shot_wait_car` it waits (≤ 8 s more) for a driven car crossing the middle of the view.
	if not _shot_done and GameState.debug_args.has("shot_at") and _t >= float(GameState.debug_args["shot_at"]):
		var late := _t >= float(GameState.debug_args["shot_at"]) + 8.0
		if not GameState.debug_args.has("shot_wait_car") or late or _car_mid_view():
			_shot_done = true
			print("RUN_LOG shot t=%.1f car_in_frame=%s" % [_t, _car_mid_view()])
			_capture(String(GameState.debug_args.get("screenshot", "")))


func _car_mid_view() -> bool:
	var cam := get_viewport().get_camera_3d()
	if cam == null or not is_instance_valid(GameState.focus_node):
		return false
	var w := get_viewport().get_visible_rect().size.x
	for n in get_tree().get_nodes_in_group(GameConst.GROUP_VEHICLE):
		var v := n as Node3D
		if v == null or v.get_node_or_null(^"AIDriver") == null:
			continue
		var p := v.global_position + Vector3.UP
		if p.distance_to(GameState.focus_node.global_position) < 45.0 and cam.is_position_in_frustum(p):
			var x := cam.unproject_position(p).x
			if x > w * 0.2 and x < w * 0.8:
				return true
	return false


func _sample_view_cars() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or not is_instance_valid(GameState.focus_node):
		return
	var focus := GameState.focus_node.global_position
	var hit := false
	for n in get_tree().get_nodes_in_group(GameConst.GROUP_VEHICLE):
		var v := n as Node3D
		if v == null or v.get_node_or_null(^"AIDriver") == null:
			continue
		if v.global_position.distance_to(focus) < 70.0 and cam.is_position_in_frustum(v.global_position):
			_seen_cars[v.get_instance_id()] = true
			hit = true
	_win_samples += 1
	_win_hits += 1 if hit else 0
	if Disaster.phase == GameConst.DisasterPhase.CALM:
		_calm_samples += 1
		_calm_hits += 1 if hit else 0


func _capture(path: String) -> void:
	_report()
	await RenderingServer.frame_post_draw
	if path != "":
		var err := get_viewport().get_texture().get_image().save_png(path)
		print("screenshot saved: %s err=%d t=%.1f" % [path, err, _t])
	get_tree().quit()


func _spawn_vortex() -> void:
	var focus := GameState.focus_node.global_position
	var side := Vector3.RIGHT
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		side = cam.global_basis.x
		side.y = 0.0
		side = side.normalized()
	var ahead := Vector3(-side.z, 0.0, side.x)
	_vortex = Node3D.new()
	_vortex.set_script(load(VORTEX_SCRIPT))
	_vortex.name = "Agent7TestVortex"
	add_child(_vortex)
	_vortex.global_position = Vector3(focus.x, 0.0, focus.z) - side * 170.0 + ahead * 60.0
	_vortex.set(&"velocity", side * 12.0)
	print("RUN_LOG event test_vortex spawned t=%.1f at %s" % [_t, _vortex.global_position])


func _report() -> void:
	var focus := Vector3.ZERO
	if is_instance_valid(GameState.focus_node):
		focus = GameState.focus_node.global_position
	var cam := get_viewport().get_camera_3d()
	var near := 0
	var in_view := 0
	for n in get_tree().get_nodes_in_group(GameConst.GROUP_NPC):
		var p := n as Node3D
		if p == null or not p.visible:
			continue
		var d := p.global_position.distance_to(focus)
		if d < 60.0:
			near += 1
		if cam != null and d < 120.0 and cam.is_position_in_frustum(p.global_position + Vector3.UP):
			in_view += 1
	var cars := 0
	var moving := 0
	var cars_view := 0
	var modes := {}
	for n in get_tree().get_nodes_in_group(GameConst.GROUP_VEHICLE):
		var v := n as RigidBody3D
		var drv := v.get_node_or_null(^"AIDriver") if v != null else null
		if drv == null:
			continue
		cars += 1
		var m: StringName = drv.call(&"get_mode_name")
		modes[m] = int(modes.get(m, 0)) + 1
		if v.linear_velocity.length() > 2.0:
			moving += 1
		if cam != null and v.global_position.distance_to(focus) < 70.0 and cam.is_position_in_frustum(v.global_position):
			cars_view += 1
	_peak_in_view = maxi(_peak_in_view, in_view)
	_peak_cars_in_view = maxi(_peak_cars_in_view, cars_view)
	var nd := get_tree().get_first_node_in_group(&"npc_director")
	var td := get_tree().get_first_node_in_group(&"traffic_director")
	var ns: Dictionary = nd.call(&"get_stats") if nd != null else {}
	var ts: Dictionary = td.call(&"get_stats") if td != null else {}
	var rs: Dictionary = ns.get("ragdolls", {})
	var src := Wind.get_nearest_source(focus)
	print("RUN_LOG t=%.0f phase=%d preset=%d npc_target=%d traffic_target=%d | peds=%d near60=%d in_view=%d (peak %d) | cars=%d moving=%d in_view=%d (peak %d) modes=%s | wind=%.1f tornado_dist=%.0f" % [
		_t, Disaster.phase, Settings.preset, int(ns.get("target", -1)), int(ts.get("target", -1)),
		int(ns.get("active", 0)), near, in_view, _peak_in_view, cars, moving, cars_view, _peak_cars_in_view, modes,
		Wind.get_wind(focus + Vector3.UP).length(), src.global_position.distance_to(focus) if src != null else -1.0])
	print("RUN_LOG   traffic uturns=%d overtakes=%d abandoned=%d spawned=%d despawned=%d | cars through view (2 s)=%d coverage=%d%% calm_coverage=%d%%" % [int(ts.get("uturns", 0)),
		int(ts.get("overtakes", 0)), int(ts.get("abandoned", 0)), int(ts.get("spawned", 0)), int(ts.get("despawned", 0)),
		_seen_cars.size(), 100 * _win_hits / maxi(_win_samples, 1), 100 * _calm_hits / maxi(_calm_samples, 1)])
	_seen_cars.clear()
	_win_samples = 0
	_win_hits = 0
	print("RUN_LOG   states=%s ragdolls=%d/%d frozen=%d peak=%d denied=%d knock=%s | ped_ai avg=%.0fus max=%dus | drv_ai avg=%.0fus max=%dus | ev=%s" % [
		ns.get("states", {}), int(rs.get("active", 0)), int(rs.get("budget", 0)), int(rs.get("frozen", 0)),
		int(rs.get("peak", 0)), int(rs.get("denied", 0)), ns.get("knock", {}), float(ns.get("ai_avg_us", 0.0)),
		int(ns.get("ai_max_us", 0)), float(ts.get("ai_avg_us", 0.0)), int(ts.get("ai_max_us", 0)), _ev])

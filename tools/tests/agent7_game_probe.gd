extends Node
## Agent 7 probe: runs res://game/game.tscn headless and prints NPC / traffic statistics as RUN_LOG
## lines every 2 s (counts near the focus and in the camera view, state histogram, ragdolls, AI cost,
## event counters). The disaster clock runs ×3 once the session has started so the storm, the
## sirens and the tornado arrive within a 1500-frame run:
##   tools/validate.sh res://ai --run res://tools/tests/agent7_game_probe.tscn 1500

const CLOCK_SCALE := 3.0

var _t: float = 0.0
var _log_timer: float = 1.0
var _ev := {"panicked": 0, "ragdolled": 0, "died": 0, "screams": 0, "horns": 0, "abandoned": 0, "wrecked": 0}
var _max_ragdolls: int = 0


func _ready() -> void:
	Engine.max_fps = 30
	Events.npc_panicked.connect(func(_n: Node3D) -> void: _ev["panicked"] += 1)
	Events.npc_ragdolled.connect(func(_n: Node3D) -> void: _ev["ragdolled"] += 1)
	Events.npc_died.connect(func(_n: Node3D) -> void: _ev["died"] += 1)
	Events.npc_scream.connect(func(_p: Vector3) -> void: _ev["screams"] += 1)
	Events.vehicle_horn.connect(func(_p: Vector3, _d: float) -> void: _ev["horns"] += 1)
	Events.vehicle_abandoned.connect(func(_v: Node3D) -> void: _ev["abandoned"] += 1)
	Events.vehicle_wrecked.connect(func(_v: Node3D) -> void: _ev["wrecked"] += 1)
	Events.sirens_started.connect(func() -> void: print("RUN_LOG event sirens_started t=%.1f" % _t))
	var game := (load("res://game/game.tscn") as PackedScene).instantiate()
	add_child(game)


func _physics_process(delta: float) -> void:
	_t += delta
	if Disaster.elapsed > 0.5 and Disaster.time_scale < CLOCK_SCALE:
		Disaster.time_scale = CLOCK_SCALE
	_max_ragdolls = maxi(_max_ragdolls, RagdollPool.get_active_count())
	_log_timer -= delta
	if _log_timer <= 0.0:
		_log_timer = 2.0
		_report()


func _report() -> void:
	var focus := Vector3.ZERO
	if is_instance_valid(GameState.focus_node):
		focus = GameState.focus_node.global_position
	var cam := get_viewport().get_camera_3d()
	var near := 0
	var in_view := 0
	var min_y := INF
	var states := {}
	for p in Pedestrian.all:
		if not is_instance_valid(p):
			continue
		var n := p.get_state_name()
		states[n] = int(states.get(n, 0)) + 1
		min_y = minf(min_y, p.global_position.y)
		var d := p.global_position.distance_to(focus)
		if d < 60.0:
			near += 1
		if p.visible and cam != null and d < 120.0 and cam.is_position_in_frustum(p.global_position + Vector3.UP):
			in_view += 1
	var cars := 0
	var moving := 0
	var cars_view := 0
	var modes := {}
	for drv in AIDriver.all:
		if not is_instance_valid(drv) or not is_instance_valid(drv.vehicle):
			continue
		cars += 1
		var m := drv.get_mode_name()
		modes[m] = int(modes.get(m, 0)) + 1
		var v := drv.vehicle
		if v.linear_velocity.length() > 2.0:
			moving += 1
		if cam != null and v.global_position.distance_to(focus) < 150.0 and cam.is_position_in_frustum(v.global_position):
			cars_view += 1
	var rs := RagdollPool.get_stats()
	var ped_avg := float(Pedestrian.perf_usec_total) / float(maxi(Pedestrian.perf_ticks, 1))
	var drv_avg := float(AIDriver.perf_usec_total) / float(maxi(AIDriver.perf_ticks, 1))
	var src := Wind.get_nearest_source(focus)
	var tdist := src.global_position.distance_to(focus) if src != null else -1.0
	print("RUN_LOG t=%.0f phase=%d preset=%d focus=(%.0f,%.0f) peds=%d near60=%d in_view=%d min_y=%.1f | cars=%d moving=%d in_view=%d modes=%s | tornado_dist=%.0f" % [
		_t, Disaster.phase, Settings.preset, focus.x, focus.z, Pedestrian.all.size(), near, in_view,
		min_y if min_y < INF else 0.0, cars, moving, cars_view, modes, tdist])
	print("RUN_LOG   states=%s ragdolls=%d/%d frozen=%d peak=%d denied=%d | ped_ai avg=%.0fus max=%dus | drv_ai avg=%.0fus max=%dus | ev=%s" % [
		states, int(rs["active"]), int(rs["budget"]), int(rs["frozen"]), _max_ragdolls, int(rs["denied"]),
		ped_avg, Pedestrian.perf_max_usec, drv_avg, AIDriver.perf_max_usec, _ev])

class_name TornadoDirector
extends Node3D
## Spawns and drives the session's EF5 tornado from the disaster clock (OWNER: Agent 4).
##
##   TORNADO_FORMING  → spawn 1.5–2 km roughly upwind of the player, funnel descends over
##                      GameConst.TORNADO_FORMATION_DURATION (Events.tornado_spawned)
##   TORNADO_ACTIVE   → touchdown (Events.tornado_touchdown), the tornado roams (TornadoPathAI)
##   DISSIPATING      → rope-out, then Events.tornado_dissipated and removal
##   CALM (restart)   → any tornado is removed
## A scene that starts in a later phase (debug `--phase=N`) catches up on the next frame.
##
## menu_mode: a distant (~1.8 km) fully formed EF5 drifting slowly along the horizon of the menu
## camera — visual only (no wind source, no damage).

const TORNADO_SCENE := preload("res://tornado/tornado.tscn")

const SPAWN_MIN_DISTANCE := 1500.0
const SPAWN_MAX_DISTANCE := 2000.0
const SPAWN_WORLD_MARGIN := 230.0
const MENU_DRIFT_RANGE := 520.0

@export var menu_mode := false
@export var menu_distance := 1800.0
@export var menu_drift_speed := 6.0

## The current tornado (null when none).
var tornado: Tornado = null
var spawn_count := 0

var _rng := RandomNumberGenerator.new()
var _menu_origin := Vector3.ZERO
var _menu_right := Vector3.RIGHT
var _menu_offset := 0.0
var _menu_dir := 1.0
var _menu_wait_frames := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_rng.randomize()
	if menu_mode:
		return
	Events.disaster_phase_changed.connect(_on_phase_changed)
	_catch_up.call_deferred()


func _exit_tree() -> void:
	if tornado != null and is_instance_valid(tornado):
		tornado.kill()


func _process(_delta: float) -> void:
	if menu_mode:
		_process_menu()
		return
	if tornado == null or not is_instance_valid(tornado) or not Disaster.running:
		return
	# keep the funnel descent / rope-out locked to the disaster clock (respects Disaster.time_scale)
	match Disaster.phase:
		GameConst.DisasterPhase.TORNADO_FORMING:
			tornado.set_formation_progress(Disaster.get_phase_progress())
		GameConst.DisasterPhase.DISSIPATING:
			tornado.set_dissipation_progress(Disaster.get_phase_progress())


## Current tornado if it is alive and on the wind field, else null.
func get_active_tornado() -> Tornado:
	if tornado != null and is_instance_valid(tornado) and tornado.is_damaging():
		return tornado
	return null


# =====================================================================================
# Disaster phases
# =====================================================================================
func _catch_up() -> void:
	if not Disaster.running:
		return
	var p := Disaster.phase
	if p >= GameConst.DisasterPhase.TORNADO_FORMING and p <= GameConst.DisasterPhase.DISSIPATING:
		_apply_phase(p, true)
		if tornado != null and is_instance_valid(tornado):
			tornado.snap_visual()


func _on_phase_changed(phase: int, _previous: int) -> void:
	_apply_phase(phase, false)


func _apply_phase(phase: int, catching_up: bool) -> void:
	match phase:
		GameConst.DisasterPhase.CALM, GameConst.DisasterPhase.STORM_WARNING:
			_remove_tornado()
		GameConst.DisasterPhase.TORNADO_FORMING:
			_ensure_tornado()
			if catching_up:
				tornado.set_formation_progress(Disaster.get_phase_progress())
		GameConst.DisasterPhase.TORNADO_ACTIVE:
			_ensure_tornado()
			tornado.touchdown()
			if catching_up:
				tornado.set_age(Disaster.phase_time)
		GameConst.DisasterPhase.DISSIPATING:
			_ensure_tornado()
			if catching_up:
				tornado.set_age(GameConst.TORNADO_ACTIVE_DURATION)
			tornado.begin_dissipation(GameConst.TORNADO_DISSIPATE_DURATION / maxf(Disaster.time_scale, 0.01))
			if catching_up:
				tornado.set_dissipation_progress(Disaster.get_phase_progress())
		GameConst.DisasterPhase.AFTERMATH:
			if tornado != null and is_instance_valid(tornado) and tornado.stage != Tornado.LifeStage.DEAD:
				tornado.begin_dissipation(0.5)
				tornado.set_dissipation_progress(1.0)


func _ensure_tornado() -> void:
	if tornado != null and is_instance_valid(tornado) and tornado.stage != Tornado.LifeStage.DEAD:
		return
	var player_pos := _player_position()
	var spawn := pick_spawn_position(player_pos, Wind.ambient_direction, _rng)
	var target := player_pos
	tornado = TORNADO_SCENE.instantiate() as Tornado
	tornado.name = "Tornado%d" % spawn_count
	add_child(tornado)
	tornado.setup(spawn, target, _rng.randi())
	tornado.finished.connect(_on_tornado_finished)
	spawn_count += 1
	tornado.begin_formation(GameConst.TORNADO_FORMATION_DURATION / maxf(Disaster.time_scale, 0.01))


func _remove_tornado() -> void:
	if tornado != null and is_instance_valid(tornado):
		tornado.kill()


func _on_tornado_finished(t: Tornado) -> void:
	if t == tornado:
		tornado = null
	if is_instance_valid(t):
		t.queue_free()


func _player_position() -> Vector3:
	if is_instance_valid(GameState.player):
		return GameState.player.global_position
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	return CityLayout.get_player_spawn()


## Spawn point 1.5–2 km from `player_pos`, roughly upwind (the storm comes from where the
## ambient wind blows from), always inside the world with a margin.
static func pick_spawn_position(player_pos: Vector3, wind_dir: Vector3, rng: RandomNumberGenerator) -> Vector3:
	var upwind := Vector3(-wind_dir.x, 0.0, -wind_dir.z)
	if upwind.length_squared() < 0.0001:
		upwind = Vector3(-0.8, 0.0, 0.6)
	upwind = upwind.normalized()
	var lim := GameConst.WORLD_HALF_EXTENT - SPAWN_WORLD_MARGIN
	for attempt in 48:
		var spread := 0.35 + 0.05 * float(attempt)
		var dir := upwind.rotated(Vector3.UP, rng.randf_range(-spread, spread))
		var dist := rng.randf_range(SPAWN_MIN_DISTANCE, lerpf(SPAWN_MAX_DISTANCE, SPAWN_MIN_DISTANCE, float(attempt) / 48.0))
		var p := player_pos + dir * dist
		if absf(p.x) <= lim and absf(p.z) <= lim:
			return Vector3(p.x, GameConst.GROUND_Y, p.z)
	# fall back: the farthest in-bounds point on the upwind ray
	var best := Vector3(clampf(player_pos.x + upwind.x * SPAWN_MIN_DISTANCE, -lim, lim), GameConst.GROUND_Y, clampf(player_pos.z + upwind.z * SPAWN_MIN_DISTANCE, -lim, lim))
	return best


# =====================================================================================
# Menu background
# =====================================================================================
func _process_menu() -> void:
	if tornado == null:
		_menu_wait_frames += 1
		if _menu_wait_frames >= 2:
			_spawn_menu_tornado()
		return
	if not is_instance_valid(tornado):
		tornado = null
		return
	var dt := get_process_delta_time()
	_menu_offset += _menu_dir * menu_drift_speed * dt
	if absf(_menu_offset) > MENU_DRIFT_RANGE:
		_menu_offset = clampf(_menu_offset, -MENU_DRIFT_RANGE, MENU_DRIFT_RANGE)
		_menu_dir = -_menu_dir
	tornado.set_manual_motion(_menu_right * _menu_dir * menu_drift_speed)


func _spawn_menu_tornado() -> void:
	var cam_xf := CityLayout.get_menu_camera_transform()
	if is_instance_valid(GameState.active_camera):
		cam_xf = GameState.active_camera.global_transform
	elif get_viewport() != null and get_viewport().get_camera_3d() != null:
		cam_xf = get_viewport().get_camera_3d().global_transform
	var fwd := -cam_xf.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD
	_menu_right = fwd.cross(Vector3.UP).normalized()
	_menu_offset = _rng.randf_range(-200.0, 200.0)
	_menu_dir = 1.0 if _rng.randf() < 0.5 else -1.0
	_menu_origin = cam_xf.origin + fwd * menu_distance
	_menu_origin.y = GameConst.GROUND_Y
	tornado = TORNADO_SCENE.instantiate() as Tornado
	tornado.name = "MenuTornado"
	tornado.visual_only = true
	tornado.path_enabled = false
	add_child(tornado)
	tornado.setup(_menu_origin + _menu_right * _menu_offset, _menu_origin + fwd * 100.0, _rng.randi())
	tornado.set_profile(Tornado.VMAX_PEAK, 125.0)
	tornado.begin_formation(0.1)
	tornado.touchdown()
	tornado.set_manual_motion(_menu_right * _menu_dir * menu_drift_speed)
	tornado.snap_visual()

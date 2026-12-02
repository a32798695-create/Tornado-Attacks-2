class_name DestructionManager
extends Node3D
## Ultra-destruction orchestrator (OWNER: Agent 4). Instanced by game.tscn (A1).
##
## A staggered 12 Hz loop over every damaging Tornado (registered Wind sources):
##   * BuildingDamage   — progressive stages per building (windows → roof → walls → razed) via
##                        Building.set_damage_stage(), integrity, debris, furniture, events
##   * PropPromoter     — dormant MultiMesh props → rigid bodies (tornado + ambient storm wind),
##                        trees uproot/snap, poles bend/snap, power lines spark
##   * DebrisEjector    — large debris flung on ballistic arcs, some onto roads ahead of the player
##   * VehicleWrecker   — wakes parked vehicles, wrecks vehicles held in > 85 m/s wind for > 2 s
##   * DamageSwath      — districts crossed while unloaded look wiped out when they stream in
##   * ScourTrail       — flattened-dirt marks along the core path
## Everything spawns through Pools and respects Settings.q(&"max_debris").

const BuildingDamage := preload("res://destruction/building_damage.gd")
const PropPromoter := preload("res://destruction/prop_promoter.gd")
const DebrisEjector := preload("res://destruction/debris_ejector.gd")
const VehicleWrecker := preload("res://destruction/vehicle_wrecker.gd")
const DamageSwath := preload("res://destruction/damage_swath.gd")
const ScourTrail := preload("res://destruction/scour_trail.gd")

const TICK_HZ := 12.0
const VEHICLE_TICK_DIV := 3
const WAKE_INTERVAL := 1.0
const WAKE_CORE_FACTOR := 3.0
const WAKE_MARGIN := 40.0

@export var enabled := true

var buildings: BuildingDamage
var promoter: PropPromoter
var ejector: DebrisEjector
var wrecker: VehicleWrecker
var swath: DamageSwath
var scour: ScourTrail

var tick_count := 0
var tick_ms_avg := 0.0
var tick_ms_max := 0.0
var tick_ms_last := 0.0

var _acc := 0.0
var _time := 0.0
var _vehicle_acc := 0.0
var _wake_timer := 0.0
var _tornadoes: Array[Tornado] = []


func _ready() -> void:
	add_to_group(&"destruction_manager")
	process_mode = Node.PROCESS_MODE_PAUSABLE
	buildings = BuildingDamage.new()
	promoter = PropPromoter.new()
	ejector = DebrisEjector.new()
	wrecker = VehicleWrecker.new()
	swath = DamageSwath.new()
	scour = ScourTrail.new()
	scour.name = "ScourTrail"
	add_child(scour)
	Events.chunk_loaded.connect(_on_chunk_loaded)
	Events.game_session_started.connect(reset)


func _exit_tree() -> void:
	# the gameplay scene is going away: no pooled body or remnant may leak into the next scene
	Pools.clear_all()


## Clears every per-session state (new session).
func reset() -> void:
	buildings.reset()
	promoter.reset()
	ejector.reset()
	swath.reset()
	scour.reset()
	_acc = 0.0
	_vehicle_acc = 0.0


## Damaging tornadoes seen by the last tick.
func get_tornadoes() -> Array[Tornado]:
	return _tornadoes


func get_stats() -> Dictionary:
	return {
		"ticks": tick_count, "tick_ms_avg": tick_ms_avg, "tick_ms_max": tick_ms_max,
		"buildings": buildings.stats, "props": promoter.stats, "ejector": ejector.stats,
		"vehicles": wrecker.stats, "swath": swath.stats, "scour_marks": scour.marks_total,
	}


func _physics_process(delta: float) -> void:
	if not enabled:
		return
	_time += delta
	_acc += delta
	if _acc < 1.0 / TICK_HZ:
		return
	var dt := _acc
	_acc = 0.0
	_tick(dt)


func _tick(dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	tick_count += 1
	_collect_tornadoes()
	var focus := _focus_position()
	buildings.tick(dt, _time, _tornadoes, focus)
	promoter.tick(dt, _tornadoes, focus)
	ejector.tick(dt, _tornadoes, focus)
	_vehicle_acc += dt
	if tick_count % VEHICLE_TICK_DIV == 0:
		wrecker.tick(_vehicle_acc, _tornadoes, get_tree())
		_vehicle_acc = 0.0
	swath.record(dt, _tornadoes)
	swath.process_pending(buildings.touched_uids, _tornadoes)
	scour.update_trail(_tornadoes)
	_wake_timer -= dt
	if _wake_timer <= 0.0:
		_wake_timer = WAKE_INTERVAL
		for t in _tornadoes:
			Pools.wake_in_radius(t.global_position, t.get_core_radius() * WAKE_CORE_FACTOR + WAKE_MARGIN)
	tick_ms_last = float(Time.get_ticks_usec() - t0) / 1000.0
	tick_ms_max = maxf(tick_ms_max, tick_ms_last)
	tick_ms_avg = tick_ms_last if tick_count == 1 else lerpf(tick_ms_avg, tick_ms_last, 0.05)


func _collect_tornadoes() -> void:
	_tornadoes.clear()
	for s in Wind.get_sources():
		var t := s as Tornado
		if t != null and t.is_damaging():
			_tornadoes.append(t)


func _on_chunk_loaded(coord: Vector2i) -> void:
	swath.queue_chunk(coord)


func _focus_position() -> Vector3:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	if is_instance_valid(GameState.active_camera):
		return GameState.active_camera.global_position
	return CityLayout.get_player_spawn()

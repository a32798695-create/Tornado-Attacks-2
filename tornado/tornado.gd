class_name Tornado
extends Node3D
## EF5 tornado — a `Wind` source, its ground-track AI and the driver of the funnel visual.
## OWNER: Agent 4. Group `tornado`. Spawned by TornadoDirector (or directly by tests).
##
## Wind model (world space, Y up, cyclonic rotation = angular velocity +Y):
##   * tangential: modified Rankine vortex  v_t = Vmax·r/Rc (r < Rc),  Vmax·(Rc/r)^0.6 outside
##   * radial: strong near-surface inflow (boundary layer, reaches hundreds of metres) that turns
##     into an outward flow aloft (lofted debris is centrifuged out of the cloud)
##   * vertical: annular updraft peaking near 0.75·Rc, growing with height (lifts debris and cars)
##   * translation: the vortex is advected with the storm → the right-hand side is stronger
##   * multiple-vortex: 3–5 pulsing suction vortices orbit inside the core
##   * everything tapers to zero at the influence radius
## Contract (Wind source): sample_wind(pos), get_influence_radius(), get_core_radius(),
##   get_intensity(), get_velocity(), get_ef_rating().

signal finished(tornado: Tornado)

enum LifeStage { IDLE, FORMING, ACTIVE, DISSIPATING, DEAD }

const PathAI := preload("res://tornado/tornado_path_ai.gd")
const FallbackVisual := preload("res://tornado/tornado_fallback_visual.gd")
const VISUAL_SCENE_PATH := "res://art/tornado/tornado_visual.tscn"

const EF5_REFERENCE_VMAX := 135.0
const VMAX_TOUCHDOWN := 90.0
const VMAX_PEAK := 135.0
const CORE_TOUCHDOWN := 40.0
const CORE_WEDGE := 155.0
const CORE_MIN := 30.0
const CORE_MAX := 195.0
const GROWTH_TIME := 170.0              ## s after touchdown to reach the wedge / peak winds
const ROPE_CORE := 14.0
const ROPE_VMAX := 36.0
const OUTER_DECAY := 0.6                ## exponent of the outer Rankine profile
const INFLOW_RATIO := 0.42              ## peak inflow / Vmax
const INFLOW_DECAY := 0.5               ## inflow ∝ (Rc/r)^0.5 outside the core
const INFLOW_DEPTH := 65.0              ## m, e-folding depth of the inflow layer
const UPDRAFT_RATIO := 0.52             ## peak updraft / Vmax
const UPDRAFT_PEAK_X := 0.75            ## r/Rc of the updraft annulus
const UPDRAFT_RAMP_H := 45.0            ## m, updraft reaches full strength at this height
const UPDRAFT_CEILING := 480.0          ## m, updraft dies out above (keeps debris below the cloud)
const OUTFLOW_BASE := 170.0             ## m, the flow turns outward above this height
const OUTFLOW_RATIO := 0.3
const TRANSLATION_COUPLING := 0.9
const SUBVORTEX_ORBIT := 0.72           ## orbit radius / Rc
const SUBVORTEX_RADIUS := 0.13          ## suction vortex core / Rc
const SUBVORTEX_STRENGTH := 0.24        ## peak suction vortex swirl / Vmax
const SIZE_CHANGE_MIN := 20.0
const SIZE_CHANGE_MAX := 45.0
const DAMAGE_WIND_FLOOR := 26.0         ## m/s; get_damage_radius() = where the vortex drops below this
const MENU_INTENSITY := 1.0
const INFLUENCE_PER_CORE := 4.5         ## influence radius = 4.5·Rc, clamped:
const INFLUENCE_MIN := 380.0
const INFLUENCE_MAX := 900.0

## Visual only (main-menu background): no wind source, no damage.
@export var visual_only := false
## Steering by TornadoPathAI; tests may switch it off and use set_manual_motion().
@export var path_enabled := true
## Freeze Vmax / core radius (no growth or width events) — tests only.
@export var lock_profile := false

var stage: int = LifeStage.IDLE
## 0 = funnel still in the cloud, 1 = touching the ground.
var formation := 0.0
## Seconds since touchdown.
var age := 0.0
var vmax := VMAX_TOUCHDOWN
var core_radius := CORE_TOUCHDOWN
## Ground velocity of the vortex, m/s.
var translation := Vector3.ZERO
var path: PathAI = null
var visual: Node3D = null
var size_change_count := 0
var max_wind_sampled := 0.0

var _form_t := 0.0
var _form_duration := GameConst.TORNADO_FORMATION_DURATION
var _diss_t := 0.0
var _diss_duration := GameConst.TORNADO_DISSIPATE_DURATION
var _diss_vmax0 := VMAX_PEAK
var _diss_core0 := CORE_WEDGE
var _touch_t := 0.0
var _wind_scale := 0.0
var _pulse := 1.0
var _time := 0.0
var _size_factor := 1.0
var _size_factor_target := 1.0
var _size_timer := 25.0
var _manual_motion := false
var _manual_velocity := Vector3.ZERO
var _rng := RandomNumberGenerator.new()
var _noise := FastNoiseLite.new()
var _registered := false
# cached field parameters (refreshed every physics tick, read by sample_wind)
var _cx := 0.0
var _cy := 0.0
var _cz := 0.0
var _vmax_eff := 0.0
var _rc := CORE_TOUCHDOWN
var _r_inf := 0.0
var _r_inf2 := 0.0
var _taper_start := 0.0
var _trans := Vector3.ZERO
var _damage_radius := 0.0
var _damage_radius_timer := 0.0
var _sub_count := 0
var _sub_angle := PackedFloat32Array()
var _sub_pos := PackedVector2Array()
var _sub_strength := PackedFloat32Array()
var _sub_radius := 6.0
var _sub_reach2 := 0.0
# visual state
var _v_core := -1.0
var _v_intensity := -1.0
var _v_formation := -1.0
var _v_debris := false
var _v_layers := -1
var _v_has := {}


func _ready() -> void:
	add_to_group(GameConst.GROUP_TORNADO)
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_noise.seed = 9137
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.35
	_sub_angle.resize(5)
	_sub_pos.resize(5)
	_sub_strength.resize(5)
	for i in 5:
		_sub_angle[i] = TAU * float(i) / 5.0
	_create_visual()
	Events.quality_changed.connect(_on_quality_changed)
	_update_cache()


func _exit_tree() -> void:
	_unregister()


# =====================================================================================
# Life cycle (driven by TornadoDirector; tests may call these directly)
# =====================================================================================
## Places the tornado and plans its track towards `target` (the player's region).
func setup(spawn_pos: Vector3, target: Vector3, seed_value: int) -> void:
	_rng.seed = seed_value
	_noise.seed = seed_value & 0xffff
	global_position = Vector3(spawn_pos.x, GameConst.GROUND_Y, spawn_pos.z)
	reset_physics_interpolation()
	path = PathAI.new()
	path.setup(seed_value, global_position, target)
	_size_timer = _rng.randf_range(SIZE_CHANGE_MIN, SIZE_CHANGE_MAX)
	_update_cache()


## Funnel starts descending from the wall cloud (Events.tornado_spawned).
func begin_formation(duration: float = GameConst.TORNADO_FORMATION_DURATION) -> void:
	if stage != LifeStage.IDLE:
		return
	stage = LifeStage.FORMING
	_form_duration = maxf(duration, 0.1)
	_form_t = 0.0
	formation = 0.0
	if not visual_only:
		_register()
		Events.tornado_spawned.emit(self)


## Ground contact (Events.tornado_touchdown). Idempotent.
func touchdown() -> void:
	if stage == LifeStage.IDLE:
		begin_formation(0.1)
	if stage != LifeStage.FORMING:
		return
	stage = LifeStage.ACTIVE
	formation = 1.0
	_touch_t = 0.0
	if not visual_only:
		Events.tornado_touchdown.emit(self)


## Rope-out stage; emits Events.tornado_dissipated and `finished` when done.
func begin_dissipation(duration: float = GameConst.TORNADO_DISSIPATE_DURATION) -> void:
	if stage == LifeStage.IDLE or stage == LifeStage.FORMING:
		touchdown()
	if stage != LifeStage.ACTIVE:
		return
	stage = LifeStage.DISSIPATING
	_diss_t = 0.0
	_diss_duration = maxf(duration, 0.1)
	_diss_vmax0 = vmax
	_diss_core0 = core_radius


## Instantly ends the tornado (session reset).
func kill() -> void:
	if stage == LifeStage.DEAD:
		return
	stage = LifeStage.DEAD
	_unregister()
	finished.emit(self)


## Catch-up helpers for the director (debug `--phase=` or late scene start).
func set_formation_progress(p: float) -> void:
	if stage == LifeStage.FORMING:
		_form_t = clampf(p, 0.0, 1.0) * _form_duration


func set_dissipation_progress(p: float) -> void:
	if stage == LifeStage.DISSIPATING:
		_diss_t = clampf(p, 0.0, 1.0) * _diss_duration


## Pretend the tornado has been on the ground for `seconds` (growth state).
func set_age(seconds: float) -> void:
	age = maxf(seconds, 0.0)
	_touch_t = maxf(_touch_t, age)
	_advance_profile(0.0)
	_update_cache()


## Test/menu helper: fixed Vmax and core radius (also sets lock_profile).
func set_profile(vmax_value: float, core_value: float) -> void:
	lock_profile = true
	vmax = vmax_value
	core_radius = core_value
	_update_cache()


## Overrides the path AI with a constant ground velocity (menu drift, tests).
func set_manual_motion(velocity: Vector3) -> void:
	_manual_motion = true
	_manual_velocity = Vector3(velocity.x, 0.0, velocity.z)


func is_damaging() -> bool:
	return not visual_only and (stage == LifeStage.FORMING or stage == LifeStage.ACTIVE or stage == LifeStage.DISSIPATING)


func is_touching_down() -> bool:
	return stage == LifeStage.ACTIVE or (stage == LifeStage.DISSIPATING and formation > 0.5)


func get_heading() -> Vector3:
	if translation.length_squared() > 0.01:
		return Vector3(translation.x, 0.0, translation.z).normalized()
	return path.heading if path != null else Vector3.RIGHT


# =====================================================================================
# Wind-source contract
# =====================================================================================
func get_influence_radius() -> float:
	return _r_inf if is_damaging() else 0.0


func get_core_radius() -> float:
	return core_radius


## 0..1 relative to the EF5 reference peak (135 m/s).
func get_intensity() -> float:
	if visual_only:
		return MENU_INTENSITY
	return clampf(vmax * _wind_scale / EF5_REFERENCE_VMAX, 0.0, 1.0)


func get_velocity() -> Vector3:
	return translation


func get_ef_rating() -> int:
	if visual_only:
		return 5
	return Aero.ef_rating(get_peak_ground_wind())


## Current maximum tangential wind incl. formation/rope-out scaling and pulses, m/s.
func get_effective_vmax() -> float:
	return _vmax_eff


## Strongest near-ground wind anywhere in the vortex right now, m/s.
func get_peak_ground_wind() -> float:
	return _vmax_eff * (1.0 + SUBVORTEX_STRENGTH * 0.5) + _trans.length()


## Radius (m) inside which the vortex alone exceeds DAMAGE_WIND_FLOOR (structural damage possible).
func get_damage_radius() -> float:
	return _damage_radius


## Wind contribution of this vortex at `pos` (m/s). Hot path: no allocations.
func sample_wind(pos: Vector3) -> Vector3:
	if _vmax_eff <= 0.0:
		return Vector3.ZERO
	var dx := pos.x - _cx
	var dz := pos.z - _cz
	var r2 := dx * dx + dz * dz
	if r2 >= _r_inf2:
		return Vector3.ZERO
	var r := sqrt(r2) + 0.001
	var inv_r := 1.0 / r
	var ux := dx * inv_r
	var uz := dz * inv_r
	var h := maxf(pos.y - _cy, 0.0)
	var x := r / _rc
	var v := _vmax_eff
	# --- tangential (modified Rankine) ---
	var vt := v * x if x < 1.0 else v * pow(x, -OUTER_DECAY)
	var hf := 0.82 + 0.18 * minf(h / 15.0, 1.0)
	if h > 250.0:
		hf *= maxf(1.0 - (h - 250.0) / 900.0, 0.35)
	vt *= hf
	# --- radial: inflow in the boundary layer, outflow aloft ---
	var vin := v * INFLOW_RATIO * (x if x < 1.0 else pow(x, -INFLOW_DECAY))
	var vr := -vin * exp(-h / INFLOW_DEPTH)
	if h > OUTFLOW_BASE:
		var o := clampf((h - OUTFLOW_BASE) / 220.0, 0.0, 1.0)
		vr += v * OUTFLOW_RATIO * o * exp(-(x - 1.2) * (x - 1.2) * 0.5)
	# --- updraft annulus growing with height ---
	var xa := x - UPDRAFT_PEAK_X
	var vu := v * UPDRAFT_RATIO * exp(-xa * xa * 1.6) * (0.3 + 0.7 * minf(h / UPDRAFT_RAMP_H, 1.0))
	if h > UPDRAFT_CEILING:
		vu *= maxf(1.0 - (h - UPDRAFT_CEILING) / 350.0, 0.0)
	# tangent for angular velocity +Y: t = Y × r̂ = (r̂.z, 0, -r̂.x)
	var wx := uz * vt + ux * vr
	var wz := -ux * vt + uz * vr
	# --- multiple-vortex: suction vortices orbiting inside the core ---
	if _sub_count > 0 and x < 1.7:
		for i in _sub_count:
			var sp := _sub_pos[i]
			var ddx := dx - sp.x
			var ddz := dz - sp.y
			var d2 := ddx * ddx + ddz * ddz
			if d2 > _sub_reach2:
				continue
			var d := sqrt(d2) + 0.001
			var s := _sub_strength[i]
			var sv := s * (d / _sub_radius if d < _sub_radius else _sub_radius / d)
			wx += (ddz / d) * sv
			wz += (-ddx / d) * sv
			vu += sv * 0.35
	# --- translation (storm advection → right-side asymmetry) and outer taper ---
	var taper := 1.0
	if r > _taper_start:
		var k := clampf((r - _taper_start) / (_r_inf - _taper_start), 0.0, 1.0)
		taper = 1.0 - k * k * (3.0 - 2.0 * k)
	return Vector3((wx + _trans.x) * taper, vu * taper, (wz + _trans.z) * taper)


## Cheap analytic estimate of the near-ground wind speed at `pos` (no sub-vortices),
## used for pre-filtering (prop promotion, damage swath). Slightly optimistic on purpose.
func estimate_ground_speed(pos: Vector3) -> float:
	if _vmax_eff <= 0.0:
		return 0.0
	var dx := pos.x - _cx
	var dz := pos.z - _cz
	var r := sqrt(dx * dx + dz * dz)
	if r >= _r_inf:
		return 0.0
	var taper := 1.0
	if r > _taper_start:
		var k := clampf((r - _taper_start) / (_r_inf - _taper_start), 0.0, 1.0)
		taper = 1.0 - k * k * (3.0 - 2.0 * k)
	return (profile_ground_speed(r, _vmax_eff, _rc) + _trans.length()) * taper


## Near-ground (≈5 m) horizontal wind speed of the vortex profile at distance r (no taper).
static func profile_ground_speed(r: float, vmax_value: float, rc: float) -> float:
	var x := r / maxf(rc, 1.0)
	var vt := vmax_value * (x if x < 1.0 else pow(x, -OUTER_DECAY)) * 0.88
	var vin := vmax_value * INFLOW_RATIO * (x if x < 1.0 else pow(x, -INFLOW_DECAY)) * 0.93
	return sqrt(vt * vt + vin * vin)


## Influence radius (m) used by the field for a given core radius.
static func influence_for_core(rc: float) -> float:
	return clampf(rc * INFLUENCE_PER_CORE, INFLUENCE_MIN, INFLUENCE_MAX)


# =====================================================================================
# Simulation
# =====================================================================================
func _physics_process(delta: float) -> void:
	if stage == LifeStage.IDLE or stage == LifeStage.DEAD:
		return
	_time += delta
	_advance_life(delta)
	if stage == LifeStage.DEAD:
		return
	_advance_profile(delta)
	_advance_motion(delta)
	_advance_subvortices(delta)
	_update_cache()


func _process(_delta: float) -> void:
	_update_visual()


func _advance_life(delta: float) -> void:
	match stage:
		LifeStage.FORMING:
			_form_t += delta
			formation = clampf(_form_t / _form_duration, 0.0, 1.0)
			_wind_scale = 0.12 + 0.5 * smoothstep(0.55, 1.0, formation)
			if formation >= 1.0:
				touchdown()
		LifeStage.ACTIVE:
			age += delta
			_touch_t += delta
			formation = 1.0
			_wind_scale = lerpf(0.62, 1.0, smoothstep(0.0, 4.0, _touch_t))
		LifeStage.DISSIPATING:
			_diss_t += delta
			var p := clampf(_diss_t / _diss_duration, 0.0, 1.0)
			_wind_scale = 1.0 - smoothstep(0.55, 1.0, p)
			formation = 1.0 - smoothstep(0.72, 1.0, p)
			if p >= 1.0:
				_finish_dissipation()


func _advance_profile(delta: float) -> void:
	_pulse = 0.94 + 0.08 * _noise.get_noise_1d(_time) + 0.07 * pow(maxf(sin(_time * 0.21), 0.0), 6.0)
	if stage == LifeStage.DISSIPATING:
		var p := clampf(_diss_t / _diss_duration, 0.0, 1.0)
		vmax = lerpf(_diss_vmax0, ROPE_VMAX, smoothstep(0.0, 0.7, p))
		core_radius = lerpf(_diss_core0, ROPE_CORE, smoothstep(0.0, 0.6, p))
		return
	if lock_profile or visual_only:
		return
	var g := smoothstep(0.0, GROWTH_TIME, age) if stage == LifeStage.ACTIVE else 0.0
	var vmax_base := lerpf(VMAX_TOUCHDOWN, VMAX_PEAK, g)
	var core_base := lerpf(CORE_TOUCHDOWN, CORE_WEDGE, g)
	if stage == LifeStage.ACTIVE:
		_size_timer -= delta
		if _size_timer <= 0.0:
			_size_timer = _rng.randf_range(SIZE_CHANGE_MIN, SIZE_CHANGE_MAX)
			_size_factor_target = _rng.randf_range(0.68, 1.32)
			size_change_count += 1
			if not visual_only:
				Events.tornado_size_changed.emit(self, clampf(core_base * _size_factor_target, CORE_MIN, CORE_MAX))
		_size_factor = move_toward(_size_factor, _size_factor_target, delta * 0.035)
	core_radius = clampf(core_base * _size_factor, CORE_MIN, CORE_MAX)
	# a contracting vortex spins up (angular momentum), an expanding one slows a little
	vmax = clampf(vmax_base * clampf(pow(1.0 / _size_factor, 0.25), 0.92, 1.08), VMAX_TOUCHDOWN * 0.9, VMAX_PEAK * 1.05)


func _advance_motion(delta: float) -> void:
	var speed_scale := 1.0
	if stage == LifeStage.FORMING:
		speed_scale = 0.6
	elif stage == LifeStage.DISSIPATING:
		speed_scale = 0.5
	if _manual_motion:
		translation = _manual_velocity
	elif path_enabled and path != null:
		translation = path.step(delta, global_position, _player_position(), speed_scale)
		if path.heading_changed:
			Events.tornado_path_changed.emit(self, path.heading)
	else:
		translation = Vector3.ZERO
	if translation.length_squared() > 0.0:
		var p := global_position + translation * delta
		if not visual_only:
			p = PathAI.clamp_to_world(p)
		p.y = GameConst.GROUND_Y
		global_position = p


func _advance_subvortices(delta: float) -> void:
	var rc := maxf(core_radius, 5.0)
	_sub_count = 0 if rc < 36.0 or stage == LifeStage.FORMING else (3 if rc < 80.0 else (4 if rc < 125.0 else 5))
	var orbit := rc * SUBVORTEX_ORBIT
	var v := vmax * _wind_scale * _pulse
	var omega := 0.55 * v / maxf(orbit, 1.0)
	_sub_radius = maxf(rc * SUBVORTEX_RADIUS, 3.0)
	_sub_reach2 = (_sub_radius * 4.0) * (_sub_radius * 4.0)
	for i in _sub_count:
		_sub_angle[i] = wrapf(_sub_angle[i] + omega * delta, 0.0, TAU)
		_sub_pos[i] = Vector2(cos(_sub_angle[i]) * orbit, sin(_sub_angle[i]) * orbit)
		var life := clampf(0.5 + 0.5 * sin(_time * 0.9 + float(i) * 2.1), 0.0, 1.0)
		_sub_strength[i] = SUBVORTEX_STRENGTH * v * life


func _update_cache() -> void:
	if not is_inside_tree():
		return
	var gp := global_position
	_cx = gp.x
	_cy = gp.y
	_cz = gp.z
	_vmax_eff = vmax * _wind_scale * _pulse if is_damaging() else 0.0
	_rc = maxf(core_radius, 5.0)
	_r_inf = influence_for_core(core_radius) * (0.55 + 0.45 * clampf(_wind_scale * 1.3, 0.0, 1.0))
	_r_inf2 = _r_inf * _r_inf
	_taper_start = _r_inf * 0.55
	_trans = translation * TRANSLATION_COUPLING
	_damage_radius_timer -= 1.0
	if _damage_radius_timer <= 0.0:
		_damage_radius_timer = 20.0
		_damage_radius = _solve_damage_radius()


func _solve_damage_radius() -> float:
	if _vmax_eff <= 0.0:
		return 0.0
	var probe := Vector3(_cx, _cy, _cz)
	var lo := 0.0
	var hi := _r_inf
	if estimate_ground_speed(probe + Vector3(hi * 0.999, 0.0, 0.0)) >= DAMAGE_WIND_FLOOR:
		return hi
	for _i in 18:
		var mid := (lo + hi) * 0.5
		if estimate_ground_speed(probe + Vector3(mid, 0.0, 0.0)) >= DAMAGE_WIND_FLOOR:
			lo = mid
		else:
			hi = mid
	return lo


func _finish_dissipation() -> void:
	stage = LifeStage.DEAD
	formation = 0.0
	_wind_scale = 0.0
	_vmax_eff = 0.0
	_unregister()
	_update_visual()
	if not visual_only:
		Events.tornado_dissipated.emit(self)
	finished.emit(self)


func _register() -> void:
	if _registered:
		return
	_registered = true
	_update_cache()
	Wind.register_source(self)


func _unregister() -> void:
	if not _registered:
		return
	_registered = false
	Wind.unregister_source(self)


func _player_position() -> Vector3:
	if is_instance_valid(GameState.player):
		return GameState.player.global_position
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	return CityLayout.get_player_spawn()


# =====================================================================================
# Visual
# =====================================================================================
func _create_visual() -> void:
	if ResourceLoader.exists(VISUAL_SCENE_PATH):
		visual = Assets.instantiate_tornado_visual()
	if visual == null:
		visual = FallbackVisual.new()
	visual.name = "Visual"
	add_child(visual)
	for m: StringName in [&"set_core_radius", &"set_intensity", &"set_formation", &"set_layers", &"set_ground_debris"]:
		_v_has[m] = visual.has_method(m)
	_apply_layers()
	snap_visual()


## Pushes the current state to the visual and skips its parameter smoothing
## (after spawning, catching up to a later phase, or a profile jump).
func snap_visual() -> void:
	_update_visual()
	if visual != null and visual.has_method(&"snap_parameters"):
		visual.call(&"snap_parameters")


func _apply_layers() -> void:
	var n := int(Settings.q(&"tornado_layers"))
	if n != _v_layers and _v_has.get(&"set_layers", false):
		_v_layers = n
		visual.call(&"set_layers", n)


func _on_quality_changed(_preset: int) -> void:
	_apply_layers()


func _update_visual() -> void:
	if visual == null:
		return
	var intensity := get_intensity()
	var form := formation
	var debris := is_touching_down() and (visual_only or _wind_scale > 0.3)
	if absf(core_radius - _v_core) > 0.25 and _v_has.get(&"set_core_radius", false):
		_v_core = core_radius
		visual.call(&"set_core_radius", core_radius)
	if absf(intensity - _v_intensity) > 0.005 and _v_has.get(&"set_intensity", false):
		_v_intensity = intensity
		visual.call(&"set_intensity", intensity)
	if absf(form - _v_formation) > 0.002 and _v_has.get(&"set_formation", false):
		_v_formation = form
		visual.call(&"set_formation", form)
	if debris != _v_debris and _v_has.get(&"set_ground_debris", false):
		_v_debris = debris
		visual.call(&"set_ground_debris", debris)
	if stage == LifeStage.DEAD:
		visual.visible = false

extends Node
## Autoload `Wind` — the single wind field of the world.
## OWNER: Agent 5 (Weather). Agent 4 registers tornadoes as wind sources.
##
## EVERYTHING that is pushed by air asks this node: `Wind.get_wind(world_pos) -> Vector3` (m/s).
##   wind = ambient storm wind (prevailing direction + global gust envelope + gust fronts sweeping
##          downwind across the city + cheap travelling turbulence + outflow surge ring)
##        + Σ sources (tornado vortex: tangential + radial inflow + updraft)
##
## Performance: get_wind() is called hundreds of times per physics frame (Pools, NPCs, vehicles).
## Everything that only depends on time is cached once per frame in _process(); the per-call work
## is a handful of multiply-adds, at most MAX_FRONTS short loops, a few sin() and one sqrt() while
## an outflow is active. No allocations (Vector3 is a value type).
##
## A wind source is any Node3D implementing:
##   func sample_wind(pos: Vector3) -> Vector3     # m/s contribution at pos
##   func get_influence_radius() -> float          # beyond this the contribution is ~0
##   func get_core_radius() -> float
##   func get_intensity() -> float                 # 0..1 (relative to EF5 peak)
##
## Every frame this node publishes global shader uniforms (declared in project.godot):
##   wind_direction (vec3, unit), wind_strength (0..1), wind_speed (m/s, ambient wind at the focus
##   incl. passing gust fronts), tornado_position (vec3), tornado_radius (m), tornado_intensity (0..1)

## Maximum number of simultaneous gust fronts.
const MAX_FRONTS := 3
## Default time constant (s) of set_ambient() transitions.
const DEFAULT_BLEND_TIME := 3.0
## Wind speed that maps to wind_strength = 1 in shaders.
const STRENGTH_FULL_SPEED := 35.0

## Prevailing ambient wind direction (unit, horizontal). Storms in the plains blow from SW to NE.
## Current (smoothed) value — set targets with set_ambient().
var ambient_direction: Vector3 = Vector3(0.8, 0.0, -0.6).normalized()
## Mean ambient wind speed, m/s (current, smoothed).
var ambient_speed: float = 2.5
## Gust amplitude, m/s (current, smoothed). Peaks reach roughly ambient_speed + 1.6 * gust_amplitude.
var gust_amplitude: float = 1.0
## Gust noise frequency (Hz-ish).
var gust_frequency: float = 0.25
## Overall storm intensity 0..1, written by the weather system (A5); read by anyone.
var storm_intensity: float = 0.0

var _target_direction: Vector3 = ambient_direction
var _target_speed: float = 2.5
var _target_gusts: float = 1.0
var _blend_time: float = DEFAULT_BLEND_TIME

var _sources: Array[Node3D] = []
var _time: float = 0.0
var _noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()

# ---- per-frame cache used by the hot path ------------------------------------------------------
var _dir_x: float = 0.8
var _dir_z: float = -0.6
var _base_speed: float = 2.5      # ambient speed + global gust envelope
var _gust_scale: float = 1.0      # current gust amplitude
var _ph1: float = 0.0
var _ph2: float = 0.0
var _ph3: float = 0.0

# ---- gust fronts: bands perpendicular to the wind that sweep downwind ---------------------------
var _front_count: int = 0
var _front_pos := PackedFloat32Array()        # along-wind coordinate of the band centre (m)
var _front_speed := PackedFloat32Array()      # m/s downwind
var _front_inv_width := PackedFloat32Array()  # 1 / half-width (1/m)
var _front_strength := PackedFloat32Array()   # m/s added at the band centre
var _front_k := PackedFloat32Array()          # lateral wave number (rad/m)
var _front_phase := PackedFloat32Array()
var _next_front_in: float = 5.0

# ---- outflow surge: an expanding ring of radial wind (RFD / gust front of the supercell) --------
var _outflow_x: float = 0.0
var _outflow_z: float = 0.0
var _outflow_radius: float = 0.0
var _outflow_speed: float = 0.0
var _outflow_inv_width: float = 0.0
var _outflow_strength: float = 0.0
var _outflow_peak: float = 0.0
var _outflow_age: float = 0.0
var _outflow_duration: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_noise.seed = 4242
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 1.0
	_rng.seed = 90210
	# packed arrays are value types: resize each member directly
	_front_pos.resize(MAX_FRONTS)
	_front_speed.resize(MAX_FRONTS)
	_front_inv_width.resize(MAX_FRONTS)
	_front_strength.resize(MAX_FRONTS)
	_front_k.resize(MAX_FRONTS)
	_front_phase.resize(MAX_FRONTS)
	_update_frame_cache()


func _process(delta: float) -> void:
	_time += delta
	_blend_toward_targets(delta)
	_update_fronts(delta)
	_update_outflow(delta)
	_update_frame_cache()
	_publish_shader_globals()


## Smoothly change the ambient wind (called by the weather timeline). The current values ease
## toward the targets with time constant `blend_time` seconds; pass 0 to jump immediately.
func set_ambient(direction: Vector3, speed: float, gusts: float, blend_time: float = DEFAULT_BLEND_TIME) -> void:
	var d := Vector3(direction.x, 0.0, direction.z)
	if d.length_squared() > 0.0001:
		_target_direction = d.normalized()
	_target_speed = maxf(speed, 0.0)
	_target_gusts = maxf(gusts, 0.0)
	_blend_time = maxf(blend_time, 0.0)
	if _blend_time <= 0.0:
		ambient_direction = _target_direction
		ambient_speed = _target_speed
		gust_amplitude = _target_gusts
		_update_frame_cache()


## Target values the ambient wind is easing toward: {direction, speed, gusts}.
func get_ambient_target() -> Dictionary:
	return {"direction": _target_direction, "speed": _target_speed, "gusts": _target_gusts}


## Starts an outflow surge: a ring of radial wind expanding from `center` at `speed` m/s,
## `strength` m/s at its crest, fading out over `duration` seconds (supercell RFD / gust front).
func trigger_outflow(center: Vector3, strength: float = 15.0, speed: float = 16.0, duration: float = 40.0, width: float = 90.0) -> void:
	_outflow_x = center.x
	_outflow_z = center.z
	_outflow_radius = 0.0
	_outflow_speed = maxf(speed, 0.1)
	_outflow_inv_width = 1.0 / maxf(width, 1.0)
	_outflow_peak = maxf(strength, 0.0)
	_outflow_strength = _outflow_peak
	_outflow_age = 0.0
	_outflow_duration = maxf(duration, 0.1)


## Stops a travelling outflow ring at once (new session / timeline reset).
func cancel_outflow() -> void:
	_outflow_strength = 0.0
	_outflow_peak = 0.0


## True while an outflow ring is still travelling.
func is_outflow_active() -> bool:
	return _outflow_strength > 0.0


func register_source(source: Node3D) -> void:
	if source != null and not _sources.has(source):
		_sources.append(source)


func unregister_source(source: Node3D) -> void:
	_sources.erase(source)


func get_sources() -> Array[Node3D]:
	_prune()
	return _sources


## Nearest registered source (tornado) or null.
func get_nearest_source(pos: Vector3) -> Node3D:
	_prune()
	var best: Node3D = null
	var best_d := INF
	for s in _sources:
		var d := s.global_position.distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = s
	return best


## Ambient (storm) wind only, with spatially-coherent turbulent gusts, gust fronts and outflow.
func get_ambient_wind(pos: Vector3) -> Vector3:
	var along := pos.x * _dir_x + pos.z * _dir_z
	var across := pos.z * _dir_x - pos.x * _dir_z
	var speed := _base_speed
	# gust fronts sweeping downwind
	for i in _front_count:
		var x := (along - _front_pos[i]) * _front_inv_width[i]
		if x > -1.0 and x < 1.0:
			var b := 1.0 - x * x
			speed += _front_strength[i] * b * b * (0.75 + 0.25 * sin(across * _front_k[i] + _front_phase[i]))
	# cheap travelling turbulence (incommensurate sines instead of 3D noise)
	var t1 := sin(along * 0.043 + across * 0.017 - _ph1)
	var t2 := sin(across * 0.061 - along * 0.012 + _ph2)
	speed += _gust_scale * 0.25 * (t1 * 0.6 + t2 * 0.4)
	var swirl := _gust_scale * 0.3 * sin(along * 0.071 + across * 0.049 + _ph3)
	var w := Vector3(_dir_x * maxf(speed, 0.0) - _dir_z * swirl, _gust_scale * 0.04 * t2, _dir_z * maxf(speed, 0.0) + _dir_x * swirl)
	# outflow surge ring
	if _outflow_strength > 0.0:
		var dx := pos.x - _outflow_x
		var dz := pos.z - _outflow_z
		var d := sqrt(dx * dx + dz * dz)
		var xr := (d - _outflow_radius) * _outflow_inv_width
		if xr > -1.0 and xr < 1.0 and d > 1.0:
			var br := 1.0 - xr * xr
			var s := _outflow_strength * br * br / d
			w.x += dx * s
			w.z += dz * s
	return w


## Total wind at a world position, m/s.
func get_wind(pos: Vector3) -> Vector3:
	var w := get_ambient_wind(pos)
	for s in _sources:
		if not is_instance_valid(s):
			continue
		var r: float = s.get_influence_radius()
		var dx := pos.x - s.global_position.x
		var dz := pos.z - s.global_position.z
		if dx * dx + dz * dz < r * r:
			w += s.sample_wind(pos)
	return w


func get_wind_speed(pos: Vector3) -> float:
	return get_wind(pos).length()


## Wind seen by something inside a shelter (protection 0..1 from WorldIndex).
func get_sheltered_wind(pos: Vector3) -> Vector3:
	return get_wind(pos) * (1.0 - WorldIndex.get_protection_at(pos))


func get_time() -> float:
	return _time


func _prune() -> void:
	for i in range(_sources.size() - 1, -1, -1):
		if not is_instance_valid(_sources[i]):
			_sources.remove_at(i)


func _blend_toward_targets(delta: float) -> void:
	var k := 1.0 if _blend_time <= 0.0 else 1.0 - exp(-delta / _blend_time)
	ambient_speed = lerpf(ambient_speed, _target_speed, k)
	gust_amplitude = lerpf(gust_amplitude, _target_gusts, k)
	var a_cur := atan2(ambient_direction.z, ambient_direction.x)
	var a_tgt := atan2(_target_direction.z, _target_direction.x)
	var a := lerp_angle(a_cur, a_tgt, k)
	ambient_direction = Vector3(cos(a), 0.0, sin(a))


func _update_frame_cache() -> void:
	# slow natural veering of the storm wind (±10° at full storm)
	var veer := _noise.get_noise_2d(_time * 0.02, 37.0) * 0.18 * clampf(storm_intensity + 0.2, 0.0, 1.0)
	var a := atan2(ambient_direction.z, ambient_direction.x) + veer
	_dir_x = cos(a)
	_dir_z = sin(a)
	var g := _noise.get_noise_2d(_time * gust_frequency * 10.0, 0.0) * 0.5 + 0.5
	_gust_scale = gust_amplitude
	_base_speed = ambient_speed + gust_amplitude * 0.6 * g
	_ph1 = _time * (1.3 + ambient_speed * 0.05)
	_ph2 = _time * 0.9
	_ph3 = _time * 1.7


func _focus_position() -> Vector3:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	if is_instance_valid(GameState.active_camera):
		return GameState.active_camera.global_position
	return Vector3.ZERO


func _update_fronts(delta: float) -> void:
	var focus := _focus_position()
	var focus_along := focus.x * _dir_x + focus.z * _dir_z
	# advance and retire
	var i := 0
	while i < _front_count:
		_front_pos[i] += _front_speed[i] * delta
		if _front_pos[i] > focus_along + 600.0 or _front_pos[i] < focus_along - 1200.0:
			_remove_front(i)
		else:
			i += 1
	# spawn: more frequent and stronger as the storm grows
	_next_front_in -= delta
	if _next_front_in <= 0.0:
		_next_front_in = _rng.randf_range(7.0, 16.0) / (0.6 + storm_intensity)
		if gust_amplitude > 1.5 and _front_count < MAX_FRONTS:
			var n := _front_count
			_front_pos[n] = focus_along - _rng.randf_range(250.0, 450.0)
			_front_speed[n] = ambient_speed * 0.9 + _rng.randf_range(4.0, 8.0)
			_front_inv_width[n] = 1.0 / _rng.randf_range(35.0, 110.0)
			_front_strength[n] = gust_amplitude * _rng.randf_range(0.7, 1.1)
			_front_k[n] = _rng.randf_range(0.01, 0.03)
			_front_phase[n] = _rng.randf_range(0.0, TAU)
			_front_count += 1


func _remove_front(i: int) -> void:
	var last := _front_count - 1
	if i != last:
		_front_pos[i] = _front_pos[last]
		_front_speed[i] = _front_speed[last]
		_front_inv_width[i] = _front_inv_width[last]
		_front_strength[i] = _front_strength[last]
		_front_k[i] = _front_k[last]
		_front_phase[i] = _front_phase[last]
	_front_count = last


func _update_outflow(delta: float) -> void:
	if _outflow_peak <= 0.0:
		return
	_outflow_age += delta
	_outflow_radius += _outflow_speed * delta
	var life := 1.0 - _outflow_age / _outflow_duration
	if life <= 0.0:
		_outflow_strength = 0.0
		_outflow_peak = 0.0
		return
	# quick build-up during the first seconds, then linear decay
	_outflow_strength = _outflow_peak * life * clampf(_outflow_age / 3.0, 0.0, 1.0)


func _publish_shader_globals() -> void:
	var focus := _focus_position()
	var aw := get_ambient_wind(focus)
	var spd := Vector2(aw.x, aw.z).length()
	RenderingServer.global_shader_parameter_set(&"wind_direction", Vector3(_dir_x, 0.0, _dir_z))
	RenderingServer.global_shader_parameter_set(&"wind_speed", spd)
	RenderingServer.global_shader_parameter_set(&"wind_strength", clampf(spd / STRENGTH_FULL_SPEED, 0.0, 1.0))
	var t := get_nearest_source(focus)
	if t != null:
		RenderingServer.global_shader_parameter_set(&"tornado_position", t.global_position)
		RenderingServer.global_shader_parameter_set(&"tornado_radius", float(t.get_core_radius()))
		RenderingServer.global_shader_parameter_set(&"tornado_intensity", float(t.get_intensity()))
	else:
		RenderingServer.global_shader_parameter_set(&"tornado_intensity", 0.0)

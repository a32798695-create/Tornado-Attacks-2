extends Node
## Autoload `Wind` — the single wind field of the world.
## OWNER: Agent 5 (Weather). Agent 4 registers tornadoes as wind sources.
##
## EVERYTHING that is pushed by air asks this node: `Wind.get_wind(world_pos) -> Vector3` (m/s).
##   wind = ambient storm wind (prevailing direction + turbulent gusts)
##        + Σ sources (tornado vortex: tangential + radial inflow + updraft)
##
## A wind source is any Node3D implementing:
##   func sample_wind(pos: Vector3) -> Vector3     # m/s contribution at pos
##   func get_influence_radius() -> float          # beyond this the contribution is ~0
##   func get_core_radius() -> float
##   func get_intensity() -> float                 # 0..1 (relative to EF5 peak)
##
## Every frame this node publishes global shader uniforms (declared in project.godot):
##   wind_direction (vec3, unit), wind_strength (0..1), wind_speed (m/s),
##   tornado_position (vec3), tornado_radius (m), tornado_intensity (0..1)

## Prevailing ambient wind direction (unit, horizontal). Storms in the plains blow from SW to NE.
var ambient_direction: Vector3 = Vector3(0.8, 0.0, -0.6).normalized()
## Mean ambient wind speed, m/s.
var ambient_speed: float = 2.5
## Gust amplitude, m/s (added on top of the mean, noise-modulated).
var gust_amplitude: float = 1.0
## Gust noise frequency (Hz-ish).
var gust_frequency: float = 0.25
## Overall storm intensity 0..1, written by the weather system (A5); read by anyone.
var storm_intensity: float = 0.0

var _sources: Array[Node3D] = []
var _time: float = 0.0
var _noise := FastNoiseLite.new()
var _turb := FastNoiseLite.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_noise.seed = 4242
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 1.0
	_turb.seed = 777
	_turb.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_turb.frequency = 0.02


func _process(delta: float) -> void:
	_time += delta
	_publish_shader_globals()


## Smoothly change the ambient wind (called by the weather timeline).
func set_ambient(direction: Vector3, speed: float, gusts: float) -> void:
	var d := Vector3(direction.x, 0.0, direction.z)
	if d.length_squared() > 0.0001:
		ambient_direction = d.normalized()
	ambient_speed = maxf(speed, 0.0)
	gust_amplitude = maxf(gusts, 0.0)


func register_source(source: Node3D) -> void:
	if not _sources.has(source):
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


## Ambient (storm) wind only, with spatially-coherent turbulent gusts.
func get_ambient_wind(pos: Vector3) -> Vector3:
	var g := _noise.get_noise_2d(_time * gust_frequency * 10.0, 0.0) * 0.5 + 0.5          # global gust envelope 0..1
	var local := _turb.get_noise_3d(pos.x, pos.z, _time * 4.0)                            # local turbulence -1..1
	var speed := ambient_speed + gust_amplitude * (g + local * 0.35)
	var side := Vector3(-ambient_direction.z, 0.0, ambient_direction.x)
	var swirl := _turb.get_noise_3d(pos.z + 100.0, pos.x, _time * 3.0) * gust_amplitude * 0.3
	return ambient_direction * maxf(speed, 0.0) + side * swirl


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


func _publish_shader_globals() -> void:
	RenderingServer.global_shader_parameter_set(&"wind_direction", ambient_direction)
	var gust := _noise.get_noise_2d(_time * gust_frequency * 10.0, 0.0) * 0.5 + 0.5
	var spd := ambient_speed + gust_amplitude * gust
	RenderingServer.global_shader_parameter_set(&"wind_speed", spd)
	RenderingServer.global_shader_parameter_set(&"wind_strength", clampf(spd / 35.0, 0.0, 1.0))
	_prune()
	var focus := GameState.focus_node.global_position if is_instance_valid(GameState.focus_node) else Vector3.ZERO
	var t := get_nearest_source(focus)
	if t != null:
		RenderingServer.global_shader_parameter_set(&"tornado_position", t.global_position)
		RenderingServer.global_shader_parameter_set(&"tornado_radius", float(t.get_core_radius()))
		RenderingServer.global_shader_parameter_set(&"tornado_intensity", float(t.get_intensity()))
	else:
		RenderingServer.global_shader_parameter_set(&"tornado_intensity", 0.0)

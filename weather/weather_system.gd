class_name WeatherSystem
extends Node3D
## Weather, sky and lighting director (Agent 5) — res://weather/weather_system.tscn.
##
## Owns the WorldEnvironment (Environment + procedural storm Sky), the sun, the sky fill light,
## rain/hail (weather/rain.tscn), lightning (weather/lightning.gd) and, on Forward+ with
## volumetric fog, a rain-curtain FogVolume toward the mesocyclone. Every frame it eases the
## weather toward the targets of the current disaster phase (Disaster.phase / storm time /
## Disaster.get_phase_progress()) and publishes the global shader uniforms storm_intensity,
## rain_intensity, wetness and lightning_flash, plus Wind.storm_intensity and Wind.set_ambient().
##
## menu_mode: ignores the timeline and shows the full storm immediately, lightning every 3–8 s,
## mostly around the (menu) tornado.
##
## Public read-only state: storm, sky_storm, rain_amount, hail_amount, wetness, flash.
## Public API: snap_to_targets(), strike(ground_pos, intensity), flash_sky(intensity),
##             get_storm_direction(), get_environment(), get_lightning(), get_rain().

const SKY_SHADER_PATH := "res://weather/shaders/storm_sky.gdshader"
const RAIN_SCENE_PATH := "res://weather/rain.tscn"
const GROUP := &"weather_system"
const SUN_ELEVATION_DEG := 45.0
const SUN_AZIMUTH_DEG := 135.0          ## to-sun direction in the XZ plane (x = cos, z = sin)
const CLOUD_BASE := 750.0               ## m, storm cloud base used for wall-cloud geometry
const WALL_CLOUD_RADIUS := 700.0        ## m
const VIRTUAL_STORM_DISTANCE := 1800.0  ## mesocyclone distance before a tornado exists
const LAYERS_BY_QUALITY: Array[int] = [1, 2, 4, 6]       ## Mobile renderer, sub-pass clouds
const FULL_RES_LAYERS: Array[int] = [2, 2, 2, 3]         ## Forward+, clouds in the full-res pass
const SKY_QUARTER := 0
const SKY_HALF := 1
const SKY_FULL := 2
const PREVAILING_WIND := Vector3(0.8, 0.0, -0.6)

@export var menu_mode := false

var world_environment: WorldEnvironment
var environment: Environment
var sky: Sky
var sky_material: ShaderMaterial
var sun: DirectionalLight3D
var fill_light: DirectionalLight3D
var rain: WeatherRain
var lightning: LightningSystem
var rain_curtain: FogVolume

## Smoothed state (read-only for other code).
var storm: float = 0.0          ## storm_intensity 0..1 (gameplay / audio scale)
var sky_storm: float = 0.0      ## visual calm → supercell blend
var rain_amount: float = 0.0
var hail_amount: float = 0.0
var wetness: float = 0.0
var flash: float = 0.0
var green: float = 0.0
var wall: float = 0.0
var mammatus: float = 0.0
var sun_vis: float = 1.0
var coverage: float = 0.38
var aftermath: float = 0.0

# targets (recomputed every frame from the timeline)
var _t_storm := 0.0
var _t_sky := 0.0
var _t_rain := 0.0
var _t_hail := 0.0
var _t_green := 0.0
var _t_wall := 0.0
var _t_mammatus := 0.0
var _t_sun := 1.0
var _t_cover := 0.38
var _t_after := 0.0
var _t_wet := 0.0
var _t_wind_speed := 2.8
var _t_wind_gusts := 0.9

var _snap_pending := false
var _sky_mode := -1
var _noise_size := 0
var _cam: Camera3D = null
var _tornado: Node3D = null
var _has_tornado := false
var _meso_refresh := 0.0
var _meso_pos := Vector3.ZERO
var _meso_dist := VIRTUAL_STORM_DISTANCE
var _home_dir := Vector3(-0.8, 0.0, 0.6)   # where the storm comes from (upwind)
var _storm_dir := Vector3(-0.8, 0.0, 0.6)  # smoothed horizontal direction camera → mesocyclone
var _wall_spin := 0.0
var _cloud_offset := Vector2.ZERO
var _cloud_time := 0.0
var _fog_color := Color(0.72, 0.8, 0.9)


func _ready() -> void:
	add_to_group(GROUP)
	_home_dir = -PREVAILING_WIND.normalized()
	_storm_dir = _home_dir
	_build_environment()
	_build_lights()
	_build_rain()
	_build_lightning()
	_build_rain_curtain()
	_apply_quality()
	Events.quality_changed.connect(_on_quality_changed)
	Events.disaster_phase_changed.connect(_on_phase_changed)
	_cam = _find_camera()
	_update_mesocyclone(1.0)
	_compute_targets()
	snap_to_targets()


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"storm_intensity", 0.0)
	RenderingServer.global_shader_parameter_set(&"rain_intensity", 0.0)
	RenderingServer.global_shader_parameter_set(&"wetness", 0.0)
	RenderingServer.global_shader_parameter_set(&"lightning_flash", 0.0)
	Wind.storm_intensity = 0.0


# ------------------------------------------------------------------ public API
## Jump every smoothed value to its current target (forced phases, menu, first frame).
func snap_to_targets() -> void:
	storm = _t_storm
	sky_storm = _t_sky
	rain_amount = _t_rain
	hail_amount = _t_hail
	green = _t_green
	wall = _t_wall
	mammatus = _t_mammatus
	sun_vis = _t_sun
	coverage = _t_cover
	aftermath = _t_after
	wetness = _t_wet
	Wind.set_ambient(_wind_direction(), _t_wind_speed, _t_wind_gusts, 0.0)


## Cloud-to-ground strike at a world position (e.g. scripted events, tests).
func strike(ground_pos: Vector3, intensity: float = 1.0) -> void:
	lightning.strike_at(ground_pos, intensity)


## In-cloud flash toward the mesocyclone.
func flash_sky(intensity: float = 0.6) -> void:
	var cam_pos := _camera_position()
	lightning.flash_at(cam_pos + _storm_dir * minf(_meso_dist, 1500.0) + Vector3(0.0, CLOUD_BASE, 0.0), intensity)


## Horizontal unit vector from the camera toward the mesocyclone / tornado.
func get_storm_direction() -> Vector3:
	return _storm_dir


func get_environment() -> Environment:
	return environment


func get_lightning() -> LightningSystem:
	return lightning


func get_rain() -> WeatherRain:
	return rain


# ------------------------------------------------------------------ construction
func _build_environment() -> void:
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	sky = Sky.new()
	sky_material = ShaderMaterial.new()
	sky.sky_material = sky_material
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_white = 6.0
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_height = 2.0
	environment.glow_intensity = 0.6
	environment.glow_bloom = 0.02
	environment.glow_hdr_threshold = 1.1
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	environment.adjustment_enabled = true
	environment.volumetric_fog_anisotropy = 0.3
	environment.volumetric_fog_ambient_inject = 0.5
	environment.volumetric_fog_sky_affect = 0.0
	world_environment = WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	add_child(world_environment)


func _build_lights() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
	add_child(sun)
	var el := deg_to_rad(SUN_ELEVATION_DEG)
	var az := deg_to_rad(SUN_AZIMUTH_DEG)
	var to_sun := Vector3(cos(el) * cos(az), sin(el), cos(el) * sin(az))
	sun.global_basis = Basis.looking_at(-to_sun, Vector3.UP)
	fill_light = DirectionalLight3D.new()
	fill_light.name = "SkyFill"
	fill_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	fill_light.shadow_enabled = false
	fill_light.light_energy = 0.0
	add_child(fill_light)
	fill_light.global_basis = Basis.looking_at(Vector3(0.25, -1.0, -0.2).normalized(), Vector3.FORWARD)


func _build_rain() -> void:
	var ps := load(RAIN_SCENE_PATH) as PackedScene
	rain = ps.instantiate() as WeatherRain
	rain.lens_drops_enabled = not menu_mode
	add_child(rain)


func _build_lightning() -> void:
	lightning = LightningSystem.new()
	lightning.name = "Lightning"
	add_child(lightning)


func _build_rain_curtain() -> void:
	rain_curtain = FogVolume.new()
	rain_curtain.name = "RainCurtain"
	rain_curtain.top_level = true
	rain_curtain.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
	rain_curtain.size = Vector3(120.0, 160.0, 120.0)
	var fm := FogMaterial.new()
	fm.density = 0.0
	fm.albedo = Color(0.62, 0.66, 0.66)
	fm.edge_fade = 0.5
	fm.height_falloff = 0.008
	rain_curtain.material = fm
	rain_curtain.visible = false
	add_child(rain_curtain)


## Seamless noise generated synchronously (no async placeholder frames), mipmapped for the horizon.
func _make_noise_textures(tex_size: int) -> void:
	var fbm := FastNoiseLite.new()
	fbm.seed = 1337
	fbm.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fbm.frequency = 5.0 / float(tex_size)
	fbm.fractal_type = FastNoiseLite.FRACTAL_FBM
	fbm.fractal_octaves = 5
	var cell := FastNoiseLite.new()
	cell.seed = 4711
	cell.noise_type = FastNoiseLite.TYPE_CELLULAR
	cell.frequency = 8.0 / float(tex_size)
	cell.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	cell.fractal_type = FastNoiseLite.FRACTAL_FBM
	cell.fractal_octaves = 2
	sky_material.set_shader_parameter(&"noise_fbm", _noise_texture(fbm, tex_size))
	sky_material.set_shader_parameter(&"noise_cell", _noise_texture(cell, tex_size))


static func _noise_texture(noise: FastNoiseLite, tex_size: int) -> ImageTexture:
	var img := noise.get_seamless_image(tex_size, tex_size, false, false, 0.1, true)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## The sky shader is authored with quarter-res sub-pass clouds (Low); SKY_HALF patches the half-res
## sub-pass in (Mobile Medium+), SKY_FULL evaluates the clouds in the main pass (Forward+).
func _sky_shader(mode: int) -> Shader:
	var base := load(SKY_SHADER_PATH) as Shader
	if base == null or mode == SKY_QUARTER:
		return base
	var s := Shader.new()
	if mode == SKY_FULL:
		s.code = base.code.replace("#define SKY_FULL_RES 0", "#define SKY_FULL_RES 1")
	else:
		s.code = base.code.replace("#define SKY_HALF_RES 0", "#define SKY_HALF_RES 1")
	return s


## Fresh Sky resource (drops any cached radiance / sub-pass state after a quality change).
func _new_sky(radiance: Sky.RadianceSize) -> void:
	sky = Sky.new()
	sky.sky_material = sky_material
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = radiance
	environment.sky = sky


func _apply_quality() -> void:
	var sq := clampi(int(Settings.q(&"sky_quality")), 0, LAYERS_BY_QUALITY.size() - 1)
	var mode := SKY_QUARTER
	if Settings.is_forward_plus():
		mode = SKY_FULL
	elif sq >= 1:
		mode = SKY_HALF
	if sky_material.shader == null or mode != _sky_mode:
		_sky_mode = mode
		sky_material.shader = _sky_shader(mode)
	sky_material.set_shader_parameter(&"layers", FULL_RES_LAYERS[sq] if mode == SKY_FULL else LAYERS_BY_QUALITY[sq])
	_new_sky(Sky.RADIANCE_SIZE_64 if sq <= 1 else Sky.RADIANCE_SIZE_128)
	var tex_size := 256 if sq <= 1 else 512
	if tex_size != _noise_size:
		_noise_size = tex_size
		_make_noise_textures(tex_size)
	Settings.apply_environment(environment)
	Settings.apply_directional_light(sun)
	fill_light.visible = sq >= 1
	rain_curtain.visible = environment.volumetric_fog_enabled
	rain.refresh_quality()


func _on_quality_changed(_preset: int) -> void:
	if not is_inside_tree():
		return
	_apply_quality()


func _on_phase_changed(new_phase: int, _previous: int) -> void:
	# also fires while the scene is being torn down (stop_session on exit / scene change)
	if menu_mode or not is_inside_tree():
		return
	if Disaster.is_forcing or new_phase == GameConst.DisasterPhase.CALM:
		_snap_pending = true
	var cam_pos := _camera_position()
	match new_phase:
		GameConst.DisasterPhase.CALM:
			Wind.cancel_outflow()
		GameConst.DisasterPhase.STORM_WARNING:
			# the storm's leading gust front reaches the camera ~10 s after the sirens
			Wind.trigger_outflow(cam_pos + _home_dir * 260.0, 9.0, 24.0, 28.0, 80.0)
		GameConst.DisasterPhase.TORNADO_FORMING:
			# rear-flank downdraft surge spreading out from the mesocyclone side
			Wind.trigger_outflow(cam_pos + _storm_dir * minf(_meso_dist, 700.0), 14.0, 24.0, 60.0, 110.0)
		GameConst.DisasterPhase.TORNADO_ACTIVE:
			var center := _meso_pos if _meso_dist < 1000.0 else cam_pos + _storm_dir * 600.0
			Wind.trigger_outflow(center, 16.0, 22.0, 50.0, 90.0)
			if not Disaster.is_forcing:
				lightning.strike_at(_meso_pos + Vector3(randf_range(-250.0, 250.0), 0.0, randf_range(-250.0, 250.0)), 1.0)


# ------------------------------------------------------------------ per frame
func _process(delta: float) -> void:
	var dt := delta if menu_mode else delta * Disaster.time_scale
	_cam = _find_camera()
	_update_mesocyclone(delta)
	_compute_targets()
	if _snap_pending:
		_snap_pending = false
		snap_to_targets()
	else:
		_ease(dt)
	_update_wetness(dt)
	_drive_wind()
	_drive_lightning()
	flash = lightning.get_flash()
	_update_lights()
	_update_fog()
	_update_sky(dt)
	_update_rain(delta)
	_publish_globals()


func _compute_targets() -> void:
	if menu_mode:
		_set_targets(1.0, 1.0, 0.75, 0.0, 0.9, 1.0, 0.0, 0.0, 0.97, 0.0, 0.9, 18.0, 9.0)
		_configure_lightning(true, 3.0, 8.0, 0.75, 0.6, 0.0)
		return
	var st := Disaster.get_storm_time()
	var pr := Disaster.get_phase_progress()
	match Disaster.phase:
		GameConst.DisasterPhase.CALM:
			_set_targets(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.38, 0.0, 0.0, 2.8, 0.9)
			_configure_lightning(false, 5.0, 10.0, 0.5, 0.5, 0.0)
		GameConst.DisasterPhase.STORM_WARNING, GameConst.DisasterPhase.TORNADO_FORMING, GameConst.DisasterPhase.TORNADO_ACTIVE:
			var s := smoothstep(0.0, 8.0, st)
			var build := smoothstep(0.0, 9.0, st)
			var formation := 0.0
			if Disaster.phase == GameConst.DisasterPhase.TORNADO_FORMING:
				formation = pr
			elif Disaster.phase == GameConst.DisasterPhase.TORNADO_ACTIVE:
				formation = 1.0
			var rain_t := 0.88 * smoothstep(2.5, 12.0, st) + 0.08 * formation
			var hail_t := 0.0
			if Disaster.phase == GameConst.DisasterPhase.TORNADO_FORMING and pr > 0.35:
				hail_t = 1.0
			elif Disaster.phase == GameConst.DisasterPhase.TORNADO_ACTIVE and Disaster.phase_time < 8.0:
				hail_t = 1.0 - Disaster.phase_time / 8.0
			# Street-level storm wind: strong enough to stagger the player (GameConst.STAGGER_WIND_SPEED)
			# most of the time, but only the strongest gust fronts and the tornado's own inflow
			# reach the knockdown speed, so the player can still fight their way to a shelter.
			var wind_speed := lerpf(2.8, 14.0, build) + 4.0 * formation
			var gusts := lerpf(0.9, 6.0, build) + 2.5 * formation
			_set_targets(0.8 * s + 0.2 * formation, s, rain_t, hail_t, 0.55 * s + 0.35 * formation,
					0.25 * s + 0.75 * formation, 0.0, 1.0 - s, lerpf(0.38, 0.97, s), 0.0,
					clampf((st - 3.0) / 20.0, 0.0, 1.0), wind_speed, gusts)
			if Disaster.phase == GameConst.DisasterPhase.STORM_WARNING:
				_configure_lightning(s > 0.35, lerpf(5.0, 2.0, s), lerpf(9.0, 5.0, s), 0.4, 0.55, 0.0)
			elif Disaster.phase == GameConst.DisasterPhase.TORNADO_FORMING:
				_configure_lightning(true, 1.2, 3.5, 0.65, 0.55, 0.05)
			else:
				_configure_lightning(true, 1.0, 3.0, 0.7, 0.6, 0.08)
		GameConst.DisasterPhase.DISSIPATING:
			_set_targets(lerpf(1.0, 0.6, pr), lerpf(1.0, 0.85, pr), lerpf(0.95, 0.45, pr), 0.0, lerpf(0.9, 0.4, pr),
					lerpf(1.0, 0.3, pr), pr * 0.5, pr * 0.1, lerpf(0.97, 0.9, pr), pr * 0.5, 1.0,
					lerpf(18.0, 10.0, pr), lerpf(8.5, 4.0, pr))
			_configure_lightning(true, 2.5, 6.0, 0.5, 0.55, 0.04)
		_:
			_set_targets(0.45, 0.75, 0.25, 0.0, 0.15, 0.1, 1.0, 0.35, 0.85, 1.0, 1.0, 8.0, 3.0)
			_configure_lightning(true, 10.0, 25.0, 0.2, 0.45, 0.0)


func _set_targets(p_storm: float, p_sky: float, p_rain: float, p_hail: float, p_green: float, p_wall: float,
		p_mammatus: float, p_sun: float, p_cover: float, p_after: float, p_wet: float, p_wind: float, p_gusts: float) -> void:
	_t_storm = p_storm
	_t_sky = p_sky
	_t_rain = p_rain
	_t_hail = p_hail
	_t_green = p_green
	_t_wall = p_wall
	_t_mammatus = p_mammatus
	_t_sun = p_sun
	_t_cover = p_cover
	_t_after = p_after
	_t_wet = p_wet
	_t_wind_speed = p_wind
	_t_wind_gusts = p_gusts


func _configure_lightning(on: bool, i_min: float, i_max: float, meso: float, cg: float, near: float) -> void:
	lightning.active = on
	lightning.interval_min = i_min
	lightning.interval_max = i_max
	lightning.meso_chance = meso
	lightning.cg_chance = cg
	lightning.near_strike_chance = near


static func _approach(current: float, target: float, dt: float, tau: float) -> float:
	return lerpf(current, target, 1.0 - exp(-dt / tau))


func _ease(dt: float) -> void:
	if dt <= 0.0:
		return
	storm = _approach(storm, _t_storm, dt, 1.2)
	sky_storm = _approach(sky_storm, _t_sky, dt, 1.0)
	rain_amount = _approach(rain_amount, _t_rain, dt, 1.5)
	hail_amount = _approach(hail_amount, _t_hail, dt, 0.8)
	green = _approach(green, _t_green, dt, 2.0)
	wall = _approach(wall, _t_wall, dt, 2.5)
	mammatus = _approach(mammatus, _t_mammatus, dt, 4.0)
	sun_vis = _approach(sun_vis, _t_sun, dt, 1.0)
	coverage = _approach(coverage, _t_cover, dt, 1.5)
	aftermath = _approach(aftermath, _t_after, dt, 4.0)


func _update_wetness(dt: float) -> void:
	if menu_mode:
		wetness = _t_wet
		return
	if rain_amount > 0.02:
		wetness = minf(1.0, wetness + rain_amount * dt / 20.0)
	else:
		wetness = maxf(0.0, wetness - dt / 240.0)


func _find_camera() -> Camera3D:
	if is_instance_valid(GameState.active_camera) and GameState.active_camera.is_inside_tree():
		return GameState.active_camera
	return get_viewport().get_camera_3d()


func _camera_position() -> Vector3:
	if is_instance_valid(_cam) and _cam.is_inside_tree():
		return _cam.global_position
	return Vector3(0.0, 2.0, 0.0)


func _update_mesocyclone(delta: float) -> void:
	var cam_pos := _camera_position()
	_meso_refresh -= delta
	if _meso_refresh <= 0.0 or (_has_tornado and not is_instance_valid(_tornado)):
		_meso_refresh = 0.5
		_tornado = Wind.get_nearest_source(cam_pos)
		if _tornado == null:
			_tornado = get_tree().get_first_node_in_group(GameConst.GROUP_TORNADO) as Node3D
	_has_tornado = is_instance_valid(_tornado)
	if _has_tornado:
		_meso_pos = _tornado.global_position
	else:
		_meso_pos = cam_pos + _home_dir * VIRTUAL_STORM_DISTANCE
	var to := Vector3(_meso_pos.x - cam_pos.x, 0.0, _meso_pos.z - cam_pos.z)
	var dist := maxf(to.length(), 60.0)
	var k := 1.0 - exp(-delta / 2.0)
	var a := lerp_angle(atan2(_storm_dir.z, _storm_dir.x), atan2(to.z, to.x), k)
	_storm_dir = Vector3(cos(a), 0.0, sin(a))
	_meso_dist = lerpf(_meso_dist, dist, k)


func _wind_direction() -> Vector3:
	# the storm wind backs ~20° toward the inflow as the storm matures
	return PREVAILING_WIND.normalized().rotated(Vector3.UP, 0.35 * storm)


func _drive_wind() -> void:
	Wind.set_ambient(_wind_direction(), _t_wind_speed, _t_wind_gusts, 1.5)
	Wind.storm_intensity = storm


func _drive_lightning() -> void:
	lightning.camera = _cam
	lightning.meso_position = _meso_pos
	lightning.has_meso = _has_tornado or menu_mode or Disaster.phase >= GameConst.DisasterPhase.STORM_WARNING
	lightning.max_distance = 2600.0 if aftermath < 0.5 else 3200.0


func _update_lights() -> void:
	var sunny := Color(1.0, 0.94, 0.84)
	var overcast := Color(0.62, 0.70, 0.74)
	var late := Color(1.0, 0.76, 0.52)
	var sun_col := sunny.lerp(overcast, sky_storm).lerp(late, aftermath * 0.8)
	sun.light_color = sun_col
	sun.light_energy = lerpf(0.06, 1.35, sun_vis)
	sun.shadow_opacity = lerpf(0.3, 1.0, sun_vis)
	var amb_storm := Color(0.42, 0.50, 0.50).lerp(Color(0.40, 0.54, 0.46), green)
	var amb := Color(0.60, 0.70, 0.86).lerp(amb_storm, sky_storm).lerp(Color(0.62, 0.56, 0.52), aftermath * 0.5)
	environment.ambient_light_color = amb.lerp(Color(0.85, 0.85, 1.0), clampf(flash * 2.0, 0.0, 1.0))
	environment.ambient_light_energy = lerpf(0.5, 0.85, sky_storm) + flash * 2.5
	if fill_light.visible:
		fill_light.light_energy = 0.3 * sky_storm + flash * 4.0
		fill_light.light_color = Color(0.62, 0.72, 0.78).lerp(Color(0.85, 0.85, 1.0), clampf(flash * 3.0, 0.0, 1.0))
		var travel := Vector3(-_storm_dir.x * 0.3, -1.0, -_storm_dir.z * 0.3)
		if flash > 0.02:
			var fd := lightning.get_flash_direction()
			travel = Vector3(-fd.x, -absf(fd.y) - 0.6, -fd.z)
		fill_light.global_basis = Basis.looking_at(travel.normalized(), Vector3.FORWARD if absf(travel.normalized().y) > 0.99 else Vector3.UP)
	environment.tonemap_exposure = lerpf(1.0, 1.3, sky_storm)
	environment.adjustment_saturation = lerpf(1.05, 0.85, sky_storm)
	environment.adjustment_contrast = 1.0


func _update_fog() -> void:
	var calm_fog := Color(0.72, 0.80, 0.90)
	var storm_fog := Color(0.30, 0.33, 0.32).lerp(Color(0.27, 0.34, 0.30), green)
	var after_fog := Color(0.46, 0.45, 0.46)
	_fog_color = calm_fog.lerp(storm_fog, sky_storm).lerp(after_fog, aftermath * 0.6).lerp(Color(0.75, 0.75, 0.9), clampf(flash * 0.5, 0.0, 1.0))
	var far := _cam.far if is_instance_valid(_cam) else float(Settings.q(&"view_distance"))
	var storm_end := minf(far, lerpf(420.0, 300.0, rain_amount) + aftermath * 250.0)
	environment.fog_light_color = _fog_color
	environment.fog_light_energy = 1.0 + flash * 1.5
	environment.fog_depth_begin = lerpf(far * 0.25, 8.0, sky_storm)
	environment.fog_depth_end = lerpf(far * 1.02, storm_end, sky_storm)
	environment.fog_depth_curve = lerpf(1.3, 0.9, sky_storm)
	environment.fog_density = lerpf(0.92, 0.97, sky_storm)
	environment.fog_sun_scatter = 0.12 * sun_vis
	environment.fog_sky_affect = lerpf(0.0, 0.2, sky_storm)
	environment.fog_aerial_perspective = lerpf(0.35, 0.1, sky_storm)
	environment.fog_height_density = 0.06 * rain_amount * sky_storm
	if environment.volumetric_fog_enabled:
		var vlen := lerpf(96.0, 160.0, sky_storm)
		environment.volumetric_fog_sky_affect = 0.0   # the sky shader draws its own haze
		environment.volumetric_fog_density = lerpf(0.0015, 0.008, sky_storm) * (1.0 + rain_amount * 0.4)
		environment.volumetric_fog_albedo = Color(0.88, 0.9, 0.95).lerp(Color(0.62, 0.66, 0.65), sky_storm)
		environment.volumetric_fog_emission = _fog_color
		environment.volumetric_fog_emission_energy = 0.12 * sky_storm
		environment.volumetric_fog_length = vlen
		var cam_pos := _camera_position()
		var d := clampf(_meso_dist, 40.0, vlen * 0.7)
		rain_curtain.global_position = cam_pos + Vector3(_storm_dir.x * d, 40.0, _storm_dir.z * d)
		rain_curtain.size = Vector3(vlen * 0.9, 160.0, vlen * 0.9)
		var fm := rain_curtain.material as FogMaterial
		fm.density = 0.03 * rain_amount * sky_storm
		fm.albedo = _fog_color.lerp(Color(0.7, 0.72, 0.72), 0.5)


func _update_sky(dt: float) -> void:
	var cam_pos := _camera_position()
	var dist := maxf(_meso_dist, 60.0)
	var wall_dir := Vector3(_storm_dir.x * dist, CLOUD_BASE - cam_pos.y, _storm_dir.z * dist).normalized()
	var wall_size := clampf(atan(WALL_CLOUD_RADIUS / dist), 0.12, 0.9)
	var w := Wind.ambient_direction
	_cloud_offset += Vector2(w.x, w.z) * (Wind.ambient_speed * 1.6 + 4.0) * dt / 900.0
	_cloud_time += dt
	_wall_spin -= dt * 0.04 * wall
	var m := sky_material
	m.set_shader_parameter(&"storm", sky_storm)
	m.set_shader_parameter(&"coverage", coverage)
	m.set_shader_parameter(&"green", green)
	m.set_shader_parameter(&"mammatus", mammatus)
	m.set_shader_parameter(&"sun_visibility", sun_vis)
	m.set_shader_parameter(&"wall_dir", wall_dir)
	m.set_shader_parameter(&"wall_size", wall_size)
	m.set_shader_parameter(&"wall_strength", wall)
	m.set_shader_parameter(&"wall_spin", _wall_spin)
	m.set_shader_parameter(&"flash_dir", lightning.get_flash_direction())
	m.set_shader_parameter(&"cloud_offset", _cloud_offset)
	m.set_shader_parameter(&"cloud_time", _cloud_time)
	m.set_shader_parameter(&"fog_color", _fog_color)
	m.set_shader_parameter(&"haze", lerpf(0.35, 0.8, sky_storm))
	m.set_shader_parameter(&"sun_color", sun.light_color)


func _update_rain(delta: float) -> void:
	var cam_pos := _camera_position()
	var brightness := lerpf(1.0, 0.35, sky_storm) + flash * 1.5
	rain.update_weather(_cam, rain_amount, hail_amount, Wind.get_ambient_wind(cam_pos), brightness, delta)


func _publish_globals() -> void:
	RenderingServer.global_shader_parameter_set(&"storm_intensity", storm)
	RenderingServer.global_shader_parameter_set(&"rain_intensity", rain_amount)
	RenderingServer.global_shader_parameter_set(&"wetness", wetness)
	RenderingServer.global_shader_parameter_set(&"lightning_flash", flash)

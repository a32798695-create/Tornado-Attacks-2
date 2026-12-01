extends Node3D
## Live 3D background of the main menu.
##
## Instances the menu-mode versions of the weather (storm, rain, lightning), a small city around
## the menu camera, a distant cinematic EF5, storm ambience and flying litter — all by path at
## runtime, so a missing subsystem only produces one warning. Owns a cinematic camera that drifts
## slowly with a handheld shake, plus a vignette and lightning screen-flash overlay.
## When the weather system is absent it provides a dark storm sky and a stormy breeze itself.

const SUBSYSTEMS: Array[Array] = [
	[&"WeatherSystem", "res://weather/weather_system.tscn"],
	[&"WorldStreamer", "res://world/world_streamer.tscn"],
	[&"TornadoDirector", "res://tornado/tornado_director.tscn"],
	[&"SoundDirector", "res://audio/sound_director.tscn"],
	[&"VFXDirector", "res://vfx/vfx_director.tscn"],
]
const MENU_MIN_FAR := 3200.0
const VIGNETTE_SHADER := """
shader_type canvas_item;
uniform float strength = 0.6;
uniform float inner = 0.42;
uniform vec4 tint : source_color = vec4(0.0, 0.012, 0.03, 1.0);
void fragment() {
	vec2 p = UV - vec2(0.5);
	p.x *= 1.45;
	float v = smoothstep(inner, 0.95, length(p));
	float top = smoothstep(0.35, 0.0, UV.y) * 0.25;
	COLOR = vec4(tint.rgb, clamp(v * strength + top, 0.0, 1.0));
}
"""

var camera: Camera3D
var _systems := {}
var _base_xform: Transform3D
var _time: float = 0.0
var _noise := FastNoiseLite.new()
var _trauma: float = 0.0
var _flash: float = 0.0
var _pending_flicker: float = -1.0
var _pending_flicker_strength: float = 0.0
var _flash_rect: ColorRect
var _vignette: ColorRect
var _fallback_env: WorldEnvironment = null
var _fallback_sun: DirectionalLight3D = null
var _fallback_lightning_timer: float = 3.0
var _own_wind: bool = false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_noise.seed = 2024
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.6
	_base_xform = CityLayout.get_menu_camera_transform()
	_build_camera()
	_build_overlay()
	for entry in SUBSYSTEMS:
		_spawn_subsystem(entry[0], entry[1])
	if not _systems.has(&"WeatherSystem"):
		_build_fallback_weather()
	var streamer: Node = _systems.get(&"WorldStreamer")
	if streamer != null:
		if streamer.has_method(&"set_focus"):
			streamer.call(&"set_focus", camera)
		if streamer.has_method(&"load_initial_area"):
			streamer.call(&"load_initial_area", camera.global_position)
	else:
		_build_fallback_ground()
	Settings.apply_viewport(get_viewport())
	Events.quality_changed.connect(_on_quality_changed)
	Events.lightning_flash.connect(_on_lightning_flash)
	Events.lightning_strike.connect(_on_lightning_strike)
	Events.camera_shake.connect(func(intensity: float, _duration: float) -> void: _trauma = clampf(_trauma + intensity, 0.0, 1.0))


func _exit_tree() -> void:
	if GameState.active_camera == camera:
		GameState.active_camera = null
	if GameState.focus_node == camera:
		GameState.focus_node = null
	if _own_wind:
		Wind.set_ambient(Vector3(0.8, 0.0, -0.6), 2.5, 1.0)
		Wind.storm_intensity = 0.0
		RenderingServer.global_shader_parameter_set(&"storm_intensity", 0.0)
		RenderingServer.global_shader_parameter_set(&"wetness", 0.0)
		RenderingServer.global_shader_parameter_set(&"lightning_flash", 0.0)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "MenuCamera"
	camera.fov = 62.0
	camera.near = 0.2
	camera.set_meta(&"min_far", MENU_MIN_FAR)
	camera.transform = _base_xform
	add_child(camera)
	camera.make_current()
	Settings.register_camera(camera)
	GameState.active_camera = camera
	GameState.focus_node = camera


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.name = "MenuOverlay"
	layer.layer = -1
	add_child(layer)
	_vignette = ColorRect.new()
	var sh := Shader.new()
	sh.code = VIGNETTE_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_vignette.material = mat
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_vignette)
	_flash_rect = ColorRect.new()
	_flash_rect.color = Color(0.7, 0.8, 1.0, 0.0)
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_flash_rect.material = add
	_flash_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_flash_rect)


func _spawn_subsystem(node_name: StringName, path: String) -> void:
	if not ResourceLoader.exists(path):
		push_warning("MenuBackground: %s not found (%s) — skipped" % [node_name, path])
		return
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("MenuBackground: %s failed to load (%s) — skipped" % [node_name, path])
		return
	var inst := ps.instantiate()
	if inst == null:
		push_warning("MenuBackground: %s failed to instantiate — skipped" % node_name)
		return
	inst.name = node_name
	if &"menu_mode" in inst:
		inst.set(&"menu_mode", true)
	else:
		push_warning("MenuBackground: %s has no menu_mode property" % node_name)
	add_child(inst)
	_systems[node_name] = inst


# ------------------------------------------------------------------ fallbacks (subsystem missing)
func _build_fallback_weather() -> void:
	_own_wind = true
	Wind.set_ambient(Vector3(0.8, 0.0, -0.6), 13.0, 9.0)
	Wind.storm_intensity = 0.85
	RenderingServer.global_shader_parameter_set(&"storm_intensity", 0.85)
	RenderingServer.global_shader_parameter_set(&"wetness", 0.7)
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.07, 0.085, 0.1)
	sky_mat.sky_horizon_color = Color(0.25, 0.27, 0.27)
	sky_mat.ground_horizon_color = Color(0.16, 0.17, 0.17)
	sky_mat.ground_bottom_color = Color(0.05, 0.05, 0.05)
	sky_mat.sun_angle_max = 1.0
	sky_mat.sky_curve = 0.25
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.22, 0.24, 0.25)
	env.fog_density = 0.0016
	env.fog_sky_affect = 0.35
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.35, 0.37, 0.38)
	env.glow_intensity = 0.6
	env.glow_bloom = 0.05
	_fallback_env = WorldEnvironment.new()
	_fallback_env.name = "FallbackEnvironment"
	_fallback_env.environment = env
	add_child(_fallback_env)
	Settings.register_environment(env)
	_fallback_sun = DirectionalLight3D.new()
	_fallback_sun.name = "FallbackSun"
	_fallback_sun.rotation_degrees = Vector3(-28.0, -140.0, 0.0)
	_fallback_sun.light_color = Color(0.72, 0.78, 0.86)
	_fallback_sun.light_energy = 0.55
	add_child(_fallback_sun)
	Settings.register_light(_fallback_sun)


func _build_fallback_ground() -> void:
	var ground := MeshInstance3D.new()
	ground.name = "FallbackGround"
	var plane := PlaneMesh.new()
	plane.size = Vector2(6000.0, 6000.0)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.19, 0.13)
	mat.roughness = 0.85
	ground.material_override = mat
	ground.position = Vector3(_base_xform.origin.x, GameConst.GROUND_Y, _base_xform.origin.z)
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ground)


# ------------------------------------------------------------------ per frame
func _process(delta: float) -> void:
	_time += delta
	_update_camera(delta)
	_update_flash(delta)
	if _fallback_env != null:
		_update_fallback_lightning(delta)


func _update_camera(delta: float) -> void:
	var wind := Wind.get_ambient_wind(_base_xform.origin).length()
	_trauma = maxf(_trauma - delta * 0.6, 0.0)
	# slow cinematic drift: gentle yaw sweep, dolly and crane
	var yaw := sin(_time * TAU / 48.0) * deg_to_rad(5.0)
	var pitch := sin(_time * TAU / 31.0 + 1.3) * deg_to_rad(1.2)
	var dolly := sin(_time * TAU / 37.0) * 7.0
	var crane := sin(_time * TAU / 26.0 + 0.4) * 1.6
	var b := _base_xform.basis * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
	var origin := _base_xform.origin - _base_xform.basis.z * dolly + Vector3(0.0, crane, 0.0)
	# handheld shake: grows with wind and with trauma (lightning strikes, camera_shake events)
	var shake := 0.12 + clampf(wind / 30.0, 0.0, 1.0) * 0.35 + _trauma * _trauma * 2.2
	var t := _time * (1.6 + _trauma * 6.0)
	var sx := _noise.get_noise_2d(t, 0.0) * deg_to_rad(shake)
	var sy := _noise.get_noise_2d(0.0, t + 50.0) * deg_to_rad(shake)
	var sz := _noise.get_noise_2d(t + 100.0, t) * deg_to_rad(shake * 0.6)
	b = b * Basis.from_euler(Vector3(sx, sy, sz))
	camera.transform = Transform3D(b.orthonormalized(), origin)


func _update_flash(delta: float) -> void:
	if _pending_flicker >= 0.0:
		_pending_flicker -= delta
		if _pending_flicker < 0.0:
			_flash = maxf(_flash, _pending_flicker_strength)
	_flash = maxf(_flash - delta * 3.2, 0.0)
	_flash_rect.color.a = _flash * 0.55
	if _fallback_sun != null:
		_fallback_sun.light_energy = 0.55 + _flash * 3.5
	if _fallback_env != null:
		_fallback_env.environment.ambient_light_energy = 0.55 + _flash * 1.6
		RenderingServer.global_shader_parameter_set(&"lightning_flash", _flash)


func _trigger_flash(strength: float) -> void:
	_flash = maxf(_flash, strength)
	_pending_flicker = _rng.randf_range(0.07, 0.16)
	_pending_flicker_strength = strength * _rng.randf_range(0.5, 0.85)


func _on_lightning_flash(intensity: float) -> void:
	_trigger_flash(clampf(intensity, 0.0, 1.0) * 0.45)


func _on_lightning_strike(_pos: Vector3, intensity: float) -> void:
	var i := clampf(intensity, 0.0, 1.0)
	_trigger_flash(0.3 + 0.5 * i)
	_trauma = clampf(_trauma + 0.25 * i, 0.0, 1.0)


func _update_fallback_lightning(delta: float) -> void:
	_fallback_lightning_timer -= delta
	if _fallback_lightning_timer <= 0.0:
		_fallback_lightning_timer = _rng.randf_range(3.0, 8.0)
		_trigger_flash(_rng.randf_range(0.25, 0.7))


func _on_quality_changed(_preset: int) -> void:
	Settings.apply_camera(camera)
	Settings.apply_viewport(get_viewport())
	if _fallback_env != null:
		Settings.apply_environment(_fallback_env.environment)
	if _fallback_sun != null:
		Settings.apply_directional_light(_fallback_sun)

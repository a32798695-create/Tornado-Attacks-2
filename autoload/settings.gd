extends Node
## Autoload `Settings` — graphics presets + user preferences.
## OWNER: Agent 1 (Core). Public API below is a contract; extend, don't break.
##
## Graphics: read values with `Settings.q(&"key")`. Every subsystem that depends on quality
## listens to `Events.quality_changed` and re-reads its values.
##
## Renderer: volumetric fog, SSR and SSAO exist only in the Forward+ renderer. Low/Medium run on
## the Mobile renderer, High/Ultra request Forward+. The renderer can only change at startup, so
## we write it to `user://renderer_override.cfg` (wired through
## `application/config/project_settings_override`) and ask for a restart.

const SAVE_PATH := "user://settings.cfg"
const RENDERER_OVERRIDE_PATH := "user://renderer_override.cfg"

## Preset table. Keys are the contract — subsystems read them by name.
const PRESETS := {
	# key                     LOW        MEDIUM      HIGH         ULTRA
	&"renderer":            ["mobile",  "mobile",   "forward_plus", "forward_plus"],
	&"render_scale":        [0.6,       0.75,       0.9,         1.0],
	&"msaa":                [0,         0,          1,           2],        # Viewport.MSAA_*
	&"fxaa":                [false,     true,       true,        false],
	&"taa":                 [false,     false,      false,       true],
	&"texture_size":        [256,       512,        1024,        2048],     # procedural texture resolution
	&"mipmap_bias":         [1.0,       0.5,        0.0,         -0.25],
	&"anisotropy":          [0,         1,          2,           4],        # 0=off,1=2x,2=4x,3=8x,4=16x
	&"shadows":             [false,     true,       true,        true],
	&"shadow_size":         [0,         1024,       2048,        4096],
	&"shadow_distance":     [0.0,       60.0,       140.0,       260.0],
	&"shadow_soft":         [0,         1,          2,           4],        # RenderingServer.SHADOW_QUALITY_*
	&"positional_shadows":  [false,     false,      true,        true],
	&"volumetric_fog":      [false,     false,      true,        true],
	&"volumetric_fog_size": [0,         0,          64,          128],
	&"ssr":                 [false,     false,      false,       true],
	&"ssao":                [false,     false,      true,        true],
	&"glow":                [false,     true,       true,        true],
	&"lod_threshold":       [4.0,       2.0,        1.0,         0.5],      # Viewport.mesh_lod_threshold
	&"view_distance":       [380.0,     650.0,      1100.0,      1900.0],   # camera far / visibility ranges
	&"chunk_radius":        [1,         2,          3,           4],        # chunks loaded around focus
	&"prop_density":        [0.3,       0.6,        0.85,        1.0],      # street & interior micro-props
	&"foliage_density":     [0.25,      0.5,        0.8,         1.0],
	&"interior_detail":     [0,         1,          2,           3],        # 0 = only near player
	&"particle_scale":      [0.25,      0.5,        0.8,         1.0],
	&"rain_particles":      [1500,      4000,       9000,        16000],
	&"max_debris":          [50,        120,        220,         400],      # active physics debris/props
	&"max_ragdolls":        [4,         8,          14,          24],
	&"npc_count":           [10,        20,         34,          50],
	&"traffic_count":       [6,         10,         16,          24],
	&"physics_ticks":       [30,        60,         60,          60],
	&"sky_quality":         [0,         1,          2,           3],        # cloud raymarch steps tier
	&"tornado_layers":      [2,         3,          4,           5],        # funnel shader layers
	&"wet_reflections":     [0,         1,          2,           3],        # 0 none,1 fake,2 probe,3 SSR
	&"far_lod":             [false,     true,       true,        true],     # skyline impostors beyond chunks
}

var preset: int = GameConst.QualityPreset.MEDIUM

# --- user preferences (not graphics) ---
var master_volume: float = 1.0
var sfx_volume: float = 1.0
var ambience_volume: float = 1.0
var ui_volume: float = 0.8
var look_sensitivity: float = 1.0
var invert_y: bool = false
var show_fps: bool = false
var first_launch: bool = true


func _ready() -> void:
	load_settings()


## Read a graphics value of the current preset.
func q(key: StringName) -> Variant:
	var row: Array = PRESETS.get(key, [])
	if row.is_empty():
		push_error("Settings.q: unknown key %s" % key)
		return null
	return row[clampi(preset, 0, row.size() - 1)]


func q_for(key: StringName, for_preset: int) -> Variant:
	var row: Array = PRESETS.get(key, [])
	return null if row.is_empty() else row[clampi(for_preset, 0, row.size() - 1)]


func set_preset(new_preset: int, save := true) -> void:
	preset = clampi(new_preset, GameConst.QualityPreset.LOW, GameConst.QualityPreset.ULTRA)
	Engine.physics_ticks_per_second = int(q(&"physics_ticks"))
	Engine.max_physics_steps_per_frame = 4 if preset == GameConst.QualityPreset.LOW else 8
	_write_renderer_override()
	apply_viewport(get_viewport())
	if save:
		save_settings()
	Events.quality_changed.emit(preset)


## Name of the renderer the engine is running right now ("mobile", "forward_plus", "gl_compatibility").
func get_running_renderer() -> String:
	return str(RenderingServer.get_current_rendering_method())


## True when the chosen preset wants a different renderer than the one running (restart needed).
func needs_restart() -> bool:
	return get_running_renderer() != str(q(&"renderer")) and get_running_renderer() != "gl_compatibility"


func is_forward_plus() -> bool:
	return get_running_renderer() == "forward_plus"


func apply_viewport(vp: Viewport) -> void:
	if vp == null:
		return
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = float(q(&"render_scale"))
	vp.msaa_3d = int(q(&"msaa")) as Viewport.MSAA
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if q(&"fxaa") else Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = bool(q(&"taa")) and is_forward_plus()
	vp.mesh_lod_threshold = float(q(&"lod_threshold"))
	vp.texture_mipmap_bias = float(q(&"mipmap_bias"))
	vp.anisotropic_filtering_level = int(q(&"anisotropy")) as Viewport.AnisotropicFiltering
	vp.positional_shadow_atlas_size = 2048 if q(&"positional_shadows") else 0
	RenderingServer.directional_shadow_atlas_set_size(maxi(int(q(&"shadow_size")), 256), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(int(q(&"shadow_soft")) as RenderingServer.ShadowQuality)
	RenderingServer.positional_soft_shadow_filter_set_quality(int(q(&"shadow_soft")) as RenderingServer.ShadowQuality)


## Apply the preset to an Environment owned by the weather system (A5) or the menu background.
func apply_environment(env: Environment) -> void:
	if env == null:
		return
	var fplus := is_forward_plus()
	env.volumetric_fog_enabled = bool(q(&"volumetric_fog")) and fplus
	env.ssr_enabled = bool(q(&"ssr")) and fplus
	env.ssao_enabled = bool(q(&"ssao")) and fplus
	env.glow_enabled = bool(q(&"glow"))
	env.sdfgi_enabled = false
	env.ssil_enabled = false
	if fplus:
		RenderingServer.environment_set_volumetric_fog_volume_size(maxi(int(q(&"volumetric_fog_size")), 32), 64)
		env.ssr_max_steps = 48 if preset == GameConst.QualityPreset.ULTRA else 32


func apply_directional_light(light: DirectionalLight3D) -> void:
	if light == null:
		return
	light.shadow_enabled = bool(q(&"shadows"))
	light.directional_shadow_max_distance = maxf(float(q(&"shadow_distance")), 1.0)
	light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if preset <= GameConst.QualityPreset.MEDIUM else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS


func apply_camera(cam: Camera3D) -> void:
	if cam == null:
		return
	cam.far = float(q(&"view_distance"))


## Heuristic first-launch recommendation (Agent 8 may refine with a micro-benchmark).
func detect_recommended_preset() -> int:
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	var cores := OS.get_processor_count()
	if OS.has_feature("mobile"):
		if adapter.contains("adreno (tm) 7") or adapter.contains("adreno (tm) 8") or adapter.contains("apple") or adapter.contains("immortalis"):
			return GameConst.QualityPreset.HIGH
		if cores >= 8:
			return GameConst.QualityPreset.MEDIUM
		return GameConst.QualityPreset.LOW
	if adapter.contains("llvmpipe") or adapter.contains("swiftshader"):
		return GameConst.QualityPreset.LOW
	return GameConst.QualityPreset.HIGH if cores >= 8 else GameConst.QualityPreset.MEDIUM


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("graphics", "preset", preset)
	cfg.set_value("audio", "master", master_volume)
	cfg.set_value("audio", "sfx", sfx_volume)
	cfg.set_value("audio", "ambience", ambience_volume)
	cfg.set_value("audio", "ui", ui_volume)
	cfg.set_value("controls", "look_sensitivity", look_sensitivity)
	cfg.set_value("controls", "invert_y", invert_y)
	cfg.set_value("debug", "show_fps", show_fps)
	cfg.set_value("meta", "first_launch", false)
	cfg.save(SAVE_PATH)


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		first_launch = true
		preset = detect_recommended_preset()
		set_preset(preset, true)
		return
	first_launch = bool(cfg.get_value("meta", "first_launch", false))
	master_volume = float(cfg.get_value("audio", "master", 1.0))
	sfx_volume = float(cfg.get_value("audio", "sfx", 1.0))
	ambience_volume = float(cfg.get_value("audio", "ambience", 1.0))
	ui_volume = float(cfg.get_value("audio", "ui", 0.8))
	look_sensitivity = float(cfg.get_value("controls", "look_sensitivity", 1.0))
	invert_y = bool(cfg.get_value("controls", "invert_y", false))
	show_fps = bool(cfg.get_value("debug", "show_fps", false))
	set_preset(int(cfg.get_value("graphics", "preset", GameConst.QualityPreset.MEDIUM)), false)


func _write_renderer_override() -> void:
	var cfg := ConfigFile.new()
	var r := str(q(&"renderer"))
	cfg.set_value("rendering", "renderer/rendering_method", r)
	cfg.set_value("rendering", "renderer/rendering_method.mobile", r)
	cfg.save(RENDERER_OVERRIDE_PATH)

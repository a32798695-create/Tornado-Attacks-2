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
##
## Live application: besides the root viewport, Settings keeps every Camera3D, Environment,
## DirectionalLight3D and Viewport it is told about (`register_*`) and re-applies the preset to
## them whenever it changes. It also watches the root viewport and automatically applies the
## preset to whatever camera / WorldEnvironment becomes current there (scene changes, camera rigs).

signal preferences_changed   ## audio / controls / HUD preference changed (not graphics)

const SAVE_PATH := "user://settings.cfg"
const RENDERER_OVERRIDE_PATH := "user://renderer_override.cfg"
const WATCH_INTERVAL := 0.5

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

var _cameras: Array[Camera3D] = []
var _lights: Array[DirectionalLight3D] = []
var _viewports: Array[Viewport] = []
var _environments: Array[WeakRef] = []
var _watched_camera_id: int = 0
var _watched_env_id: int = 0
var _watch_timer: float = 0.0
var _save_pending: float = -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_settings()


func _process(delta: float) -> void:
	if _save_pending >= 0.0:
		_save_pending -= delta
		if _save_pending < 0.0:
			save_settings()
	_watch_timer -= delta
	if _watch_timer > 0.0:
		return
	_watch_timer = WATCH_INTERVAL
	_watch_root_viewport()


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
	apply_all()
	if save:
		save_settings()
	Events.quality_changed.emit(preset)


## Name of the renderer the engine is running right now ("mobile", "forward_plus", "gl_compatibility").
func get_running_renderer() -> String:
	return str(RenderingServer.get_current_rendering_method())


## True when the chosen preset wants a different renderer than the one running (restart needed).
func needs_restart() -> bool:
	var running := get_running_renderer()
	if running == "" or running == "gl_compatibility" or running == "dummy":
		return false
	return running != str(q(&"renderer"))


## Restarting the process is possible on desktop and Android; iOS apps must be reopened by the user.
func can_restart_automatically() -> bool:
	return not OS.has_feature("ios") and not OS.has_feature("web")


## Quits and relaunches the game with the same command line (renderer override takes effect).
func restart_game() -> void:
	save_settings()
	if can_restart_automatically():
		OS.set_restart_on_exit(true, OS.get_cmdline_args())
	get_tree().quit()


func is_forward_plus() -> bool:
	return get_running_renderer() == "forward_plus"


# ------------------------------------------------------------------ application to the engine
func apply_viewport(vp: Viewport) -> void:
	if vp == null:
		return
	var scale := float(q(&"render_scale"))
	if scale < 0.999 and preset >= GameConst.QualityPreset.HIGH:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		vp.fsr_sharpness = 0.3
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = scale
	vp.msaa_3d = int(q(&"msaa")) as Viewport.MSAA
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if q(&"fxaa") else Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = bool(q(&"taa")) and is_forward_plus()
	vp.use_debanding = preset >= GameConst.QualityPreset.HIGH and is_forward_plus()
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
		env.ssao_radius = 1.2
		env.ssao_intensity = 1.6 if preset == GameConst.QualityPreset.ULTRA else 1.2


func apply_directional_light(light: DirectionalLight3D) -> void:
	if light == null:
		return
	light.shadow_enabled = bool(q(&"shadows"))
	light.directional_shadow_max_distance = maxf(float(q(&"shadow_distance")), 1.0)
	light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if preset <= GameConst.QualityPreset.MEDIUM else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	light.shadow_blur = 1.5 if preset == GameConst.QualityPreset.ULTRA else 1.0


## Sets the camera far plane to the preset's view distance. A camera that must see further
## (e.g. the menu camera watching a tornado on the horizon) can carry `set_meta(&"min_far", metres)`.
func apply_camera(cam: Camera3D) -> void:
	if cam == null:
		return
	cam.far = maxf(float(q(&"view_distance")), float(cam.get_meta(&"min_far", 0.0)))


## Re-applies the current preset to the root viewport and everything registered.
func apply_all() -> void:
	var root := get_viewport()
	apply_viewport(root)
	_prune_registered()
	for vp in _viewports:
		apply_viewport(vp)
	for cam in _cameras:
		apply_camera(cam)
	for light in _lights:
		apply_directional_light(light)
	for w in _environments:
		apply_environment(w.get_ref() as Environment)
	if root != null:
		var cam := root.get_camera_3d()
		if cam != null:
			apply_camera(cam)
		var w3d := root.find_world_3d()
		if w3d != null and w3d.environment != null:
			apply_environment(w3d.environment)


## Keep this camera's `far` in sync with the preset (applied immediately).
func register_camera(cam: Camera3D) -> void:
	if cam == null or _cameras.has(cam):
		return
	_cameras.append(cam)
	apply_camera(cam)


## Keep this sun/moon light's shadow settings in sync with the preset (applied immediately).
func register_light(light: DirectionalLight3D) -> void:
	if light == null or _lights.has(light):
		return
	_lights.append(light)
	apply_directional_light(light)


## Keep this Environment's fog/SSR/SSAO/glow in sync with the preset (applied immediately).
func register_environment(env: Environment) -> void:
	if env == null:
		return
	for w in _environments:
		if w.get_ref() == env:
			return
	_environments.append(weakref(env))
	apply_environment(env)


## Keep a SubViewport's scaling/AA/LOD in sync with the preset (applied immediately).
func register_viewport(vp: Viewport) -> void:
	if vp == null or _viewports.has(vp):
		return
	_viewports.append(vp)
	apply_viewport(vp)


func _prune_registered() -> void:
	for i in range(_cameras.size() - 1, -1, -1):
		if not is_instance_valid(_cameras[i]):
			_cameras.remove_at(i)
	for i in range(_lights.size() - 1, -1, -1):
		if not is_instance_valid(_lights[i]):
			_lights.remove_at(i)
	for i in range(_viewports.size() - 1, -1, -1):
		if not is_instance_valid(_viewports[i]):
			_viewports.remove_at(i)
	for i in range(_environments.size() - 1, -1, -1):
		if _environments[i].get_ref() == null:
			_environments.remove_at(i)


## Applies the preset once to each new current camera / environment of the root viewport.
func _watch_root_viewport() -> void:
	var root := get_viewport()
	if root == null:
		return
	var cam := root.get_camera_3d()
	var cam_id := cam.get_instance_id() if cam != null else 0
	if cam_id != _watched_camera_id:
		_watched_camera_id = cam_id
		if cam != null:
			apply_camera(cam)
	var w3d := root.find_world_3d()
	var env: Environment = w3d.environment if w3d != null else null
	var env_id := env.get_instance_id() if env != null else 0
	if env_id != _watched_env_id:
		_watched_env_id = env_id
		if env != null:
			apply_environment(env)


# ------------------------------------------------------------------ presentation helpers (UI)
func get_preset_name(p: int) -> String:
	return GameConst.QUALITY_NAMES[clampi(p, 0, GameConst.QUALITY_NAMES.size() - 1)]


func get_renderer_display_name(renderer: String) -> String:
	match renderer:
		"forward_plus":
			return "Forward+"
		"mobile":
			return "Mobile"
		"gl_compatibility":
			return "Compatibility"
	return renderer


## Human-readable (Russian) list of what a preset changes — shown on the preset cards.
func get_preset_summary(p: int) -> Array[String]:
	var out: Array[String] = []
	out.append("Разрешение 3D: %d %%" % roundi(float(q_for(&"render_scale", p)) * 100.0))
	out.append("Текстуры: %d px" % int(q_for(&"texture_size", p)))
	if bool(q_for(&"shadows", p)):
		out.append("Тени: %d, до %d м" % [int(q_for(&"shadow_size", p)), int(q_for(&"shadow_distance", p))])
	else:
		out.append("Тени: выкл.")
	var fog_size := int(q_for(&"volumetric_fog_size", p))
	out.append("Объёмный туман: %s" % (("да (%d)" % fog_size) if bool(q_for(&"volumetric_fog", p)) else "нет"))
	var refl: Array[String] = []
	if bool(q_for(&"ssr", p)):
		refl.append("SSR")
	if bool(q_for(&"ssao", p)):
		refl.append("SSAO")
	out.append("Отражения/AO: %s" % (" + ".join(refl) if not refl.is_empty() else "нет"))
	out.append("Дальность: %d м · LOD %.1f" % [int(q_for(&"view_distance", p)), float(q_for(&"lod_threshold", p))])
	out.append("Кварталов вокруг: %d" % int(q_for(&"chunk_radius", p)))
	out.append("Мелкие объекты: %d %%" % roundi(float(q_for(&"prop_density", p)) * 100.0))
	out.append("Частицы: %d %% · дождь %d" % [roundi(float(q_for(&"particle_scale", p)) * 100.0), int(q_for(&"rain_particles", p))])
	out.append("Обломки (физика): %d" % int(q_for(&"max_debris", p)))
	out.append("Рэгдоллы: %d" % int(q_for(&"max_ragdolls", p)))
	out.append("Пешеходы / машины: %d / %d" % [int(q_for(&"npc_count", p)), int(q_for(&"traffic_count", p))])
	out.append("Физика: %d Гц" % int(q_for(&"physics_ticks", p)))
	out.append("Рендер: %s" % get_renderer_display_name(str(q_for(&"renderer", p))))
	return out


## Short one-line description of a preset (subtitle on the preset cards).
func get_preset_tagline(p: int) -> String:
	match p:
		GameConst.QualityPreset.LOW:
			return "Слабые телефоны, экономия батареи"
		GameConst.QualityPreset.MEDIUM:
			return "Баланс для большинства устройств"
		GameConst.QualityPreset.HIGH:
			return "Флагманы: туман, SSAO, тени"
	return "Максимум: SSR, мягкие тени, 400 обломков"


# ------------------------------------------------------------------ preferences
## channel: &"master", &"sfx", &"ambience", &"ui". Applies immediately, saves shortly after.
func set_volume(channel: StringName, value: float) -> void:
	var v := clampf(value, 0.0, 1.0)
	match channel:
		&"master":
			master_volume = v
		&"sfx":
			sfx_volume = v
		&"ambience":
			ambience_volume = v
		&"ui":
			ui_volume = v
		_:
			push_warning("Settings.set_volume: unknown channel %s" % channel)
			return
	Events.audio_settings_changed.emit()
	preferences_changed.emit()
	save_settings_deferred()


func get_volume(channel: StringName) -> float:
	match channel:
		&"master":
			return master_volume
		&"sfx":
			return sfx_volume
		&"ambience":
			return ambience_volume
		&"ui":
			return ui_volume
	return 1.0


func set_look_sensitivity(value: float) -> void:
	look_sensitivity = clampf(value, 0.1, 4.0)
	preferences_changed.emit()
	save_settings_deferred()


func set_invert_y(value: bool) -> void:
	invert_y = value
	preferences_changed.emit()
	save_settings_deferred()


func set_show_fps(value: bool) -> void:
	show_fps = value
	preferences_changed.emit()
	save_settings_deferred()


## Coalesces rapid changes (slider drags) into one disk write.
func save_settings_deferred(delay: float = 0.6) -> void:
	_save_pending = delay


# ------------------------------------------------------------------ recommendation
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
	if adapter.contains("llvmpipe") or adapter.contains("swiftshader") or adapter.contains("lavapipe"):
		return GameConst.QualityPreset.LOW
	return GameConst.QualityPreset.HIGH if cores >= 8 else GameConst.QualityPreset.MEDIUM


# ------------------------------------------------------------------ persistence
func save_settings() -> void:
	_save_pending = -1.0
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
	var err := cfg.save(SAVE_PATH)
	if err != OK:
		push_warning("Settings: cannot save %s (error %d)" % [SAVE_PATH, err])


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		first_launch = true
		preset = detect_recommended_preset()
		set_preset(preset, true)
		return
	first_launch = bool(cfg.get_value("meta", "first_launch", false))
	master_volume = clampf(float(cfg.get_value("audio", "master", 1.0)), 0.0, 1.0)
	sfx_volume = clampf(float(cfg.get_value("audio", "sfx", 1.0)), 0.0, 1.0)
	ambience_volume = clampf(float(cfg.get_value("audio", "ambience", 1.0)), 0.0, 1.0)
	ui_volume = clampf(float(cfg.get_value("audio", "ui", 0.8)), 0.0, 1.0)
	look_sensitivity = clampf(float(cfg.get_value("controls", "look_sensitivity", 1.0)), 0.1, 4.0)
	invert_y = bool(cfg.get_value("controls", "invert_y", false))
	show_fps = bool(cfg.get_value("debug", "show_fps", false))
	set_preset(int(cfg.get_value("graphics", "preset", GameConst.QualityPreset.MEDIUM)), false)


func _write_renderer_override() -> void:
	var cfg := ConfigFile.new()
	var r := str(q(&"renderer"))
	cfg.set_value("rendering", "renderer/rendering_method", r)
	cfg.set_value("rendering", "renderer/rendering_method.mobile", r)
	cfg.save(RENDERER_OVERRIDE_PATH)

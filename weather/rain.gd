class_name WeatherRain
extends Node3D
## Rain around the active camera (Agent 5) — res://weather/rain.tscn.
## Slanted streaks, small ripple rings on the wet ground, hail and optional raindrops on the lens.
## WeatherSystem drives it every frame through update_weather().
##
## Cheap by construction: world-space GPU particles whose emitters follow the camera; the budget
## comes from Settings.q(&"rain_particles") and intensity only scales amount_ratio (no restarts);
## emitters stop entirely without rain, and everything fades out while the camera is sheltered
## (WorldIndex.get_protection_at(camera) > SHELTER_THRESHOLD).

const STREAK_SHADER_PATH := "res://weather/shaders/rain_streak.gdshader"
const SPLASH_SHADER_PATH := "res://weather/shaders/rain_splash.gdshader"
const LENS_SHADER_PATH := "res://weather/shaders/lens_drops.gdshader"
const AREA_HALF := 16.0          ## horizontal half-size of the rain box around the camera (m)
const SPAWN_HEIGHT := 13.0       ## top of the rain box above the camera (m)
const FALL_SPEED := 10.5         ## terminal velocity of big storm drops (m/s)
const DROP_LIFETIME := 1.3       ## long enough to fall from the top of the box to the ground
const RAIN_AHEAD := 5.0          ## rain box centre shift along the camera's horizontal forward (m)
const RIPPLE_HALF := 10.0        ## half-size of the ripple patch on the ground (m)
const RIPPLE_AHEAD := 7.0        ## the patch is centred this far ahead of the camera (m)
const RIPPLE_SIZE := 0.24        ## quad size = max ripple diameter (m)
const RIPPLE_HEIGHT := 0.03      ## above GROUND_Y (asphalt lies at 0, markings just above it)
const RIPPLE_LIFETIME := 0.45
const RIPPLE_BUDGET_SHARE := 0.045   ## ripples = rain_particles x share, clamped below
const RIPPLE_MIN := 60
const RIPPLE_MAX := 640
const SPLASH_MAX_CAMERA_HEIGHT := 30.0
const HAIL_SPEED := 19.0
const MAX_HORIZONTAL_DRIFT := 30.0
const SHELTER_THRESHOLD := 0.3
const STREAK_OPACITY := 0.36
const HAIL_OPACITY := 0.85
const RIPPLE_OPACITY := 0.24
const STREAK_BRIGHTNESS := 1.3   ## streaks catch the sky light: a bit brighter than the scene

## Lens raindrops overlay (disabled for the menu background).
@export var lens_drops_enabled: bool = true

## Effective state (read-only for other code).
var intensity: float = 0.0
var hail: float = 0.0
var sheltered: bool = false
var shelter_fade: float = 1.0

var _drops: GPUParticles3D
var _ripples: GPUParticles3D
var _hail: GPUParticles3D
var _drop_process: ParticleProcessMaterial
var _hail_process: ParticleProcessMaterial
var _streak_mat: ShaderMaterial
var _hail_mat: ShaderMaterial
var _ripple_mat: ShaderMaterial
var _lens_layer: CanvasLayer
var _lens_mat: ShaderMaterial
var _lens_allowed: bool = true
var _applied_wind: Vector3 = Vector3(1.0e9, 0.0, 0.0)
var _shelter_timer: float = 0.0
var _last_cam_pos: Vector3 = Vector3.INF
var _cam_velocity: Vector3 = Vector3.ZERO


func _ready() -> void:
	var streak_shader := load(STREAK_SHADER_PATH) as Shader
	_streak_mat = ShaderMaterial.new()
	_streak_mat.shader = streak_shader
	_streak_mat.set_shader_parameter(&"opacity", STREAK_OPACITY)
	_hail_mat = ShaderMaterial.new()
	_hail_mat.shader = streak_shader
	_hail_mat.set_shader_parameter(&"tint", Color(0.92, 0.95, 1.0))
	_hail_mat.set_shader_parameter(&"opacity", HAIL_OPACITY)
	_hail_mat.set_shader_parameter(&"roundness", 0.7)
	_ripple_mat = ShaderMaterial.new()
	_ripple_mat.shader = load(SPLASH_SHADER_PATH) as Shader
	_ripple_mat.set_shader_parameter(&"opacity", RIPPLE_OPACITY)

	_drop_process = _make_fall_process(Vector3(AREA_HALF, SPAWN_HEIGHT * 0.45, AREA_HALF), FALL_SPEED, 3.0)
	var drop_mesh := QuadMesh.new()
	drop_mesh.size = Vector2(0.02, 0.6)
	_drops = _make_emitter("Drops", drop_mesh, _streak_mat, _drop_process, DROP_LIFETIME, GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY)

	_hail_process = _make_fall_process(Vector3(AREA_HALF * 0.8, SPAWN_HEIGHT * 0.45, AREA_HALF * 0.8), HAIL_SPEED, 6.0)
	_hail_process.scale_min = 0.6
	_hail_process.scale_max = 1.4
	var hail_mesh := QuadMesh.new()
	hail_mesh.size = Vector2(0.045, 0.14)
	_hail = _make_emitter("Hail", hail_mesh, _hail_mat, _hail_process, 1.1, GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY)

	# ripples: small flat rings lying on the ground (no billboarding), short-lived
	var ripple_process := ParticleProcessMaterial.new()
	ripple_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ripple_process.emission_box_extents = Vector3(RIPPLE_HALF, 0.0, RIPPLE_HALF)
	ripple_process.gravity = Vector3.ZERO
	ripple_process.initial_velocity_min = 0.0
	ripple_process.initial_velocity_max = 0.0
	ripple_process.scale_min = 0.6
	ripple_process.scale_max = 1.0
	ripple_process.color_initial_ramp = _alpha_ramp(0.4)
	var ripple_mesh := PlaneMesh.new()
	ripple_mesh.size = Vector2(RIPPLE_SIZE, RIPPLE_SIZE)
	_ripples = _make_emitter("Ripples", ripple_mesh, _ripple_mat, ripple_process, RIPPLE_LIFETIME, GPUParticles3D.TRANSFORM_ALIGN_DISABLED)

	_lens_layer = CanvasLayer.new()
	_lens_layer.name = "LensDrops"
	_lens_layer.layer = -1
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lens_mat = ShaderMaterial.new()
	_lens_mat.shader = load(LENS_SHADER_PATH) as Shader
	rect.material = _lens_mat
	_lens_layer.add_child(rect)
	_lens_layer.visible = false
	add_child(_lens_layer)
	refresh_quality()


## Re-reads the particle budget from Settings (call on Events.quality_changed).
func refresh_quality() -> void:
	var budget := int(Settings.q(&"rain_particles"))
	_drops.amount = maxi(budget, 64)
	_ripples.amount = clampi(int(float(budget) * RIPPLE_BUDGET_SHARE), RIPPLE_MIN, RIPPLE_MAX)
	_hail.amount = maxi(int(600.0 * float(Settings.q(&"particle_scale"))), 48)
	_lens_allowed = lens_drops_enabled and int(Settings.q(&"sky_quality")) >= 1


## Per-frame update from WeatherSystem. `rain_amount`/`hail_amount` 0..1, `wind` = air velocity at
## the camera (m/s), `brightness` = scene light level used to tint the drops.
func update_weather(cam: Camera3D, rain_amount: float, hail_amount: float, wind: Vector3, brightness: float, delta: float) -> void:
	if cam == null or not cam.is_inside_tree():
		_set_emitter(_drops, 0.0)
		_set_emitter(_hail, 0.0)
		_set_emitter(_ripples, 0.0)
		_lens_layer.visible = false
		return
	var c := cam.global_position
	if _last_cam_pos != Vector3.INF and delta > 0.0:
		var v := (c - _last_cam_pos) / delta
		if v.length() > 80.0:
			v = Vector3.ZERO   # camera teleported (cut / basement hatch)
		_cam_velocity = _cam_velocity.lerp(v, clampf(delta * 4.0, 0.0, 1.0))
	_last_cam_pos = c
	_update_shelter(c, delta)
	intensity = clampf(rain_amount, 0.0, 1.0) * shelter_fade
	hail = clampf(hail_amount, 0.0, 1.0) * shelter_fade

	# slant: horizontal air motion carries the drops; emit upwind so they cross the camera
	var horiz := Vector3(wind.x, 0.0, wind.z) * 0.85
	if horiz.length() > MAX_HORIZONTAL_DRIFT:
		horiz = horiz.normalized() * MAX_HORIZONTAL_DRIFT
	if horiz.distance_to(_applied_wind) > 0.75:
		_applied_wind = horiz
		_apply_velocity(_drop_process, horiz, FALL_SPEED, 3.0)
		_apply_velocity(_hail_process, horiz * 0.6, HAIL_SPEED, 6.0)
	var lead := _cam_velocity * 0.5
	# the camera looks forward: shift the boxes ahead so few particles are wasted behind it
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.ZERO
	_drops.global_position = c + Vector3(0.0, SPAWN_HEIGHT * 0.5, 0.0) + fwd * RAIN_AHEAD + lead - horiz * (SPAWN_HEIGHT / FALL_SPEED) * 0.5
	_hail.global_position = c + Vector3(0.0, SPAWN_HEIGHT * 0.5, 0.0) + fwd * RAIN_AHEAD * 0.8 + lead - horiz * 0.6 * (SPAWN_HEIGHT / HAIL_SPEED) * 0.5
	_ripples.global_position = Vector3(c.x, GameConst.GROUND_Y + RIPPLE_HEIGHT, c.z) + fwd * RIPPLE_AHEAD + Vector3(lead.x, 0.0, lead.z) * 0.6

	_set_emitter(_drops, intensity)
	_set_emitter(_hail, hail)
	var near_ground := c.y - GameConst.GROUND_Y < SPLASH_MAX_CAMERA_HEIGHT
	_set_emitter(_ripples, intensity if near_ground else 0.0)

	var b := clampf(brightness, 0.05, 2.0)
	_streak_mat.set_shader_parameter(&"brightness", b * STREAK_BRIGHTNESS)
	_streak_mat.set_shader_parameter(&"opacity", STREAK_OPACITY * shelter_fade)
	_hail_mat.set_shader_parameter(&"brightness", b * 1.2)
	_hail_mat.set_shader_parameter(&"opacity", HAIL_OPACITY * shelter_fade)
	_ripple_mat.set_shader_parameter(&"brightness", b)
	_ripple_mat.set_shader_parameter(&"opacity", RIPPLE_OPACITY * shelter_fade)

	var lens := smoothstep(0.45, 0.95, intensity) if _lens_allowed else 0.0
	_lens_layer.visible = lens > 0.02
	if _lens_layer.visible:
		_lens_mat.set_shader_parameter(&"amount", lens)
		_lens_mat.set_shader_parameter(&"brightness", b)


func _update_shelter(cam_pos: Vector3, delta: float) -> void:
	_shelter_timer -= delta
	if _shelter_timer <= 0.0:
		_shelter_timer = 0.25
		sheltered = WorldIndex.get_protection_at(cam_pos) > SHELTER_THRESHOLD
	shelter_fade = move_toward(shelter_fade, 0.0 if sheltered else 1.0, delta * 2.5)


func _make_fall_process(extents: Vector3, speed: float, spread_deg: float) -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = extents
	pm.gravity = Vector3(0.0, -3.0, 0.0)
	pm.scale_min = 0.7
	pm.scale_max = 1.3
	pm.color_initial_ramp = _alpha_ramp(0.4)
	_apply_velocity(pm, Vector3.ZERO, speed, spread_deg)
	return pm


func _apply_velocity(pm: ParticleProcessMaterial, horiz: Vector3, fall: float, spread_deg: float) -> void:
	var vel := horiz + Vector3(0.0, -fall, 0.0)
	pm.direction = vel.normalized()
	pm.spread = spread_deg
	pm.initial_velocity_min = vel.length() * 0.9
	pm.initial_velocity_max = vel.length() * 1.1


## Random per-particle alpha between `min_alpha` and 1 (picked from the initial colour ramp).
func _alpha_ramp(min_alpha: float) -> GradientTexture1D:
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, min_alpha))
	g.set_color(1, Color(1.0, 1.0, 1.0, 1.0))
	var tex := GradientTexture1D.new()
	tex.gradient = g
	tex.width = 32
	return tex


func _make_emitter(node_name: String, draw_mesh: Mesh, mat: Material, process: ParticleProcessMaterial, life: float, align: GPUParticles3D.TransformAlign) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.top_level = true
	p.local_coords = false
	p.lifetime = life
	p.process_material = process
	p.draw_pass_1 = draw_mesh
	p.material_override = mat
	p.transform_align = align
	p.visibility_aabb = AABB(Vector3(-60.0, -60.0, -60.0), Vector3(120.0, 120.0, 120.0))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.amount_ratio = 0.0
	p.emitting = false
	add_child(p)
	return p


func _set_emitter(p: GPUParticles3D, ratio: float) -> void:
	if ratio > 0.005:
		p.amount_ratio = clampf(ratio, 0.0, 1.0)
		if not p.emitting:
			p.emitting = true
	elif p.emitting:
		p.emitting = false

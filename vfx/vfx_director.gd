class_name VFXDirector
extends Node3D
## Pooled GPU particle effects driven by Events (Agent 8): glass shards, dust puffs, sparks with a
## flickering light, building-collapse dust clouds, leaf bursts, wind-borne litter around the
## camera and the debris / dust / mist swirl at the base of every tornado.
## Amounts scale with Settings.q(&"particle_scale"); everything is rebuilt on quality changes.
## Instanced by game.tscn (A1) and by the menu background (`menu_mode = true`: litter only).

@export var menu_mode := false

const MAX_EFFECT_DISTANCE := 160.0
const POOL_SIZES := {&"glass": 5, &"dust": 8, &"sparks": 4, &"collapse": 3, &"leaves": 3}
const BASE_AMOUNTS := {&"glass": 36, &"dust": 14, &"sparks": 40, &"collapse": 48, &"leaves": 40}
const LITTER_AMOUNT := 700
const TORNADO_SCAN_INTERVAL := 0.5   ## seconds between scans for visual-only (menu) tornadoes
const DUST_COLORS := {
	&"concrete": Color(0.62, 0.6, 0.57), &"wood": Color(0.5, 0.42, 0.32),
	&"dirt": Color(0.42, 0.34, 0.24), &"foliage": Color(0.35, 0.4, 0.25),
}

var _scale: float = 1.0
var _pools := {}                 # StringName -> Array[GPUParticles3D]
var _next := {}                  # StringName -> int
var _lights: Array[OmniLight3D] = []
var _light_left: Array[float] = []
var _litter: GPUParticles3D
var _litter_mat: ShaderMaterial
var _litter_wind := Vector3.ZERO
var _tornado_fx := {}            # instance id -> {root, mats}
var _scan_left: float = 0.0      # countdown to the next visual-only tornado scan
var _last := {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_build()
	Events.quality_changed.connect(func(_p: int) -> void: _build())
	Events.window_shattered.connect(_on_window_shattered)
	Events.debris_impact.connect(_on_debris_impact)
	Events.power_line_sparked.connect(func(pos: Vector3) -> void: spawn_sparks(pos, 1.0, true))
	Events.pole_snapped.connect(_on_pole_snapped)
	Events.building_destroyed.connect(_on_building_destroyed)
	Events.tree_uprooted.connect(_on_tree_uprooted)
	Events.tornado_spawned.connect(_on_tornado_spawned)
	Events.tornado_dissipated.connect(_on_tornado_dissipated)


func _exit_tree() -> void:
	VFXFactory.clear_cache()


# =====================================================================================
# Construction
# =====================================================================================
func _build() -> void:
	for n in get_children():
		n.queue_free()
	_pools.clear()
	_next.clear()
	_lights.clear()
	_light_left.clear()
	_tornado_fx.clear()
	_scale = float(Settings.q(&"particle_scale"))
	if not menu_mode:
		for kind: StringName in POOL_SIZES:
			var arr: Array[GPUParticles3D] = []
			for i in int(POOL_SIZES[kind]):
				arr.append(_make_one_shot(kind))
			_pools[kind] = arr
			_next[kind] = 0
		if Settings.preset > GameConst.QualityPreset.LOW:
			for i in 2:
				var l := OmniLight3D.new()
				l.light_color = Color(1.0, 0.72, 0.4)
				l.omni_range = 9.0
				l.shadow_enabled = false
				l.visible = false
				l.top_level = true
				add_child(l)
				_lights.append(l)
				_light_left.append(0.0)
	_make_litter()
	for t: Node in get_tree().get_nodes_in_group(GameConst.GROUP_TORNADO):
		if t is Node3D:
			_on_tornado_spawned(t as Node3D)


func _amount(kind: StringName) -> int:
	return maxi(int(round(float(BASE_AMOUNTS[kind]) * _scale)), 3)


func _make_one_shot(kind: StringName) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "FX_%s" % kind
	p.top_level = true
	p.one_shot = true
	p.emitting = false
	p.local_coords = false
	p.amount = _amount(kind)
	p.explosiveness = 1.0
	p.fixed_fps = 30
	var pm := ParticleProcessMaterial.new()
	match kind:
		&"glass":
			p.lifetime = 1.6
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
			pm.emission_box_extents = Vector3(0.8, 0.6, 0.05)
			pm.direction = Vector3(0, 0, 1)
			pm.spread = 55.0
			pm.initial_velocity_min = 2.0
			pm.initial_velocity_max = 7.0
			pm.gravity = Vector3(0, -9.8, 0)
			pm.damping_min = 0.2
			pm.damping_max = 0.8
			pm.scale_min = 0.04
			pm.scale_max = 0.16
			pm.use_rotation_3d = true
			pm.rotation_3d_min = Vector3(-180, -180, -180)
			pm.rotation_3d_max = Vector3(180, 180, 180)
			pm.use_rotation_velocity_3d = true
			pm.rotation_velocity_3d_min = Vector3(-500, -500, -500)
			pm.rotation_velocity_3d_max = Vector3(500, 500, 500)
			pm.color_ramp = VFXFactory.gradient(PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)]), PackedFloat32Array([0.0, 0.75, 1.0]))
			p.draw_pass_1 = VFXFactory.shard_mesh()
			p.material_override = VFXFactory.glass_material()
			p.visibility_aabb = AABB(Vector3(-8, -8, -8), Vector3(16, 12, 16))
		&"dust":
			p.lifetime = 2.2
			p.explosiveness = 0.9
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			pm.emission_sphere_radius = 0.6
			pm.direction = Vector3(0, 1, 0)
			pm.spread = 80.0
			pm.initial_velocity_min = 0.6
			pm.initial_velocity_max = 2.5
			pm.gravity = Vector3(0, 0.4, 0)
			pm.damping_min = 1.5
			pm.damping_max = 2.5
			pm.scale_min = 0.8
			pm.scale_max = 1.8
			pm.scale_curve = VFXFactory.curve(PackedVector2Array([Vector2(0, 0.4), Vector2(0.4, 1.0), Vector2(1, 1.5)]))
			pm.angle_min = -180.0
			pm.angle_max = 180.0
			pm.angular_velocity_min = -40.0
			pm.angular_velocity_max = 40.0
			pm.color_ramp = VFXFactory.gradient(PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)]), PackedFloat32Array([0.0, 0.12, 1.0]))
			p.draw_pass_1 = VFXFactory.quad_mesh()
			p.material_override = VFXFactory.billboard_material(Color(1, 1, 1, 1))
			p.visibility_aabb = AABB(Vector3(-6, -2, -6), Vector3(12, 10, 12))
		&"sparks":
			p.lifetime = 0.8
			pm.direction = Vector3(0, 1, 0)
			pm.spread = 75.0
			pm.initial_velocity_min = 4.0
			pm.initial_velocity_max = 11.0
			pm.gravity = Vector3(0, -9.8, 0)
			pm.damping_min = 0.3
			pm.damping_max = 0.8
			pm.particle_flag_align_y = true
			pm.scale_min = 0.12
			pm.scale_max = 0.3
			pm.color_ramp = VFXFactory.gradient(PackedColorArray([Color(1, 0.95, 0.7, 1), Color(1, 0.6, 0.2, 1), Color(0.8, 0.2, 0.05, 0)]), PackedFloat32Array([0.0, 0.4, 1.0]))
			p.draw_pass_1 = VFXFactory.spark_mesh()
			p.material_override = VFXFactory.spark_material()
			p.visibility_aabb = AABB(Vector3(-8, -8, -8), Vector3(16, 14, 16))
		&"collapse":
			p.lifetime = 7.0
			p.explosiveness = 0.6
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
			pm.emission_box_extents = Vector3(7, 4, 7)
			pm.direction = Vector3(0, 1, 0)
			pm.spread = 180.0
			pm.initial_velocity_min = 1.5
			pm.initial_velocity_max = 5.0
			pm.gravity = Vector3(0, 0.6, 0)
			pm.damping_min = 0.6
			pm.damping_max = 1.2
			pm.scale_min = 3.0
			pm.scale_max = 7.0
			pm.scale_curve = VFXFactory.curve(PackedVector2Array([Vector2(0, 0.5), Vector2(1, 1.8)]))
			pm.angle_min = -180.0
			pm.angle_max = 180.0
			pm.angular_velocity_min = -15.0
			pm.angular_velocity_max = 15.0
			pm.color = Color(0.55, 0.52, 0.47)
			pm.color_ramp = VFXFactory.gradient(PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0.6), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)]), PackedFloat32Array([0.0, 0.08, 0.5, 1.0]))
			p.draw_pass_1 = VFXFactory.quad_mesh()
			p.material_override = VFXFactory.billboard_material(Color(1, 1, 1, 1))
			p.visibility_aabb = AABB(Vector3(-40, -5, -40), Vector3(80, 50, 80))
		&"leaves":
			p.lifetime = 4.0
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			pm.emission_sphere_radius = 2.5
			pm.direction = Vector3(0, 1, 0)
			pm.spread = 180.0
			pm.initial_velocity_min = 1.0
			pm.initial_velocity_max = 4.0
			pm.gravity = Vector3(0, -2.0, 0)
			pm.damping_min = 1.0
			pm.damping_max = 2.0
			pm.scale_min = 0.12
			pm.scale_max = 0.22
			pm.use_rotation_3d = true
			pm.rotation_3d_min = Vector3(-180, -180, -180)
			pm.rotation_3d_max = Vector3(180, 180, 180)
			pm.use_rotation_velocity_3d = true
			pm.rotation_velocity_3d_min = Vector3(-300, -300, -300)
			pm.rotation_velocity_3d_max = Vector3(300, 300, 300)
			pm.color_initial_ramp = VFXFactory.gradient(PackedColorArray([Color(0.25, 0.42, 0.12), Color(0.45, 0.5, 0.15), Color(0.6, 0.45, 0.15)]), PackedFloat32Array([0.0, 0.5, 1.0]))
			p.draw_pass_1 = VFXFactory.quad_mesh()
			p.material_override = VFXFactory.litter_material()
			p.visibility_aabb = AABB(Vector3(-12, -8, -12), Vector3(24, 16, 24))
	p.process_material = pm
	add_child(p)
	return p


func _make_litter() -> void:
	_litter_mat = VFXFactory.litter_process_material()
	_litter_mat.set_shader_parameter(&"ground_y", GameConst.GROUND_Y)
	# a touch larger than life so leaves and scraps stay readable (not sub-pixel) on phone screens
	_litter_mat.set_shader_parameter(&"size_scale", 1.6)
	_litter = GPUParticles3D.new()
	_litter.name = "WindLitter"
	_litter.top_level = true
	_litter.amount = maxi(int(LITTER_AMOUNT * _scale), 24)
	_litter.lifetime = 600.0
	_litter.explosiveness = 1.0
	_litter.fixed_fps = 0
	_litter.interpolate = false
	_litter.local_coords = false
	_litter.process_material = _litter_mat
	_litter.draw_pass_1 = VFXFactory.quad_mesh()
	_litter.material_override = VFXFactory.litter_material()
	_litter.visibility_aabb = AABB(Vector3(-40, -25, -40), Vector3(80, 50, 80))
	add_child(_litter)


# =====================================================================================
# Frame update
# =====================================================================================
func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_update_litter(cam, delta)
	for i in _lights.size():
		if _light_left[i] > 0.0:
			_light_left[i] -= delta
			_lights[i].light_energy = _rng.randf_range(0.0, 4.0) if _light_left[i] > 0.0 else 0.0
			_lights[i].visible = _light_left[i] > 0.0
	_scan_left -= delta
	if _scan_left <= 0.0:
		_scan_left = TORNADO_SCAN_INTERVAL
		_scan_visual_tornadoes()
	_update_tornado_fx()


## Visual-only tornadoes (the main-menu funnel) never emit `tornado_spawned`, and they appear a
## couple of frames after this director is ready, so they are picked up here. The group holds at
## most a couple of nodes. Real tornadoes keep using the spawn / dissipate signals.
func _scan_visual_tornadoes() -> void:
	for t: Node in get_tree().get_nodes_in_group(GameConst.GROUP_TORNADO):
		if t is Node3D and t.get(&"visual_only") == true and not _tornado_fx.has(t.get_instance_id()):
			_on_tornado_spawned(t as Node3D)


func _update_litter(cam: Camera3D, delta: float) -> void:
	var cp := cam.global_position
	_litter.global_position = cp
	var amb := Wind.get_ambient_wind(cp)
	var spd := Wind.get_wind(cp).length()
	if menu_mode and amb.length() < 18.0:
		amb = Wind.ambient_direction * 18.0
		spd = maxf(spd, 18.0)
	_litter_wind = _litter_wind.lerp(amb, minf(delta * 2.0, 1.0))
	var density := 0.05 + 0.95 * smoothstep(4.0, 26.0, spd)
	_litter_mat.set_shader_parameter(&"center", cp)
	_litter_mat.set_shader_parameter(&"wind", _litter_wind)
	_litter_mat.set_shader_parameter(&"density", density)


func _update_tornado_fx() -> void:
	var dead: Array[int] = []
	var focus := GameState.focus_node.global_position if is_instance_valid(GameState.focus_node) else Vector3.ZERO
	var nearest := Wind.get_nearest_source(focus)
	for key: int in _tornado_fx:
		var e: Dictionary = _tornado_fx[key]
		var t := instance_from_id(key) as Node3D
		if t == null or not t.is_inside_tree():
			dead.append(key)
			continue
		(e["root"] as Node3D).global_position = t.global_position
		var is_global := nearest == t
		var radius := float(t.call(&"get_core_radius")) if t.has_method(&"get_core_radius") else 60.0
		var intensity := float(t.call(&"get_intensity")) if t.has_method(&"get_intensity") else 1.0
		for m: ShaderMaterial in e["mats"]:
			m.set_shader_parameter(&"use_global_source", is_global)
			m.set_shader_parameter(&"source_radius", radius)
			m.set_shader_parameter(&"source_intensity", intensity)
	for key in dead:
		(_tornado_fx[key]["root"] as Node3D).queue_free()
		_tornado_fx.erase(key)


# =====================================================================================
# Tornado swirl
# =====================================================================================
func _on_tornado_spawned(t: Node3D) -> void:
	if t == null or not is_instance_valid(t) or _tornado_fx.has(t.get_instance_id()):
		return
	var root := Node3D.new()
	root.name = "TornadoSwirl"
	root.top_level = true
	add_child(root)
	root.global_position = t.global_position
	var mats: Array[ShaderMaterial] = []
	# debris chunks spiralling up the funnel
	mats.append(_vortex_emitter(root, int(360 * _scale), VFXFactory.chunk_mesh(), VFXFactory.chunk_material(), {
		&"radius_range": Vector2(0.4, 1.8), &"height_max": 110.0, &"rise_speed": 14.0, &"size_range": Vector2(0.25, 2.4),
		&"color_a": Color(0.16, 0.13, 0.1), &"color_b": Color(0.45, 0.41, 0.36), &"orbit_scale": 0.6}))
	# brown dust skirt at the ground
	mats.append(_vortex_emitter(root, int(110 * _scale), VFXFactory.quad_mesh(), VFXFactory.billboard_material(Color(1, 1, 1, 1)), {
		&"radius_range": Vector2(0.6, 2.3), &"height_max": 40.0, &"ground_layer": 0.85, &"rise_speed": 8.0, &"size_range": Vector2(16.0, 38.0),
		&"color_a": Color(0.33, 0.28, 0.23), &"color_b": Color(0.48, 0.43, 0.37), &"alpha": 0.6, &"fade_by_alpha": true, &"orbit_scale": 0.45, &"spin_speed": 0.4}))
	# rain-soaked mist around the core
	mats.append(_vortex_emitter(root, int(40 * _scale), VFXFactory.quad_mesh(), VFXFactory.billboard_material(Color(1, 1, 1, 1)), {
		&"radius_range": Vector2(1.2, 3.0), &"height_max": 30.0, &"ground_layer": 1.0, &"rise_speed": 3.0, &"size_range": Vector2(25.0, 55.0),
		&"color_a": Color(0.55, 0.58, 0.62), &"color_b": Color(0.7, 0.72, 0.75), &"alpha": 0.18, &"fade_by_alpha": true, &"orbit_scale": 0.25, &"spin_speed": 0.2}))
	_tornado_fx[t.get_instance_id()] = {"root": root, "mats": mats}


func _vortex_emitter(root: Node3D, amount: int, mesh: Mesh, draw_mat: Material, params: Dictionary) -> ShaderMaterial:
	var mat := VFXFactory.vortex_material()
	for k: StringName in params:
		mat.set_shader_parameter(k, params[k])
	var p := GPUParticles3D.new()
	p.amount = maxi(amount, 8)
	p.lifetime = 3600.0
	p.explosiveness = 1.0
	p.fixed_fps = 0
	p.interpolate = false
	p.local_coords = false
	p.process_material = mat
	p.draw_pass_1 = mesh
	p.material_override = draw_mat
	p.visibility_aabb = AABB(Vector3(-600, -20, -600), Vector3(1200, 260, 1200))
	root.add_child(p)
	return mat


func _on_tornado_dissipated(t: Node3D) -> void:
	if t == null or not is_instance_valid(t):
		return
	var key := t.get_instance_id()
	if _tornado_fx.has(key):
		var root: Node3D = _tornado_fx[key]["root"]
		_tornado_fx.erase(key)
		for c in root.get_children():
			(c as GPUParticles3D).emitting = false
		get_tree().create_timer(4.0).timeout.connect(root.queue_free)


# =====================================================================================
# One-shot effects (public: other systems may call them through duck typing)
# =====================================================================================
func spawn_glass(pos: Vector3, normal: Vector3, count: int) -> void:
	if not _ok(&"glass", pos, 0.06, MAX_EFFECT_DISTANCE):
		return
	var n := normal.normalized() if normal.length_squared() > 0.001 else Vector3.FORWARD
	var up := Vector3.UP if absf(n.y) < 0.95 else Vector3.RIGHT
	var basis := Basis.looking_at(-n, up)
	_emit(&"glass", Transform3D(basis, pos), clampf(0.3 + count * 0.15, 0.3, 1.0))


func spawn_dust(pos: Vector3, material: StringName, strength: float = 1.0) -> void:
	if not _ok(&"dust", pos, 0.05, MAX_EFFECT_DISTANCE):
		return
	var p := _emit(&"dust", Transform3D(Basis(), pos), clampf(strength, 0.25, 1.0))
	if p != null:
		var col: Color = DUST_COLORS.get(material, Color(0.55, 0.53, 0.5))
		(p.process_material as ParticleProcessMaterial).color = col


func spawn_sparks(pos: Vector3, strength: float = 1.0, with_light: bool = true) -> void:
	if not _ok(&"sparks", pos, 0.12, MAX_EFFECT_DISTANCE):
		return
	_emit(&"sparks", Transform3D(Basis(), pos), clampf(strength, 0.3, 1.0))
	if with_light and not _lights.is_empty():
		var i := 0 if _light_left[0] <= _light_left[_lights.size() - 1] else _lights.size() - 1
		_lights[i].global_position = pos + Vector3.UP * 0.5
		_light_left[i] = _rng.randf_range(0.4, 1.2)


func spawn_collapse(center: Vector3, size: Vector3) -> void:
	if not _ok(&"collapse", center, 0.3, 600.0):
		return
	var half := (size * 0.5).clamp(Vector3(3, 2, 3), Vector3(30, 20, 30))
	var p := _emit(&"collapse", Transform3D(Basis(), center + Vector3.UP * half.y * 0.5), 1.0)
	if p != null:
		(p.process_material as ParticleProcessMaterial).emission_box_extents = half


func spawn_leaves(pos: Vector3) -> void:
	if not _ok(&"leaves", pos, 0.2, MAX_EFFECT_DISTANCE):
		return
	_emit(&"leaves", Transform3D(Basis(), pos + Vector3.UP * 5.0), 1.0)


func _ok(key: StringName, pos: Vector3, interval: float, max_dist: float) -> bool:
	if menu_mode or not _pools.has(key):
		return false
	var cam := get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_to(pos) > max_dist:
		return false
	var now := Time.get_ticks_msec() * 0.001
	if now - float(_last.get(key, -100.0)) < interval:
		return false
	_last[key] = now
	return true


func _emit(kind: StringName, xform: Transform3D, ratio: float) -> GPUParticles3D:
	var arr: Array = _pools.get(kind, [])
	if arr.is_empty():
		return null
	var i: int = _next[kind]
	_next[kind] = (i + 1) % arr.size()
	var p: GPUParticles3D = arr[i]
	p.global_transform = xform
	p.amount_ratio = ratio
	p.restart()
	p.emitting = true
	return p


# =====================================================================================
# Event handlers
# =====================================================================================
func _on_window_shattered(pos: Vector3, normal: Vector3, count: int) -> void:
	spawn_glass(pos, normal, count)


func _on_debris_impact(pos: Vector3, impulse: float, material: StringName) -> void:
	if material == GameConst.MAT_METAL and impulse > 800.0:
		spawn_sparks(pos, clampf(impulse / 4000.0, 0.3, 1.0), false)
	elif material == GameConst.MAT_CONCRETE or material == GameConst.MAT_WOOD or material == GameConst.MAT_DIRT:
		if impulse > 60.0:
			spawn_dust(pos, material, clampf(impulse / 2000.0, 0.25, 1.0))
	elif material == GameConst.MAT_GLASS and impulse > 40.0:
		spawn_glass(pos, Vector3.UP, 2)


func _on_pole_snapped(pos: Vector3) -> void:
	spawn_sparks(pos + Vector3.UP * 8.0, 1.0, true)
	spawn_dust(pos, GameConst.MAT_DIRT, 0.6)


func _on_building_destroyed(b: Node3D) -> void:
	if b == null or not is_instance_valid(b):
		return
	var center: Vector3 = b.call(&"get_center") if b.has_method(&"get_center") else b.global_position
	var size := Vector3(14, 10, 14)
	if b.has_method(&"get_world_aabb"):
		var box: AABB = b.call(&"get_world_aabb")
		size = box.size
		center = Vector3(center.x, box.position.y, center.z)
	spawn_collapse(center, size)


func _on_tree_uprooted(pos: Vector3) -> void:
	spawn_dust(pos, GameConst.MAT_DIRT, 0.8)
	spawn_leaves(pos)


## Debug / tests: counts of live effect emitters.
func get_debug_counts() -> Dictionary:
	var active := 0
	for kind: StringName in _pools:
		for p: GPUParticles3D in _pools[kind]:
			if p.emitting:
				active += 1
	return {"one_shots_active": active, "tornado_swirls": _tornado_fx.size(), "litter_amount": _litter.amount if _litter != null else 0, "scale": _scale}

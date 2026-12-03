class_name VehicleDressing
extends Node3D
## Cosmetic parts of a `Vehicle` (Agent 6), driven by the vehicle every physics tick:
##  * head/tail/brake lights and the police light bar: the asset's modelled lamp surfaces lit through the
##    body's instance uniforms lights_on / brake_on / siren_on (Assets `light_surfaces`); assets without
##    lamp surfaces get emissive box clusters instead (meshes cached per type, materials shared),
##  * one headlight SpotLight3D (no shadows, distance-faded — mobile friendly),
##  * two animated wipers (Assets wiper mesh at `wiper_pivots`),
##  * a steering wheel that turns with the front wheels,
##  * the first-person instrument cluster (procedural speedometer + tachometer, art/shaders/
##    vehicle_gauges.gdshader) on the Assets interior's instrument hood, built lazily the first time a
##    player takes the wheel; dashboard, seats and trim come with the Assets interior mesh.

enum Tail { OFF, RUNNING, BRAKE }

const LIGHT_RANGE := 38.0
const LIGHT_ENERGY := 4.0
const WIPER_STROKES_PER_SECOND := 0.8
const WIPER_SWEEP := 1.55
const STEERING_RATIO := 7.0
const INTERIOR_COLOR := Color(0.08, 0.08, 0.09)
const DETAIL_RANGE := 45.0
const GAUGE_SHADER := preload("res://art/shaders/vehicle_gauges.gdshader")
## Instrument cluster quad (m) and its backward lean toward the driver's eye (rad).
const GAUGE_SIZE := Vector2(0.3, 0.085)
const GAUGE_TILT := 0.35
## Dial ranges: speedometer 0–240 km/h (bus 0–120), tachometer 0–8000 rpm (bus 0–3000).
const SPEEDO_MAX_KMH := 240.0
const TACHO_MAX_RPM := 8000.0
const NEEDLE_RATE := 2.5

static var _materials := {}
static var _cluster_cache := {}
static var _wheel_torus: TorusMesh = null
static var _wheel_spokes: ArrayMesh = null
static var _gauge_quad: QuadMesh = null

var _head_mi: MeshInstance3D = null
var _tail_mi: MeshInstance3D = null
var _body: GeometryInstance3D = null
var _siren_on := false
var _spot: SpotLight3D
var _wiper_pivots: Array[Node3D] = []
var _steer_spin: Node3D
var _cockpit: Node3D = null
var _gauges: MeshInstance3D = null
var _gauge_speed := 0.0
var _gauge_rpm := 0.0
var _dims := Vector3(1.8, 1.45, 4.6)
var _driver_head := Vector3(0.4, 0.75, 0.0)
var _cluster_face := Vector3.INF
var _head_on := false
var _tail_state := -1
var _wiper_phase := 0.0
var _wiper_amount := 0.0
var _wiper_half := 0
var _wrecked := false


## Builds every cosmetic part from the `Assets.build_vehicle()` dictionary. `body` = the vehicle's
## body mesh instance, whose modelled lamps (if any) are switched through its instance uniforms.
func build(vehicle_type: StringName, parts: Dictionary, body: GeometryInstance3D = null) -> void:
	_dims = parts.get("dimensions", _dims)
	_driver_head = parts.get("driver_head", Vector3(_dims.x * 0.22, 0.75, 0.0))
	_cluster_face = parts.get("cluster_face", _driver_head + Vector3(0.0, -0.19, 0.38))
	var lamp_surfaces: Array = parts.get("light_surfaces", [])
	if body != null and not lamp_surfaces.is_empty():
		_body = body
	else:
		var clusters := _get_clusters(vehicle_type, parts)
		_head_mi = _add_mesh(self, clusters[0], _material(&"head_off"))
		_tail_mi = _add_mesh(self, clusters[1], _material(&"tail_off"))
		_head_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_tail_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# headlight beam
	var heads: Array = parts.get("headlight_positions", [])
	var mid := Vector3(0.0, 0.0, _dims.z * 0.5)
	if not heads.is_empty():
		mid = Vector3.ZERO
		for p: Vector3 in heads:
			mid += p
		mid /= float(heads.size())
	_spot = SpotLight3D.new()
	_spot.position = mid + Vector3(0.0, 0.0, 0.15)
	_spot.rotation = Vector3(-0.1, PI, 0.0)   # SpotLight shines along its −Z → turned to the car's +Z, slightly down
	_spot.spot_range = LIGHT_RANGE
	_spot.spot_angle = 34.0
	_spot.light_energy = LIGHT_ENERGY
	_spot.light_color = Color(1.0, 0.95, 0.85)
	_spot.shadow_enabled = false
	_spot.distance_fade_enabled = true
	_spot.distance_fade_begin = 70.0
	_spot.distance_fade_length = 25.0
	_spot.visible = false
	add_child(_spot)
	# wipers
	var wiper_mesh: Mesh = parts.get("wiper")
	for p: Vector3 in parts.get("wiper_pivots", []):
		var pivot := Node3D.new()
		pivot.position = p + Vector3(0.0, 0.0, 0.035)
		add_child(pivot)
		if wiper_mesh != null:
			var wmi := _add_mesh(pivot, wiper_mesh, null)
			wmi.visibility_range_end = DETAIL_RANGE
			wmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_wiper_pivots.append(pivot)
	# steering wheel: axis (local +Y) tilted toward the driver's chest
	var mount := Node3D.new()
	mount.position = parts.get("steering_wheel_pos", _driver_head + Vector3(0.0, -0.36, 0.42))
	mount.rotation = Vector3(-1.18, 0.0, 0.0)
	add_child(mount)
	_steer_spin = Node3D.new()
	mount.add_child(_steer_spin)
	var interior := _material(&"interior")
	var ring := _add_mesh(_steer_spin, _get_wheel_torus(), interior)
	ring.visibility_range_end = DETAIL_RANGE
	var spokes := _add_mesh(_steer_spin, _get_wheel_spokes(), interior)
	spokes.visibility_range_end = DETAIL_RANGE


## Updates light materials only when something changed (cheap to call every tick).
func set_state(headlights: bool, tail: int) -> void:
	if _wrecked:
		headlights = false
		tail = Tail.OFF
	if headlights != _head_on:
		_head_on = headlights
		_spot.visible = headlights
		if _body != null:
			_body.set_instance_shader_parameter(&"lights_on", 1.0 if headlights else 0.0)
		else:
			_head_mi.material_override = _material(&"head_on" if headlights else &"head_off")
	if tail != _tail_state:
		_tail_state = tail
		if _body != null:
			# running tail lights follow lights_on in the lamp shader; only the brake level is separate
			_body.set_instance_shader_parameter(&"brake_on", 1.0 if tail == Tail.BRAKE else 0.0)
			return
		match tail:
			Tail.BRAKE:
				_tail_mi.material_override = _material(&"tail_brake")
			Tail.RUNNING:
				_tail_mi.material_override = _material(&"tail_run")
			_:
				_tail_mi.material_override = _material(&"tail_off")


## Steering wheel follows the front-wheel angle (rad, + = left); wipers sweep while `wipers_active`
## and park smoothly when switched off. `audible` plays the wiper sound (player's car only).
func animate(delta: float, steering_angle: float, wipers_active: bool, audible: bool) -> void:
	_steer_spin.rotation.y = steering_angle * STEERING_RATIO
	if not wipers_active and _wiper_amount <= 0.001:
		return
	_wiper_phase = fmod(_wiper_phase + delta * WIPER_STROKES_PER_SECOND * TAU, TAU)
	_wiper_amount = move_toward(_wiper_amount, 1.0 if wipers_active else 0.0, delta * 1.5)
	var angle := (0.5 - 0.5 * cos(_wiper_phase)) * WIPER_SWEEP * _wiper_amount
	for p in _wiper_pivots:
		p.rotation.z = angle
	var half := int(_wiper_phase / PI)
	if half != _wiper_half:
		_wiper_half = half
		if audible and wipers_active and Audio.has_stream(&"wiper") and not _wiper_pivots.is_empty():
			Audio.play_3d(&"wiper", _wiper_pivots[0].global_position, -12.0, 1.0, 12.0)


## First-person extras on top of the Assets interior: the backlit instrument cluster on the instrument
## hood's rear face, leaning back toward the driver. Built once, then just shown.
func ensure_cockpit() -> void:
	if _cockpit != null:
		_cockpit.visible = true
		return
	_cockpit = Node3D.new()
	add_child(_cockpit)
	# lean back around the quad's centre and stay in front of the hood face (top edge included)
	var forward_shift := GAUGE_SIZE.y * 0.5 * sin(GAUGE_TILT) + 0.006
	_gauges = _add_mesh(_cockpit, _get_gauge_quad(), _material(&"gauges"))
	_gauges.transform = Transform3D(Basis(Vector3.RIGHT, GAUGE_TILT) * Basis(Vector3.UP, PI), _cluster_face - Vector3(0.0, 0.0, forward_shift))
	_gauges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_gauges.visibility_range_end = 30.0
	_gauge_speed = 0.0
	_gauge_rpm = 0.0
	update_gauges(0.0, 0.0, 0.0, 6500.0, 190.0, true)


## Hides the cockpit extras (the player got out; gauges of a parked car stay dark).
func hide_cockpit() -> void:
	if _cockpit != null:
		_cockpit.visible = false


## Feeds the instrument cluster (player's car only). Needles ease toward the targets like real ones.
func update_gauges(delta: float, speed_kmh: float, rpm: float, redline: float, top_kmh: float, lit: bool) -> void:
	if _gauges == null or not _cockpit.visible:
		return
	var speed_range := SPEEDO_MAX_KMH if top_kmh > 130.0 else SPEEDO_MAX_KMH * 0.5
	var rpm_range := TACHO_MAX_RPM if redline > 4000.0 else 3000.0
	var rate := NEEDLE_RATE * delta
	_gauge_speed = move_toward(_gauge_speed, clampf(absf(speed_kmh) / speed_range, 0.0, 1.03), rate)
	_gauge_rpm = move_toward(_gauge_rpm, clampf(rpm / rpm_range, 0.0, 1.03) if lit else 0.0, rate)
	_gauges.set_instance_shader_parameter(&"speed_frac", _gauge_speed)
	_gauges.set_instance_shader_parameter(&"rpm_frac", _gauge_rpm)
	_gauges.set_instance_shader_parameter(&"redline_frac", clampf(redline / rpm_range, 0.0, 1.0))
	_gauges.set_instance_shader_parameter(&"backlight", 1.0 if lit and not _wrecked else 0.0)


## True once the first-person cockpit extras exist.
func has_cockpit() -> bool:
	return _cockpit != null


## Police light bar (no-op for assets without one: the uniform is simply unused).
func set_siren(on: bool) -> void:
	on = on and not _wrecked
	if on == _siren_on or _body == null:
		return
	_siren_on = on
	_body.set_instance_shader_parameter(&"siren_on", 1.0 if on else 0.0)


func set_wrecked() -> void:
	set_siren(false)
	set_state(false, Tail.OFF)
	_wrecked = true
	_spot.visible = false


func _add_mesh(parent: Node3D, mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	if mat != null:
		mi.material_override = mat
	parent.add_child(mi)
	return mi


static func _get_clusters(vehicle_type: StringName, parts: Dictionary) -> Array[Mesh]:
	if _cluster_cache.has(vehicle_type):
		return _cluster_cache[vehicle_type]
	var out: Array[Mesh] = [
		_box_cluster(parts.get("headlight_positions", []), Vector3(0.34, 0.15, 0.05), 0.02),
		_box_cluster(parts.get("taillight_positions", []), Vector3(0.3, 0.13, 0.05), -0.02),
	]
	_cluster_cache[vehicle_type] = out
	return out


static func _box_cluster(points: Array, size: Vector3, dz: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p: Vector3 in points:
		Assets.add_box(st, Transform3D(Basis(), p + Vector3(0.0, 0.0, dz)), size)
	return st.commit()


static func _get_wheel_torus() -> TorusMesh:
	if _wheel_torus == null:
		_wheel_torus = TorusMesh.new()
		_wheel_torus.inner_radius = 0.15
		_wheel_torus.outer_radius = 0.185
		_wheel_torus.rings = 18
		_wheel_torus.ring_segments = 8
	return _wheel_torus


static func _get_wheel_spokes() -> ArrayMesh:
	if _wheel_spokes == null:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		Assets.add_box(st, Transform3D(), Vector3(0.32, 0.025, 0.035))
		Assets.add_box(st, Transform3D(Basis(), Vector3(0.0, 0.0, -0.08)), Vector3(0.035, 0.025, 0.16))
		Assets.add_box(st, Transform3D(Basis(), Vector3(0.0, -0.12, 0.0)), Vector3(0.05, 0.24, 0.05))
		_wheel_spokes = st.commit()
	return _wheel_spokes


static func _get_gauge_quad() -> QuadMesh:
	if _gauge_quad == null:
		_gauge_quad = QuadMesh.new()
		_gauge_quad.size = GAUGE_SIZE
	return _gauge_quad


static func _material(id: StringName) -> Material:
	if _materials.has(id):
		return _materials[id]
	var m: Material
	match id:
		&"head_off":
			m = _light_material(&"headlight", Color(1.0, 0.95, 0.8), 0.06)
		&"head_on":
			m = _light_material(&"headlight", Color(1.0, 0.95, 0.8), 6.0)
		&"tail_off":
			m = _light_material(&"taillight", Color(0.9, 0.05, 0.03), 0.12)
		&"tail_run":
			m = _light_material(&"taillight", Color(0.9, 0.05, 0.03), 1.6)
		&"tail_brake":
			m = _light_material(&"taillight", Color(1.0, 0.06, 0.03), 5.5)
		&"gauges":
			var g := ShaderMaterial.new()
			g.shader = GAUGE_SHADER
			g.set_shader_parameter(&"aspect", GAUGE_SIZE.x / GAUGE_SIZE.y)
			m = g
		_:
			var i := StandardMaterial3D.new()
			i.albedo_color = INTERIOR_COLOR
			i.roughness = 0.8
			m = i
	_materials[id] = m
	return m


static func _light_material(base_id: StringName, color: Color, energy: float) -> BaseMaterial3D:
	var src := Assets.get_material(base_id)
	var m: BaseMaterial3D = src.duplicate() as BaseMaterial3D if src is BaseMaterial3D else StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	m.albedo_color = Color(color.r * 0.7, color.g * 0.7, color.b * 0.7)
	m.roughness = 0.15
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m

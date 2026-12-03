class_name VehicleDressing
extends Node3D
## Cosmetic parts of a `Vehicle` (Agent 6), driven by the vehicle every physics tick:
##  * head/tail light clusters (meshes cached per vehicle type, emissive materials shared by all cars),
##  * one headlight SpotLight3D (no shadows, distance-faded — mobile friendly),
##  * two animated wipers (Assets wiper mesh at `wiper_pivots`),
##  * a steering wheel that turns with the front wheels,
##  * the first-person cockpit shell (dashboard, pillars, door panels, roof liner, gauges), built lazily
##    the first time a player takes the wheel (the exterior body is invisible from inside).

enum Tail { OFF, RUNNING, BRAKE }

const LIGHT_RANGE := 38.0
const LIGHT_ENERGY := 4.0
const WIPER_STROKES_PER_SECOND := 0.8
const WIPER_SWEEP := 1.55
const STEERING_RATIO := 7.0
const INTERIOR_COLOR := Color(0.08, 0.08, 0.09)
const LINER_COLOR := Color(0.5, 0.48, 0.45)
const DETAIL_RANGE := 45.0

static var _materials := {}
static var _cluster_cache := {}
static var _wheel_torus: TorusMesh = null
static var _wheel_spokes: ArrayMesh = null

var _head_mi: MeshInstance3D
var _tail_mi: MeshInstance3D
var _spot: SpotLight3D
var _wiper_pivots: Array[Node3D] = []
var _steer_spin: Node3D
var _cockpit: Node3D = null
var _dims := Vector3(1.8, 1.45, 4.6)
var _driver_head := Vector3(0.4, 0.75, 0.0)
var _head_on := false
var _tail_state := -1
var _wiper_phase := 0.0
var _wiper_amount := 0.0
var _wiper_half := 0
var _wrecked := false


## Builds every cosmetic part from the `Assets.build_vehicle()` dictionary.
func build(vehicle_type: StringName, parts: Dictionary) -> void:
	_dims = parts.get("dimensions", _dims)
	_driver_head = parts.get("driver_head", Vector3(_dims.x * 0.22, 0.75, 0.0))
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
	mount.position = _driver_head + Vector3(0.0, -0.36, 0.42)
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
		_head_mi.material_override = _material(&"head_on" if headlights else &"head_off")
		_spot.visible = headlights
	if tail != _tail_state:
		_tail_state = tail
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


## First-person cockpit shell; built once, then just shown.
func ensure_cockpit() -> void:
	if _cockpit != null:
		_cockpit.visible = true
		return
	_cockpit = Node3D.new()
	add_child(_cockpit)
	var h := _driver_head
	var w := _dims.x
	# Cabin frame from the published parts (Assets layout: head = cabin centre + 0.15, wipers at the
	# windshield base = cabin centre - 0.35·cabin height, glass from wiper + 0.05, cabin centred at -0.05·length).
	var shield_z := h.z + 0.92
	var wiper_y := h.y - 0.35
	if not _wiper_pivots.is_empty():
		shield_z = _wiper_pivots[0].position.z - 0.035
		wiper_y = _wiper_pivots[0].position.y
	var cabin_c := h.y - 0.15
	var cabin_h := clampf((cabin_c - wiper_y) / 0.35, 0.4, 2.0)
	var roof_y := cabin_c + cabin_h * 0.5
	var floor_y := cabin_c - cabin_h * 0.5 + 0.02
	var glass_y := wiper_y + 0.05
	var dash_top := glass_y - 0.015
	var cab_rear := -shield_z - _dims.z * 0.1
	var dash_near := h.z + 0.49
	var dash_far := maxf(shield_z + 0.02, dash_near + 0.3)
	var side_x := w * 0.45 - 0.05
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	Assets.add_box(st, Transform3D(Basis(), Vector3(0.0, (floor_y + dash_top) * 0.5 - 0.01, (dash_near + dash_far) * 0.5)), Vector3(w * 0.86, dash_top - floor_y + 0.02, dash_far - dash_near))  # dashboard
	Assets.add_box(st, Transform3D(Basis(), Vector3(0.0, floor_y - 0.01, (cab_rear + dash_near) * 0.5)), Vector3(w * 0.88, 0.02, dash_near - cab_rear))  # floor over the body top
	Assets.add_box(st, Transform3D(Basis(), Vector3(0.0, roof_y - 0.1, shield_z - 0.18)), Vector3(0.22, 0.06, 0.03))                                  # mirror
	Assets.add_box(st, Transform3D(Basis(), Vector3(0.0, floor_y + 0.07, h.z + 0.1)), Vector3(0.24, 0.14, 0.8))                                       # console
	for sx: float in [-1.0, 1.0]:
		Assets.add_box(st, Transform3D(Basis(), Vector3(sx * side_x, (floor_y + glass_y) * 0.5, (cab_rear + shield_z) * 0.5)), Vector3(0.04, glass_y - floor_y, shield_z - cab_rear))  # door trim
	var shell_mi := _add_mesh(_cockpit, st.commit(), _material(&"interior"))
	shell_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell_mi.visibility_range_end = 30.0
	# light headliner and pillar trim
	var lst := SurfaceTool.new()
	lst.begin(Mesh.PRIMITIVE_TRIANGLES)
	Assets.add_box(lst, Transform3D(Basis(), Vector3(0.0, roof_y - 0.035, (cab_rear + shield_z) * 0.5)), Vector3(w * 0.86, 0.03, shield_z - cab_rear))  # roof liner
	var pillar_h := roof_y - glass_y
	for sx: float in [-1.0, 1.0]:
		Assets.add_box(lst, Transform3D(Basis(Vector3.RIGHT, -0.5), Vector3(sx * w * 0.42, glass_y + pillar_h * 0.5, shield_z - 0.16)), Vector3(0.07, pillar_h * 1.14, 0.07))  # A-pillar
		Assets.add_box(lst, Transform3D(Basis(), Vector3(sx * w * 0.43, glass_y + pillar_h * 0.5, h.z - 0.85)), Vector3(0.07, pillar_h, 0.12))  # B-pillar
	var liner_mi := _add_mesh(_cockpit, lst.commit(), _material(&"liner"))
	liner_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	liner_mi.visibility_range_end = 30.0
	# front seats: backrests and headrests rising from the floor (the seated body sits below it)
	var back_top := minf(h.y - 0.05, roof_y - 0.25)
	var sst := SurfaceTool.new()
	sst.begin(Mesh.PRIMITIVE_TRIANGLES)
	for sx: float in [-1.0, 1.0]:
		var x := absf(h.x) * sx
		Assets.add_box(sst, Transform3D(Basis(Vector3.RIGHT, -0.2), Vector3(x, (floor_y + back_top) * 0.5, h.z - 0.4)), Vector3(0.5, back_top - floor_y, 0.11))  # backrest
		Assets.add_box(sst, Transform3D(Basis(Vector3.RIGHT, -0.2), Vector3(x, back_top + 0.1, h.z - 0.47)), Vector3(0.26, 0.15, 0.09))  # headrest
	var seats_mi := _add_mesh(_cockpit, sst.commit(), Assets.get_material(&"fabric"))
	seats_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	seats_mi.visibility_range_end = 30.0
	var gst := SurfaceTool.new()
	gst.begin(Mesh.PRIMITIVE_TRIANGLES)
	Assets.add_box(gst, Transform3D(Basis(Vector3.RIGHT, 0.35), Vector3(h.x, dash_top + 0.045, dash_near + 0.04)), Vector3(0.32, 0.1, 0.02))  # instrument cluster
	var gauges_mi := _add_mesh(_cockpit, gst.commit(), _material(&"gauges"))
	gauges_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gauges_mi.visibility_range_end = 30.0


## True once the detailed cockpit exists (it replaces the generic Assets seat boxes).
func has_cockpit() -> bool:
	return _cockpit != null


func set_wrecked() -> void:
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
		&"liner":
			var l := StandardMaterial3D.new()
			l.albedo_color = LINER_COLOR
			l.roughness = 0.95
			m = l
		&"gauges":
			var g := StandardMaterial3D.new()
			g.albedo_color = Color(0.05, 0.12, 0.14)
			g.emission_enabled = true
			g.emission = Color(0.35, 0.85, 1.0)
			g.emission_energy_multiplier = 1.4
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

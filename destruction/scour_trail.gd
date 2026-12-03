extends Node3D
## Ground scour along the core path (OWNER: Agent 4): flattened-dirt marks dropped behind every
## touching-down tornado, one MultiMesh, recycled ring buffer (capacity from the quality preset).
## Material: Assets dirt material, made translucent with soft vertex-alpha edges.

const MARK_Y := 0.07
const SPACING_FACTOR := 0.55
const MIN_SPACING := 16.0
const WIDTH_FACTOR := 1.6
const RIM_SEGMENTS := 20

var marks_total := 0

var _mmi: MultiMeshInstance3D
var _capacity := 64
var _next := 0
var _used := 0
var _last := {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_capacity = clampi(int(Pools.get_budget() * 0.8), 40, 160)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _build_mesh()
	mm.instance_count = _capacity
	mm.visible_instance_count = 0
	var lim := GameConst.WORLD_HALF_EXTENT + 100.0
	mm.custom_aabb = AABB(Vector3(-lim, -1.0, -lim), Vector3(lim * 2.0, 2.0, lim * 2.0))
	_mmi = MultiMeshInstance3D.new()
	# Static instances: physics interpolation would only keep extra CPU copies of the buffer.
	_mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_mmi.name = "ScourMarks"
	_mmi.multimesh = mm
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mmi)


func reset() -> void:
	_next = 0
	_used = 0
	_last.clear()
	if _mmi != null:
		_mmi.multimesh.visible_instance_count = 0


func update_trail(tornadoes: Array[Tornado]) -> void:
	for t in tornadoes:
		if not t.is_touching_down():
			continue
		var key := t.get_instance_id()
		var p := t.global_position
		var rc := t.get_core_radius()
		var spacing := maxf(rc * SPACING_FACTOR, MIN_SPACING)
		if _last.has(key) and (_last[key] as Vector3).distance_to(p) < spacing:
			continue
		_last[key] = p
		add_mark(p, t.get_heading(), rc, spacing)


func add_mark(p: Vector3, heading: Vector3, core_radius: float, spacing: float) -> void:
	if _mmi == null:
		return
	var yaw := atan2(heading.x, heading.z) + _rng.randf_range(-0.25, 0.25)
	var w := core_radius * WIDTH_FACTOR * _rng.randf_range(0.85, 1.15)
	var l := spacing * 2.2
	var basis := Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(w, 1.0, l))
	var jitter := Vector3(_rng.randf_range(-0.1, 0.1), 0.0, _rng.randf_range(-0.1, 0.1)) * core_radius
	_mmi.multimesh.set_instance_transform(_next, Transform3D(basis, Vector3(p.x, MARK_Y, p.z) + jitter))
	_next = (_next + 1) % _capacity
	_used = mini(_used + 1, _capacity)
	_mmi.multimesh.visible_instance_count = _used
	marks_total += 1


func _build_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rim := PackedVector3Array()
	var inner := PackedVector3Array()
	for i in RIM_SEGMENTS:
		var a := TAU * float(i) / float(RIM_SEGMENTS)
		var r := 0.5 * (0.72 + 0.28 * absf(sin(a * 3.0 + 0.7) * cos(a * 2.0)))
		rim.append(Vector3(cos(a) * r, 0.0, sin(a) * r))
		inner.append(Vector3(cos(a) * r * 0.55, 0.0, sin(a) * r * 0.55))
	var c_center := Color(1.0, 1.0, 1.0, 0.82)
	var c_inner := Color(1.0, 1.0, 1.0, 0.7)
	var c_rim := Color(1.0, 1.0, 1.0, 0.0)
	for i in RIM_SEGMENTS:
		var j := (i + 1) % RIM_SEGMENTS
		# triangle order (centre, θi, θi+1) is clockwise seen from above → front face up
		_vert(st, Vector3.ZERO, c_center)
		_vert(st, inner[i], c_inner)
		_vert(st, inner[j], c_inner)
		_vert(st, inner[i], c_inner)
		_vert(st, rim[i], c_rim)
		_vert(st, rim[j], c_rim)
		_vert(st, inner[i], c_inner)
		_vert(st, rim[j], c_rim)
		_vert(st, inner[j], c_inner)
	var mesh := st.commit()
	var base := Assets.get_material(&"dirt")
	if base is BaseMaterial3D:
		var m := (base as BaseMaterial3D).duplicate() as BaseMaterial3D
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.vertex_color_use_as_albedo = true
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.albedo_color = m.albedo_color.darkened(0.15)
		mesh.surface_set_material(0, m)
	elif base != null:
		mesh.surface_set_material(0, base)
	return mesh


static func _vert(st: SurfaceTool, v: Vector3, c: Color) -> void:
	st.set_color(c)
	st.set_normal(Vector3.UP)
	st.set_uv(Vector2(v.x + 0.5, v.z + 0.5))
	st.add_vertex(v)

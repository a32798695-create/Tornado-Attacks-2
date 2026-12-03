class_name TornadoVisual
extends Node3D
## Multi-layer EF5 tornado visual (Agent 3). Instanced by `Assets.instantiate_tornado_visual()`.
##
## API (contract): set_core_radius(r), set_intensity(i 0..1), set_formation(f 0..1),
##   set_layers(n), set_ground_debris(enabled).
## Layers (Settings.q(&"tornado_layers")): 1 condensation funnel · 2 + debris sheath & ground dust
##   cloud · 3 + inner shell, outer dust skirt, orbiting debris chunks · 4 + sub-vortices · 5 + dense
##   debris. The rotating wall cloud / mesocyclone base (~cloud_base_height up) is always shown.
## Formation 0 = wall cloud + small funnel stub, 1 = touchdown. Low intensity at high formation
##   thins the funnel into a contorted rope (rope-out: drive formation back down as it dies).
## Every layer is a unit mesh shaped by its shader: parameter changes cost only uniform updates.
## Beyond 78 % of the active camera's far plane the whole rig is scaled towards the camera
## (homothety: identical on screen), so the funnel stays visible on the horizon with short far planes.

const VORTEX_SHADER := preload("res://art/tornado/vortex.gdshader")
const CLOUD_SHADER := preload("res://art/tornado/wall_cloud.gdshader")
const DEBRIS_SHADER := preload("res://art/tornado/debris_orbit.gdshader")
const BIG_AABB := AABB(Vector3(-3500.0, -60.0, -3500.0), Vector3(7000.0, 1700.0, 7000.0))
const SUB_VORTEX_COUNT := 4
const DEBRIS_MAX := 480

@export var cloud_base_height: float = 1050.0
@export var far_compensation: bool = true
## Seconds to blend towards new parameter values (0 = instant).
@export var smoothing: float = 0.6

var core_radius: float = 60.0
var intensity: float = 1.0
var formation: float = 1.0
var layers: int = 3
var ground_debris: bool = true

var _cur := Vector3(60.0, 1.0, 1.0)     # smoothed (radius, intensity, formation)
var _rig: Node3D
var _funnel: MeshInstance3D
var _inner: MeshInstance3D
var _sheath: MeshInstance3D
var _dust: MeshInstance3D
var _dust_outer: MeshInstance3D
var _cloud: MeshInstance3D
var _subs: Array[MeshInstance3D] = []
var _debris: MultiMeshInstance3D
var _lean_dir := Vector2(0.62, -0.38)

static var _noise_tex: ImageTexture
static var _tube_hi: ArrayMesh
static var _tube_lo: ArrayMesh
static var _disc: ArrayMesh
static var _chunk: ArrayMesh


func _ready() -> void:
	_ensure_shared()
	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)
	_cloud = _make_layer("WallCloud", _disc, CLOUD_SHADER, -4)
	_inner = _make_layer("InnerShell", _tube_hi, VORTEX_SHADER, -3)
	_funnel = _make_layer("Funnel", _tube_hi, VORTEX_SHADER, -2)
	for i in SUB_VORTEX_COUNT:
		var sv := _make_layer("SubVortex%d" % i, _tube_lo, VORTEX_SHADER, -1)
		(sv.material_override as ShaderMaterial).set_shader_parameter(&"orbit_phase", TAU * float(i) / float(SUB_VORTEX_COUNT))
		_subs.append(sv)
	_sheath = _make_layer("DebrisSheath", _tube_hi, VORTEX_SHADER, 1)
	_dust = _make_layer("DustCloud", _tube_lo, VORTEX_SHADER, 2)
	_dust_outer = _make_layer("DustSkirt", _tube_lo, VORTEX_SHADER, 3)
	_debris = MultiMeshInstance3D.new()
	_debris.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_debris.name = "DebrisChunks"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _chunk
	mm.instance_count = DEBRIS_MAX
	mm.custom_aabb = BIG_AABB
	mm.visible_instance_count = 0
	_debris.multimesh = mm
	var dmat := ShaderMaterial.new()
	dmat.shader = DEBRIS_SHADER
	_debris.material_override = dmat
	_debris.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rig.add_child(_debris)
	_cur = Vector3(core_radius, intensity, formation)
	layers = clampi(int(Settings.q(&"tornado_layers")), 1, 5)
	_apply_visibility()
	_update_uniforms()


# ------------------------------------------------------------------------------ public API
func set_core_radius(r: float) -> void:
	core_radius = maxf(r, 2.0)


func set_intensity(i: float) -> void:
	intensity = clampf(i, 0.0, 1.0)


func set_formation(f: float) -> void:
	formation = clampf(f, 0.0, 1.0)


func set_layers(n: int) -> void:
	layers = clampi(n, 1, 5)
	if is_node_ready():
		_apply_visibility()


func set_ground_debris(enabled: bool) -> void:
	ground_debris = enabled
	if is_node_ready():
		_apply_visibility()


## Jumps the smoothed parameters to their targets (e.g. right after spawning).
func snap_parameters() -> void:
	_cur = Vector3(core_radius, intensity, formation)
	_update_uniforms()


# ------------------------------------------------------------------------------ frame update
func _process(delta: float) -> void:
	var target := Vector3(core_radius, intensity, formation)
	if smoothing <= 0.0:
		_cur = target
	else:
		_cur = _cur.lerp(target, clampf(delta / smoothing, 0.0, 1.0))
	_update_uniforms()
	_update_far_compensation()


func _update_far_compensation() -> void:
	if not far_compensation or not is_inside_tree():
		_rig.transform = Transform3D.IDENTITY
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		_rig.transform = Transform3D.IDENTITY
		return
	var gt := global_transform
	var cp := cam.global_position
	var d := cp.distance_to(gt.origin)
	var limit := cam.far * 0.78
	if d <= limit or d < 1.0:
		_rig.transform = Transform3D.IDENTITY
		return
	var s := limit / d
	_rig.global_transform = Transform3D(gt.basis.scaled(Vector3(s, s, s)), cp + (gt.origin - cp) * s)


func _apply_visibility() -> void:
	_funnel.visible = true
	_cloud.visible = true
	_sheath.visible = layers >= 2
	_dust.visible = layers >= 2 and ground_debris
	_inner.visible = layers >= 3
	_dust_outer.visible = layers >= 3 and ground_debris
	for sv in _subs:
		sv.visible = layers >= 4
	_debris.visible = layers >= 3 and ground_debris


func _update_uniforms() -> void:
	var r := _cur.x
	var inten := _cur.y
	var f := _cur.z
	var wedge := smoothstep(110.0, 170.0, r)
	var rope := (1.0 - smoothstep(0.1, 0.45, inten)) * smoothstep(0.3, 0.7, f)
	var touch := smoothstep(0.72, 0.97, f) * (1.0 - rope * 0.75)
	var wall_lower := 150.0
	var h := cloud_base_height - wall_lower + 70.0
	var hb := lerpf(0.9, 0.0, smoothstep(0.0, 1.0, f))
	var r0 := r * lerpf(1.0, 0.85, wedge) * lerpf(1.0, 0.11, rope)
	var r1 := maxf(r0 * 2.6, 270.0) * lerpf(1.0, 0.4, rope)
	var lean := _lean_dir * h * lerpf(0.07, 0.26, rope)
	var spin := 0.25 + 0.4 * inten
	var light := 0.95
	var brown := Color(0.31, 0.27, 0.23)
	var grey_lo := Color(0.37, 0.36, 0.35).lerp(brown, inten * 0.45)
	# ---- condensation funnel
	var m := _funnel.material_override as ShaderMaterial
	m.set_shader_parameter(&"height", h)
	m.set_shader_parameter(&"h_bottom", hb)
	m.set_shader_parameter(&"h_top", 1.0)
	m.set_shader_parameter(&"r_bottom", r0)
	m.set_shader_parameter(&"r_top", r1)
	m.set_shader_parameter(&"profile_exp", lerpf(lerpf(2.2, 3.2, wedge), 4.5, rope))
	m.set_shader_parameter(&"bulge", 0.0)
	m.set_shader_parameter(&"tip_taper", 1.0 - smoothstep(0.82, 1.0, f))
	m.set_shader_parameter(&"tip_len", lerpf(0.55, 0.25, f))
	m.set_shader_parameter(&"lean_offset", lean)
	m.set_shader_parameter(&"snake_amp", lerpf(r * 0.12, 170.0, rope))
	m.set_shader_parameter(&"snake_freq", lerpf(0.6, 1.5, rope))
	m.set_shader_parameter(&"wobble", lerpf(0.07, 0.035, wedge))
	m.set_shader_parameter(&"spin", spin)
	m.set_shader_parameter(&"rise", 0.06 + 0.06 * inten)
	m.set_shader_parameter(&"twist", 0.3)
	m.set_shader_parameter(&"noise_scale", 3.0)
	m.set_shader_parameter(&"cell_height", 150.0)
	m.set_shader_parameter(&"col_bottom", grey_lo)
	m.set_shader_parameter(&"col_top", Color(0.43, 0.44, 0.46))
	m.set_shader_parameter(&"opacity", 0.93 * smoothstep(0.0, 0.12, f))
	m.set_shader_parameter(&"ragged", lerpf(0.3, 0.42, rope))
	m.set_shader_parameter(&"fade_bottom", 0.02 + 0.1 * (1.0 - f))
	m.set_shader_parameter(&"fade_top", 0.1)
	m.set_shader_parameter(&"rim", 0.3)
	m.set_shader_parameter(&"ground_fade", 10.0)
	m.set_shader_parameter(&"light_level", light)
	# ---- inner shell (depth / parallax)
	m = _inner.material_override as ShaderMaterial
	m.set_shader_parameter(&"height", h)
	m.set_shader_parameter(&"h_bottom", hb)
	m.set_shader_parameter(&"h_top", 0.97)
	m.set_shader_parameter(&"r_bottom", r0 * 0.8)
	m.set_shader_parameter(&"r_top", r1 * 0.85)
	m.set_shader_parameter(&"profile_exp", lerpf(lerpf(2.2, 3.2, wedge), 4.5, rope))
	m.set_shader_parameter(&"tip_taper", 1.0 - smoothstep(0.82, 1.0, f))
	m.set_shader_parameter(&"tip_len", lerpf(0.55, 0.25, f))
	m.set_shader_parameter(&"lean_offset", lean)
	m.set_shader_parameter(&"snake_amp", lerpf(r * 0.12, 170.0, rope))
	m.set_shader_parameter(&"snake_freq", lerpf(0.6, 1.5, rope))
	m.set_shader_parameter(&"wobble", 0.05)
	m.set_shader_parameter(&"spin", spin * 1.35)
	m.set_shader_parameter(&"rise", 0.09)
	m.set_shader_parameter(&"twist", 0.45)
	m.set_shader_parameter(&"noise_scale", 5.0)
	m.set_shader_parameter(&"cell_height", 110.0)
	m.set_shader_parameter(&"col_bottom", grey_lo * 0.85)
	m.set_shader_parameter(&"col_top", Color(0.36, 0.37, 0.39))
	m.set_shader_parameter(&"opacity", 0.75 * smoothstep(0.0, 0.12, f))
	m.set_shader_parameter(&"ragged", 0.4)
	m.set_shader_parameter(&"fade_top", 0.15)
	m.set_shader_parameter(&"rim", 0.15)
	m.set_shader_parameter(&"light_level", light)
	# ---- debris sheath (wider, darker, faster, ragged)
	m = _sheath.material_override as ShaderMaterial
	var sheath_top := clampf((120.0 + 260.0 * inten + r * 0.6) / h, 0.08, 0.5)
	m.set_shader_parameter(&"height", h)
	m.set_shader_parameter(&"h_bottom", 0.0)
	m.set_shader_parameter(&"h_top", sheath_top)
	m.set_shader_parameter(&"r_bottom", r0 * 1.7 + 22.0)
	m.set_shader_parameter(&"r_top", r0 * 1.2 + 10.0)
	m.set_shader_parameter(&"profile_exp", 1.0)
	m.set_shader_parameter(&"bulge", 0.22)
	m.set_shader_parameter(&"lean_offset", lean * 0.25)
	m.set_shader_parameter(&"snake_amp", lerpf(r * 0.05, 60.0, rope))
	m.set_shader_parameter(&"wobble", 0.1)
	m.set_shader_parameter(&"spin", spin * 1.9)
	m.set_shader_parameter(&"rise", 0.2)
	m.set_shader_parameter(&"twist", 0.6)
	m.set_shader_parameter(&"noise_scale", 4.0)
	m.set_shader_parameter(&"cell_height", 70.0)
	m.set_shader_parameter(&"col_bottom", Color(0.29, 0.24, 0.19))
	m.set_shader_parameter(&"col_top", Color(0.36, 0.33, 0.3))
	m.set_shader_parameter(&"opacity", 0.72 * inten * touch)
	m.set_shader_parameter(&"ragged", 0.5)
	m.set_shader_parameter(&"fade_bottom", 0.01)
	m.set_shader_parameter(&"fade_top", 0.55)
	m.set_shader_parameter(&"rim", 0.12)
	m.set_shader_parameter(&"ground_fade", 3.0)
	m.set_shader_parameter(&"light_level", light)
	# ---- ground dust cloud (billowing ring at the base)
	var dust_h := 60.0 + 70.0 * inten
	m = _dust.material_override as ShaderMaterial
	m.set_shader_parameter(&"height", dust_h)
	m.set_shader_parameter(&"h_bottom", 0.0)
	m.set_shader_parameter(&"h_top", 1.0)
	m.set_shader_parameter(&"r_bottom", r0 * 2.4 + 50.0)
	m.set_shader_parameter(&"r_top", r0 * 1.6 + 30.0)
	m.set_shader_parameter(&"profile_exp", 1.0)
	m.set_shader_parameter(&"bulge", 0.3)
	m.set_shader_parameter(&"wobble", 0.12)
	m.set_shader_parameter(&"spin", spin * 1.2)
	m.set_shader_parameter(&"rise", 0.18)
	m.set_shader_parameter(&"twist", 0.2)
	m.set_shader_parameter(&"noise_scale", 5.0)
	m.set_shader_parameter(&"cell_height", 45.0)
	m.set_shader_parameter(&"col_bottom", Color(0.36, 0.3, 0.23))
	m.set_shader_parameter(&"col_top", Color(0.42, 0.38, 0.33))
	m.set_shader_parameter(&"opacity", 0.62 * touch * smoothstep(0.05, 0.4, inten))
	m.set_shader_parameter(&"ragged", 0.45)
	m.set_shader_parameter(&"fade_bottom", 0.01)
	m.set_shader_parameter(&"fade_top", 0.6)
	m.set_shader_parameter(&"rim", 0.1)
	m.set_shader_parameter(&"ground_fade", 2.0)
	m.set_shader_parameter(&"light_level", light)
	m = _dust_outer.material_override as ShaderMaterial
	m.set_shader_parameter(&"height", dust_h * 0.55)
	m.set_shader_parameter(&"h_bottom", 0.0)
	m.set_shader_parameter(&"h_top", 1.0)
	m.set_shader_parameter(&"r_bottom", r0 * 3.6 + 110.0)
	m.set_shader_parameter(&"r_top", r0 * 2.6 + 70.0)
	m.set_shader_parameter(&"profile_exp", 1.0)
	m.set_shader_parameter(&"bulge", 0.2)
	m.set_shader_parameter(&"wobble", 0.15)
	m.set_shader_parameter(&"spin", spin * 0.7)
	m.set_shader_parameter(&"rise", 0.1)
	m.set_shader_parameter(&"noise_scale", 6.0)
	m.set_shader_parameter(&"cell_height", 40.0)
	m.set_shader_parameter(&"col_bottom", Color(0.4, 0.35, 0.28))
	m.set_shader_parameter(&"col_top", Color(0.45, 0.42, 0.38))
	m.set_shader_parameter(&"opacity", 0.38 * touch * smoothstep(0.2, 0.6, inten))
	m.set_shader_parameter(&"ragged", 0.5)
	m.set_shader_parameter(&"fade_bottom", 0.01)
	m.set_shader_parameter(&"fade_top", 0.7)
	m.set_shader_parameter(&"rim", 0.05)
	m.set_shader_parameter(&"ground_fade", 2.0)
	m.set_shader_parameter(&"light_level", light)
	# ---- sub-vortices (orbiting suction vortices on strong tornadoes)
	var sub_on := touch * smoothstep(0.5, 0.85, inten)
	for i in _subs.size():
		m = _subs[i].material_override as ShaderMaterial
		m.set_shader_parameter(&"height", h)
		m.set_shader_parameter(&"h_bottom", 0.0)
		m.set_shader_parameter(&"h_top", clampf(260.0 / h, 0.1, 0.4))
		m.set_shader_parameter(&"r_bottom", r * 0.16 + 4.0)
		m.set_shader_parameter(&"r_top", r * 0.28 + 8.0)
		m.set_shader_parameter(&"profile_exp", 1.5)
		m.set_shader_parameter(&"orbit_radius", r * (0.7 + 0.12 * float(i % 2)))
		m.set_shader_parameter(&"orbit_speed", (60.0 + 45.0 * inten) / maxf(r, 10.0) * (0.85 + 0.1 * float(i)))
		m.set_shader_parameter(&"wobble", 0.12)
		m.set_shader_parameter(&"spin", spin * 2.5)
		m.set_shader_parameter(&"rise", 0.3)
		m.set_shader_parameter(&"twist", 0.8)
		m.set_shader_parameter(&"noise_scale", 2.0)
		m.set_shader_parameter(&"cell_height", 50.0)
		m.set_shader_parameter(&"col_bottom", Color(0.3, 0.26, 0.21))
		m.set_shader_parameter(&"col_top", Color(0.38, 0.36, 0.34))
		m.set_shader_parameter(&"opacity", 0.6 * sub_on)
		m.set_shader_parameter(&"ragged", 0.38)
		m.set_shader_parameter(&"fade_top", 0.6)
		m.set_shader_parameter(&"rim", 0.2)
		m.set_shader_parameter(&"light_level", light)
	# ---- wall cloud / mesocyclone base
	m = _cloud.material_override as ShaderMaterial
	m.set_shader_parameter(&"base_height", cloud_base_height)
	m.set_shader_parameter(&"radius", 2700.0)
	m.set_shader_parameter(&"wall_radius", maxf(r1 * 1.9, 520.0 + r * 1.5))
	m.set_shader_parameter(&"wall_lower", wall_lower)
	m.set_shader_parameter(&"spin", 0.012 + 0.03 * f)
	m.set_shader_parameter(&"light_level", 1.0)
	# ---- orbiting debris chunks
	var dm := _debris.material_override as ShaderMaterial
	dm.set_shader_parameter(&"core_radius", r0 * 1.2 + 10.0)
	dm.set_shader_parameter(&"cloud_height", 90.0 + 260.0 * inten)
	dm.set_shader_parameter(&"spin_speed", 0.35 + 0.5 * inten)
	dm.set_shader_parameter(&"chunk_size", 0.6 + 0.6 * inten)
	var max_chunks := 0
	if layers >= 5:
		max_chunks = DEBRIS_MAX
	elif layers == 4:
		max_chunks = 260
	elif layers == 3:
		max_chunks = 130
	_debris.multimesh.visible_instance_count = int(float(max_chunks) * touch * smoothstep(0.15, 0.6, inten))


# ------------------------------------------------------------------------------ construction
func _make_layer(layer_name: String, mesh: Mesh, shader: Shader, priority: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = layer_name
	mi.mesh = mesh
	mi.custom_aabb = BIG_AABB
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = priority
	mat.set_shader_parameter(&"noise_tex", _noise_tex)
	mi.material_override = mat
	_rig.add_child(mi)
	return mi


static func _ensure_shared() -> void:
	if _noise_tex != null:
		return
	var noise := FastNoiseLite.new()
	noise.seed = 9137
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.018
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 5
	noise.fractal_gain = 0.55
	var img := noise.get_seamless_image(256, 256, false, false, 0.15, true)
	img.convert(Image.FORMAT_L8)
	img.generate_mipmaps()
	_noise_tex = ImageTexture.create_from_image(img)
	_tube_hi = _make_tube(40, 56)
	_tube_lo = _make_tube(24, 14)
	_disc = _make_disc(56, 26)
	_chunk = _make_chunk()


## Unit tube: VERTEX on the unit circle at y = t, UV = (angle 0..1, t 0..1).
static func _make_tube(segs: int, rings: int) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in rings + 1:
		var t := float(j) / float(rings)
		for i in segs + 1:
			var a := TAU * float(i) / float(segs)
			v.append(Vector3(cos(a), t, sin(a)))
			n.append(Vector3(cos(a), 0.0, sin(a)))
			uv.append(Vector2(float(i) / float(segs), t))
	var row := segs + 1
	for j in rings:
		for i in segs:
			var k := j * row + i
			idx.append_array(PackedInt32Array([k, k + 1, k + row + 1, k, k + row + 1, k + row]))
	return _arrays_to_mesh(v, n, uv, idx)


static func _make_disc(segs: int, rings: int) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in rings + 1:
		var rf := pow(float(j) / float(rings), 1.6)
		for i in segs + 1:
			var a := TAU * float(i) / float(segs)
			v.append(Vector3(cos(a) * rf, 0.0, sin(a) * rf))
			n.append(Vector3.DOWN)
			uv.append(Vector2(float(i) / float(segs), rf))
	var row := segs + 1
	for j in rings:
		for i in segs:
			var k := j * row + i
			idx.append_array(PackedInt32Array([k, k + row + 1, k + 1, k, k + row, k + row + 1]))
	return _arrays_to_mesh(v, n, uv, idx)


## Irregular debris chunk (~1 m), plank-like and blocky pieces mixed.
static func _make_chunk() -> ArrayMesh:
	var b := MeshBuilder.new()
	b.set_color(Color(1, 1, 1))
	b.box(Vector3(0.0, 0.0, 0.0), Vector3(1.0, 0.12, 0.35))
	b.push(Transform3D(Basis(Vector3(0.3, 1.0, 0.2).normalized(), 0.9), Vector3(0.1, 0.05, 0.05)))
	b.box(Vector3.ZERO, Vector3(0.45, 0.3, 0.35))
	b.pop()
	return b.commit({})


static func _arrays_to_mesh(v: PackedVector3Array, n: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = BIG_AABB
	return m

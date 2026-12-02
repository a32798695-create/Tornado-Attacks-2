class_name VFXFactory
extends RefCounted
## Procedural textures, meshes and materials for Agent 8's particle effects (no imported assets).
## Everything is generated once and cached (static).

const VORTEX_SHADER := "res://vfx/shaders/debris_vortex.gdshader"
const LITTER_PROCESS_SHADER := "res://vfx/shaders/litter_wind.gdshader"
const LITTER_DRAW_SHADER := "res://vfx/shaders/litter.gdshader"

static var _cache := {}


## Drops every cached texture / mesh / material (VFXDirector calls it when it leaves the tree, so
## nothing static outlives the scene and the menu ↔ game switch starts from fresh resources).
static func clear_cache() -> void:
	_cache.clear()


# =====================================================================================
# Textures
# =====================================================================================
## Soft, slightly noisy white puff (dust, smoke, mist billboards).
static func puff_texture() -> Texture2D:
	if _cache.has(&"puff"):
		return _cache[&"puff"]
	var size := 64
	var img := Image.create(size, size, true, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 91
	noise.frequency = 0.09
	noise.fractal_octaves = 3
	for y in size:
		for x in size:
			var dx := (x + 0.5) / size * 2.0 - 1.0
			var dy := (y + 0.5) / size * 2.0 - 1.0
			var r := sqrt(dx * dx + dy * dy)
			var n := noise.get_noise_2d(x, y) * 0.5 + 0.5
			var a := clampf(1.0 - r, 0.0, 1.0)
			a = a * a * (0.55 + 0.45 * n)
			var l := 0.85 + 0.15 * n
			img.set_pixel(x, y, Color(l, l, l, a))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache[&"puff"] = tex
	return tex


## 2x2 atlas: leaf (0), paper (1), twig (2), plastic wrapper (3). White/grey, tinted per particle.
static func litter_atlas() -> Texture2D:
	if _cache.has(&"litter"):
		return _cache[&"litter"]
	var cell := 64
	var size := cell * 2
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.12
	for y in size:
		for x in size:
			var ci := x / cell
			var cj := y / cell
			var u := float(x % cell) / cell
			var v := float(y % cell) / cell
			var c := _litter_pixel(ci + cj * 2, u, v, noise.get_noise_2d(x, y))
			if c.a > 0.0:
				img.set_pixel(x, y, c)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache[&"litter"] = tex
	return tex


static func _litter_pixel(kind: int, u: float, v: float, n: float) -> Color:
	match kind:
		0:  # leaf: pointed lens along the diagonal with a darker midrib
			var a := (u - 0.5 + v - 0.5) * 0.7071
			var b := (u - 0.5 - (v - 0.5)) * 0.7071
			var half_w := 0.2 * (1.0 - pow(a / 0.44, 2.0))
			if absf(a) < 0.44 and absf(b) < half_w:
				var l := 0.8 + 0.15 * n
				if absf(b) < 0.012 or (absf(b) < half_w * 0.9 and fmod(absf(a) * 18.0 + absf(b) * 9.0, 1.0) < 0.12):
					l *= 0.7
				return Color(l, l, l, 1.0)
			if a < -0.4 and a > -0.5 and absf(b) < 0.015:
				return Color(0.6, 0.6, 0.6, 1.0)
		1:  # paper / newspaper scrap with crumple shading and text lines
			if u > 0.12 and u < 0.88 and v > 0.18 and v < 0.82 + n * 0.04:
				var l := 0.82 + 0.18 * n
				if fmod(v * 22.0, 1.0) < 0.35 and u > 0.2 and u < 0.8 and fmod(u * 7.0 + floor(v * 22.0) * 0.37, 1.0) < 0.8:
					l *= 0.55
				return Color(l, l, l, 1.0)
		2:  # twig with a side branch
			var d1 := _seg_dist(u, v, 0.1, 0.88, 0.9, 0.14)
			var d2 := _seg_dist(u, v, 0.5, 0.51, 0.68, 0.8)
			if d1 < 0.035 or d2 < 0.02:
				var l := 0.75 + 0.2 * n
				return Color(l, l, l, 1.0)
		3:  # crumpled plastic wrapper with glossy bands
			var dx := u - 0.5
			var dy := v - 0.5
			var r := sqrt(dx * dx + dy * dy)
			if r < 0.36 + n * 0.08:
				var l := 0.7 + 0.3 * absf(sin((dx * 3.0 + dy * 5.0 + n) * 6.0))
				return Color(l, l, l, 1.0)
	return Color(1, 1, 1, 0)


static func _seg_dist(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
	var p := Vector2(px, py)
	var a := Vector2(ax, ay)
	var ab := Vector2(bx, by) - a
	var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return p.distance_to(a + ab * t)


# =====================================================================================
# Meshes
# =====================================================================================
## Irregular glass shard (two triangles), unit size, in the XY plane.
static func shard_mesh() -> Mesh:
	if _cache.has(&"shard"):
		return _cache[&"shard"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3(0, 0, 1))
	for p: Vector3 in [Vector3(-0.5, -0.4, 0), Vector3(0.45, -0.3, 0), Vector3(0.05, 0.6, 0), Vector3(0.45, -0.3, 0), Vector3(0.5, 0.2, 0), Vector3(0.05, 0.6, 0)]:
		st.set_uv(Vector2(p.x + 0.5, 0.5 - p.y))
		st.add_vertex(p)
	var m := st.commit()
	_cache[&"shard"] = m
	return m


## Two crossed thin quads along +Y (sparks aligned to velocity), length 1.
static func spark_mesh() -> Mesh:
	if _cache.has(&"spark"):
		return _cache[&"spark"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := 0.04
	for axis: Vector3 in [Vector3(w, 0, 0), Vector3(0, 0, w)]:
		var n := Vector3(0, 0, 1) if axis.x > 0.0 else Vector3(1, 0, 0)
		st.set_normal(n)
		var a := -axis
		var b := axis
		var top := Vector3(0, 0.5, 0)
		var bot := Vector3(0, -0.5, 0)
		for p: Vector3 in [a + bot, b + bot, b + top, a + bot, b + top, a + top]:
			st.add_vertex(p)
	var m := st.commit()
	_cache[&"spark"] = m
	return m


static func quad_mesh() -> Mesh:
	if _cache.has(&"quad"):
		return _cache[&"quad"]
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	_cache[&"quad"] = q
	return q


static func chunk_mesh() -> Mesh:
	if _cache.has(&"chunk"):
		return _cache[&"chunk"]
	var b := BoxMesh.new()
	b.size = Vector3(1.0, 0.35, 0.7)
	_cache[&"chunk"] = b
	return b


# =====================================================================================
# Draw materials
# =====================================================================================
static func billboard_material(tint: Color, unshaded: bool = false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if unshaded else BaseMaterial3D.SHADING_MODE_PER_VERTEX
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.vertex_color_use_as_albedo = true
	m.albedo_color = tint
	m.albedo_texture = puff_texture()
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.disable_receive_shadows = true
	return m


static func glass_material() -> StandardMaterial3D:
	if _cache.has(&"glass_mat"):
		return _cache[&"glass_mat"]
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(0.8, 0.9, 0.95, 0.6)
	m.metallic = 0.4
	m.roughness = 0.05
	m.disable_receive_shadows = true
	_cache[&"glass_mat"] = m
	return m


static func spark_material() -> StandardMaterial3D:
	if _cache.has(&"spark_mat"):
		return _cache[&"spark_mat"]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(3.0, 2.2, 1.4, 1.0)
	_cache[&"spark_mat"] = m
	return m


static func chunk_material() -> StandardMaterial3D:
	if _cache.has(&"chunk_mat"):
		return _cache[&"chunk_mat"]
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 1.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	_cache[&"chunk_mat"] = m
	return m


static func litter_material() -> ShaderMaterial:
	if _cache.has(&"litter_mat"):
		return _cache[&"litter_mat"]
	var m := ShaderMaterial.new()
	m.shader = load(LITTER_DRAW_SHADER) as Shader
	m.set_shader_parameter(&"atlas", litter_atlas())
	_cache[&"litter_mat"] = m
	return m


# =====================================================================================
# Process-material helpers
# =====================================================================================
static func gradient(colors: PackedColorArray, offsets: PackedFloat32Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = offsets
	g.colors = colors
	var t := GradientTexture1D.new()
	t.gradient = g
	t.width = 64
	return t


static func curve(points: PackedVector2Array) -> CurveTexture:
	var c := Curve.new()
	for p in points:
		c.add_point(p)
	var t := CurveTexture.new()
	t.curve = c
	t.width = 64
	return t


static func vortex_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(VORTEX_SHADER) as Shader
	return m


static func litter_process_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(LITTER_PROCESS_SHADER) as Shader
	return m

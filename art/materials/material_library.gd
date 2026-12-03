class_name MaterialLibrary
extends RefCounted
## Every material of the game (Agent 3). Built ONCE on the main thread (Assets._ready); after that
## `mats` is only read, so mesh generators may look materials up from WorkerThreadPool threads.
##
## * Contract ids (ARCHITECTURE §7) are world-UV / mesh-UV PBR ShaderMaterials with their colour in
##   the `albedo` uniform (see `tint_param()` for the colour uniform of each shader family).
## * Internal keys (vc_*, f_*, t_*, s_*, v_*) are white materials tinted by VERTEX COLOUR, so
##   one material serves every colour variant (few draw calls, MultiMesh friendly). Vertex alpha
##   = rain mask (0 = indoor, stays dry).
## * Textures are NoiseTexture2D (seamless, generated off-thread by the engine) sized by
##   Settings.q(&"texture_size"); `apply_quality()` resizes them IN PLACE and swaps every material
##   to its LOW_QUALITY shader variant on the Low preset (same Material objects).

const SHADER_PATHS := {
	&"surface": "res://art/shaders/surface_pbr.gdshader",
	&"sway": "res://art/shaders/prop_sway.gdshader",
	&"facade": "res://art/shaders/facade.gdshader",
	&"asphalt": "res://art/shaders/wet_asphalt.gdshader",
	&"ground": "res://art/shaders/ground.gdshader",
	&"glass": "res://art/shaders/glass.gdshader",
	&"foliage": "res://art/shaders/foliage_wind.gdshader",
	&"puddle": "res://art/shaders/puddle.gdshader",
}

## Colour uniform per shader family (used for tinting).
const TINT_PARAM := {
	&"surface": &"albedo", &"sway": &"albedo", &"facade": &"albedo", &"asphalt": &"albedo",
	&"ground": &"color_a", &"glass": &"tint", &"foliage": &"albedo", &"puddle": &"water_color",
}

var mats: Dictionary = {}          # StringName -> ShaderMaterial
var textures: Dictionary = {}      # StringName -> NoiseTexture2D
var quality: int = -1

var _defs: Dictionary = {}         # key -> {shader, defines, params}
var _src: Dictionary = {}          # shader family -> source code
var _variants: Dictionary = {}     # "family|defines" -> Shader
var _tex_specs: Dictionary = {}    # texture name -> {noise, features, div}
var _extra: Array[Dictionary] = [] # tinted duplicates: {mat, key, color}


func _init() -> void:
	for fam: StringName in SHADER_PATHS:
		var sh := load(SHADER_PATHS[fam]) as Shader
		_src[fam] = sh.code if sh != null else ""
	_make_textures()
	_define_materials()
	for key: StringName in _defs:
		var m := ShaderMaterial.new()
		m.resource_name = String(key)
		mats[key] = m
	apply_quality(int(Settings.preset))


# ------------------------------------------------------------------------------ textures
func _make_textures() -> void:
	var fbm := _noise(1201, FastNoiseLite.TYPE_SIMPLEX, FastNoiseLite.FRACTAL_FBM, 5)
	_add_tex(&"detail", fbm, 7.0, 1, false, 0.0)
	_add_tex(&"detail_n", fbm.duplicate() as FastNoiseLite, 7.0, 2, true, 5.0)
	var cell := _noise(733, FastNoiseLite.TYPE_CELLULAR, FastNoiseLite.FRACTAL_FBM, 2)
	cell.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	cell.cellular_jitter = 0.9
	_add_tex(&"cell", cell, 12.0, 2, false, 0.0)
	_add_tex(&"cell_n", cell.duplicate() as FastNoiseLite, 12.0, 2, true, 7.0)
	var ridge := _noise(4519, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, FastNoiseLite.FRACTAL_RIDGED, 4)
	_add_tex(&"streak", ridge, 9.0, 2, false, 0.0)
	_add_tex(&"streak_n", ridge.duplicate() as FastNoiseLite, 9.0, 2, true, 6.0)
	var puddle := _noise(77, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, FastNoiseLite.FRACTAL_FBM, 3)
	_add_tex(&"puddle", puddle, 3.0, 4, false, 0.0)


func _noise(seed_value: int, type: FastNoiseLite.NoiseType, fractal: FastNoiseLite.FractalType, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.noise_type = type
	n.fractal_type = fractal
	n.fractal_octaves = octaves
	return n


func _add_tex(tex_name: StringName, noise: FastNoiseLite, features: float, div: int, normal: bool, bump: float) -> void:
	var t := NoiseTexture2D.new()
	t.noise = noise
	t.seamless = true
	t.generate_mipmaps = true
	t.normalize = true
	if normal:
		t.as_normal_map = true
		t.bump_strength = bump
	textures[tex_name] = t
	_tex_specs[tex_name] = {"noise": noise, "features": features, "div": div}


# ------------------------------------------------------------------------------ material table
func _d(key: StringName, family: StringName, params: Dictionary, defines: Array = []) -> void:
	var defs := PackedStringArray()
	for d: String in defines:
		defs.append(d)
	_defs[key] = {"shader": family, "params": params, "defines": defs}


func _define_materials() -> void:
	var white := Color(1, 1, 1)
	# ---------------- contract ids (ARCHITECTURE §7)
	_d(&"asphalt", &"asphalt", {"albedo": Color(0.11, 0.11, 0.12)})
	_d(&"asphalt_wet", &"asphalt", {"albedo": Color(0.1, 0.1, 0.11), "base_wetness": 0.55})
	_d(&"road_marking", &"asphalt", {"albedo": Color(0.93, 0.92, 0.86), "marking": 1.0, "puddle_amount": 0.2})
	_d(&"sidewalk", &"facade", {"albedo": Color(0.63, 0.62, 0.59), "joint_color": Color(0.4, 0.39, 0.38), "world_uv": 1.0, "roughness": 0.88, "tone_var": 0.12}, ["PATTERN_SLAB"])
	_d(&"concrete", &"surface", {"albedo": Color(0.6, 0.6, 0.58), "world_uv": 1.0, "uv_scale": 0.5, "detail_strength": 0.4, "roughness": 0.92})
	_d(&"brick_red", &"facade", {"albedo": Color(0.56, 0.25, 0.17), "joint_color": Color(0.66, 0.63, 0.58), "world_uv": 1.0}, ["PATTERN_BRICK"])
	_d(&"brick_brown", &"facade", {"albedo": Color(0.43, 0.3, 0.22), "joint_color": Color(0.6, 0.57, 0.52), "world_uv": 1.0}, ["PATTERN_BRICK"])
	_d(&"siding_white", &"facade", {"albedo": Color(0.9, 0.9, 0.87), "joint_color": Color(0.62, 0.62, 0.6), "world_uv": 1.0, "roughness": 0.6, "tone_var": 0.06, "detail_strength": 0.12, "detail_normal": 0.12}, ["PATTERN_SIDING"])
	_d(&"siding_blue", &"facade", {"albedo": Color(0.55, 0.66, 0.76), "joint_color": Color(0.4, 0.47, 0.55), "world_uv": 1.0, "roughness": 0.6, "tone_var": 0.06, "detail_strength": 0.12, "detail_normal": 0.12}, ["PATTERN_SIDING"])
	_d(&"siding_yellow", &"facade", {"albedo": Color(0.9, 0.81, 0.55), "joint_color": Color(0.62, 0.56, 0.38), "world_uv": 1.0, "roughness": 0.6, "tone_var": 0.06, "detail_strength": 0.12, "detail_normal": 0.12}, ["PATTERN_SIDING"])
	_d(&"wood", &"surface", {"albedo": Color(0.52, 0.36, 0.21), "detail_tex": &"streak", "normal_tex": &"streak_n", "uv_stretch": Vector2(0.2, 1.0), "detail_strength": 0.5, "roughness": 0.75})
	_d(&"wood_dark", &"surface", {"albedo": Color(0.3, 0.2, 0.12), "detail_tex": &"streak", "normal_tex": &"streak_n", "uv_stretch": Vector2(0.2, 1.0), "detail_strength": 0.5, "roughness": 0.7})
	_d(&"roof_shingle", &"facade", {"albedo": Color(0.27, 0.25, 0.25), "joint_color": Color(0.1, 0.1, 0.1), "world_uv": 1.0, "roughness": 0.9}, ["PATTERN_SHINGLE"])
	_d(&"roof_metal", &"facade", {"albedo": Color(0.55, 0.57, 0.6), "joint_color": Color(0.4, 0.41, 0.43), "metallic": 0.6, "roughness": 0.45, "world_uv": 1.0}, ["PATTERN_CORRUGATED"])
	_d(&"glass", &"glass", {"tint": Color(0.35, 0.45, 0.5), "opacity": 0.28})
	_d(&"glass_office", &"glass", {"tint": Color(0.22, 0.32, 0.42), "opacity": 0.78, "metallic_amount": 0.55})
	_d(&"metal_painted", &"surface", {"albedo": Color(0.3, 0.4, 0.35), "roughness": 0.45, "metallic": 0.25, "detail_strength": 0.2})
	_d(&"metal_bare", &"surface", {"albedo": Color(0.64, 0.64, 0.66), "roughness": 0.35, "metallic": 0.85, "detail_strength": 0.2})
	_d(&"plastic_green", &"surface", {"albedo": Color(0.15, 0.4, 0.2), "roughness": 0.5, "detail_strength": 0.15})
	_d(&"plastic_orange", &"surface", {"albedo": Color(0.95, 0.45, 0.1), "roughness": 0.5, "detail_strength": 0.15})
	_d(&"grass", &"ground", {"mode": 0.0})
	_d(&"dirt", &"ground", {"mode": 1.0})
	_d(&"foliage", &"foliage", {"albedo": Color(0.2, 0.38, 0.12), "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 2.5})
	_d(&"bark", &"surface", {"albedo": Color(0.32, 0.24, 0.17), "detail_tex": &"streak", "normal_tex": &"streak_n", "uv_stretch": Vector2(1.0, 0.18), "detail_strength": 0.6, "normal_strength": 1.0, "roughness": 0.92})
	_d(&"fabric", &"surface", {"albedo": Color(0.45, 0.3, 0.3), "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 6.0, "roughness": 0.95, "detail_strength": 0.25})
	_d(&"skin", &"surface", {"albedo": Color(0.85, 0.66, 0.52), "roughness": 0.55, "detail_strength": 0.08, "specular": 0.35, "normal_strength": 0.2})
	_d(&"cloth", &"surface", {"albedo": Color(0.2, 0.3, 0.5), "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 6.0, "roughness": 0.92, "detail_strength": 0.2})
	_d(&"rubber", &"surface", {"albedo": Color(0.06, 0.06, 0.06), "roughness": 0.85, "detail_strength": 0.15})
	_d(&"car_paint", &"surface", {"albedo": Color(0.6, 0.1, 0.1), "roughness": 0.3, "metallic": 0.45, "detail_strength": 0.04, "normal_strength": 0.1}, ["CLEARCOAT_PAINT"])
	_d(&"headlight", &"surface", {"albedo": Color(1.0, 0.97, 0.9), "emission_color": Color(1.0, 0.95, 0.8), "emission_energy": 2.5, "roughness": 0.1, "detail_strength": 0.0})
	_d(&"taillight", &"surface", {"albedo": Color(0.9, 0.05, 0.05), "emission_color": Color(0.9, 0.05, 0.05), "emission_energy": 2.0, "roughness": 0.15, "detail_strength": 0.0})
	_d(&"rubble", &"surface", {"albedo": Color(0.47, 0.44, 0.4), "detail_tex": &"cell", "normal_tex": &"cell_n", "world_uv": 1.0, "uv_scale": 1.5, "roughness": 0.95, "detail_strength": 0.5, "normal_strength": 1.0})
	_d(&"interior_wall", &"surface", {"albedo": Color(0.86, 0.83, 0.77), "wet_response": 0.0, "world_uv": 1.0, "detail_strength": 0.1, "roughness": 0.9, "normal_strength": 0.2})
	_d(&"floor_wood", &"facade", {"albedo": Color(0.56, 0.4, 0.25), "joint_color": Color(0.3, 0.2, 0.12), "wet_response": 0.0, "world_uv": 1.0, "roughness": 0.5, "tone_var": 0.35}, ["PATTERN_PLANK"])
	# ---------------- vertex-colour classes (albedo white × COLOR)
	_d(&"vc_paint", &"surface", {"albedo": white, "roughness": 0.42, "metallic": 0.1, "detail_strength": 0.12, "normal_strength": 0.25})
	_d(&"vc_plastic", &"surface", {"albedo": white, "roughness": 0.55, "detail_strength": 0.1, "normal_strength": 0.2})
	_d(&"vc_metal", &"surface", {"albedo": white, "roughness": 0.32, "metallic": 0.8, "detail_strength": 0.2, "normal_strength": 0.3})
	_d(&"vc_chrome", &"surface", {"albedo": white, "roughness": 0.12, "metallic": 1.0, "detail_strength": 0.05, "normal_strength": 0.05})
	_d(&"vc_rough", &"surface", {"albedo": white, "roughness": 0.92, "detail_strength": 0.4, "normal_strength": 0.8})
	_d(&"vc_wood", &"surface", {"albedo": white, "detail_tex": &"streak", "normal_tex": &"streak_n", "uv_stretch": Vector2(0.2, 1.0), "roughness": 0.75, "detail_strength": 0.5, "normal_strength": 0.5})
	_d(&"vc_fabric", &"surface", {"albedo": white, "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 5.0, "roughness": 0.96, "detail_strength": 0.25, "normal_strength": 0.6})
	_d(&"vc_rubber", &"surface", {"albedo": white, "roughness": 0.88, "detail_strength": 0.15, "normal_strength": 0.4})
	_d(&"vc_skin", &"surface", {"albedo": white, "roughness": 0.55, "detail_strength": 0.06, "specular": 0.35, "normal_strength": 0.15})
	_d(&"vc_cloth", &"surface", {"albedo": white, "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 7.0, "roughness": 0.92, "detail_strength": 0.2, "normal_strength": 0.5})
	_d(&"vc_hair", &"surface", {"albedo": white, "detail_tex": &"streak", "normal_tex": &"streak_n", "uv_scale": 3.0, "uv_stretch": Vector2(1.0, 0.15), "roughness": 0.6, "specular": 0.6, "detail_strength": 0.45})
	_d(&"vc_emissive", &"surface", {"albedo": white, "vertex_emission": 3.0, "roughness": 0.3, "detail_strength": 0.0, "normal_strength": 0.0})
	_d(&"vc_glow", &"surface", {"albedo": white, "vertex_emission": 0.9, "roughness": 0.2, "detail_strength": 0.0, "normal_strength": 0.0})
	_d(&"vc_glass", &"glass", {"tint": white, "opacity": 0.3})
	_d(&"vc_glass_dark", &"glass", {"tint": Color(0.5, 0.6, 0.72), "opacity": 0.72, "metallic_amount": 0.5})
	_d(&"vc_car_paint", &"surface", {"albedo": white, "roughness": 0.28, "metallic": 0.4, "detail_strength": 0.04, "normal_strength": 0.1}, ["CLEARCOAT_PAINT"])
	_d(&"v_head", &"surface", {"albedo": white, "roughness": 0.1, "detail_strength": 0.0, "normal_strength": 0.0, "light_kind": 0.0}, ["VEHICLE_LIGHT"])
	_d(&"v_tail", &"surface", {"albedo": white, "roughness": 0.15, "detail_strength": 0.0, "normal_strength": 0.0, "light_kind": 1.0}, ["VEHICLE_LIGHT"])
	_d(&"v_bar", &"surface", {"albedo": white, "roughness": 0.15, "detail_strength": 0.0, "normal_strength": 0.0, "light_kind": 2.0}, ["VEHICLE_LIGHT"])
	_d(&"vc_leaves", &"surface", {"albedo": white, "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 4.0, "roughness": 0.8, "detail_strength": 0.3})
	_d(&"vc_lod", &"surface", {"albedo": white, "roughness": 0.85, "detail_strength": 0.15, "uv_scale": 0.25}, ["LOW_QUALITY"])
	# ---------------- architectural patterns (mesh UV in metres, vertex tinted)
	_d(&"f_brick", &"facade", {"albedo": white, "joint_color": Color(0.66, 0.63, 0.58)}, ["PATTERN_BRICK"])
	_d(&"f_siding", &"facade", {"albedo": white, "joint_color": Color(0.55, 0.55, 0.53), "roughness": 0.6, "tone_var": 0.06, "detail_strength": 0.12, "detail_normal": 0.12}, ["PATTERN_SIDING"])
	_d(&"f_panel", &"facade", {"albedo": white, "joint_color": Color(0.32, 0.32, 0.32), "tone_var": 0.12}, ["PATTERN_PANEL"])
	_d(&"f_metal", &"facade", {"albedo": white, "joint_color": Color(0.7, 0.7, 0.7), "metallic": 0.55, "roughness": 0.45, "rust": 0.45, "tone_var": 0.1}, ["PATTERN_CORRUGATED"])
	_d(&"f_shingle", &"facade", {"albedo": white, "joint_color": Color(0.1, 0.1, 0.1), "roughness": 0.9}, ["PATTERN_SHINGLE"])
	_d(&"f_slab", &"facade", {"albedo": white, "joint_color": Color(0.45, 0.44, 0.42), "roughness": 0.88, "tone_var": 0.1}, ["PATTERN_SLAB"])
	_d(&"f_plank", &"facade", {"albedo": white, "joint_color": Color(0.35, 0.25, 0.16), "roughness": 0.5, "tone_var": 0.3, "detail_normal": 0.25}, ["PATTERN_PLANK"])
	_d(&"f_stucco", &"facade", {"albedo": white, "roughness": 0.9, "detail_strength": 0.35}, ["PATTERN_STUCCO"])
	# ---------------- trees (wind)
	_d(&"t_bark", &"foliage", {"albedo": Color(0.36, 0.28, 0.2), "detail_tex": &"streak", "normal_tex": &"streak_n", "uv_stretch": Vector2(1.0, 0.2), "is_leaf": 0.0, "flutter_amount": 0.03, "roughness": 0.92, "normal_strength": 1.0})
	_d(&"t_leaf", &"foliage", {"albedo": white, "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 2.2, "is_leaf": 1.0, "flutter_amount": 0.12})
	_d(&"t_needle", &"foliage", {"albedo": white, "detail_tex": &"cell", "normal_tex": &"cell_n", "uv_scale": 4.5, "is_leaf": 1.0, "flutter_amount": 0.05, "roughness": 0.82, "translucency": 0.15})
	# ---------------- swaying street furniture (prop_sway): "3" = ~3 m props, "8" = tall poles
	for h: int in [3, 8]:
		var sw := {"sway_height": float(h), "sway_amount": 0.05 if h == 3 else 0.12, "sway_freq": 2.4 if h == 3 else 1.4}
		_d(StringName("s_metal%d" % h), &"sway", _merged(sw, {"albedo": white, "roughness": 0.35, "metallic": 0.7, "detail_strength": 0.2}))
		_d(StringName("s_paint%d" % h), &"sway", _merged(sw, {"albedo": white, "roughness": 0.45, "metallic": 0.1, "detail_strength": 0.12}))
		_d(StringName("s_emissive%d" % h), &"sway", _merged(sw, {"albedo": white, "vertex_emission": 3.0, "roughness": 0.3, "detail_strength": 0.0, "normal_strength": 0.0}))
		_d(StringName("s_wood%d" % h), &"sway", _merged(sw, {"albedo": white, "detail_tex": &"streak", "normal_tex": &"streak_n", "uv_stretch": Vector2(1.0, 0.2), "roughness": 0.85, "detail_strength": 0.5}))
	_d(&"puddle", &"puddle", {})


static func _merged(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate()
	out.merge(b, true)
	return out


# ------------------------------------------------------------------------------ quality
## Resizes the generated textures in place and selects shader variants for `preset`.
func apply_quality(preset: int) -> void:
	var size := int(Settings.q_for(&"texture_size", preset))
	if size <= 0:
		size = 512
	for tex_name: StringName in _tex_specs:
		var spec: Dictionary = _tex_specs[tex_name]
		var s := maxi(64, size / int(spec["div"]))
		var t: NoiseTexture2D = textures[tex_name]
		(spec["noise"] as FastNoiseLite).frequency = float(spec["features"]) / float(s)
		if t.width != s or t.height != s:
			t.width = s
			t.height = s
	if preset == quality:
		return
	quality = preset
	var low := preset <= GameConst.QualityPreset.LOW
	for key: StringName in _defs:
		_configure(mats[key] as ShaderMaterial, key, low)
	for e in _extra:
		_configure(e["mat"] as ShaderMaterial, e["key"], low)
		_apply_tint(e["mat"] as ShaderMaterial, e["key"], e["color"])


func _configure(m: ShaderMaterial, key: StringName, low: bool) -> void:
	var def: Dictionary = _defs[key]
	var fam: StringName = def["shader"]
	var defines: PackedStringArray = (def["defines"] as PackedStringArray).duplicate()
	if low and not defines.has("LOW_QUALITY"):
		defines.append("LOW_QUALITY")
	m.shader = _variant(fam, defines)
	var params: Dictionary = def["params"]
	match fam:
		&"surface", &"sway", &"facade", &"ground":
			m.set_shader_parameter(&"detail_tex", textures[&"detail"])
			m.set_shader_parameter(&"normal_tex", textures[&"detail_n"])
		&"asphalt":
			m.set_shader_parameter(&"detail_tex", textures[&"detail"])
			m.set_shader_parameter(&"normal_tex", textures[&"detail_n"])
			m.set_shader_parameter(&"puddle_tex", textures[&"puddle"])
		&"foliage":
			m.set_shader_parameter(&"detail_tex", textures[&"cell"])
			m.set_shader_parameter(&"normal_tex", textures[&"cell_n"])
		&"glass", &"puddle":
			m.set_shader_parameter(&"detail_tex", textures[&"detail"])
	for p: String in params:
		var v: Variant = params[p]
		if p.ends_with("_tex"):
			m.set_shader_parameter(StringName(p), textures[v])
		else:
			m.set_shader_parameter(StringName(p), v)


func _variant(fam: StringName, defines: PackedStringArray) -> Shader:
	var sorted := defines.duplicate()
	sorted.sort()
	var vkey := "%s|%s" % [fam, ",".join(sorted)]
	if _variants.has(vkey):
		return _variants[vkey]
	var code: String = _src[fam]
	if not sorted.is_empty():
		var inject := "shader_type spatial;\n"
		var has_pattern := false
		for d in sorted:
			inject += "#define %s\n" % d
			if d.begins_with("PATTERN_"):
				has_pattern = true
		if has_pattern:
			inject += "#define PATTERN_SET\n"
		code = code.replace("shader_type spatial;", inject)
	var sh := Shader.new()
	sh.code = code
	_variants[vkey] = sh
	return sh


# ------------------------------------------------------------------------------ queries
func has(key: StringName) -> bool:
	return mats.has(key)


func get_mat(key: StringName) -> Material:
	return mats.get(key, mats[&"vc_paint"])


## Shader family of a material key (surface, facade, glass, ...), or &"" if unknown.
func family_of(key: StringName) -> StringName:
	return _defs[key]["shader"] if _defs.has(key) else &""


## Name of the colour uniform of a material key.
func tint_param(key: StringName) -> StringName:
	return TINT_PARAM.get(family_of(key), &"albedo")


## Base colour of a material key (sRGB).
func base_color(key: StringName) -> Color:
	if not _defs.has(key):
		return Color.WHITE
	var params: Dictionary = _defs[key]["params"]
	return params.get(String(tint_param(key)), Color.WHITE)


## New material = `key` with its colour multiplied by `color` (MAIN THREAD; Assets caches it).
func make_tinted(key: StringName, color: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.resource_name = "%s_tint" % key
	_configure(m, key, quality <= GameConst.QualityPreset.LOW)
	_apply_tint(m, key, color)
	_extra.append({"mat": m, "key": key, "color": color})
	return m


func _apply_tint(m: ShaderMaterial, key: StringName, color: Color) -> void:
	var b := base_color(key)
	m.set_shader_parameter(tint_param(key), Color(b.r * color.r, b.g * color.g, b.b * color.b, b.a * color.a))

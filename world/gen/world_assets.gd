class_name WorldAssets
extends RefCounted
## World-side cache of meshes, materials and collision shapes pulled from the `Assets` autoload.
##
## Everything is fetched ONCE on the main thread (`warmup_*`), then only READ — which makes the
## lookups safe from WorkerThreadPool tasks (chunk planning) even if Assets' own caches are
## being written by other systems on the main thread at the same time.
## Agent 3 may upgrade Assets internals at any time: only its public API is used here and optional
## methods (`get_mesh_lod`, `get_variant_count`) are detected at runtime with has_method().

## Material ids used by world geometry (Assets contract ids).
const BASE_MATERIALS: Array[StringName] = [
	&"asphalt", &"asphalt_wet", &"road_marking", &"sidewalk", &"concrete", &"grass", &"dirt",
	&"foliage", &"wood", &"wood_dark", &"metal_bare", &"metal_painted", &"roof_metal", &"rubble",
	&"glass", &"interior_wall", &"floor_wood", &"bark", &"plastic_orange", &"brick_red",
	&"roof_shingle", &"siding_white", &"siding_blue", &"siding_yellow", &"brick_brown", &"glass_office",
]
## Derived (tinted) world materials: id -> [base id, multiplicative tint].
const DERIVED := {
	&"marking_yellow": [&"road_marking", Color(1.0, 0.8, 0.18)],
	&"gravel": [&"dirt", Color(1.45, 1.45, 1.55)],
	&"soil": [&"dirt", Color(0.78, 0.72, 0.66)],
	&"crop_wheat": [&"foliage", Color(3.6, 1.75, 1.25)],
	&"crop_corn": [&"foliage", Color(1.25, 1.3, 1.0)],
	&"crop_soy": [&"foliage", Color(1.6, 1.55, 0.9)],
	&"lawn_dry": [&"grass", Color(1.35, 1.12, 0.78)],
	&"curb": [&"concrete", Color(1.12, 1.12, 1.12)],
	&"paving": [&"sidewalk", Color(0.9, 0.86, 0.8)],
	&"parking_paint": [&"road_marking", Color(1.0, 1.0, 1.0)],
	&"canopy_white": [&"metal_painted", Color(2.8, 2.3, 2.6)],
	&"canopy_red": [&"metal_painted", Color(2.6, 0.5, 0.5)],
}
## Fallback colours when neither Assets nor a BaseMaterial3D base can provide the tinted material.
const DERIVED_FALLBACK := {
	&"marking_yellow": Color(0.95, 0.75, 0.15), &"gravel": Color(0.5, 0.46, 0.4),
	&"soil": Color(0.28, 0.2, 0.13), &"crop_wheat": Color(0.68, 0.6, 0.25),
	&"crop_corn": Color(0.25, 0.45, 0.14), &"crop_soy": Color(0.3, 0.5, 0.16),
	&"lawn_dry": Color(0.36, 0.42, 0.16), &"curb": Color(0.66, 0.66, 0.64),
	&"paving": Color(0.5, 0.47, 0.43), &"parking_paint": Color(0.95, 0.95, 0.92),
	&"canopy_white": Color(0.85, 0.85, 0.88), &"canopy_red": Color(0.75, 0.12, 0.1),
}
## Prop ids the world places (never debris ids).
const TREE_IDS: Array[StringName] = [&"tree_deciduous", &"tree_pine"]
const MAX_VARIANTS := 4

static var is_warm := false
static var _materials := {}          # StringName -> Material
static var _prop_meshes := {}        # StringName -> Array[Mesh] (variants)
static var _prop_lods := {}          # StringName -> Array[Mesh] (lod 1.., may be empty)
static var _shapes := {}             # StringName -> Shape3D
static var _shape_xforms := {}       # StringName -> Transform3D
static var _vehicle_proxies := {}    # String -> Dictionary
static var _tint_materials := {}     # int (material instance id) -> Material
static var _skyline_material: ShaderMaterial = null
static var _skyline_mesh: ArrayMesh = null


## Ids of every prop the world can place (for progressive warm-up).
static func placeable_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in PropCatalog.DATA:
		if PropCatalog.DATA[id]["cat"] != PropCatalog.CAT_DEBRIS:
			out.append(id)
	out.append(&"rubble_pile")
	return out


## Main thread: fetch materials (fast). Call before any planning task starts.
static func warmup_materials() -> void:
	for id in BASE_MATERIALS:
		if not _materials.has(id):
			_materials[id] = Assets.get_material(id)
	for id: StringName in DERIVED:
		if _materials.has(id):
			continue
		var base: Material = _materials.get(DERIVED[id][0])
		var tint: Color = DERIVED[id][1]
		# Agent 3's base materials are shaders: let Assets tint them so the derived surfaces keep
		# their texture, wetness and quality settings.
		var tinted := Assets.get_tinted_material(DERIVED[id][0], tint)
		if tinted != null:
			_materials[id] = tinted
		elif base is BaseMaterial3D:
			var m := (base as BaseMaterial3D).duplicate() as BaseMaterial3D
			var c := (base as BaseMaterial3D).albedo_color
			m.albedo_color = Color(minf(c.r * tint.r, 1.0), minf(c.g * tint.g, 1.0), minf(c.b * tint.b, 1.0), c.a)
			_materials[id] = m
		else:
			var f := StandardMaterial3D.new()
			f.albedo_color = DERIVED_FALLBACK.get(id, Color(0.6, 0.6, 0.6))
			f.roughness = 0.9
			_materials[id] = f
	# CityLayout's noise is created lazily: create it here so worker threads only read it.
	CityLayout.get_district(Vector2i(1, 1))


## Main thread: fetch meshes/LODs/shapes of one prop id.
static func warmup_prop(id: StringName) -> void:
	if _prop_meshes.has(id):
		return
	var count := 1
	if Assets.has_method(&"get_variant_count"):
		count = clampi(int(Assets.call(&"get_variant_count", id)), 1, MAX_VARIANTS)
	var variants: Array[Mesh] = []
	for v in count:
		var m: Mesh = Assets.get_mesh(id, v)
		if m != null:
			variants.append(m)
	_prop_meshes[id] = variants
	var lods: Array[Mesh] = []
	if Assets.has_method(&"get_mesh_lod") and not variants.is_empty():
		for lod in [1, 2]:
			var lm: Mesh = Assets.call(&"get_mesh_lod", id, lod)
			if lm != null and lm != variants[0]:
				lods.append(lm)
	_prop_lods[id] = lods
	if PropCatalog.is_physical(id):
		if TREE_IDS.has(id):
			var cyl := CylinderShape3D.new()
			cyl.radius = 0.3 if id == &"tree_deciduous" else 0.25
			cyl.height = 5.0
			_shapes[id] = cyl
			_shape_xforms[id] = Transform3D(Basis(), Vector3(0.0, 2.5, 0.0))
		else:
			_shapes[id] = Assets.get_collision_shape(id)
			_shape_xforms[id] = Assets.get_collision_transform(id)


static func finish_warmup() -> void:
	warmup_materials()
	for id in placeable_ids():
		warmup_prop(id)
	_build_skyline_resources()
	is_warm = true


# ------------------------------------------------------------------ read-only lookups (thread-safe after warm-up)
static func material(id: StringName) -> Material:
	return _materials.get(id)


static func materials() -> Dictionary:
	return _materials


static func prop_variant_count(id: StringName) -> int:
	var arr: Array = _prop_meshes.get(id, [])
	return maxi(arr.size(), 1)


static func prop_mesh(id: StringName, variant: int = 0) -> Mesh:
	var arr: Array = _prop_meshes.get(id, [])
	if arr.is_empty():
		return null
	return arr[clampi(variant, 0, arr.size() - 1)]


## LOD mesh (1 = first reduced level) or null if Assets provides none.
static func prop_lod(id: StringName, lod: int) -> Mesh:
	var arr: Array = _prop_lods.get(id, [])
	if lod < 1 or lod > arr.size():
		return null
	return arr[lod - 1]


static func prop_shape(id: StringName) -> Shape3D:
	return _shapes.get(id)


static func prop_shape_xform(id: StringName) -> Transform3D:
	return _shape_xforms.get(id, Transform3D.IDENTITY)


# ------------------------------------------------------------------ vehicles (main thread only)
## Static, merged visual of a parked vehicle: {mesh, ground_offset, tintable, dimensions}.
## When `tintable`, the paint takes the MultiMesh instance colour; otherwise the mesh is per colour.
static func vehicle_proxy(type: StringName, paint: Color) -> Dictionary:
	if _vehicle_proxies.has(String(type)):
		return _vehicle_proxies[String(type)]
	var colour_key := "%s:%s" % [type, paint.to_html(false)]
	if _vehicle_proxies.has(colour_key):
		return _vehicle_proxies[colour_key]
	var d: Dictionary = Assets.build_vehicle(type, Color.WHITE)
	var tintable := _is_tintable(d.get("body") as Mesh)
	if not tintable:
		d = Assets.build_vehicle(type, paint)
	var wheel_r := float(d.get("wheel_radius", 0.36))
	var wheel_pos: Array = d.get("wheel_positions", [])
	var ground_offset := 0.55
	if not wheel_pos.is_empty():
		ground_offset = wheel_r - (wheel_pos[0] as Vector3).y
	var parts: Array = []
	if d.get("body") is Mesh:
		parts.append({"mesh": d["body"], "xform": Transform3D.IDENTITY, "tint": tintable})
	if d.get("glass") is Mesh:
		parts.append({"mesh": d["glass"], "xform": Transform3D.IDENTITY, "tint": false})
	if d.get("wheel") is Mesh:
		for wp: Vector3 in wheel_pos:
			var flip := Basis(Vector3.UP, PI) if wp.x < 0.0 else Basis()
			parts.append({"mesh": d["wheel"], "xform": Transform3D(flip, wp), "tint": false})
	var offset := Transform3D(Basis(), Vector3(0.0, ground_offset, 0.0))
	var mesh := merge_meshes(parts, offset)
	var out := {"mesh": mesh, "ground_offset": ground_offset, "tintable": tintable, "dimensions": d.get("dimensions", Vector3(1.8, 1.5, 4.5))}
	_vehicle_proxies[String(type) if tintable else colour_key] = out
	return out


static func _is_tintable(body: Mesh) -> bool:
	if body == null or body.get_surface_count() == 0:
		return false
	for s in body.get_surface_count():
		var m := body.surface_get_material(s)
		if m is BaseMaterial3D and (m as BaseMaterial3D).albedo_color.v > 0.92 and (m as BaseMaterial3D).albedo_color.s < 0.08:
			return true
	return false


## Merges [{mesh, xform, tint}] into one ArrayMesh, one surface per distinct material.
## Surfaces flagged `tint` whose material is near-white get a vertex-colour-as-albedo copy, so a
## MultiMesh instance colour paints them.
static func merge_meshes(parts: Array, root: Transform3D = Transform3D.IDENTITY) -> ArrayMesh:
	var groups := {}       # Material -> SurfaceTool
	var order: Array = []
	for p: Dictionary in parts:
		var src: Mesh = p["mesh"]
		for s in src.get_surface_count():
			var mat := src.surface_get_material(s)
			if bool(p.get("tint", false)) and mat is BaseMaterial3D:
				var bm := mat as BaseMaterial3D
				if bm.albedo_color.v > 0.92 and bm.albedo_color.s < 0.08:
					mat = _tinted(bm)
			var st: SurfaceTool = groups.get(mat)
			if st == null:
				st = SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				groups[mat] = st
				order.append(mat)
			st.append_from(src, s, root * (p["xform"] as Transform3D))
	var mesh := ArrayMesh.new()
	for mat: Variant in order:
		var st: SurfaceTool = groups[mat]
		st.commit(mesh)
		if mat != null:
			mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
	return mesh


static func _tinted(src: BaseMaterial3D) -> Material:
	var key := src.get_instance_id()
	if _tint_materials.has(key):
		return _tint_materials[key]
	var m := src.duplicate() as BaseMaterial3D
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color.WHITE
	_tint_materials[key] = m
	return m


# ------------------------------------------------------------------ far skyline resources
static func skyline_material() -> ShaderMaterial:
	return _skyline_material


## Unit box: x,z in [-0.5, 0.5], y in [0, 1] (scaled per instance).
static func skyline_mesh() -> ArrayMesh:
	return _skyline_mesh


static func _build_skyline_resources() -> void:
	if _skyline_material != null:
		return
	var sh := Shader.new()
	sh.code = SKYLINE_SHADER
	_skyline_material = ShaderMaterial.new()
	_skyline_material.shader = sh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	Assets.add_box(st, Transform3D(Basis(), Vector3(0.0, 0.5, 0.0)), Vector3.ONE)
	_skyline_mesh = st.commit()
	_skyline_mesh.surface_set_material(0, _skyline_material)


const SKYLINE_SHADER := """
shader_type spatial;
render_mode cull_back;
uniform float floor_height = 3.4;
uniform vec3 window_color : source_color = vec3(0.10, 0.13, 0.17);
varying vec3 v_local;
varying vec3 v_scale;
varying vec3 v_nrm;
void vertex() {
	v_local = VERTEX;
	v_nrm = NORMAL;
	v_scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
}
void fragment() {
	vec3 p = v_local * v_scale;
	float wall = 1.0 - step(0.5, abs(v_nrm.y));
	float horiz = abs(v_nrm.x) > 0.5 ? p.z : p.x;
	float fy = fract(p.y / floor_height);
	float fx = fract(horiz / 3.2);
	float win = step(0.32, fy) * step(fy, 0.78) * step(0.18, fx) * step(fx, 0.82) * wall * step(0.5, COLOR.a);
	vec3 base = COLOR.rgb * (0.85 + 0.15 * step(0.5, abs(v_nrm.y)));
	ALBEDO = mix(base, window_color, win);
	ROUGHNESS = mix(0.92, 0.25, win);
	SPECULAR = mix(0.3, 0.6, win);
}
"""

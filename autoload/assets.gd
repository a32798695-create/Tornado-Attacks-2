extends Node
## Autoload `Assets` — procedural 3D asset factory (meshes, collision shapes, materials).
## OWNER: Agent 3 (Assets & Shaders). Consumers: everyone.
##
## The game ships with ZERO imported models: every mesh is generated in code and cached.
## Generators live in res://art/meshes (all built on MeshBuilder):
##   PropMeshes → StreetProps / NatureProps / InteriorProps / DebrisProps (every PropCatalog id,
##   variants + 3 LODs), BuildingBuilder, VehicleBuilder (+ wrecks), HumanoidBuilder.
## Materials: res://art/materials/material_library.gd (PBR ShaderMaterials with generated
## textures sized by Settings.q(&"texture_size"), re-configured IN PLACE on Events.quality_changed).
##
## Conventions (contract):
##  * Prop meshes: pivot at bottom centre, +Y up, front faces +Z, size ≈ PropCatalog size.
##  * Vehicle meshes: chassis origin at the centre of mass, FRONT FACES +Z (VehicleBody3D convention).
##  * Characters: feet at origin, face −Z (Godot forward).
##  * Building local space: origin at footprint centre on the ground, street/front door faces +Z.
##
## Threading: build_building / build_vehicle / build_vehicle_wreck / build_humanoid / get_mesh /
## get_mesh_lod / get_collision_* may run on WorkerThreadPool threads (materials are created on the
## main thread in _ready and only read afterwards; caches are guarded by a Mutex).
## get_material / get_tinted_material / warmup / instantiate_tornado_visual: main thread.

const TORNADO_VISUAL_SCENE := "res://art/tornado/tornado_visual.tscn"
const MAX_VEHICLE_CACHE := 96
## Parked-car palette pre-built at boot: mirrors ChunkContext.CAR_TYPES / CAR_COLORS (world
## generator) without a script dependency on res://world; a mismatch only costs cache misses.
const PARKED_TYPES: Array[StringName] = [&"sedan", &"hatchback", &"suv", &"pickup", &"van"]
const PARKED_COLORS: Array[Color] = [
	Color.WHITE, Color(0.92, 0.92, 0.92), Color(0.7, 0.71, 0.73), Color(0.08, 0.08, 0.09), Color(0.3, 0.31, 0.33),
	Color(0.62, 0.08, 0.07), Color(0.12, 0.25, 0.55), Color(0.12, 0.3, 0.18), Color(0.72, 0.66, 0.52),
	Color(0.4, 0.08, 0.12), Color(0.1, 0.14, 0.3),
]
const MAX_HUMANOID_CACHE := 64

## The material library (built in _ready). Read-only for consumers.
var library: MaterialLibrary

var _mesh_cache := {}        # "id:variant:lod" -> Mesh
var _shape_cache := {}       # id -> Shape3D
var _shapes_cache := {}      # id -> Array[Dictionary] (compound)
var _mat_cache := {}         # unknown ids -> StandardMaterial3D
var _tint_cache := {}        # "id|rrggbbaa" -> Material
var _vehicle_cache := {}     # "type:rrggbbaa:wreck" -> Dictionary
var _vehicle_parts := {}     # type -> {glass, wheel, interior, wiper}: colour-independent, shared
var _warm_task := -1
var _quitting := false
var _human_cache := {}       # seed -> Dictionary
var _lock := Mutex.new()

## Named material palette (contract ids). Every id is a ShaderMaterial of the MaterialLibrary;
## these colours are the base albedo (kept for reference / fallbacks).
const MATERIAL_COLORS := {
	&"asphalt": Color(0.12, 0.12, 0.13), &"asphalt_wet": Color(0.07, 0.07, 0.08),
	&"road_marking": Color(0.95, 0.93, 0.85), &"sidewalk": Color(0.55, 0.54, 0.52),
	&"concrete": Color(0.6, 0.6, 0.58), &"brick_red": Color(0.55, 0.25, 0.18),
	&"brick_brown": Color(0.42, 0.3, 0.22), &"siding_white": Color(0.88, 0.88, 0.85),
	&"siding_blue": Color(0.55, 0.65, 0.75), &"siding_yellow": Color(0.88, 0.8, 0.55),
	&"wood": Color(0.5, 0.35, 0.2), &"wood_dark": Color(0.3, 0.2, 0.12),
	&"roof_shingle": Color(0.25, 0.22, 0.22), &"roof_metal": Color(0.5, 0.52, 0.55),
	&"glass": Color(0.35, 0.45, 0.5, 0.45), &"glass_office": Color(0.25, 0.35, 0.45, 0.6),
	&"metal_painted": Color(0.3, 0.4, 0.35), &"metal_bare": Color(0.6, 0.6, 0.62),
	&"plastic_green": Color(0.15, 0.4, 0.2), &"plastic_orange": Color(0.95, 0.45, 0.1),
	&"grass": Color(0.25, 0.42, 0.15), &"dirt": Color(0.35, 0.27, 0.18),
	&"foliage": Color(0.18, 0.38, 0.12), &"bark": Color(0.3, 0.22, 0.15),
	&"fabric": Color(0.45, 0.3, 0.3), &"skin": Color(0.85, 0.66, 0.52),
	&"cloth": Color(0.2, 0.3, 0.5), &"rubber": Color(0.05, 0.05, 0.05),
	&"car_paint": Color(0.6, 0.1, 0.1), &"headlight": Color(1.0, 0.95, 0.8),
	&"taillight": Color(0.9, 0.05, 0.05), &"rubble": Color(0.45, 0.42, 0.38),
	&"interior_wall": Color(0.85, 0.82, 0.75), &"floor_wood": Color(0.55, 0.4, 0.25),
}

const PROP_MATERIAL := {
	&"plastic": &"plastic_green", &"metal": &"metal_painted", &"wood": &"wood", &"paper": &"wood",
	&"concrete": &"concrete", &"glass": &"glass", &"fabric": &"fabric", &"foliage": &"foliage", &"dirt": &"dirt",
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_lib()
	Events.quality_changed.connect(_on_quality_changed)
	_warm_task = WorkerThreadPool.add_task(_warm_parked_palette, false, "Assets: parked-car palette")


func _exit_tree() -> void:
	_quitting = true
	if _warm_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_warm_task)
		_warm_task = -1


## Worker thread, started at boot: builds the parked-car palette into the vehicle cache, so the
## streamer's main-thread proxy builds (WorldAssets.vehicle_proxy) only merge meshes.
func _warm_parked_palette() -> void:
	for t: StringName in PARKED_TYPES:
		for col: Color in PARKED_COLORS:
			if _quitting:
				return
			_vehicle(t, col, false)


func _lib() -> MaterialLibrary:
	if library == null:
		_lock.lock()
		if library == null:
			library = MaterialLibrary.new()
		_lock.unlock()
	return library


func _mats() -> Dictionary:
	return _lib().mats


func _on_quality_changed(preset: int) -> void:
	_lib().apply_quality(preset)


# =====================================================================================
# Props
# =====================================================================================
## Number of visual variants of a prop id (colour / shape); get_mesh wraps `variant` around it.
func get_variant_count(id: StringName) -> int:
	return PropMeshes.variant_count(id)


func get_mesh(id: StringName, variant: int = 0) -> Mesh:
	return _prop_mesh(id, variant, 0)


## LOD of a prop mesh: 0 = full detail (== get_mesh), 1 = simplified, 2 = very low (one material,
## trees / bushes keep their wind materials). Switch distances: get_lod_distances(id).
func get_mesh_lod(id: StringName, lod: int, variant: int = 0) -> Mesh:
	return _prop_mesh(id, variant, clampi(lod, 0, 2))


## Suggested distances (m): x = LOD 1 starts, y = LOD 2 starts, z = cull.
func get_lod_distances(id: StringName) -> Vector3:
	return PropMeshes.lod_distances(id)


func _prop_mesh(id: StringName, variant: int, lod: int) -> Mesh:
	var v := posmod(variant, PropMeshes.variant_count(id))
	var key := "%s:%d:%d" % [id, v, lod]
	_lock.lock()
	var hit: Variant = _mesh_cache.get(key)
	_lock.unlock()
	if hit != null:
		return hit
	var mesh: Mesh = PropMeshes.build(id, v, lod, _mats())
	_lock.lock()
	if _mesh_cache.has(key):
		mesh = _mesh_cache[key]
	else:
		_mesh_cache[key] = mesh
	_lock.unlock()
	return mesh


## Cheap single collision shape (box, upright cylinder for poles / cans / trunks, lying cylinder
## for tyres / logs). Place it with get_collision_transform(id).
func get_collision_shape(id: StringName) -> Shape3D:
	_lock.lock()
	var s: Variant = _shape_cache.get(id)
	if s == null:
		s = PropMeshes.make_shape(id)
		_shape_cache[id] = s
	_lock.unlock()
	return s


## Local transform of the collision shape relative to the prop pivot (bottom centre).
func get_collision_transform(id: StringName) -> Transform3D:
	return PropMeshes.shape_transform(id)


## Compound collision [{shape: Shape3D, transform: Transform3D}] relative to the pivot, for props a
## single shape fits badly (traffic-light / street-lamp arms, power-pole crossarm, billboard, bus stop).
## Equals [{get_collision_shape, get_collision_transform}] for every other id.
func get_collision_shapes(id: StringName) -> Array[Dictionary]:
	_lock.lock()
	var hit: Variant = _shapes_cache.get(id)
	if hit == null:
		hit = PropMeshes.make_shapes(id)
		_shapes_cache[id] = hit
	_lock.unlock()
	var out: Array[Dictionary] = []
	for d: Dictionary in hit:
		out.append(d.duplicate())
	return out


# =====================================================================================
# Materials
# =====================================================================================
## Contract material (ARCHITECTURE §7 id) — a shared ShaderMaterial; do not modify it, use
## get_tinted_material() for a colour variant. Unknown ids get a plain StandardMaterial3D.
func get_material(id: StringName) -> Material:
	var lib := _lib()
	if lib.has(id):
		return lib.get_mat(id)
	_lock.lock()
	var m: Variant = _mat_cache.get(id)
	if m == null:
		var sm := StandardMaterial3D.new()
		sm.albedo_color = MATERIAL_COLORS.get(id, Color(0.6, 0.6, 0.6))
		sm.roughness = 0.85
		m = sm
		_mat_cache[id] = m
	_lock.unlock()
	return m


## Material `id` with its base colour multiplied by `tint` (cached per id + tint, kept in sync with
## the quality preset). MAIN THREAD. Replaces duplicating get_material() + albedo_color.
func get_tinted_material(id: StringName, tint: Color) -> Material:
	var key := "%s|%s" % [id, tint.to_html(true)]
	var hit: Variant = _tint_cache.get(key)
	if hit != null:
		return hit
	var lib := _lib()
	var m: Material
	if lib.has(id):
		m = lib.make_tinted(id, tint)
	else:
		var sm := (get_material(id) as StandardMaterial3D).duplicate() as StandardMaterial3D
		var c := sm.albedo_color
		sm.albedo_color = Color(c.r * tint.r, c.g * tint.g, c.b * tint.b, c.a * tint.a)
		m = sm
	_tint_cache[key] = m
	return m


# =====================================================================================
# Buildings
# =====================================================================================
## spec keys: seed:int, construction:int (GameConst.Construction), style:StringName,
##   footprint:Vector2 (x width, y depth), floors:int, floor_height:float, roof:&"flat"|&"gable"|&"hip",
##   has_basement:bool, color:Color, lod:int (0 full, 1 no interior, 2 box)
## returns: walls, windows, roof, floors, foundation, basement (ArrayMesh or null),
##   wall_colliders / roof_colliders / floor_colliders / basement_colliders: Array[{shape, transform}],
##   window_transforms: Array[Transform3D] (pane centre, +Z = outward normal),
##   door_transform: Transform3D (door opening centre at ground, +Z outward),
##   basement_hatch: Transform3D, interior_slots: Array[{transform, room, size:Vector2}], aabb: AABB
## Agent 3 additions: foundation_collider {shape, transform}; interior_walls (ArrayMesh or null:
##   partitions with door gaps, stair flights + railings; their colliders are IN wall_colliders);
##   lod_mesh (one-surface far LOD); extras: Array[{mesh, transform, colliders, hide_at_stage, aabb}]
##   (price pylon, roof mast / water tank; colliders also IN wall_colliders);
##   basement_hatch_top (hatch on the ground floor); interior_slots[i].floor (floor index).
## Thread-safe (ChunkPlanner calls it on worker threads).
func build_building(spec: Dictionary) -> Dictionary:
	return BuildingBuilder.new().generate(spec, _mats())


# =====================================================================================
# Vehicles
# =====================================================================================
const VEHICLE_DIMENSIONS := {
	&"sedan": Vector3(1.8, 1.45, 4.6), &"hatchback": Vector3(1.75, 1.5, 4.0), &"suv": Vector3(1.95, 1.8, 4.8),
	&"pickup": Vector3(2.0, 1.85, 5.4), &"van": Vector3(2.0, 2.3, 5.2), &"bus": Vector3(2.55, 3.2, 11.5),
	&"police": Vector3(1.85, 1.5, 4.9),
}
const VEHICLE_MASS := {&"sedan": 1400.0, &"hatchback": 1150.0, &"suv": 2000.0, &"pickup": 2300.0, &"van": 2400.0, &"bus": 11000.0, &"police": 1600.0}


func get_vehicle_types() -> Array[StringName]:
	var out: Array[StringName] = []
	for k: StringName in VEHICLE_DIMENSIONS:
		out.append(k)
	return out


## Returns: body, glass, wheel (axis = X, centred), interior, wiper (ArrayMesh),
##   wheel_positions [FL, FR, RL, RR], wheel_radius, headlight_positions, taillight_positions,
##   wiper_pivots, driver_head (first-person camera), exit_left (local), collision (Shape3D),
##   collision_transform, mass, dimensions. Front = +Z, origin = centre of mass (≈ 0.55 m above ground).
## Agent 3 additions: steering_wheel_pos (rim centre), cluster_face (centre of the instrument hood's
##   rear face, where VehicleDressing mounts the gauges), light_surfaces (material keys of the lamp
##   surfaces: v_head / v_tail / v_bar, driven by the instance uniforms lights_on / brake_on /
##   siren_on), wrecked (bool). Paint is vertex colour on a shared clear-coat material, so each
##   colour is its own mesh (cached per type + colour).
func build_vehicle(type: StringName, color: Color) -> Dictionary:
	return _vehicle(type, color, false)


## Burnt-out / crushed version of build_vehicle(type, color): same keys, scorched + crumpled body,
## lowered roof, "glass" = empty mesh (all panes gone), "wrecked" = true.
func build_vehicle_wreck(type: StringName, color: Color) -> Dictionary:
	return _vehicle(type, color, true)


func _vehicle(type: StringName, color: Color, wreck: bool) -> Dictionary:
	var key := "%s:%s:%d" % [type, color.to_html(true), int(wreck)]
	_lock.lock()
	var hit: Variant = _vehicle_cache.get(key)
	_lock.unlock()
	if hit != null:
		return (hit as Dictionary).duplicate(true)
	var vb := VehicleBuilder.new()
	vb.make(type, color, wreck)
	var d := vb.build(_mats())
	_lock.lock()
	if not wreck:
		# glass / wheels / cabin / wipers do not depend on the paint: one copy per type
		var shared: Variant = _vehicle_parts.get(type)
		if shared == null:
			_vehicle_parts[type] = {"glass": d["glass"], "wheel": d["wheel"], "interior": d["interior"], "wiper": d["wiper"]}
		else:
			d.merge(shared as Dictionary, true)
	if _vehicle_cache.size() >= MAX_VEHICLE_CACHE:
		_vehicle_cache.erase(_vehicle_cache.keys()[0])
	_vehicle_cache[key] = d
	_lock.unlock()
	return d.duplicate(true)


# =====================================================================================
# Humanoids
# =====================================================================================
## Returns {parts: {head, torso, pelvis, upper_arm, lower_arm, upper_leg, lower_leg, hand, foot}: Mesh,
##   joints: {neck, shoulder_l, shoulder_r, elbow, hip_l, hip_r, knee} (local offsets), height: float,
##   materials: {skin, shirt, pants}}. Feet at origin, facing −Z. Limb meshes hang down from their joint (pivot at top).
## Agent 3 additions: materials.hair, colors {skin, shirt, pants, hair, shoes} (sRGB; the meshes are
##   vertex coloured), style {top, bottom, hair, beard, glasses, female}.
func build_humanoid(seed_value: int) -> Dictionary:
	_lock.lock()
	var hit: Variant = _human_cache.get(seed_value)
	_lock.unlock()
	if hit != null:
		return (hit as Dictionary).duplicate(true)
	var d := HumanoidBuilder.new().generate(seed_value, _mats())
	_lock.lock()
	if _human_cache.size() >= MAX_HUMANOID_CACHE:
		_human_cache.erase(_human_cache.keys()[0])
	_human_cache[seed_value] = d
	_lock.unlock()
	return d.duplicate(true)


# =====================================================================================
# Tornado visual
# =====================================================================================
## Instantiates the multi-layer EF5 funnel visual (Agent 3). API of the returned node:
##   set_core_radius(r: float), set_intensity(i: float 0..1), set_formation(f: float 0..1),
##   set_layers(n: int), set_ground_debris(enabled: bool)
func instantiate_tornado_visual() -> Node3D:
	var scene := load(TORNADO_VISUAL_SCENE) as PackedScene
	return scene.instantiate() as Node3D


## Pre-generates/caches heavy assets with progress reporting for the loading screen.
func warmup(ids: Array[StringName] = []) -> void:
	var list := ids if not ids.is_empty() else PropCatalog.DATA.keys()
	var i := 0
	for id: StringName in list:
		get_mesh(id)
		get_collision_shape(id)
		i += 1
		if i % 8 == 0:
			Events.loading_progress.emit(float(i) / list.size(), "Генерация ассетов…")


# =====================================================================================
# Geometry helpers (public: other agents may use them for quick geometry)
# =====================================================================================
## Appends an axis-aligned (in `xform` space) box of `size` centred at xform.origin.
func add_box(st: SurfaceTool, xform: Transform3D, size: Vector3) -> void:
	var h := size * 0.5
	var faces := [
		[Vector3.RIGHT, Vector3.BACK, Vector3.UP], [Vector3.LEFT, Vector3.FORWARD, Vector3.UP],
		[Vector3.UP, Vector3.RIGHT, Vector3.BACK], [Vector3.DOWN, Vector3.RIGHT, Vector3.FORWARD],
		[Vector3.BACK, Vector3.LEFT, Vector3.UP], [Vector3.FORWARD, Vector3.RIGHT, Vector3.UP],
	]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var c := n * h
		var du := u * h
		var dv := v * h
		var corners := [c - du - dv, c + du - dv, c + du + dv, c - du + dv]
		var uvs := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
		var uv_scale := Vector2(absf(u.dot(size)), absf(v.dot(size))) * 0.5
		var wn := (xform.basis * n).normalized()
		# u x v == -n for every face above, so this order is clockwise seen from outside (Godot front face)
		for idx in [0, 1, 2, 0, 2, 3]:
			st.set_normal(wn)
			st.set_uv(uvs[idx] * uv_scale)
			st.add_vertex(xform * corners[idx])


func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


func _commit(st: SurfaceTool, mat: Material) -> ArrayMesh:
	st.generate_tangents()
	var m := st.commit()
	if m.get_surface_count() > 0:
		m.surface_set_material(0, mat)
	return m


func _box_mesh(size: Vector3, offset: Vector3, mat: Material) -> ArrayMesh:
	var st := _begin()
	add_box(st, Transform3D(Basis(), offset), size)
	return _commit(st, mat)


func _box_collider(center: Vector3, size: Vector3) -> Dictionary:
	var b := BoxShape3D.new()
	b.size = size
	return {"shape": b, "transform": Transform3D(Basis(), center)}

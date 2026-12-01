extends Node
## Autoload `Assets` — procedural 3D asset factory (meshes, collision shapes, materials).
## OWNER: Agent 3 (Assets & Shaders). Consumers: everyone.
##
## The game ships with ZERO imported models: every mesh is generated in code and cached.
## This file starts as the Lead's REFERENCE implementation of the contract (simple but complete
## geometry). Agent 3 replaces the internals with high-detail generators WITHOUT changing the API.
##
## Conventions (contract):
##  * Prop meshes: pivot at bottom centre, +Y up, front faces +Z, size ≈ PropCatalog size.
##  * Vehicle meshes: chassis origin at the centre of mass, FRONT FACES +Z (VehicleBody3D convention).
##  * Characters: feet at origin, face −Z (Godot forward).
##  * Building local space: origin at footprint centre on the ground, street/front door faces +Z.

const TORNADO_VISUAL_SCENE := "res://art/tornado/tornado_visual.tscn"

var _mesh_cache := {}        # "id:variant" -> Mesh
var _shape_cache := {}       # id -> Shape3D
var _mat_cache := {}         # StringName -> Material

## Named material palette (contract ids). Agent 3 swaps these for PBR/shader materials.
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


# =====================================================================================
# Props
# =====================================================================================
func get_variant_count(_id: StringName) -> int:
	return 1


func get_mesh(id: StringName, variant: int = 0) -> Mesh:
	var key := "%s:%d" % [id, variant]
	if _mesh_cache.has(key):
		return _mesh_cache[key]
	var size := PropCatalog.get_size(id)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	add_box(st, Transform3D(Basis(), Vector3(0, size.y * 0.5, 0)), size)
	st.generate_tangents()
	var mesh := st.commit()
	mesh.surface_set_material(0, get_material(PROP_MATERIAL.get(PropCatalog.get_material(id), &"concrete")))
	_mesh_cache[key] = mesh
	return mesh


func get_collision_shape(id: StringName) -> Shape3D:
	if _shape_cache.has(id):
		return _shape_cache[id]
	var box := BoxShape3D.new()
	box.size = PropCatalog.get_size(id).max(Vector3(0.05, 0.05, 0.05))
	_shape_cache[id] = box
	return box


## Local transform of the collision shape relative to the prop pivot (bottom centre).
func get_collision_transform(id: StringName) -> Transform3D:
	return Transform3D(Basis(), Vector3(0, PropCatalog.get_size(id).y * 0.5, 0))


# =====================================================================================
# Materials
# =====================================================================================
func get_material(id: StringName) -> Material:
	if _mat_cache.has(id):
		return _mat_cache[id]
	var m := StandardMaterial3D.new()
	var c: Color = MATERIAL_COLORS.get(id, Color(0.6, 0.6, 0.6))
	m.albedo_color = c
	m.roughness = 0.85
	if c.a < 0.99:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 0.05
		m.metallic = 0.3
	if id == &"headlight" or id == &"taillight":
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = 2.0
	_mat_cache[id] = m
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
func build_building(spec: Dictionary) -> Dictionary:
	var fp: Vector2 = spec.get("footprint", Vector2(10, 10))
	var floors: int = maxi(int(spec.get("floors", 1)), 1)
	var fh: float = float(spec.get("floor_height", 3.0))
	var has_basement: bool = bool(spec.get("has_basement", false))
	var construction: int = int(spec.get("construction", GameConst.Construction.WOOD_FRAME))
	var h := floors * fh
	var t := 0.25
	var base_y := 0.3
	var door_w := 1.4
	var door_h := 2.3
	var hx := fp.x * 0.5
	var hz := fp.y * 0.5
	var out := {
		"wall_colliders": [], "roof_colliders": [], "floor_colliders": [], "basement_colliders": [],
		"window_transforms": [], "interior_slots": [],
	}
	# ---- walls (front wall split around the door) ----
	var st := _begin()
	var wall_boxes: Array = [
		[Vector3(0, base_y + h * 0.5, -hz + t * 0.5), Vector3(fp.x, h, t)],                 # back
		[Vector3(-hx + t * 0.5, base_y + h * 0.5, 0), Vector3(t, h, fp.y)],                 # left
		[Vector3(hx - t * 0.5, base_y + h * 0.5, 0), Vector3(t, h, fp.y)],                  # right
	]
	var side_w := (fp.x - door_w) * 0.5
	wall_boxes.append([Vector3(-hx + side_w * 0.5, base_y + h * 0.5, hz - t * 0.5), Vector3(side_w, h, t)])
	wall_boxes.append([Vector3(hx - side_w * 0.5, base_y + h * 0.5, hz - t * 0.5), Vector3(side_w, h, t)])
	wall_boxes.append([Vector3(0, base_y + door_h + (h - door_h) * 0.5, hz - t * 0.5), Vector3(door_w, h - door_h, t)])
	for wb in wall_boxes:
		add_box(st, Transform3D(Basis(), wb[0]), wb[1])
		out["wall_colliders"].append(_box_collider(wb[0], wb[1]))
	out["walls"] = _commit(st, _wall_material(construction, spec))
	# ---- windows ----
	var gst := _begin()
	for f in floors:
		var wy := base_y + f * fh + fh * 0.55
		var nx := maxi(int(fp.x / 3.0), 1)
		for i in nx:
			var x := -hx + (i + 0.5) * fp.x / nx
			if f == 0 and absf(x) < door_w:
				continue
			for side in [1.0, -1.0]:
				var xf := Transform3D(Basis() if side > 0.0 else Basis(Vector3.UP, PI), Vector3(x, wy, side * (hz + 0.03)))
				add_box(gst, xf, Vector3(1.2, 1.3, 0.04))
				out["window_transforms"].append(xf)
		var nz := maxi(int(fp.y / 3.0), 1)
		for i in nz:
			var z := -hz + (i + 0.5) * fp.y / nz
			for side in [1.0, -1.0]:
				var xf := Transform3D(Basis(Vector3.UP, side * PI * 0.5), Vector3(side * (hx + 0.03), wy, z))
				add_box(gst, xf, Vector3(1.2, 1.3, 0.04))
				out["window_transforms"].append(xf)
	out["windows"] = _commit(gst, get_material(&"glass"))
	# ---- floors / foundation ----
	var fst := _begin()
	for f in floors:
		var y := base_y + f * fh
		add_box(fst, Transform3D(Basis(), Vector3(0, y - 0.1, 0)), Vector3(fp.x - t * 2.0, 0.2, fp.y - t * 2.0))
		out["floor_colliders"].append(_box_collider(Vector3(0, y - 0.1, 0), Vector3(fp.x - t * 2.0, 0.2, fp.y - t * 2.0)))
	out["floors"] = _commit(fst, get_material(&"floor_wood"))
	var fo := _begin()
	add_box(fo, Transform3D(Basis(), Vector3(0, base_y * 0.5 - 0.1, 0)), Vector3(fp.x + 0.6, base_y + 0.2, fp.y + 0.6))
	out["foundation"] = _commit(fo, get_material(&"concrete"))
	out["foundation_collider"] = _box_collider(Vector3(0, base_y * 0.5 - 0.1, 0), Vector3(fp.x + 0.6, base_y + 0.2, fp.y + 0.6))
	# ---- roof ----
	var rst := _begin()
	var roof_center := Vector3(0, base_y + h + 0.15, 0)
	add_box(rst, Transform3D(Basis(), roof_center), Vector3(fp.x + 0.4, 0.3, fp.y + 0.4))
	out["roof_colliders"].append(_box_collider(roof_center, Vector3(fp.x + 0.4, 0.3, fp.y + 0.4)))
	out["roof"] = _commit(rst, get_material(&"roof_shingle" if construction == GameConst.Construction.WOOD_FRAME else &"roof_metal"))
	# ---- basement (sealed concrete room below ground, entered by teleport hatch) ----
	out["basement"] = null
	if has_basement:
		var bst := _begin()
		var by0 := GameConst.BASEMENT_FLOOR_Y
		var bh := 3.0
		var bw := minf(fp.x - 1.0, 8.0)
		var bd := minf(fp.y - 1.0, 8.0)
		var parts: Array = [
			[Vector3(0, by0 - 0.15, 0), Vector3(bw, 0.3, bd)],
			[Vector3(0, by0 + bh + 0.15, 0), Vector3(bw, 0.3, bd)],
			[Vector3(0, by0 + bh * 0.5, -bd * 0.5), Vector3(bw, bh, 0.3)],
			[Vector3(0, by0 + bh * 0.5, bd * 0.5), Vector3(bw, bh, 0.3)],
			[Vector3(-bw * 0.5, by0 + bh * 0.5, 0), Vector3(0.3, bh, bd)],
			[Vector3(bw * 0.5, by0 + bh * 0.5, 0), Vector3(0.3, bh, bd)],
		]
		for p in parts:
			add_box(bst, Transform3D(Basis(), p[0]), p[1])
			out["basement_colliders"].append(_box_collider(p[0], p[1]))
		out["basement"] = _commit(bst, get_material(&"concrete"))
		out["basement_hatch"] = Transform3D(Basis(), Vector3(0, by0 + 0.1, 0))
	# ---- door / rooms ----
	out["door_transform"] = Transform3D(Basis(), Vector3(0, base_y, hz))
	var rooms := 2 if fp.x < 12.0 else 3
	var room_names: Array[StringName] = [&"living", &"kitchen", &"bedroom"]
	if String(spec.get("style", "house")) in ["office_tower", "apartment"]:
		room_names = [&"office", &"office", &"living"]
	elif String(spec.get("style", "")) in ["shop", "gas_station"]:
		room_names = [&"shop", &"storage", &"shop"]
	for r in rooms:
		var rw := (fp.x - t * 2.0) / rooms
		var cx := -hx + t + rw * (r + 0.5)
		out["interior_slots"].append({"transform": Transform3D(Basis(), Vector3(cx, base_y, 0)), "room": room_names[r % room_names.size()], "size": Vector2(rw - 0.4, fp.y - t * 2.0 - 0.4)})
	out["aabb"] = AABB(Vector3(-hx, GameConst.BASEMENT_FLOOR_Y if has_basement else 0.0, -hz), Vector3(fp.x, base_y + h + 0.5 - (GameConst.BASEMENT_FLOOR_Y if has_basement else 0.0), fp.y))
	return out


func _wall_material(construction: int, spec: Dictionary) -> Material:
	match construction:
		GameConst.Construction.BRICK:
			return get_material(&"brick_red")
		GameConst.Construction.STEEL_CONCRETE:
			return get_material(&"concrete")
		GameConst.Construction.METAL_SHED:
			return get_material(&"roof_metal")
	var m := get_material(&"siding_white").duplicate() as StandardMaterial3D
	m.albedo_color = spec.get("color", m.albedo_color)
	return m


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
func build_vehicle(type: StringName, color: Color) -> Dictionary:
	var dim: Vector3 = VEHICLE_DIMENSIONS.get(type, VEHICLE_DIMENSIONS[&"sedan"])
	var wheel_r := 0.36 if type != &"bus" else 0.55
	var ground_to_origin := 0.55
	var paint := get_material(&"car_paint").duplicate() as StandardMaterial3D
	paint.albedo_color = color
	paint.roughness = 0.35
	paint.metallic = 0.5
	var st := _begin()
	var lower_h := dim.y * 0.45
	add_box(st, Transform3D(Basis(), Vector3(0, -ground_to_origin + wheel_r * 0.6 + lower_h * 0.5, 0)), Vector3(dim.x, lower_h, dim.z))
	var cabin_len := dim.z * (0.5 if type != &"bus" and type != &"van" else 0.92)
	var cabin_h := dim.y - lower_h - wheel_r * 0.6
	var cabin_y := -ground_to_origin + wheel_r * 0.6 + lower_h + cabin_h * 0.5
	add_box(st, Transform3D(Basis(), Vector3(0, cabin_y, -dim.z * 0.05)), Vector3(dim.x * 0.9, cabin_h, cabin_len))
	var body := _commit(st, paint)
	var gst := _begin()
	add_box(gst, Transform3D(Basis(), Vector3(0, cabin_y + 0.05, -dim.z * 0.05)), Vector3(dim.x * 0.92, cabin_h * 0.7, cabin_len * 1.02))
	var glass := _commit(gst, get_material(&"glass"))
	var wst := SurfaceTool.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = wheel_r
	cyl.bottom_radius = wheel_r
	cyl.height = 0.25
	cyl.radial_segments = 16
	wst.append_from(cyl, 0, Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3.ZERO))
	var wheel := wst.commit()
	wheel.surface_set_material(0, get_material(&"rubber"))
	var ist := _begin()
	add_box(ist, Transform3D(Basis(), Vector3(-dim.x * 0.22, cabin_y - cabin_h * 0.3, 0)), Vector3(0.5, 0.5, 0.5))
	add_box(ist, Transform3D(Basis(), Vector3(dim.x * 0.22, cabin_y - cabin_h * 0.3, 0)), Vector3(0.5, 0.5, 0.5))
	var interior := _commit(ist, get_material(&"fabric"))
	var wpst := _begin()
	add_box(wpst, Transform3D(Basis(), Vector3(0.0, 0.0, 0.0) + Vector3(0.25, 0, 0)), Vector3(0.5, 0.02, 0.02))
	var wiper := _commit(wpst, get_material(&"rubber"))
	var wy := -ground_to_origin + wheel_r
	var wx := dim.x * 0.5 - 0.15
	var wz := dim.z * 0.5 - wheel_r - 0.35
	var coll := BoxShape3D.new()
	coll.size = Vector3(dim.x, dim.y - wheel_r * 0.6, dim.z)
	return {
		"body": body, "glass": glass, "wheel": wheel, "interior": interior, "wiper": wiper,
		"wheel_positions": [Vector3(wx, wy, wz), Vector3(-wx, wy, wz), Vector3(wx, wy, -wz), Vector3(-wx, wy, -wz)],
		"wheel_radius": wheel_r,
		"headlight_positions": [Vector3(dim.x * 0.35, 0.0, dim.z * 0.5), Vector3(-dim.x * 0.35, 0.0, dim.z * 0.5)],
		"taillight_positions": [Vector3(dim.x * 0.35, 0.05, -dim.z * 0.5), Vector3(-dim.x * 0.35, 0.05, -dim.z * 0.5)],
		"wiper_pivots": [Vector3(0.1, cabin_y - cabin_h * 0.35, cabin_len * 0.5 - dim.z * 0.05), Vector3(-0.6, cabin_y - cabin_h * 0.35, cabin_len * 0.5 - dim.z * 0.05)],
		"driver_head": Vector3(dim.x * 0.22, cabin_y + 0.15, 0.0),
		"exit_left": Vector3(dim.x * 0.5 + 0.9, -ground_to_origin + 0.1, 0.0),
		"collision": coll,
		"collision_transform": Transform3D(Basis(), Vector3(0, -ground_to_origin + wheel_r * 0.6 + coll.size.y * 0.5, 0)),
		"mass": VEHICLE_MASS.get(type, 1400.0),
		"dimensions": dim,
	}


# =====================================================================================
# Humanoids
# =====================================================================================
## Returns {parts: {head, torso, pelvis, upper_arm, lower_arm, upper_leg, lower_leg, hand, foot}: Mesh,
##   joints: {neck, shoulder_l, shoulder_r, elbow, hip_l, hip_r, knee} (local offsets), height: float,
##   materials: {skin, shirt, pants}}. Feet at origin, facing −Z. Limb meshes hang down from their joint (pivot at top).
func build_humanoid(seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var skin := get_material(&"skin").duplicate() as StandardMaterial3D
	skin.albedo_color = Color.from_hsv(0.07, rng.randf_range(0.3, 0.6), rng.randf_range(0.35, 0.9))
	var shirt := get_material(&"cloth").duplicate() as StandardMaterial3D
	shirt.albedo_color = Color.from_hsv(rng.randf(), rng.randf_range(0.3, 0.8), rng.randf_range(0.3, 0.9))
	var pants := get_material(&"cloth").duplicate() as StandardMaterial3D
	pants.albedo_color = Color.from_hsv(rng.randf_range(0.55, 0.7), rng.randf_range(0.2, 0.6), rng.randf_range(0.15, 0.5))
	var height := rng.randf_range(1.6, 1.9)
	var s := height / 1.75
	var parts := {
		"head": _box_mesh(Vector3(0.2, 0.24, 0.22) * s, Vector3(0, 0.12 * s, 0), skin),
		"torso": _box_mesh(Vector3(0.38, 0.55, 0.22) * s, Vector3(0, 0.275 * s, 0), shirt),
		"pelvis": _box_mesh(Vector3(0.34, 0.18, 0.2) * s, Vector3(0, 0.09 * s, 0), pants),
		"upper_arm": _box_mesh(Vector3(0.1, 0.3, 0.1) * s, Vector3(0, -0.15 * s, 0), shirt),
		"lower_arm": _box_mesh(Vector3(0.08, 0.28, 0.08) * s, Vector3(0, -0.14 * s, 0), skin),
		"upper_leg": _box_mesh(Vector3(0.14, 0.42, 0.14) * s, Vector3(0, -0.21 * s, 0), pants),
		"lower_leg": _box_mesh(Vector3(0.11, 0.42, 0.11) * s, Vector3(0, -0.21 * s, 0), pants),
		"hand": _box_mesh(Vector3(0.07, 0.09, 0.04) * s, Vector3(0, -0.045 * s, 0), skin),
		"foot": _box_mesh(Vector3(0.1, 0.07, 0.24) * s, Vector3(0, -0.035 * s, -0.05 * s), get_material(&"rubber")),
	}
	return {
		"parts": parts,
		"joints": {
			"pelvis": Vector3(0, 0.92, 0) * s, "neck": Vector3(0, 1.47, 0) * s,
			"shoulder_l": Vector3(-0.24, 1.42, 0) * s, "shoulder_r": Vector3(0.24, 1.42, 0) * s,
			"hip_l": Vector3(-0.1, 0.9, 0) * s, "hip_r": Vector3(0.1, 0.9, 0) * s,
			"elbow": Vector3(0, -0.3, 0) * s, "knee": Vector3(0, -0.42, 0) * s,
			"wrist": Vector3(0, -0.28, 0) * s, "ankle": Vector3(0, -0.42, 0) * s,
		},
		"height": height,
		"materials": {"skin": skin, "shirt": shirt, "pants": pants},
	}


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

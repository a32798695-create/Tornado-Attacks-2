class_name PropMeshes
extends RefCounted
## Prop dispatcher (Agent 3): PropCatalog id → generator (Street/Nature/Interior/Debris props),
## colour/shape variant counts, LOD builds and cheap collision shapes. Pure functions of
## (id, variant, lod) + a read-only material dictionary → safe on worker threads.
## LOD: 0 full detail, 1 simplified (half segments, no small parts), 2 very low (one surface
## `vc_lod`, except trees/bushes which keep their wind materials).

const VARIANTS := {
	&"trash_can": 3, &"dumpster": 3, &"bench": 2, &"traffic_light": 3, &"road_sign": 4, &"fire_hydrant": 2, &"mailbox": 2,
	&"newspaper_box": 3, &"billboard": 4, &"cardboard_box": 2, &"fence_segment": 2, &"flower_bed": 2, &"bicycle": 3,
	&"road_barrier": 2, &"power_pole": 2, &"vending_machine": 3, &"gas_pump": 3, &"pallet": 2, &"barrel": 4, &"lawn_chair": 3,
	&"hay_bale": 2, &"silo": 2, &"water_tank": 3, &"tractor": 3,
	&"tree_deciduous": 3, &"tree_pine": 3, &"bush": 3, &"branch": 2, &"leaf_pile": 2, &"rock": 3,
	&"sofa": 3, &"armchair": 3, &"table": 2, &"chair": 3, &"tv": 3, &"lamp": 3, &"painting": 4, &"fridge": 2, &"kitchen_counter": 3,
	&"stove": 2, &"bookshelf": 2, &"books": 3, &"rug": 3, &"bed": 3, &"wardrobe": 2, &"door": 3, &"plant_pot": 3, &"desk": 2,
	&"office_chair": 3, &"computer": 3, &"kitchenware": 3,
	&"plank": 3, &"beam": 2, &"brick_chunk": 3, &"concrete_chunk": 3, &"metal_sheet": 3, &"roof_panel": 2, &"wall_panel": 3,
	&"tree_trunk": 2, &"car_wreck": 3, &"rubble_pile": 2,
}
const KEEP_SURFACES := [&"tree_deciduous", &"tree_pine", &"bush"]
## Vertical cylinders: id → [radius, height] (centred on the pivot axis).
const CYLINDERS := {
	&"trash_can": [0.29, 1.0], &"fire_hydrant": [0.17, 0.8], &"barrel": [0.3, 0.9], &"traffic_cone": [0.17, 0.7],
	&"street_lamp": [0.12, 7.0], &"traffic_light": [0.14, 6.0], &"power_pole": [0.15, 10.0], &"siren_pole": [0.22, 12.0],
	&"parking_meter": [0.09, 1.4], &"silo": [2.5, 14.0], &"water_tank": [1.25, 3.0], &"tree_deciduous": [0.3, 5.0],
	&"tree_pine": [0.25, 5.0], &"lamp": [0.18, 1.6], &"plant_pot": [0.2, 0.9], &"hay_bale": [0.8, 1.2],
}
## Cylinders lying along Z: id → [radius, length, centre height].
const CYLINDERS_Z := {&"tire": [0.35, 0.25, 0.35], &"tree_trunk": [0.3, 7.0, 0.3], &"branch": [0.12, 2.0, 0.12]}


static func variant_count(id: StringName) -> int:
	return int(VARIANTS.get(id, 1))


static func _kit_for(id: StringName) -> PropKit:
	match PropCatalog.get_info(id).get("cat", &""):
		PropCatalog.CAT_NATURE:
			return NatureProps.new()
		PropCatalog.CAT_INTERIOR:
			return InteriorProps.new()
		PropCatalog.CAT_DEBRIS:
			return DebrisProps.new()
	return StreetProps.new()


## Builds the mesh of `id` (variant wraps around the variant count, lod 0..2).
static func build(id: StringName, variant: int, lod: int, mats: Dictionary) -> ArrayMesh:
	var count := variant_count(id)
	var v := posmod(variant, count)
	var kit := _kit_for(id)
	var indoor: bool = PropCatalog.get_info(id).get("cat", &"") == PropCatalog.CAT_INTERIOR
	kit.setup(v, lod, hash(String(id)) + v * 7919, indoor)
	var made := false
	if kit is StreetProps:
		made = (kit as StreetProps).make(id)
	elif kit is NatureProps:
		made = (kit as NatureProps).make(id)
	elif kit is InteriorProps:
		made = (kit as InteriorProps).make(id)
	elif kit is DebrisProps:
		made = (kit as DebrisProps).make(id)
	if not made or kit.b.is_empty():
		var size := PropCatalog.get_size(id).max(Vector3(0.05, 0.05, 0.05))
		kit.c(&"vc_paint", Color(0.6, 0.6, 0.6))
		kit.soft_box(Vector3(0.0, size.y * 0.5, 0.0), size, minf(size.x, size.z) * 0.08)
	if lod >= 2 and not KEEP_SURFACES.has(id):
		kit.b.merge_all_into(&"vc_lod")
	return kit.result(mats)


## Distances (m) where LOD 1 and LOD 2 start and where the prop can be culled, by prop size.
static func lod_distances(id: StringName) -> Vector3:
	var s := PropCatalog.get_size(id)
	var m := maxf(s.x, maxf(s.y, s.z))
	if m < 1.2:
		return Vector3(22.0, 55.0, 110.0)
	if m < 4.0:
		return Vector3(40.0, 110.0, 260.0)
	return Vector3(70.0, 200.0, 900.0)


## Single cheap shape (box / upright cylinder / lying cylinder).
static func make_shape(id: StringName) -> Shape3D:
	if CYLINDERS.has(id):
		var c := CylinderShape3D.new()
		c.radius = float(CYLINDERS[id][0])
		c.height = float(CYLINDERS[id][1])
		return c
	if CYLINDERS_Z.has(id):
		var cz := CylinderShape3D.new()
		cz.radius = float(CYLINDERS_Z[id][0])
		cz.height = float(CYLINDERS_Z[id][1])
		return cz
	var box := BoxShape3D.new()
	box.size = PropCatalog.get_size(id).max(Vector3(0.05, 0.05, 0.05))
	return box


## Local transform of `make_shape(id)` relative to the prop pivot (bottom centre).
static func shape_transform(id: StringName) -> Transform3D:
	if CYLINDERS.has(id):
		return Transform3D(Basis(), Vector3(0.0, float(CYLINDERS[id][1]) * 0.5, 0.0))
	if CYLINDERS_Z.has(id):
		return Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.0, float(CYLINDERS_Z[id][2]), 0.0))
	return Transform3D(Basis(), Vector3(0.0, PropCatalog.get_size(id).y * 0.5, 0.0))


## Compound collision [{shape, transform}] for props whose single shape is a poor fit.
static func make_shapes(id: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = [{"shape": make_shape(id), "transform": shape_transform(id)}]
	match id:
		&"traffic_light":
			out.append(_box(Vector3(0.0, 5.6, 1.75), Vector3(0.16, 0.16, 3.5)))
		&"street_lamp":
			out.append(_box(Vector3(0.0, 6.85, 0.7), Vector3(0.14, 0.14, 1.4)))
		&"power_pole":
			out.append(_box(Vector3(0.0, 9.2, 0.0), Vector3(2.2, 0.14, 0.14)))
		&"billboard":
			out = [_box(Vector3(0.0, 8.05, 0.15), Vector3(8.0, 4.3, 0.6)), _box(Vector3(-2.0, 3.0, 0.0), Vector3(0.4, 6.0, 0.4)), _box(Vector3(2.0, 3.0, 0.0), Vector3(0.4, 6.0, 0.4))]
		&"bus_stop":
			out = [_box(Vector3(0.0, 2.5, 0.0), Vector3(4.0, 0.2, 1.6)), _box(Vector3(0.0, 1.25, -0.72), Vector3(4.0, 2.4, 0.1)), _box(Vector3(-0.3, 0.45, -0.5), Vector3(2.4, 0.1, 0.4)), _box(Vector3(1.95, 1.3, -0.05), Vector3(0.14, 2.0, 1.2))]
	return out


static func _box(center: Vector3, size: Vector3) -> Dictionary:
	var b := BoxShape3D.new()
	b.size = size
	return {"shape": b, "transform": Transform3D(Basis(), center)}

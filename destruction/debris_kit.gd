extends RefCounted
## Shared debris tables and budget-aware spawning helpers (OWNER: Agent 4).
## Static only; preloaded by the destruction helpers.

const ROOF_IDS := {
	GameConst.Construction.WOOD_FRAME: [&"roof_panel", &"plank", &"roof_panel", &"plank", &"beam"],
	GameConst.Construction.BRICK: [&"roof_panel", &"plank", &"roof_panel", &"brick_chunk"],
	GameConst.Construction.STEEL_CONCRETE: [&"metal_sheet", &"concrete_chunk", &"metal_sheet"],
	GameConst.Construction.METAL_SHED: [&"metal_sheet", &"metal_sheet", &"steel_beam"],
}
const WALL_IDS := {
	GameConst.Construction.WOOD_FRAME: [&"wall_panel", &"plank", &"beam", &"wall_panel", &"plank"],
	GameConst.Construction.BRICK: [&"brick_chunk", &"brick_chunk", &"beam", &"plank", &"brick_chunk"],
	GameConst.Construction.STEEL_CONCRETE: [&"concrete_chunk", &"steel_beam", &"concrete_chunk", &"metal_sheet"],
	GameConst.Construction.METAL_SHED: [&"metal_sheet", &"steel_beam", &"metal_sheet"],
}
const RUBBLE_IDS := {
	GameConst.Construction.WOOD_FRAME: [&"plank", &"beam", &"wall_panel", &"roof_panel"],
	GameConst.Construction.BRICK: [&"brick_chunk", &"brick_chunk", &"beam", &"plank"],
	GameConst.Construction.STEEL_CONCRETE: [&"concrete_chunk", &"steel_beam", &"concrete_chunk"],
	GameConst.Construction.METAL_SHED: [&"metal_sheet", &"steel_beam"],
}
## Distance LOD for body counts: full near the focus, a token amount far away.
const LOD_NEAR := 220.0
const LOD_FAR := 450.0


static func roof_ids(construction: int) -> Array:
	return ROOF_IDS.get(construction, ROOF_IDS[GameConst.Construction.WOOD_FRAME])


static func wall_ids(construction: int) -> Array:
	return WALL_IDS.get(construction, WALL_IDS[GameConst.Construction.WOOD_FRAME])


static func rubble_ids(construction: int) -> Array:
	return RUBBLE_IDS.get(construction, RUBBLE_IDS[GameConst.Construction.WOOD_FRAME])


## How many bodies an effect that wants `desired` may spawn, given the free budget and the
## distance to the focus. When the budget is low we spawn few bodies and rely on the particle
## events (window_shattered, building_damaged, debris_impact) for the spectacle.
static func allowance(desired: int, dist_to_focus: float) -> int:
	var lod := 1.0
	if dist_to_focus > LOD_FAR:
		lod = 0.15
	elif dist_to_focus > LOD_NEAR:
		lod = 0.5
	var n := int(ceil(float(desired) * lod))
	var cap := int(float(Pools.get_free_slots()) * 0.5) + 2
	return clampi(n, 0, cap)


static func random_basis(rng: RandomNumberGenerator) -> Basis:
	return Basis.from_euler(Vector3(rng.randf_range(-PI, PI), rng.randf_range(-PI, PI), rng.randf_range(-PI, PI)))


## Spawns `count` debris bodies picked from `ids` inside the XZ extent of `region` between
## heights y_min..y_max, launched with a share of `wind` plus an upward kick. Returns spawned count.
static func spawn_burst(ids: Array, count: int, region: AABB, y_min: float, y_max: float, wind: Vector3, up_min: float, up_max: float, rng: RandomNumberGenerator, wind_share: float = 0.45) -> int:
	if ids.is_empty() or count <= 0:
		return 0
	var spawned := 0
	for _k in count:
		var id: StringName = ids[rng.randi() % ids.size()]
		var p := Vector3(rng.randf_range(region.position.x, region.end.x), rng.randf_range(y_min, maxf(y_max, y_min + 0.1)), rng.randf_range(region.position.z, region.end.z))
		var vel := wind * rng.randf_range(wind_share * 0.6, wind_share) + Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(up_min, up_max), rng.randf_range(-3.0, 3.0))
		var ang := Vector3(rng.randf_range(-4.0, 4.0), rng.randf_range(-4.0, 4.0), rng.randf_range(-4.0, 4.0))
		var b := Pools.spawn_debris(id, Transform3D(random_basis(rng), p), vel, ang)
		if b == null:
			break
		spawned += 1
	return spawned


## Static wreckage on the ground (no physics): `count` pieces around `center` within `spread` m.
static func scatter_remnants(ids: Array, count: int, center: Vector3, spread: Vector2, rng: RandomNumberGenerator) -> void:
	if ids.is_empty():
		return
	for _k in count:
		var id: StringName = ids[rng.randi() % ids.size()]
		var p := Vector3(center.x + rng.randf_range(-spread.x, spread.x), GameConst.GROUND_Y, center.z + rng.randf_range(-spread.y, spread.y))
		var tilt := Basis(Vector3.RIGHT, rng.randf_range(-0.25, 0.25))
		Pools.add_remnant(id, Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * tilt, p))


static func flat_dir(v: Vector3, fallback: Vector3 = Vector3.RIGHT) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	if f.length_squared() < 0.0001:
		return fallback
	return f.normalized()

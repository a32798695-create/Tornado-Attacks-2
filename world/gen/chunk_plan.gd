class_name ChunkPlan
extends RefCounted
## Result of planning one chunk on a worker thread: ready-made meshes + plain placement data.
## Consumed on the main thread by WorldChunk (time-sliced node creation). Chunk-local coordinates.

var coord := Vector2i.ZERO
var district := 0
var origin := Vector3.ZERO
var ground_mesh: ArrayMesh = null
var markings_mesh: ArrayMesh = null
## Surface indices of `ground_mesh` that use the dry asphalt material (swapped to asphalt_wet in rain).
var asphalt_surfaces := PackedInt32Array()
## Static colliders: {"box": Vector3 size, "xform": Transform3D} or {"hull": PackedVector3Array}.
var colliders: Array[Dictionary] = []
## Building lots (BuildingPlanner dicts) + "parts" (Assets.build_building result) + "interior".
var buildings: Array[Dictionary] = []
## Dormant props (PropField input).
var prop_ids: Array[StringName] = []
var prop_variants := PackedInt32Array()
var prop_xforms: Array[Transform3D] = []
var prop_ranks := PackedFloat32Array()
## Parked vehicles: {type: StringName, color: Color, xform: Transform3D (ground level), slot: int}.
var vehicles: Array[Dictionary] = []
## Power line spans: {a: int (prop index), b: int (prop index or -1 = pole in the next chunk),
##   p0: Vector3, p1: Vector3 (pole bases, chunk-local), yaw: float}.
var power_spans: Array[Dictionary] = []
var plan_usec := 0
var assets_usec := 0


func get_prop_count() -> int:
	return prop_ids.size()

class_name PhysicsLOD
extends Node
## Performance-driven physics LOD (Agent 8), layered on top of Pools' own distance freezing.
## While `pressure` > 0 (set by PerfMonitor: the frame rate stays under target and the CPU, not the
## GPU, is the bottleneck) or the debris pool is nearly full, resting pooled bodies far from the
## focus and outside every tornado's reach are retired into Pools' static remnant MultiMeshes:
## they look identical but no longer cost any physics. Uses only the public Pools API.

const TICK := 0.5
const RETIRE_DISTANCE := [90.0, 140.0, 200.0, 260.0]   # per GameConst.QualityPreset
const TORNADO_MARGIN := 80.0
const MAX_PER_TICK := 12
const MAX_HEIGHT := 6.0          # only bodies lying on/near the ground become remnants
const CROWD_START := 0.85        # pool fill ratio where crowding pressure starts

## 0..1 — how hard to cut (PerfMonitor raises it while CPU-bound, it decays when the FPS recovers).
var pressure := 0.0
var retired_total := 0
var _t := 0.0


func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0:
		return
	_t = TICK
	if get_tree().paused:
		return
	var budget := maxi(Pools.get_budget(), 1)
	var crowd := clampf((float(Pools.get_active_count()) / float(budget) - CROWD_START) / (1.0 - CROWD_START), 0.0, 1.0)
	var p := maxf(pressure, crowd)
	if p < 0.05:
		return
	var base := float(RETIRE_DISTANCE[clampi(Settings.preset, 0, RETIRE_DISTANCE.size() - 1)])
	retired_total += retire_far_bodies(_focus(), base * lerpf(1.0, 0.6, p), maxi(ceili(MAX_PER_TICK * p), 1))


## Current retire distance for the preset and pressure (debug overlay).
func get_retire_distance() -> float:
	var base := float(RETIRE_DISTANCE[clampi(Settings.preset, 0, RETIRE_DISTANCE.size() - 1)])
	return base * lerpf(1.0, 0.6, clampf(pressure, 0.0, 1.0))


## Retires up to `max_count` resting (frozen or sleeping) pooled bodies that lie farther than
## `min_distance` from `origin` and outside every tornado's influence radius (+margin), farthest
## first, replacing each with a static remnant instance. Returns how many bodies were retired.
static func retire_far_bodies(origin: Vector3, min_distance: float, max_count: int) -> int:
	if max_count <= 0:
		return 0
	var hot: Array[Vector4] = []
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		for t: Node in tree.get_nodes_in_group(GameConst.GROUP_TORNADO):
			var t3 := t as Node3D
			if t3 == null:
				continue
			var r := float(t3.call(&"get_influence_radius")) if t3.has_method(&"get_influence_radius") else 300.0
			r += TORNADO_MARGIN
			hot.append(Vector4(t3.global_position.x, 0.0, t3.global_position.z, r * r))
	var min2 := min_distance * min_distance
	var cands: Array[RigidBody3D] = []
	var keys: Array[Vector2] = []
	for b: RigidBody3D in Pools.get_active_bodies():
		if not is_instance_valid(b) or not (b.freeze or b.sleeping):
			continue
		var p := b.global_position
		if p.y - GameConst.GROUND_Y > MAX_HEIGHT:
			continue
		var d2 := p.distance_squared_to(origin)
		if d2 < min2:
			continue
		var near := false
		for h in hot:
			var dx := p.x - h.x
			var dz := p.z - h.z
			if dx * dx + dz * dz < h.w:
				near = true
				break
		if near:
			continue
		keys.append(Vector2(d2, cands.size()))
		cands.append(b)
	if cands.is_empty():
		return 0
	keys.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x > b.x)
	var n := mini(max_count, cands.size())
	for k in n:
		var b := cands[int(keys[k].y)]
		var id := StringName(str(b.get_meta(&"prop_id", "")))
		if id != &"":
			Pools.add_remnant(id, b.global_transform, _body_scale(b))
		Pools.release(b)
	return n


static func _body_scale(b: RigidBody3D) -> Vector3:
	var info: Variant = b.get_meta(&"_pool_info", null)
	if info is Object:
		var v: Variant = (info as Object).get(&"scale")
		if v is Vector3:
			return v
	return Vector3.ONE


func _focus() -> Vector3:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	var cam := get_viewport().get_camera_3d()
	return cam.global_position if cam != null else Vector3.ZERO

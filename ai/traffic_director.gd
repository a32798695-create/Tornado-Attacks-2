class_name TrafficDirector
extends Node3D
## Keeps AI traffic flowing around GameState.focus_node (Agent 7): spawns Agent 6 vehicles
## (runtime load of res://vehicles/vehicle.tscn, duck-typed) on LaneGraph lanes 70–260 m away,
## each with an AIDriver; despawns far, out-of-view cars that are still driven normally
## (abandoned / wrecked cars stay in the world). Count = Settings `traffic_count`.
## Group `traffic_director`.

signal car_spawned(vehicle: Node3D)

const MAINTENANCE_INTERVAL := 0.5
const FALL_LIMIT_Y := -25.0
const INITIAL_SPAWNS_PER_TICK := 3
const INITIAL_MAX_TICKS := 20
const LOCAL_INTERVAL := 2.0
const VIEW_SPAWN_COOLDOWN := 5.0
## Out-of-view cars at least this far away may be recycled to feed traffic into the view.
const VIEW_RECYCLE_MIN_DIST := 80.0
const SPAWN_CLEAR_MASK := GameConst.LAYER_BUILDING | GameConst.LAYER_PROP | GameConst.LAYER_VEHICLE | GameConst.LAYER_PLAYER | GameConst.LAYER_NPC | GameConst.LAYER_DEBRIS
const TYPES: Array[StringName] = [&"sedan", &"hatchback", &"suv", &"pickup", &"van", &"bus", &"police"]
const TYPE_WEIGHTS: Array[float] = [34.0, 20.0, 20.0, 10.0, 8.0, 3.0, 3.0]
const PAINT: Array[Color] = [
	Color(0.62, 0.08, 0.07), Color(0.1, 0.16, 0.38), Color(0.85, 0.85, 0.82), Color(0.06, 0.06, 0.07),
	Color(0.45, 0.47, 0.5), Color(0.13, 0.3, 0.18), Color(0.75, 0.55, 0.12), Color(0.3, 0.12, 0.3),
	Color(0.55, 0.62, 0.7), Color(0.85, 0.75, 0.2),
]

@export var vehicle_scene_path: String = "res://vehicles/vehicle.tscn"
## ≥ 0 overrides Settings.q(&"traffic_count").
@export var count_override: int = -1
@export var spawn_radius_min: float = 70.0
## Ring of the first fill at session start (in view allowed).
@export var initial_radius_min: float = 20.0
@export var initial_radius_max: float = 150.0
## Cars wanted on the roads around the focus: when fewer drive within `local_radius`, one is
## spawned 70–120 m up the nearest road (out of view), heading toward the focus.
@export var local_min: int = 4
@export var local_radius: float = 100.0
## Calm / warning phases: when fewer AI cars than this are inside the camera view (within
## `view_radius`, i.e. on the streets the player actually sees), one is spawned 45–95 m up the
## road in front of the camera, out of view, so traffic keeps crossing the picture.
@export var view_min: int = 2
@export var view_radius: float = 70.0
@export var spawn_radius_max: float = 260.0
@export var despawn_radius: float = 320.0
@export var avoid_view: bool = true
@export var min_spacing: float = 14.0
## Optional factory `func(type: StringName, color: Color) -> Node3D` replacing the scene.
var vehicle_factory: Callable = Callable()

var target_count: int = 0
var spawned_total: int = 0
var despawned_total: int = 0

var _scene: PackedScene = null
var _scene_checked: bool = false
var _cars: Array[Node3D] = []
var _rng := RandomNumberGenerator.new()
var _maint: float = 0.0
var _initial_done: bool = false
var _initial_ticks: int = 0
var _local_timer: float = 2.0
var _view_cd: float = 0.0


func _ready() -> void:
	add_to_group(&"traffic_director")
	_rng.randomize()
	target_count = _read_count()
	Events.quality_changed.connect(_on_quality_changed)


# =====================================================================================
# Public API
# =====================================================================================
## Spawns a driven car at `pos` (a point on the road surface) heading along `dir`. Null on failure.
func spawn_car(pos: Vector3, dir: Vector3, speed: float = 0.0, type: StringName = &"", color: Color = Color(0, 0, 0, 0)) -> Node3D:
	var t := type if type != &"" else _random_type()
	var c := color if color.a > 0.0 else PAINT[_rng.randi() % PAINT.size()]
	var car := _make_vehicle(t, c)
	if car == null:
		return null
	var d := Vector3(dir.x, 0.0, dir.z).normalized()
	if d == Vector3.ZERO:
		d = Vector3.BACK
	var xf := Transform3D(Basis.looking_at(-d, Vector3.UP), Vector3(pos.x, pos.y + 0.55, pos.z))
	if not _spot_clear(xf):
		car.free()
		return null
	car.transform = global_transform.affine_inverse() * xf
	add_child(car)
	car.reset_physics_interpolation()
	var drv := AIDriver.new()
	car.add_child(drv)
	if not drv.setup_traffic(car, _rng.randi_range(1, 1 << 24), speed):
		car.queue_free()
		return null
	drv.abandoned.connect(_on_abandoned)
	_cars.append(car)
	spawned_total += 1
	car_spawned.emit(car)
	return car


## Cars currently driven by this director's AIDrivers.
func get_cars() -> Array[Node3D]:
	return _cars


## {cars, target, panicking, spawned, despawned, abandoned, ai_avg_us, ai_max_us}
func get_stats() -> Dictionary:
	var panicking := 0
	for c in _cars:
		var drv := _driver_of(c)
		if drv != null and drv.is_panicking():
			panicking += 1
	return {
		"cars": _cars.size(), "target": target_count, "panicking": panicking,
		"spawned": spawned_total, "despawned": despawned_total, "abandoned": AIDriver.abandoned_total,
		"uturns": AIDriver.uturns_total, "overtakes": AIDriver.overtakes_total,
		"ai_avg_us": float(AIDriver.perf_usec_total) / float(maxi(AIDriver.perf_ticks, 1)),
		"ai_max_us": AIDriver.perf_max_usec,
	}


# =====================================================================================
# Maintenance
# =====================================================================================
func _physics_process(delta: float) -> void:
	_maint -= delta
	if _maint > 0.0:
		return
	_maint = MAINTENANCE_INTERVAL
	_maintain()


func _maintain() -> void:
	var focus := _focus_pos()
	var cam := _camera()
	for i in range(_cars.size() - 1, -1, -1):
		var car := _cars[i]
		if not is_instance_valid(car) or car.is_queued_for_deletion():
			_cars.remove_at(i)
			continue
		var drv := _driver_of(car)
		if drv == null or drv.is_abandoned():
			_cars.remove_at(i)
			continue
		var p := car.global_position
		var d := Vector2(p.x - focus.x, p.z - focus.z).length()
		var far := d > despawn_radius and not (avoid_view and d < despawn_radius * 1.4 and _in_view(cam, p))
		if far or p.y < FALL_LIMIT_Y:
			_cars.remove_at(i)
			despawned_total += 1
			car.queue_free()
	if _cars.size() >= target_count:
		_initial_done = true
	if not _scene_available() or is_inf(_ground_y(focus)):
		return
	if _initial_done:
		_local_timer -= MAINTENANCE_INTERVAL
		_view_cd -= MAINTENANCE_INTERVAL
		if _local_timer <= 0.0:
			_local_timer = LOCAL_INTERVAL
			var want_view := cam != null and _view_cd <= 0.0 \
					and Disaster.phase <= GameConst.DisasterPhase.TORNADO_FORMING \
					and _count_in_view(cam, focus) < view_min
			if want_view or _count_near(focus, local_radius) < local_min:
				# at the budget, a far car nobody sees is recycled — only once the new one exists
				var spare: Node3D = null
				if _cars.size() >= target_count:
					spare = _farthest_unseen(focus, cam, VIEW_RECYCLE_MIN_DIST if want_view else local_radius * 1.5)
				if (spare != null or _cars.size() < target_count) and _spawn_upstream(focus, cam, want_view):
					if want_view:
						_view_cd = VIEW_SPAWN_COOLDOWN
					if spare != null:
						_cars.erase(spare)
						despawned_total += 1
						spare.queue_free()
	if _cars.size() >= target_count:
		return
	if not _initial_done:
		var made := 0
		for k in INITIAL_SPAWNS_PER_TICK * 2:
			if made >= INITIAL_SPAWNS_PER_TICK or _cars.size() >= target_count:
				break
			if _try_spawn(focus, cam, initial_radius_min, initial_radius_max, false):
				made += 1
		_initial_ticks += 1
		if _initial_ticks >= INITIAL_MAX_TICKS:
			_initial_done = true
		return
	_try_spawn(focus, cam, spawn_radius_min, spawn_radius_max, avoid_view)


func _try_spawn(focus: Vector3, cam: Camera3D, rmin: float, rmax: float, check_view: bool) -> bool:
	for attempt in 4:
		var r := LaneGraph.random_spot(_rng, focus, rmin, rmax)
		if not r.get("ok", false):
			continue
		var pos: Vector3 = r["pos"]
		var gy := _ground_y(pos)
		if is_inf(gy):
			continue
		pos.y = gy
		if check_view and _in_view(cam, pos + Vector3.UP):
			continue
		if not _spacing_ok(pos):
			continue
		var a: Vector2i = r["a"]
		var b: Vector2i = r["b"]
		var speed := LaneGraph.speed_limit(a, b) * _rng.randf_range(0.5, 0.8)
		if spawn_car(pos, r["dir"], speed) != null:
			return true
	return false


## Road surface height under `pos`, INF when no ground is loaded there (or something covers it).
func _ground_y(pos: Vector3) -> float:
	var top := Vector3(pos.x, GameConst.GROUND_Y + 4.0, pos.z)
	var q := PhysicsRayQueryParameters3D.create(top, Vector3(pos.x, GameConst.GROUND_Y - 8.0, pos.z), GameConst.MASK_STATIC)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return INF
	var y: float = (hit["position"] as Vector3).y
	return y if y < GameConst.GROUND_Y + 1.0 else INF


func _count_near(focus: Vector3, radius: float) -> int:
	var n := 0
	for c in _cars:
		if is_instance_valid(c) and c.global_position.distance_to(focus) < radius:
			n += 1
	return n


func _count_in_view(cam: Camera3D, focus: Vector3) -> int:
	var n := 0
	for c in _cars:
		if is_instance_valid(c) and c.global_position.distance_to(focus) < view_radius and _in_view(cam, c.global_position):
			n += 1
	return n


func _farthest_unseen(focus: Vector3, cam: Camera3D, min_dist: float) -> Node3D:
	var best: Node3D = null
	var best_d := 0.0
	for c in _cars:
		if not is_instance_valid(c):
			continue
		var d := c.global_position.distance_to(focus)
		if d > best_d and d > min_dist and not _in_view(cam, c.global_position):
			best_d = d
			best = c
	return best


## Spawns a car 70–120 m up a road next to the focus (most of the time the road the camera
## looks at; always, and closer, with `toward_view`), driving toward it — it enters the view
## after a few seconds.
func _spawn_upstream(focus: Vector3, cam: Camera3D, toward_view: bool = false) -> bool:
	var anchor := focus
	if cam != null and (toward_view or _rng.randf() < 0.6):
		var f := -cam.global_basis.z
		f.y = 0.0
		if f.length_squared() > 0.01:
			anchor = focus + f.normalized() * (_rng.randf_range(8.0, 30.0) if toward_view else _rng.randf_range(15.0, 45.0))
	var e := LaneGraph.nearest_edge(anchor)
	if not e.get("ok", false):
		return false
	var a: Vector2i = e["a"]
	var b: Vector2i = e["b"]
	if _rng.randf() < 0.5:
		var t := a
		a = b
		b = t
	var dir := LaneGraph.edge_dir(a, b)
	var rp: Vector3 = e["road_point"]
	for attempt in 3:
		var lane := _rng.randi_range(0, LaneGraph.lane_count(LaneGraph.segment_width(a, b)) - 1)
		var back := _rng.randf_range(70.0, 120.0)
		if toward_view:
			# stay on this segment: no junction (where the car could turn away) before the view
			var room := minf((rp - LaneGraph.edge_points(a, b, lane)[0]).dot(dir) - 6.0, 95.0)
			back = _rng.randf_range(maxf(22.0, room - 35.0), room)
			if room < 22.0:
				var t := a
				a = b
				b = t
				dir = -dir
				continue
		var spot := rp - dir * back + LaneGraph.right_of(dir) * LaneGraph.lane_offset(lane)
		var e2 := LaneGraph.nearest_edge(spot, dir)
		if not e2.get("ok", false) or absf(LaneGraph.edge_dir(e2["a"], e2["b"]).dot(dir)) < 0.9:
			continue
		var cp: Vector3 = e2["road_point"]
		if Vector2(cp.x - spot.x, cp.z - spot.z).length() > LaneGraph.lane_offset(lane) + 0.6:
			continue
		var gy := _ground_y(spot)
		if is_inf(gy):
			continue
		if avoid_view and _in_view(cam, spot + Vector3.UP):
			continue
		if not _spacing_ok(spot):
			continue
		var speed := LaneGraph.speed_limit(e2["a"], e2["b"]) * _rng.randf_range(0.6, 0.85)
		if spawn_car(Vector3(spot.x, gy, spot.z), dir, speed) != null:
			return true
	return false


## Nothing solid (cars, props, debris, people, walls) inside a sedan-sized box at `xf`.
func _spot_clear(xf: Transform3D) -> bool:
	var box := BoxShape3D.new()
	box.size = Vector3(2.2, 1.4, 5.2)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.transform = Transform3D(xf.basis, xf.origin + Vector3.UP * 0.35)
	q.collision_mask = SPAWN_CLEAR_MASK
	return get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()


func _spacing_ok(pos: Vector3) -> bool:
	for n in get_tree().get_nodes_in_group(GameConst.GROUP_VEHICLE):
		var v := n as Node3D
		if v != null and v.global_position.distance_squared_to(pos) < min_spacing * min_spacing:
			return false
	return true


func _scene_available() -> bool:
	if vehicle_factory.is_valid():
		return true
	if not _scene_checked:
		_scene_checked = true
		if ResourceLoader.exists(vehicle_scene_path):
			_scene = load(vehicle_scene_path) as PackedScene
		if _scene == null:
			push_warning("TrafficDirector: vehicle scene '%s' not found — no AI traffic." % vehicle_scene_path)
	return _scene != null


func _make_vehicle(type: StringName, color: Color) -> Node3D:
	if vehicle_factory.is_valid():
		var v: Variant = vehicle_factory.call(type, color)
		return v as Node3D
	if not _scene_available():
		return null
	var car := _scene.instantiate() as Node3D
	if car == null:
		return null
	car.set(&"vehicle_type", type)
	car.set(&"paint_color", color)
	car.set(&"parked", false)
	return car


func _random_type() -> StringName:
	var total := 0.0
	for w in TYPE_WEIGHTS:
		total += w
	var r := _rng.randf() * total
	for i in TYPES.size():
		r -= TYPE_WEIGHTS[i]
		if r <= 0.0:
			return TYPES[i]
	return TYPES[0]


func _driver_of(car: Node3D) -> AIDriver:
	if not is_instance_valid(car):
		return null
	for c in car.get_children():
		if c is AIDriver:
			return c as AIDriver
	return null


func _on_abandoned(car: Node3D) -> void:
	_cars.erase(car)


func _on_quality_changed(_preset: int) -> void:
	target_count = _read_count()


func _read_count() -> int:
	if count_override >= 0:
		return count_override
	return int(Settings.q(&"traffic_count"))


func _focus_pos() -> Vector3:
	if is_instance_valid(GameState.focus_node):
		return GameState.focus_node.global_position
	var cam := _camera()
	return cam.global_position if cam != null else global_position


func _camera() -> Camera3D:
	if is_instance_valid(GameState.active_camera):
		return GameState.active_camera
	return get_viewport().get_camera_3d()


func _in_view(cam: Camera3D, pos: Vector3) -> bool:
	return cam != null and cam.is_position_in_frustum(pos)

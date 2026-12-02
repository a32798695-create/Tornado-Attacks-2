class_name TrafficDirector
extends Node3D
## Keeps AI traffic flowing around GameState.focus_node (Agent 7): spawns Agent 6 vehicles
## (runtime load of res://vehicles/vehicle.tscn, duck-typed) on LaneGraph lanes 70–260 m away,
## each with an AIDriver; despawns far, out-of-view cars that are still driven normally
## (abandoned / wrecked cars stay in the world). Count = Settings `traffic_count`.
## Group `traffic_director`.

signal car_spawned(vehicle: Node3D)

const MAINTENANCE_INTERVAL := 0.5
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


func _ready() -> void:
	add_to_group(&"traffic_director")
	_rng.randomize()
	target_count = _read_count()
	Events.quality_changed.connect(_on_quality_changed)


# =====================================================================================
# Public API
# =====================================================================================
## Spawns a driven car on the lane spot nearest to `pos` heading along `dir`. Null on failure.
func spawn_car(pos: Vector3, dir: Vector3, speed: float = 0.0, type: StringName = &"", color: Color = Color(0, 0, 0, 0)) -> Node3D:
	var t := type if type != &"" else _random_type()
	var c := color if color.a > 0.0 else PAINT[_rng.randi() % PAINT.size()]
	var car := _make_vehicle(t, c)
	if car == null:
		return null
	var d := Vector3(dir.x, 0.0, dir.z).normalized()
	if d == Vector3.ZERO:
		d = Vector3.BACK
	add_child(car)
	car.global_transform = Transform3D(Basis.looking_at(-d, Vector3.UP), Vector3(pos.x, GameConst.GROUND_Y + 0.55, pos.z))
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
		if d > despawn_radius and not (avoid_view and d < despawn_radius * 1.4 and _in_view(cam, p)):
			_cars.remove_at(i)
			despawned_total += 1
			car.queue_free()
	if _cars.size() < target_count and _scene_available():
		_try_spawn(focus, cam)


func _try_spawn(focus: Vector3, cam: Camera3D) -> void:
	for attempt in 4:
		var r := LaneGraph.random_spot(_rng, focus, spawn_radius_min, spawn_radius_max)
		if not r.get("ok", false):
			continue
		var pos: Vector3 = r["pos"]
		if avoid_view and _in_view(cam, pos + Vector3.UP):
			continue
		if not _spacing_ok(pos):
			continue
		var a: Vector2i = r["a"]
		var b: Vector2i = r["b"]
		var speed := LaneGraph.speed_limit(a, b) * _rng.randf_range(0.5, 0.8)
		spawn_car(pos, r["dir"], speed)
		return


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

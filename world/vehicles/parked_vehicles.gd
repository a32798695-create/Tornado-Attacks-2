class_name ParkedVehicles
extends Node3D
## Parked cars of one chunk. Far away: static visual proxies (one MultiMesh per vehicle type,
## paint via instance colour). Near the focus: real `res://vehicles/vehicle.tscn` bodies (Agent 6,
## loaded at runtime; skipped when missing) with vehicle_type / paint_color / parked set before
## add_child. Real vehicles live under the streamer's container so a car the player drives away
## survives the chunk unloading; a slot whose car moved or was wrecked is "consumed" for good.

const VEHICLE_SCENE := "res://vehicles/vehicle.tscn"
const PROXY_RANGE := 230.0
const MOVED_DISTANCE := 3.0
const RELEASE_MARGIN := 20.0

static var _scene: PackedScene = null
static var _scene_checked := false

var coord := Vector2i.ZERO
var _origin := Vector3.ZERO
var _slots: Array[Dictionary] = []          # plan vehicle dicts (+ "visible": bool)
var _real := {}                             # slot -> Node3D
var _mmis := {}                             # MultiMesh key -> MultiMeshInstance3D
var _density := 1.0
var _container: Node3D = null
var _consumed: Dictionary = {}              # shared with the streamer: "cx_cz_slot" -> true
var real_mode := false


func setup(c: Vector2i, vehicles: Array[Dictionary], origin: Vector3, consumed: Dictionary, container: Node3D) -> void:
	coord = c
	_origin = origin
	_consumed = consumed
	_container = container
	name = "ParkedVehicles"
	for v in vehicles:
		_slots.append(v)


static func vehicle_scene() -> PackedScene:
	if not _scene_checked:
		_scene_checked = true
		if ResourceLoader.exists(VEHICLE_SCENE):
			_scene = load(VEHICLE_SCENE) as PackedScene
	return _scene


func _key(slot: int) -> String:
	return "%d_%d_%d" % [coord.x, coord.y, slot]


func _wanted(i: int) -> bool:
	if _consumed.has(_key(i)):
		return false
	# deterministic density filter: hash of the slot
	return float(CityLayout.hash3(coord.x * 31 + i, coord.y, 77) % 1000) / 1000.0 <= _density


func get_count() -> int:
	var n := 0
	for i in _slots.size():
		if _wanted(i):
			n += 1
	return n


func get_real_count() -> int:
	return _real.size()


func set_density(d: float) -> void:
	_density = d
	if is_inside_tree():
		rebuild_proxies()


## Rebuilds proxy MultiMeshes for every wanted slot that has no real vehicle.
func rebuild_proxies() -> void:
	for k: String in _mmis:
		(_mmis[k] as Node).queue_free()
	_mmis.clear()
	var groups := {}   # key -> {proxy: Dictionary, xforms: Array, colors: Array}
	for i in _slots.size():
		if not _wanted(i) or _real.has(i):
			continue
		var v := _slots[i]
		var type: StringName = v["type"]
		var col: Color = v["color"]
		var proxy := WorldAssets.vehicle_proxy(type, col)
		var key := String(type) if bool(proxy["tintable"]) else "%s:%s" % [type, col.to_html(false)]
		if not groups.has(key):
			groups[key] = {"proxy": proxy, "xforms": [], "colors": []}
		(groups[key]["xforms"] as Array).append(v["xform"])
		(groups[key]["colors"] as Array).append(col)
	for key: String in groups:
		var g: Dictionary = groups[key]
		var proxy: Dictionary = g["proxy"]
		var xs: Array = g["xforms"]
		var cs: Array = g["colors"]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = bool(proxy["tintable"])
		mm.mesh = proxy["mesh"]
		mm.instance_count = xs.size()
		for i in xs.size():
			mm.set_instance_transform(i, xs[i])
			if mm.use_colors:
				mm.set_instance_color(i, cs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mmi.name = "Proxy_%s" % key.replace(":", "_")
		mmi.multimesh = mm
		mmi.visibility_range_end = PROXY_RANGE
		mmi.visibility_range_end_margin = 8.0
		add_child(mmi)
		_mmis[key] = mmi


## Makes the wanted parked cars within `radii[k]` of any `points[k]` (focus, tornadoes) real physics
## vehicles (at most `max_new` this call, until `deadline_usec`) and turns untouched real cars that
## are farther than radius + RELEASE_MARGIN from every point back into proxies. Returns cars created.
func update_near(points: PackedVector3Array, radii: PackedFloat32Array, deadline_usec: int, max_new: int) -> int:
	var created := 0
	var changed := false
	for slot: int in _real.keys():
		var car: Node3D = _real[slot]
		if not is_instance_valid(car):
			_consumed[_key(slot)] = true       # wrecked / despawned by someone else
			_real.erase(slot)
			changed = true
		elif not _near(slot, points, radii, RELEASE_MARGIN):
			if _is_untouched(slot, car):
				car.queue_free()
			else:
				_consumed[_key(slot)] = true
			_real.erase(slot)
			changed = true
	var scene := vehicle_scene()
	if scene != null and _container != null:
		for i in _slots.size():
			if created >= max_new or Time.get_ticks_usec() > deadline_usec:
				break
			if _real.has(i) or not _wanted(i) or not _near(i, points, radii, 0.0):
				continue
			var car := scene.instantiate() as Node3D
			if car == null:
				break
			var v := _slots[i]
			car.set(&"vehicle_type", v["type"])
			car.set(&"paint_color", v["color"])
			car.set(&"parked", true)
			var proxy := WorldAssets.vehicle_proxy(v["type"], v["color"])
			var xf: Transform3D = v["xform"]
			car.transform = Transform3D(xf.basis, xf.origin + _origin + Vector3(0.0, float(proxy["ground_offset"]) + 0.08, 0.0))
			car.name = "Parked_%s" % _key(i)
			_container.add_child(car)
			_real[i] = car
			created += 1
			changed = true
	if changed:
		rebuild_proxies()
	real_mode = not _real.is_empty()
	return created


## True when a wanted car near the points has no real vehicle yet.
func has_pending_near(points: PackedVector3Array, radii: PackedFloat32Array) -> bool:
	if vehicle_scene() == null:
		return false
	for i in _slots.size():
		if not _real.has(i) and _wanted(i) and _near(i, points, radii, 0.0):
			return true
	return false


func _near(i: int, points: PackedVector3Array, radii: PackedFloat32Array, margin: float) -> bool:
	var p: Vector3 = (_slots[i]["xform"] as Transform3D).origin + _origin
	for k in points.size():
		var r := radii[k] + margin
		if Vector2(p.x - points[k].x, p.z - points[k].z).length_squared() <= r * r:
			return true
	return false


func _is_untouched(slot: int, car: Node3D) -> bool:
	var xf: Transform3D = _slots[slot]["xform"]
	if car.has_method(&"has_driver") and bool(car.call(&"has_driver")):
		return false
	if car.has_method(&"is_wrecked") and bool(car.call(&"is_wrecked")):
		return false
	var home := xf.origin + _origin
	return Vector2(car.global_position.x - home.x, car.global_position.z - home.z).length() < MOVED_DISTANCE


## Called when the chunk unloads: frees untouched parked cars, keeps moved/driven ones.
func release_real() -> void:
	for slot: int in _real.keys():
		var car: Node3D = _real[slot]
		if not is_instance_valid(car):
			continue
		if _is_untouched(slot, car):
			car.queue_free()
		else:
			_consumed[_key(slot)] = true
	_real.clear()

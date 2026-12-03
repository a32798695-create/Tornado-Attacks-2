class_name WorldChunk
extends Node3D
## One streamed 128 m chunk. Built on the main thread from a ChunkPlan in small time-sliced steps
## (ground + static colliders → one building per step → props → power lines → parked vehicles),
## torn down the same way. Children: Ground, Markings, Static, B_<uid>..., Props, PowerLines,
## ParkedVehicles.

var coord := Vector2i.ZERO
var district := 0
var plan: ChunkPlan = null
var prop_field: PropField = null
var parked: ParkedVehicles = null
var power_lines: PowerLines = null
var buildings: Array[Building] = []
var finished := false
var build_usec := 0
var unloading := false
## True while at least one building of this chunk has its furniture built.
var interiors_on := false

var _ground: MeshInstance3D = null
var _step := 0
var _bi := 0
var _wet := false
var _consumed: Dictionary = {}
var _vehicle_container: Node3D = null
var _menu := false


func setup(p: ChunkPlan, consumed: Dictionary, vehicle_container: Node3D, menu_mode: bool) -> void:
	plan = p
	coord = p.coord
	district = p.district
	_consumed = consumed
	_vehicle_container = vehicle_container
	_menu = menu_mode
	name = "Chunk_%d_%d" % [coord.x, coord.y]
	position = p.origin
	# everything in a chunk is static: no physics interpolation (children inherit)
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


## Runs build steps until `deadline_usec` (always at least one step). Returns true when complete.
func build_step(deadline_usec: int) -> bool:
	if finished:
		return true
	var t0 := Time.get_ticks_usec()
	while true:
		match _step:
			0:
				_build_ground()
				_step = 1
			1:
				if _bi < plan.buildings.size():
					_build_building(_bi)
					_bi += 1
				else:
					_step = 2
			2:
				_build_props()
				_step = 3
			3:
				_build_vehicles()
				_step = 4
			_:
				finished = true
				plan.ground_mesh = null
				plan.markings_mesh = null
				build_usec += Time.get_ticks_usec() - t0
				return true
		if Time.get_ticks_usec() >= deadline_usec:
			break
	build_usec += Time.get_ticks_usec() - t0
	return false


func _build_ground() -> void:
	if plan.ground_mesh != null:
		_ground = MeshInstance3D.new()
		_ground.name = "Ground"
		_ground.mesh = plan.ground_mesh
		_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_ground)
	if plan.markings_mesh != null:
		var mk := MeshInstance3D.new()
		mk.name = "Markings"
		mk.mesh = plan.markings_mesh
		mk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mk.visibility_range_end = 220.0
		add_child(mk)
	var body := StaticBody3D.new()
	body.name = "Static"
	body.collision_layer = GameConst.LAYER_WORLD
	body.collision_mask = 0
	for c in plan.colliders:
		var cs := CollisionShape3D.new()
		if c.has("box"):
			var box := BoxShape3D.new()
			box.size = c["box"]
			cs.shape = box
			cs.transform = c["xform"]
		else:
			var hull := ConvexPolygonShape3D.new()
			hull.points = c["hull"]
			cs.shape = hull
		body.add_child(cs)
	add_child(body)
	_apply_wet()


func _build_building(i: int) -> void:
	var d: Dictionary = plan.buildings[i]
	var b := Building.new()
	b.setup(d)
	b.transform = Transform3D(Basis(Vector3.UP, float(d["yaw"])), d["pos"])
	add_child(b)
	buildings.append(b)


func _build_props() -> void:
	if plan.prop_ids.is_empty():
		return
	prop_field = PropField.new()
	prop_field.name = "Props"
	prop_field.setup(plan.prop_ids, plan.prop_variants, plan.prop_xforms, plan.prop_ranks, plan.origin)
	add_child(prop_field)
	if not plan.power_spans.is_empty():
		power_lines = PowerLines.new()
		add_child(power_lines)
		power_lines.setup(plan.power_spans, prop_field, plan.origin)
	_apply_wet()


func _build_vehicles() -> void:
	if plan.vehicles.is_empty():
		return
	parked = ParkedVehicles.new()
	parked.setup(coord, plan.vehicles, plan.origin, _consumed, _vehicle_container)
	parked.set_density(float(Settings.q(&"prop_density")))
	add_child(parked)
	parked.rebuild_proxies()


# ------------------------------------------------------------------ runtime updates
func set_wet(on: bool) -> void:
	if on == _wet:
		return
	_wet = on
	_apply_wet()


func _apply_wet() -> void:
	if _ground != null and plan != null:
		var wet_mat := WorldAssets.material(&"asphalt_wet") if _wet else null
		for si in plan.asphalt_surfaces:
			if si < _ground.mesh.get_surface_count():
				_ground.set_surface_override_material(si, wet_mat)
	if prop_field != null:
		prop_field.set_id_visible(&"puddle", _wet)


func apply_quality(prop_density: float, foliage_density: float, view_distance: float) -> void:
	if prop_field != null:
		prop_field.set_view_distance(view_distance)
		prop_field.set_density(prop_density, foliage_density)
	if parked != null:
		parked.set_density(prop_density)


## Turns furniture on for buildings within `radius` of `focus`, off elsewhere. Returns false when
## it stopped at `deadline_usec` after building/freeing an interior (call again later).
func update_interiors(focus: Vector3, radius: float, density: float, deadline_usec: int) -> bool:
	var r2 := radius * radius
	var any := false
	for b in buildings:
		if not is_instance_valid(b):
			continue
		var p := b.global_position
		var want := Vector2(p.x - focus.x, p.z - focus.z).length_squared() <= r2
		var was := b.is_interior_built()
		b.set_interior_detail(want, density)
		var now := b.is_interior_built()
		any = any or now
		if now != was and Time.get_ticks_usec() >= deadline_usec:
			interiors_on = true
			return false
	interiors_on = any
	return true


func get_building_count() -> int:
	return buildings.size()


# ------------------------------------------------------------------ unloading
func begin_unload() -> void:
	unloading = true
	visible = false
	if parked != null:
		parked.release_real()


## Frees content gradually. Returns true when the chunk node itself has been queued for deletion.
func teardown_step(deadline_usec: int) -> bool:
	while not buildings.is_empty():
		var b: Building = buildings.pop_back()
		if is_instance_valid(b):
			b.free()
		if Time.get_ticks_usec() >= deadline_usec:
			return false
	queue_free()
	return true

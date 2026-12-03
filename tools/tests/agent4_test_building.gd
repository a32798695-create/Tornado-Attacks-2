extends Node3D
## TEST-ONLY implementation of Agent 2's `Building` contract (ARCHITECTURE §4) for Agent 4's
## destruction test. Built from Assets.build_building(spec); not used by the game.

signal stage_changed(old_stage: int, new_stage: int)

const ROOM_ITEMS := {
	&"living": [&"sofa", &"armchair", &"tv", &"table", &"lamp", &"plant_pot", &"rug"],
	&"kitchen": [&"fridge", &"stove", &"table", &"chair", &"chair", &"kitchenware"],
	&"bedroom": [&"bed", &"wardrobe", &"lamp", &"chair", &"books"],
	&"office": [&"desk", &"office_chair", &"computer", &"bookshelf", &"office_chair"],
	&"shop": [&"shop_shelf", &"shop_shelf", &"cardboard_box", &"table"],
	&"storage": [&"shop_shelf", &"cardboard_box", &"cardboard_box", &"pallet"],
}

var uid: String = ""
var construction: int = GameConst.Construction.WOOD_FRAME
var style: StringName = &"house"
var footprint := Vector2(10.0, 8.0)
var height := 6.0
var floors := 2
var damage_stage: int = GameConst.DamageStage.INTACT
var integrity := 1.0
var parts: Dictionary = {}

var _spec := {}
var _interior: Array[Dictionary] = []
var _interior_node: Node3D
var _part_nodes := {}
var _part_shapes := {}
var _rubble: Node3D
var _rubble_shape: CollisionShape3D


func configure(spec: Dictionary, building_uid: String) -> void:
	_spec = spec
	uid = building_uid
	construction = int(spec.get("construction", GameConst.Construction.WOOD_FRAME))
	style = StringName(spec.get("style", &"house"))
	footprint = spec.get("footprint", Vector2(10.0, 8.0))
	floors = int(spec.get("floors", 1))
	height = float(floors) * float(spec.get("floor_height", 3.0))


func _ready() -> void:
	add_to_group(GameConst.GROUP_BUILDING)
	parts = Assets.build_building(_spec)
	_make_part(&"Foundation", parts["foundation"], [parts["foundation_collider"]], GameConst.LAYER_WORLD)
	_make_part(&"Walls", parts["walls"], parts["wall_colliders"], GameConst.LAYER_BUILDING)
	_make_part(&"Windows", parts["windows"], [], 0)
	_make_part(&"Roof", parts["roof"], parts["roof_colliders"], GameConst.LAYER_BUILDING)
	_make_part(&"Floors", parts["floors"], parts["floor_colliders"], GameConst.LAYER_BUILDING)
	_build_interior()
	_build_rubble()
	WorldIndex.register_building(self)
	var st := WorldIndex.get_building_state(uid)
	integrity = float(st.get("integrity", 1.0))
	if int(st.get("stage", 0)) > 0:
		set_damage_stage(int(st["stage"]))


func _exit_tree() -> void:
	WorldIndex.unregister_building(self)


func get_center() -> Vector3:
	return global_position + Vector3(0.0, height * 0.5, 0.0)


func get_world_aabb() -> AABB:
	return global_transform * (parts["aabb"] as AABB)


func get_window_world_transforms() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for xf: Transform3D in parts["window_transforms"]:
		out.append(global_transform * xf)
	return out


func get_interior_props() -> Array[Dictionary]:
	return _interior.duplicate()


func take_interior_props() -> Array[Dictionary]:
	var out := _interior.duplicate()
	_interior.clear()
	_interior_node.visible = false
	return out


func set_damage_stage(stage: int) -> void:
	var new_stage := clampi(stage, GameConst.DamageStage.INTACT, GameConst.DamageStage.RAZED)
	if new_stage == damage_stage:
		return
	var old := damage_stage
	damage_stage = new_stage
	_set_part(&"Windows", damage_stage < GameConst.DamageStage.WINDOWS_BROKEN)
	_set_part(&"Roof", damage_stage < GameConst.DamageStage.ROOF_TORN)
	_set_part(&"Walls", damage_stage < GameConst.DamageStage.WALLS_COLLAPSED)
	_set_part(&"Floors", damage_stage < GameConst.DamageStage.WALLS_COLLAPSED)
	if damage_stage >= GameConst.DamageStage.ROOF_TORN:
		_interior.clear()
		_interior_node.visible = false
	_rubble.visible = damage_stage >= GameConst.DamageStage.WALLS_COLLAPSED
	_rubble_shape.set_deferred(&"disabled", damage_stage < GameConst.DamageStage.WALLS_COLLAPSED)
	if damage_stage >= GameConst.DamageStage.RAZED:
		_rubble.scale = Vector3(1.15, 0.6, 1.15)
	WorldIndex.set_building_state(uid, damage_stage, integrity)
	stage_changed.emit(old, damage_stage)


func _make_part(part_name: StringName, mesh: Mesh, colliders: Array, layer: int) -> void:
	var root := Node3D.new()
	root.name = String(part_name)
	add_child(root)
	if mesh != null:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		root.add_child(mi)
	var shapes: Array[CollisionShape3D] = []
	if not colliders.is_empty() and layer != 0:
		var body := StaticBody3D.new()
		body.collision_layer = layer
		body.collision_mask = 0
		root.add_child(body)
		for c: Dictionary in colliders:
			var cs := CollisionShape3D.new()
			cs.shape = c["shape"]
			cs.transform = c["transform"]
			body.add_child(cs)
			shapes.append(cs)
	_part_nodes[part_name] = root
	_part_shapes[part_name] = shapes


func _set_part(part_name: StringName, on: bool) -> void:
	var root := _part_nodes[part_name] as Node3D
	root.visible = on
	for cs: CollisionShape3D in _part_shapes[part_name]:
		cs.set_deferred(&"disabled", not on)


func _build_interior() -> void:
	_interior_node = Node3D.new()
	_interior_node.name = "Interior"
	add_child(_interior_node)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(uid)
	var fh := float(_spec.get("floor_height", 3.0))
	for f in floors:
		for slot: Dictionary in parts["interior_slots"]:
			var items: Array = ROOM_ITEMS.get(slot.get("room", &"living"), ROOM_ITEMS[&"living"])
			var size: Vector2 = slot.get("size", Vector2(3.0, 3.0))
			var base: Transform3D = slot["transform"]
			for k in mini(items.size(), 4):
				var id: StringName = items[rng.randi() % items.size()]
				var local := Vector3(rng.randf_range(-size.x * 0.35, size.x * 0.35), float(f) * fh, rng.randf_range(-size.y * 0.35, size.y * 0.35))
				var xf := Transform3D(Basis(Vector3.UP, rng.randf() * TAU), base.origin + local)
				var mi := MeshInstance3D.new()
				mi.mesh = Assets.get_mesh(id)
				mi.transform = xf
				_interior_node.add_child(mi)
				_interior.append({"id": id, "transform": global_transform * xf})


func _build_rubble() -> void:
	_rubble = Node3D.new()
	_rubble.name = "Rubble"
	_rubble.visible = false
	add_child(_rubble)
	var mi := MeshInstance3D.new()
	mi.mesh = Assets.get_mesh(&"rubble_pile")
	var rs := PropCatalog.get_size(&"rubble_pile")
	mi.scale = Vector3(footprint.x / rs.x, minf(1.0 + float(floors) * 0.25, 2.2) / rs.y, footprint.y / rs.z)
	_rubble.add_child(mi)
	var body := StaticBody3D.new()
	body.collision_layer = GameConst.LAYER_WORLD
	body.collision_mask = 0
	_rubble.add_child(body)
	_rubble_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(footprint.x * 0.9, 1.0, footprint.y * 0.9)
	_rubble_shape.shape = box
	_rubble_shape.position = Vector3(0.0, 0.5, 0.0)
	_rubble_shape.disabled = true
	body.add_child(_rubble_shape)

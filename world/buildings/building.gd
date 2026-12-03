class_name Building
extends Node3D
## Destructible building (FROZEN CONTRACT, ARCHITECTURE §4) — group `building`.
##
## Built from `Assets.build_building(spec)` parts (computed off-thread by ChunkPlanner).
## Fixed child names: Foundation, Walls, Windows, Roof, Floors, Interior, Basement?, Shelters, Rubble?
## Stages (GameConst.DamageStage): 1 windows gone; 2 roof + interior gone; 3 walls/floors gone +
## static rubble pile; 4 RAZED = foundation + flat rubble. The basement (and its hatch + shelter)
## survives every stage. State persists in WorldIndex.building_states and is re-applied on reload.

signal stage_changed(old_stage: int, new_stage: int)

const INTERIOR_RANGE := 95.0
const LOD_DISTANCE := 280.0
const BASE_PROTECTION := {
	GameConst.Construction.WOOD_FRAME: 0.35, GameConst.Construction.BRICK: 0.5,
	GameConst.Construction.STEEL_CONCRETE: 0.75, GameConst.Construction.METAL_SHED: 0.15,
}

var uid: String = ""
var construction: int = GameConst.Construction.WOOD_FRAME
var style: StringName = &"house"
var footprint: Vector2 = Vector2(10.0, 10.0)
var height: float = 6.0
var floors: int = 1
var damage_stage: int = GameConst.DamageStage.INTACT
var integrity: float = 1.0
var parts: Dictionary = {}

var has_basement := false
var floor_height := 3.0
var _interior: Array[Dictionary] = []       # {id, xform (building space), rank}
var _interior_built := false
var _interior_density := 1.0
var _window_xforms: Array[Transform3D] = []
var _door := Transform3D()
var _aabb := AABB()
var _base_y := 0.3
var _shelter_interior: ShelterZone = null
var _shelter_basement: ShelterZone = null
var _rubble: StaticBody3D = null
var _is_ready := false


## Configure before add_child(). `data` = BuildingPlanner dict + "parts" + "interior".
func setup(data: Dictionary) -> void:
	uid = String(data.get("uid", ""))
	construction = int(data.get("construction", GameConst.Construction.WOOD_FRAME))
	style = StringName(data.get("style", &"house"))
	footprint = data.get("footprint", Vector2(10.0, 10.0))
	floors = maxi(int(data.get("floors", 1)), 1)
	floor_height = float(data.get("floor_height", 3.0))
	height = float(data.get("height", floors * floor_height))
	parts = data.get("parts", {})
	has_basement = parts.get("basement") is Mesh
	for it: Dictionary in data.get("interior", []):
		_interior.append(it)
	_door = parts.get("door_transform", Transform3D(Basis(), Vector3(0.0, 0.3, footprint.y * 0.5)))
	_base_y = _door.origin.y
	_aabb = parts.get("aabb", AABB(Vector3(-footprint.x * 0.5, 0.0, -footprint.y * 0.5), Vector3(footprint.x, height, footprint.y)))
	for t: Transform3D in parts.get("window_transforms", []):
		_window_xforms.append(t)
	if uid != "":
		name = "B_" + uid


func _ready() -> void:
	add_to_group(GameConst.GROUP_BUILDING)
	_interior_density = clampf(float(Settings.q(&"prop_density")) * [0.6, 0.8, 1.0, 1.0][clampi(int(Settings.q(&"interior_detail")), 0, 3)], 0.2, 1.0)
	_build_nodes()
	var st := WorldIndex.get_building_state(uid)
	integrity = minf(integrity, float(st.get("integrity", 1.0)))
	var s := maxi(int(st.get("stage", 0)), damage_stage)
	damage_stage = s
	if s > 0:
		_apply_stage(s, true)
	WorldIndex.register_building(self)
	_is_ready = true


func _exit_tree() -> void:
	WorldIndex.unregister_building(self)
	if damage_stage > 0 or integrity < 0.999:
		WorldIndex.set_building_state(uid, damage_stage, integrity)


# ================================================================== contract
func get_center() -> Vector3:
	return global_transform * _aabb.get_center()


func get_world_aabb() -> AABB:
	return global_transform * _aabb


func get_window_world_transforms() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	if damage_stage >= GameConst.DamageStage.WALLS_COLLAPSED:
		return out
	var g := global_transform
	for t in _window_xforms:
		out.append(g * t)
	return out


func get_interior_props() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var g := global_transform
	for it in _interior:
		if float(it.get("rank", 0.0)) <= _interior_density:
			out.append({"id": it["id"], "transform": g * (it["xform"] as Transform3D)})
	return out


func take_interior_props() -> Array[Dictionary]:
	var out := get_interior_props()
	_clear_interior()
	return out


func set_damage_stage(stage: int) -> void:
	var s := clampi(stage, GameConst.DamageStage.INTACT, GameConst.DamageStage.RAZED)
	if s <= damage_stage:
		return
	var old := damage_stage
	damage_stage = s
	integrity = minf(integrity, 1.0 - float(s) / float(GameConst.DamageStage.RAZED))
	if _is_ready:
		_apply_stage(s, false)
	WorldIndex.set_building_state(uid, damage_stage, integrity)
	stage_changed.emit(old, s)


# ================================================================== extras (A4/A6/A7 helpers)
func get_door_world_transform() -> Transform3D:
	return global_transform * _door


## Point just outside the front door (world).
func get_entry_point() -> Vector3:
	return global_transform * (_door.origin + _door.basis.z * 1.6)


func is_razed() -> bool:
	return damage_stage >= GameConst.DamageStage.RAZED


func get_shelters() -> Array[ShelterZone]:
	var out: Array[ShelterZone] = []
	if _shelter_interior != null and is_instance_valid(_shelter_interior):
		out.append(_shelter_interior)
	if _shelter_basement != null and is_instance_valid(_shelter_basement):
		out.append(_shelter_basement)
	return out


## Builds (on) or frees (off) the furniture MultiMeshes. Called by the streamer by distance.
func set_interior_detail(on: bool, density: float = -1.0) -> void:
	if density >= 0.0:
		var changed := not is_equal_approx(density, _interior_density)
		_interior_density = density
		if changed and _interior_built:
			_free_interior_nodes()
	if damage_stage >= GameConst.DamageStage.ROOF_TORN:
		on = false
	if on == _interior_built:
		return
	_free_interior_nodes()
	if not on:
		return
	var node := get_node_or_null(^"Interior") as Node3D
	if node == null:
		return
	var groups := {}
	for it in _interior:
		if float(it.get("rank", 0.0)) > _interior_density:
			continue
		var id: StringName = it["id"]
		if not groups.has(id):
			groups[id] = []
		(groups[id] as Array).append(it["xform"])
	for id: StringName in groups:
		var list: Array = groups[id]
		var mesh := WorldAssets.prop_mesh(id)
		if mesh == null:
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mmi.name = "F_%s" % id
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = INTERIOR_RANGE
		node.add_child(mmi)
	_interior_built = true


func is_interior_built() -> bool:
	return _interior_built


# ================================================================== construction
func _build_nodes() -> void:
	var foundation := _body(&"Foundation", GameConst.LAYER_WORLD)
	_mesh_child(foundation, parts.get("foundation"), &"Mesh", true)
	var fcol: Variant = parts.get("foundation_collider")
	if fcol is Dictionary:
		_add_collider(foundation, fcol)
	if style != &"gas_canopy":
		_door_step(foundation)
	var walls := _body(&"Walls", GameConst.LAYER_BUILDING)
	var wm := _mesh_child(walls, parts.get("walls"), &"Mesh", true)
	_add_colliders(walls, parts.get("wall_colliders", []))
	_add_colliders(walls, parts.get("interior_wall_colliders", []))
	_mesh_child(walls, parts.get("interior_walls"), &"InteriorWalls", false)
	_add_extras(walls, parts.get("extras"))
	if style != &"gas_canopy" and style != &"barn":
		var door_mesh := WorldAssets.prop_mesh(&"door")
		if door_mesh != null:
			var dmi := MeshInstance3D.new()
			dmi.name = "Door"
			dmi.mesh = door_mesh
			# opened 90° inwards around the left jamb so the doorway stays walkable
			dmi.transform = _door * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(-0.6, 0.0, -0.3 - 0.45))
			walls.add_child(dmi)
	var wmi := _mesh_child(self, parts.get("windows"), &"Windows", false)
	if wmi != null:
		wmi.visibility_range_end = 0.0 if height > 15.0 else 240.0
	var roof := _body(&"Roof", GameConst.LAYER_BUILDING)
	var rm := _mesh_child(roof, parts.get("roof"), &"Mesh", true)
	_add_colliders(roof, parts.get("roof_colliders", []))
	var fl := _body(&"Floors", GameConst.LAYER_BUILDING)
	_mesh_child(fl, parts.get("floors"), &"Mesh", false)
	_add_colliders(fl, parts.get("floor_colliders", []))
	var interior := Node3D.new()
	interior.name = "Interior"
	add_child(interior)
	var lod: Variant = parts.get("lod_mesh")
	if lod is Mesh:
		var lmi := MeshInstance3D.new()
		lmi.name = "Lod"
		lmi.mesh = lod
		lmi.visibility_range_begin = LOD_DISTANCE
		lmi.visibility_range_begin_margin = 10.0
		add_child(lmi)
		for mi in [wm, rm, wmi]:
			if mi != null:
				(mi as MeshInstance3D).visibility_range_end = LOD_DISTANCE
				(mi as MeshInstance3D).visibility_range_end_margin = 10.0
	if has_basement:
		_build_basement()
	var shelters := Node3D.new()
	shelters.name = "Shelters"
	add_child(shelters)
	_build_shelters(shelters)
	if footprint.x >= 12.0 and footprint.y >= 12.0 and height >= 10.0:
		var occ := OccluderInstance3D.new()
		occ.name = "Occluder"
		var box := BoxOccluder3D.new()
		var wall_h := floors * floor_height
		box.size = Vector3(footprint.x - 1.0, wall_h - 1.0, footprint.y - 1.0)
		occ.occluder = box
		occ.position = Vector3(0.0, _base_y + wall_h * 0.5, 0.0)
		add_child(occ)


func _body(n: StringName, layer: int) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.name = n
	b.collision_layer = layer
	b.collision_mask = 0
	add_child(b)
	return b


func _mesh_child(parent: Node, mesh: Variant, n: StringName, shadows: bool) -> MeshInstance3D:
	if not (mesh is Mesh):
		return null
	var mi := MeshInstance3D.new()
	mi.name = n
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _add_colliders(body: Node, list: Variant) -> void:
	if not (list is Array):
		return
	for c: Variant in list:
		if c is Dictionary:
			_add_collider(body, c)


func _add_collider(body: Node, c: Dictionary) -> void:
	var shape: Variant = c.get("shape")
	if not (shape is Shape3D):
		return
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = c.get("transform", Transform3D.IDENTITY)
	body.add_child(cs)


func _add_extras(parent: Node, extras: Variant) -> void:
	if extras is Mesh:
		_mesh_child(parent, extras, &"Extras", true)
	elif extras is Array:
		var i := 0
		for e: Variant in extras:
			if e is Mesh:
				_mesh_child(parent, e, StringName("Extra%d" % i), true)
			elif e is Dictionary and (e as Dictionary).get("mesh") is Mesh:
				var mi := _mesh_child(parent, (e as Dictionary)["mesh"], StringName("Extra%d" % i), true)
				mi.transform = (e as Dictionary).get("transform", Transform3D.IDENTITY)
			i += 1


## Two concrete steps + a walkable ramp collider up to the raised ground floor.
func _door_step(foundation: StaticBody3D) -> void:
	if _base_y < 0.08:
		return
	var mb := MeshBatch.new()
	var dx := _door
	mb.add_box(&"concrete", dx * Transform3D(Basis(), Vector3(0.0, _base_y * 0.5, 0.25)), Vector3(1.8, _base_y, 0.5))
	mb.add_box(&"concrete", dx * Transform3D(Basis(), Vector3(0.0, _base_y * 0.25, 0.7)), Vector3(1.8, _base_y * 0.5, 0.4))
	var mi := MeshInstance3D.new()
	mi.name = "DoorStep"
	mi.mesh = mb.commit(WorldAssets.materials())
	foundation.add_child(mi)
	var pts := PackedVector3Array()
	for x in [-0.9, 0.9]:
		pts.append(dx * Vector3(float(x), 0.0, 1.3))
		pts.append(dx * Vector3(float(x), 0.0, -0.05))
		pts.append(dx * Vector3(float(x), _base_y, -0.05))
		pts.append(dx * Vector3(float(x), _base_y, 0.1))
	var hull := ConvexPolygonShape3D.new()
	hull.points = pts
	var cs := CollisionShape3D.new()
	cs.name = "DoorRamp"
	cs.shape = hull
	foundation.add_child(cs)


func _basement_box() -> AABB:
	var m: Mesh = parts.get("basement")
	if m != null:
		return m.get_aabb()
	return AABB(Vector3(-3.0, GameConst.BASEMENT_FLOOR_Y - 0.3, -3.0), Vector3(6.0, 3.6, 6.0))


func _build_basement() -> void:
	var bas := _body(&"Basement", GameConst.LAYER_WORLD)
	_mesh_child(bas, parts.get("basement"), &"Mesh", false)
	_add_colliders(bas, parts.get("basement_colliders", []))
	var bb := _basement_box()
	var floor_y := maxf(bb.position.y + 0.3, GameConst.BASEMENT_FLOOR_Y)
	var hatch_local := _door.origin - _door.basis.z * 1.9
	hatch_local.y = _base_y
	var inner := bb.grow(-0.9)
	var down_local := Vector3(clampf(hatch_local.x, inner.position.x, inner.end.x), floor_y, clampf(hatch_local.z, inner.position.z, inner.end.z))
	var mb := MeshBatch.new()
	mb.add_box(&"wood_dark", Transform3D(Basis(), hatch_local + Vector3(0.0, 0.025, 0.0)), Vector3(1.1, 0.05, 1.1))
	var lad := down_local + Vector3(0.0, 0.0, -0.35)
	for sx in [-0.28, 0.28]:
		mb.add_box(&"wood", Transform3D(Basis(), lad + Vector3(float(sx), 1.5, 0.0)), Vector3(0.07, 3.0, 0.07))
	var ry := 0.3
	while ry < 2.9:
		mb.add_box(&"wood", Transform3D(Basis(), lad + Vector3(0.0, ry, 0.0)), Vector3(0.56, 0.05, 0.06))
		ry += 0.32
	var hm := MeshInstance3D.new()
	hm.name = "HatchMesh"
	hm.mesh = mb.commit(WorldAssets.materials())
	bas.add_child(hm)
	var g := global_transform
	var up := BasementHatch.new()
	up.name = "Hatch"
	up.going_down = true
	up.building = self
	up.position = hatch_local + Vector3(0.0, 0.1, 0.0)
	up.target = g * (down_local + Vector3(0.0, 1.0, 0.6))
	bas.add_child(up)
	var dn := BasementHatch.new()
	dn.name = "Ladder"
	dn.going_down = false
	dn.building = self
	dn.position = down_local + Vector3(0.0, 0.1, 0.0)
	dn.target = g * (hatch_local + _door.basis.z * 0.7 + Vector3(0.0, 1.0, 0.0))
	bas.add_child(dn)


func _build_shelters(parent: Node3D) -> void:
	if style == &"gas_canopy":
		return
	var g := global_transform
	var entry := g * (_door.origin + _door.basis.z * 1.6)
	entry.y = 0.0
	var wall_h := minf(floors * floor_height, maxf(_aabb.end.y - _base_y, 2.5))
	var z := ShelterZone.new()
	z.name = "InteriorShelter"
	z.size = Vector3(maxf(footprint.x - 0.6, 1.0), wall_h, maxf(footprint.y - 0.6, 1.0))
	z.base_protection = float(BASE_PROTECTION.get(construction, 0.35))
	z.capacity = clampi(int(footprint.x * footprint.y / 12.0), 4, 40)
	z.building = self
	z.entry_point = entry
	z.hide_point = g * Vector3(0.0, _base_y + 0.05, -footprint.y * 0.15)
	z.position = Vector3(0.0, _base_y + wall_h * 0.5, 0.0)
	parent.add_child(z)
	_shelter_interior = z
	if has_basement:
		var bb := _basement_box()
		var bz := ShelterZone.new()
		bz.name = "BasementShelter"
		bz.size = Vector3(maxf(bb.size.x - 0.6, 1.0), maxf(bb.size.y - 0.6, 2.0), maxf(bb.size.z - 0.6, 1.0))
		bz.base_protection = 0.97
		bz.is_basement = true
		bz.capacity = 8
		bz.building = self
		bz.entry_point = entry
		bz.hide_point = g * Vector3(bb.get_center().x, maxf(bb.position.y + 0.3, GameConst.BASEMENT_FLOOR_Y) + 0.05, bb.get_center().z)
		bz.position = bb.get_center()
		parent.add_child(bz)
		_shelter_basement = bz


# ================================================================== stages
func _apply_stage(s: int, _initial: bool) -> void:
	if s >= GameConst.DamageStage.WINDOWS_BROKEN:
		_drop(&"Windows")
	if s >= GameConst.DamageStage.ROOF_TORN:
		_drop(&"Roof")
		_clear_interior()
	if s >= GameConst.DamageStage.WALLS_COLLAPSED:
		_drop(&"Walls")
		_drop(&"Floors")
		_drop(&"Lod")
		_drop(&"Occluder")
		if _shelter_interior != null and is_instance_valid(_shelter_interior):
			_shelter_interior.queue_free()
		_shelter_interior = null
		_make_rubble.call_deferred()


## Hides + disables immediately (safe inside physics callbacks), frees at the end of the frame.
func _drop(n: StringName) -> void:
	var node := get_node_or_null(NodePath(String(n)))
	if node == null:
		return
	if node is Node3D:
		(node as Node3D).visible = false
	if node is CollisionObject3D:
		(node as CollisionObject3D).collision_layer = 0
	node.name = "_gone_%s" % n
	node.queue_free()


func _make_rubble() -> void:
	if not is_inside_tree():
		return
	var razed := damage_stage >= GameConst.DamageStage.RAZED
	var pile_h := clampf(height * 0.06, 0.6, 2.5) if razed else clampf(height * 0.12, 1.0, 5.0)
	if _rubble == null:
		_rubble = StaticBody3D.new()
		_rubble.name = "Rubble"
		_rubble.collision_layer = GameConst.LAYER_WORLD
		_rubble.collision_mask = 0
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = WorldAssets.prop_mesh(&"rubble_pile")
		_rubble.add_child(mi)
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		_rubble.add_child(cs)
		add_child(_rubble)
	var pile_size := PropCatalog.get_size(&"rubble_pile")
	var center := Vector3(0.0, maxf(_base_y - 0.15, 0.0), -footprint.y * 0.08)
	var rmi := _rubble.get_node(^"Mesh") as MeshInstance3D
	rmi.position = center
	rmi.scale = Vector3(footprint.x * 0.95 / pile_size.x, pile_h / pile_size.y, footprint.y * 0.9 / pile_size.z)
	var hx := footprint.x * 0.47
	var hz := footprint.y * 0.44
	var pts := PackedVector3Array()
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			pts.append(center + Vector3(float(sx) * hx, 0.0, float(sz) * hz))
			pts.append(center + Vector3(float(sx) * hx * 0.45, pile_h * 0.7, float(sz) * hz * 0.45))
	var hull := ConvexPolygonShape3D.new()
	hull.points = pts
	(_rubble.get_node(^"Shape") as CollisionShape3D).shape = hull


func _clear_interior() -> void:
	_interior.clear()
	_free_interior_nodes()


func _free_interior_nodes() -> void:
	var node := get_node_or_null(^"Interior")
	if node != null:
		for ch in node.get_children():
			ch.queue_free()
	_interior_built = false

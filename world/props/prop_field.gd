class_name PropField
extends Node3D
## Dormant props of one chunk, rendered with one MultiMeshInstance3D per prop id (+ variant)
## and promoted to physics bodies by Agent 4 via `detach()` (FROZEN CONTRACT, ARCHITECTURE §4):
##   get_bounds_world() -> AABB
##   query_radius(center, radius) -> Array[Dictionary]   [{index, id, transform}] (not detached)
##   detach(index) -> Dictionary                          hides the instance, returns {id, transform}
##   get_prop_count() -> int                              number of prop slots (indices 0..count-1)
## Registered with WorldIndex while inside the tree. Detached state lives as long as the chunk.
##
## Extras: density filtering (Settings prop/foliage density, essential props always shown),
## per-id visibility (puddles only when wet), cheap static collision for solid props
## (PhysicsServer3D bodies per 32 m cell, shapes disabled on detach), tree LOD meshes.

signal prop_detached(index: int, id: StringName)

const BUCKET := 16.0
const BODY_CELL := 32.0
const TREE_LOD_DISTANCE := 85.0
## Solid props get static collision while dormant (characters/cars cannot pass through them).
const NO_COLLISION: Array[StringName] = [&"bush", &"branch", &"leaf_pile", &"puddle", &"lawn_chair", &"cardboard_box",
	&"traffic_cone", &"shopping_cart", &"bicycle", &"tire", &"pallet", &"picnic_table", &"trash_can", &"newspaper_box",
	&"barrel", &"road_barrier", &"bbq_grill"]
const ZERO_BASIS := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)

class Group:
	var id: StringName
	var variant := 0
	var mmi: MultiMeshInstance3D
	var lod_mmi: MultiMeshInstance3D
	var indices := PackedInt32Array()

var _ids: Array[StringName] = []
var _variants := PackedInt32Array()
var _xforms: Array[Transform3D] = []      # world transforms
var _ranks := PackedFloat32Array()
var _detached := PackedByteArray()
var _shown := PackedByteArray()           # 1 when the instance currently has a MultiMesh slot
var _slot := PackedInt32Array()           # index -> slot inside its group's MultiMesh (-1 = none)
var _group_of := PackedInt32Array()       # index -> group number
var _groups: Array[Group] = []
var _group_by_key := {}                   # "id:variant" -> group number
var _buckets := {}                        # Vector2i -> PackedInt32Array
var _bounds := AABB()
var _hidden_ids := {}                     # StringName -> true
var _prop_density := 1.0
var _foliage_density := 1.0
var _bodies := {}                         # Vector2i -> RID
var _shape_ref := PackedInt32Array()      # index -> shape index in its cell body (-1 = none)
var _shape_cell: Array[Vector2i] = []
var _origin := Vector3.ZERO
var _view_distance := 650.0
var _active := 0


## Fills the field (call before adding to the tree). Transforms are chunk-local, `origin` = chunk origin.
func setup(ids: Array[StringName], variants: PackedInt32Array, local_xforms: Array[Transform3D], ranks: PackedFloat32Array, origin: Vector3) -> void:
	_origin = origin
	_ids = ids.duplicate()
	_variants = variants.duplicate()
	_ranks = ranks.duplicate()
	var n := _ids.size()
	_xforms.resize(n)
	_detached.resize(n)
	_shown.resize(n)
	_slot.resize(n)
	_group_of.resize(n)
	_shape_ref.resize(n)
	_shape_cell.resize(n)
	var first := true
	for i in n:
		var lx: Transform3D = local_xforms[i]
		var wx := Transform3D(lx.basis, lx.origin + origin)
		_xforms[i] = wx
		_slot[i] = -1
		_shape_ref[i] = -1
		var key := "%s:%d" % [_ids[i], _variants[i]]
		var g: int = _group_by_key.get(key, -1)
		if g < 0:
			var grp := Group.new()
			grp.id = _ids[i]
			grp.variant = _variants[i]
			_groups.append(grp)
			g = _groups.size() - 1
			_group_by_key[key] = g
		_group_of[i] = g
		_groups[g].indices.append(i)
		var b := Vector2i(floori(wx.origin.x / BUCKET), floori(wx.origin.z / BUCKET))
		if not _buckets.has(b):
			_buckets[b] = PackedInt32Array()
		_buckets[b].append(i)
		var sz := PropCatalog.get_size(_ids[i]) * wx.basis.get_scale()
		var bb := AABB(wx.origin - Vector3(sz.x * 0.5, 0.0, sz.z * 0.5), sz)
		_bounds = bb if first else _bounds.merge(bb)
		first = false


func _ready() -> void:
	_prop_density = float(Settings.q(&"prop_density"))
	_foliage_density = float(Settings.q(&"foliage_density"))
	_view_distance = float(Settings.q(&"view_distance"))
	for g in _groups:
		_create_group_nodes(g)
	_rebuild_all()
	WorldIndex.register_prop_field(self)


func _exit_tree() -> void:
	WorldIndex.unregister_prop_field(self)
	_free_bodies()


# ================================================================== contract
func get_bounds_world() -> AABB:
	return _bounds


func get_prop_count() -> int:
	return _ids.size()


## Props currently present (density-visible and not detached).
func get_active_count() -> int:
	return _active


func query_radius(center: Vector3, radius: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var r2 := radius * radius
	var b0 := Vector2i(floori((center.x - radius) / BUCKET), floori((center.z - radius) / BUCKET))
	var b1 := Vector2i(floori((center.x + radius) / BUCKET), floori((center.z + radius) / BUCKET))
	for bx in range(b0.x, b1.x + 1):
		for bz in range(b0.y, b1.y + 1):
			var arr: PackedInt32Array = _buckets.get(Vector2i(bx, bz), PackedInt32Array())
			for i in arr:
				if _shown[i] == 0 or _detached[i] != 0:
					continue
				if _xforms[i].origin.distance_squared_to(center) <= r2:
					out.append({"index": i, "id": _ids[i], "transform": _xforms[i]})
	return out


func detach(index: int) -> Dictionary:
	if index < 0 or index >= _ids.size() or _detached[index] != 0:
		return {}
	_detached[index] = 1
	if _shown[index] != 0:
		_hide_instance(index)
		_active -= 1
	_set_shape_disabled(index, true)
	var id := _ids[index]
	prop_detached.emit(index, id)
	return {"id": id, "transform": _xforms[index]}


# ================================================================== extras
func get_prop_id(index: int) -> StringName:
	return _ids[index] if index >= 0 and index < _ids.size() else &""


func get_prop_transform(index: int) -> Transform3D:
	return _xforms[index] if index >= 0 and index < _ids.size() else Transform3D.IDENTITY


func is_detached(index: int) -> bool:
	return index >= 0 and index < _ids.size() and _detached[index] != 0


func is_present(index: int) -> bool:
	return index >= 0 and index < _ids.size() and _detached[index] == 0 and _shown[index] != 0


## Like query_radius but filtered to one prop id (empty id = all).
func query_radius_id(center: Vector3, radius: float, id: StringName) -> Array[Dictionary]:
	if id == &"":
		return query_radius(center, radius)
	var out: Array[Dictionary] = []
	for d in query_radius(center, radius):
		if d["id"] == id:
			out.append(d)
	return out


func set_density(prop_density: float, foliage_density: float) -> void:
	if is_equal_approx(prop_density, _prop_density) and is_equal_approx(foliage_density, _foliage_density):
		return
	_prop_density = prop_density
	_foliage_density = foliage_density
	if is_inside_tree():
		_rebuild_all()


func set_id_visible(id: StringName, on: bool) -> void:
	if on == not _hidden_ids.has(id):
		return
	if on:
		_hidden_ids.erase(id)
	else:
		_hidden_ids[id] = true
	if is_inside_tree():
		_rebuild_all()


func set_view_distance(d: float) -> void:
	_view_distance = d
	for g in _groups:
		_apply_ranges(g)


# ================================================================== internals
func _wants(i: int) -> bool:
	if _detached[i] != 0 or _hidden_ids.has(_ids[i]):
		return false
	var cat: StringName = PropCatalog.get_info(_ids[i]).get("cat", PropCatalog.CAT_STREET)
	var dens := _foliage_density if cat == PropCatalog.CAT_NATURE else _prop_density
	return _ranks[i] <= dens


func _create_group_nodes(g: Group) -> void:
	var mesh := WorldAssets.prop_mesh(g.id, g.variant)
	if mesh == null:
		mesh = Assets.get_mesh(g.id, g.variant)
	var mmi := MultiMeshInstance3D.new()
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.name = "MM_%s_%d" % [g.id, g.variant]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mmi.multimesh = mm
	g.mmi = mmi
	add_child(mmi)
	var lod := WorldAssets.prop_lod(g.id, 1)
	if lod != null and WorldAssets.TREE_IDS.has(g.id):
		var lmi := MultiMeshInstance3D.new()
		lmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		lmi.name = "MMLod_%s_%d" % [g.id, g.variant]
		var lmm := MultiMesh.new()
		lmm.transform_format = MultiMesh.TRANSFORM_3D
		lmm.mesh = lod
		lmi.multimesh = lmm
		g.lod_mmi = lmi
		add_child(lmi)
	_apply_ranges(g)


func _apply_ranges(g: Group) -> void:
	var size := PropCatalog.get_size(g.id)
	var big := size.y >= 4.5 or maxf(size.x, size.z) >= 3.5
	var medium := size.y >= 1.0 or maxf(size.x, size.z) >= 1.5
	var q := clampf(_view_distance / 650.0, 0.6, 1.6)
	var end := _view_distance if big else (160.0 * q if medium else 75.0 * q)
	g.mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if (big or medium) and size.y > 0.3 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if g.lod_mmi != null:
		g.mmi.visibility_range_end = TREE_LOD_DISTANCE
		g.mmi.visibility_range_end_margin = 4.0
		g.lod_mmi.visibility_range_begin = TREE_LOD_DISTANCE
		g.lod_mmi.visibility_range_begin_margin = 4.0
		g.lod_mmi.visibility_range_end = end
		g.lod_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	else:
		g.mmi.visibility_range_end = end
		g.mmi.visibility_range_end_margin = 6.0 if big else 3.0


func _rebuild_all() -> void:
	var inv := global_transform.affine_inverse()
	_active = 0
	for g in _groups:
		var shown := PackedInt32Array()
		for i in g.indices:
			if _wants(i):
				_slot[i] = shown.size()
				_shown[i] = 1
				shown.append(i)
			else:
				_slot[i] = -1
				_shown[i] = 0
		_active += shown.size()
		var buf := PackedFloat32Array()
		buf.resize(shown.size() * 12)
		var o := 0
		for i in shown:
			var t := inv * _xforms[i]
			var b := t.basis
			buf[o] = b.x.x
			buf[o + 1] = b.y.x
			buf[o + 2] = b.z.x
			buf[o + 3] = t.origin.x
			buf[o + 4] = b.x.y
			buf[o + 5] = b.y.y
			buf[o + 6] = b.z.y
			buf[o + 7] = t.origin.y
			buf[o + 8] = b.x.z
			buf[o + 9] = b.y.z
			buf[o + 10] = b.z.z
			buf[o + 11] = t.origin.z
			o += 12
		for mmi in [g.mmi, g.lod_mmi]:
			if mmi == null:
				continue
			var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
			mm.instance_count = shown.size()
			if shown.size() > 0:
				mm.buffer = buf
			(mmi as MultiMeshInstance3D).visible = shown.size() > 0
	_rebuild_collision()


func _hide_instance(i: int) -> void:
	var s := _slot[i]
	if s < 0:
		return
	var g := _groups[_group_of[i]]
	var hidden := Transform3D(ZERO_BASIS, (global_transform.affine_inverse() * _xforms[i]).origin)
	g.mmi.multimesh.set_instance_transform(s, hidden)
	if g.lod_mmi != null:
		g.lod_mmi.multimesh.set_instance_transform(s, hidden)
	_shown[i] = 0
	_slot[i] = -1


func _collides(id: StringName) -> bool:
	if NO_COLLISION.has(id) or not PropCatalog.is_physical(id):
		return false
	return PropCatalog.is_anchored(id) or PropCatalog.get_mass(id) >= 100.0


func _rebuild_collision() -> void:
	_free_bodies()
	if not is_inside_tree():
		return
	var space := get_world_3d().space
	for i in _ids.size():
		_shape_ref[i] = -1
		if _shown[i] == 0 or not _collides(_ids[i]):
			continue
		var shape := WorldAssets.prop_shape(_ids[i])
		if shape == null:
			continue
		var wx := _xforms[i]
		var cell := Vector2i(floori(wx.origin.x / BODY_CELL), floori(wx.origin.z / BODY_CELL))
		var body: RID = _bodies.get(cell, RID())
		if not body.is_valid():
			body = PhysicsServer3D.body_create()
			PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
			PhysicsServer3D.body_set_collision_layer(body, GameConst.LAYER_WORLD)
			PhysicsServer3D.body_set_collision_mask(body, 0)
			PhysicsServer3D.body_attach_object_instance_id(body, get_instance_id())
			PhysicsServer3D.body_set_space(body, space)
			PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D.IDENTITY)
			_bodies[cell] = body
		var shape_xf := Transform3D(wx.basis.orthonormalized(), wx.origin) * WorldAssets.prop_shape_xform(_ids[i])
		PhysicsServer3D.body_add_shape(body, shape.get_rid(), shape_xf)
		_shape_ref[i] = PhysicsServer3D.body_get_shape_count(body) - 1
		_shape_cell[i] = cell


func _set_shape_disabled(i: int, disabled: bool) -> void:
	var si := _shape_ref[i]
	if si < 0:
		return
	var body: RID = _bodies.get(_shape_cell[i], RID())
	if body.is_valid():
		PhysicsServer3D.body_set_shape_disabled(body, si, disabled)


func _free_bodies() -> void:
	for cell: Vector2i in _bodies:
		var rid: RID = _bodies[cell]
		if rid.is_valid():
			PhysicsServer3D.free_rid(rid)
	_bodies.clear()

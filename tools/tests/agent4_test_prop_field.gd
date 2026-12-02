extends Node3D
## TEST-ONLY PropField-like helper (Agent 2 contract, ARCHITECTURE §4): dormant props drawn by one
## MultiMesh per id. Add props with add_prop() before the node enters the tree.

var _ids: Array[StringName] = []
var _xforms: Array[Transform3D] = []
var _slot := PackedInt32Array()
var _detached := PackedByteArray()
var _mm := {}
var _bounds := AABB()


func add_prop(id: StringName, xform: Transform3D) -> void:
	_ids.append(id)
	_xforms.append(xform)


func _ready() -> void:
	var counts := {}
	_slot.resize(_ids.size())
	_detached.resize(_ids.size())
	for i in _ids.size():
		var id := _ids[i]
		_slot[i] = int(counts.get(id, 0))
		counts[id] = _slot[i] + 1
		_detached[i] = 0
		var p := _xforms[i].origin
		_bounds = AABB(p, Vector3.ZERO) if i == 0 else _bounds.expand(p)
	_bounds = _bounds.grow(8.0)
	for id: StringName in counts:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = Assets.get_mesh(id)
		mm.instance_count = int(counts[id])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		add_child(mmi)
		_mm[id] = mm
	for i in _ids.size():
		(_mm[_ids[i]] as MultiMesh).set_instance_transform(_slot[i], _xforms[i])
	WorldIndex.register_prop_field(self)


func _exit_tree() -> void:
	WorldIndex.unregister_prop_field(self)


func get_bounds_world() -> AABB:
	return global_transform * _bounds


func query_radius(center: Vector3, radius: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var r2 := radius * radius
	for i in _ids.size():
		if _detached[i] != 0:
			continue
		var p := global_transform * _xforms[i].origin
		if (p.x - center.x) * (p.x - center.x) + (p.z - center.z) * (p.z - center.z) <= r2:
			out.append({"index": i, "id": _ids[i], "transform": global_transform * _xforms[i]})
	return out


func detach(index: int) -> Dictionary:
	if index < 0 or index >= _ids.size() or _detached[index] != 0:
		return {}
	_detached[index] = 1
	var hidden := _xforms[index]
	hidden.origin.y = -500.0
	(_mm[_ids[index]] as MultiMesh).set_instance_transform(_slot[index], hidden)
	return {"id": _ids[index], "transform": global_transform * _xforms[index]}


func get_prop_count() -> int:
	return _ids.size()


func get_detached_count() -> int:
	var n := 0
	for d in _detached:
		n += d
	return n

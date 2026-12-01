class_name MeshBatch
extends RefCounted
## Accumulates triangle geometry grouped by material id and commits it as ONE ArrayMesh with a
## surface per material (one draw call per material). Pure data until `commit()`, so it is safe to
## fill and commit on WorkerThreadPool threads (RenderingServer queues resource creation).
##
## Winding follows Godot's front-face convention used by Assets.add_box: for a face with normal n,
## corners ordered (-u-v, +u-v, +u+v, -u+v) where u x v == -n, triangles (0,1,2) (0,2,3).

class Surf:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var t := PackedFloat32Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()

## World-space offset added to UVs so textures tile seamlessly across chunk borders.
var uv_offset := Vector2.ZERO
## Metres -> UV units (Assets convention: 1 UV unit == 2 m).
var uv_scale := 0.5

var _surfaces := {}   # StringName -> Surf


func is_empty() -> bool:
	return _surfaces.is_empty()


func get_vertex_count() -> int:
	var c := 0
	for k: StringName in _surfaces:
		c += (_surfaces[k] as Surf).v.size()
	return c


func _surf(mat: StringName) -> Surf:
	var s: Surf = _surfaces.get(mat)
	if s == null:
		s = Surf.new()
		_surfaces[mat] = s
	return s


## Generic quad. Winding is fixed automatically so that the face points along `normal`.
## `uv0..uv3` are explicit texture coordinates of a, b, c, d.
func add_quad_uv(mat: StringName, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3, uv0: Vector2, uv1: Vector2, uv2: Vector2, uv3: Vector2) -> void:
	var s := _surf(mat)
	var base := s.v.size()
	var tan := (b - a)
	if tan.length_squared() < 1e-8:
		tan = (c - b)
	tan = tan.normalized()
	s.v.append(a)
	s.v.append(b)
	s.v.append(c)
	s.v.append(d)
	s.uv.append(uv0)
	s.uv.append(uv1)
	s.uv.append(uv2)
	s.uv.append(uv3)
	for _i in 4:
		s.n.append(normal)
		s.t.append(tan.x)
		s.t.append(tan.y)
		s.t.append(tan.z)
		s.t.append(1.0)
	if (b - a).cross(c - a).dot(normal) < 0.0:
		s.idx.append(base)
		s.idx.append(base + 1)
		s.idx.append(base + 2)
		s.idx.append(base)
		s.idx.append(base + 2)
		s.idx.append(base + 3)
	else:
		s.idx.append(base)
		s.idx.append(base + 2)
		s.idx.append(base + 1)
		s.idx.append(base)
		s.idx.append(base + 3)
		s.idx.append(base + 2)


## Quad with planar UVs projected from world XZ (horizontal) or along its edges (vertical).
func add_quad(mat: StringName, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3) -> void:
	if absf(normal.y) > 0.7:
		add_quad_uv(mat, a, b, c, d, normal, _uv_xz(a), _uv_xz(b), _uv_xz(c), _uv_xz(d))
	else:
		var along := Vector3(-normal.z, 0.0, normal.x).normalized()
		add_quad_uv(mat, a, b, c, d, normal, _uv_wall(a, along), _uv_wall(b, along), _uv_wall(c, along), _uv_wall(d, along))


func _uv_xz(p: Vector3) -> Vector2:
	return Vector2(p.x + uv_offset.x, p.z + uv_offset.y) * uv_scale


func _uv_wall(p: Vector3, along: Vector3) -> Vector2:
	return Vector2(p.dot(along) + uv_offset.x * along.x + uv_offset.y * along.z, -p.y) * uv_scale


## Horizontal up-facing rectangle (local XZ rect) at height y.
func add_hrect(mat: StringName, r: Rect2, y: float) -> void:
	if r.size.x <= 0.001 or r.size.y <= 0.001:
		return
	var x0 := r.position.x
	var z0 := r.position.y
	var x1 := r.end.x
	var z1 := r.end.y
	add_quad(mat, Vector3(x0, y, z0), Vector3(x1, y, z0), Vector3(x1, y, z1), Vector3(x0, y, z1), Vector3.UP)


## Up-facing rectangle given by centre, half extents along `along` (unit XZ) and its perpendicular.
func add_hrect_oriented(mat: StringName, center: Vector3, along: Vector3, half_len: float, half_w: float) -> void:
	var side := Vector3(-along.z, 0.0, along.x)
	var a := center - along * half_len - side * half_w
	var b := center + along * half_len - side * half_w
	var c := center + along * half_len + side * half_w
	var d := center - along * half_len + side * half_w
	add_quad(mat, a, b, c, d, Vector3.UP)


## Vertical wall strip from p0 to p1 (ground points) between heights y0 and y1, facing `normal`.
func add_vstrip(mat: StringName, p0: Vector3, p1: Vector3, y0: float, y1: float, normal: Vector3) -> void:
	add_quad(mat, Vector3(p0.x, y0, p0.z), Vector3(p1.x, y0, p1.z), Vector3(p1.x, y1, p1.z), Vector3(p0.x, y1, p0.z), normal)


## Oriented box (xform basis may rotate; size is in box space). `skip_bottom` omits the hidden face.
func add_box(mat: StringName, xform: Transform3D, size: Vector3, skip_bottom := true) -> void:
	var h := size * 0.5
	var bx := xform.basis
	var faces: Array[Vector3] = [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
	for n: Vector3 in faces:
		if skip_bottom and n == Vector3.DOWN:
			continue
		var u: Vector3
		var w: Vector3
		if absf(n.y) > 0.5:
			u = Vector3.RIGHT
			w = Vector3.BACK
		elif absf(n.x) > 0.5:
			u = Vector3.BACK
			w = Vector3.UP
		else:
			u = Vector3.RIGHT
			w = Vector3.UP
		var c := n * h
		var du := u * h
		var dw := w * h
		var wn := (bx * n).normalized()
		add_quad(mat, xform * (c - du - dw), xform * (c + du - dw), xform * (c + du + dw), xform * (c - du + dw), wn)


## Triangular ridge (crop row / furrow): runs from p0 to p1 on the ground, `width` wide, `height` tall.
func add_ridge(mat: StringName, p0: Vector3, p1: Vector3, width: float, height: float) -> void:
	var along := (p1 - p0)
	along.y = 0.0
	if along.length_squared() < 1e-6:
		return
	along = along.normalized()
	var side_u := Vector3(-along.z, 0.0, along.x)
	var side := side_u * (width * 0.5)
	var top0 := p0 + Vector3(0.0, height, 0.0)
	var top1 := p1 + Vector3(0.0, height, 0.0)
	var n_left := (-side_u * height + Vector3.UP * (width * 0.5)).normalized()
	var n_right := (side_u * height + Vector3.UP * (width * 0.5)).normalized()
	add_quad(mat, p0 - side, p1 - side, top1, top0, n_left)
	add_quad(mat, p0 + side, top0, top1, p1 + side, n_right)


## Commits everything into a single ArrayMesh. `materials` maps material id -> Material.
## Returns null when nothing was added.
func commit(materials: Dictionary) -> ArrayMesh:
	if _surfaces.is_empty():
		return null
	var mesh := ArrayMesh.new()
	var keys: Array = _surfaces.keys()
	keys.sort()
	for k: StringName in keys:
		var s: Surf = _surfaces[k]
		if s.v.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = s.v
		arrays[Mesh.ARRAY_NORMAL] = s.n
		arrays[Mesh.ARRAY_TANGENT] = s.t
		arrays[Mesh.ARRAY_TEX_UV] = s.uv
		arrays[Mesh.ARRAY_INDEX] = s.idx
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var si := mesh.get_surface_count() - 1
		mesh.surface_set_name(si, String(k))
		var m: Material = materials.get(k)
		if m != null:
			mesh.surface_set_material(si, m)
	return mesh


## Surface index of a material id inside the committed mesh (surfaces are sorted by id), -1 if absent.
func surface_index_of(mat: StringName) -> int:
	var keys: Array = _surfaces.keys()
	keys.sort()
	var i := 0
	for k: StringName in keys:
		if (_surfaces[k] as Surf).v.is_empty():
			continue
		if k == mat:
			return i
		i += 1
	return -1

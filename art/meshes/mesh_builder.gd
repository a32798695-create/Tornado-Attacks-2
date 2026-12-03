class_name MeshBuilder
extends RefCounted
## Multi-surface procedural mesh builder used by every Agent 3 generator.
##
## * Pure data (packed arrays): safe to use on WorkerThreadPool threads.
## * Surfaces are keyed by a MATERIAL KEY (StringName, see MaterialLibrary); `commit(mats)` turns each
##   key into one ArrayMesh surface with `mats[key]` as its material.
## * Polygons are given COUNTER-CLOCKWISE around their OUTWARD normal (right-hand rule); the builder
##   flips the index order to Godot's clockwise front faces.
## * Vertex colour (`set_color`, sRGB in → stored linear) tints the material albedo; UVs of flat
##   faces are planar projections in MESH space measured in metres (textures tile continuously
##   across separate pieces), cylinders/lathes use (arc length, height) in metres.
## * `uv2` (optional, `track_uv2 = true`) carries per-vertex wind weights for foliage.

class Surf:
	extends RefCounted
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var c := PackedColorArray()
	var idx := PackedInt32Array()

## Current transform applied to every point (mesh space = xf * local).
var xf := Transform3D.IDENTITY
## Current per-vertex second UV (wind weights) — only stored when `track_uv2` is true.
var uv2 := Vector2.ZERO
var track_uv2 := false

var _nb := Basis.IDENTITY          # normal basis (inverse transpose of xf.basis)
var _col := Color(1, 1, 1, 1)      # current vertex colour (linear)
var _surfs: Dictionary = {}
var _order: Array[StringName] = []
var _stack: Array[Transform3D] = []
var _cur: Surf = null
var _cur_key: StringName = &""


func _init() -> void:
	set_surface(&"default")


# ---------------------------------------------------------------------------------- state
## Selects (creating if needed) the surface that receives the next primitives.
func set_surface(key: StringName) -> MeshBuilder:
	if key == _cur_key and _cur != null:
		return self
	if not _surfs.has(key):
		_surfs[key] = Surf.new()
		_order.append(key)
	_cur = _surfs[key]
	_cur_key = key
	return self


## Shorthand: select surface + colour in one call.
func use(key: StringName, col: Color = Color(1, 1, 1, 1)) -> MeshBuilder:
	set_surface(key)
	set_color(col)
	return self


## Vertex colour in sRGB (converted to linear for the shaders). Alpha is kept as is.
func set_color(col: Color) -> void:
	var a := col.a
	_col = col.srgb_to_linear()
	_col.a = a


func get_color_linear() -> Color:
	return _col


func set_transform(t: Transform3D) -> void:
	xf = t
	_nb = t.basis.inverse().transposed()


func push(t: Transform3D) -> void:
	_stack.append(xf)
	set_transform(xf * t)


func pop() -> void:
	if _stack.is_empty():
		set_transform(Transform3D.IDENTITY)
		return
	set_transform(_stack.pop_back())


func vertex_count() -> int:
	var total := 0
	for k: StringName in _order:
		total += (_surfs[k] as Surf).v.size()
	return total


func tri_count() -> int:
	var total := 0
	for k: StringName in _order:
		total += (_surfs[k] as Surf).idx.size() / 3
	return total


func is_empty() -> bool:
	return tri_count() == 0


# ---------------------------------------------------------------------------------- raw emit
func _vtx(s: Surf, p: Vector3, nrm: Vector3, uv: Vector2) -> void:
	s.v.append(p)
	s.n.append(nrm)
	s.uv.append(uv)
	s.c.append(_col)
	if track_uv2:
		s.uv2.append(uv2)


static func _planar_uv(p: Vector3, nrm: Vector3) -> Vector2:
	if absf(nrm.y) > 0.7:
		return Vector2(p.x, p.z)
	var tu := Vector3(nrm.z, 0.0, -nrm.x).normalized()
	return Vector2(p.dot(tu), -p.y)


## Flat triangle, CCW around the outward normal. Planar UVs.
func tri(a: Vector3, b: Vector3, c: Vector3) -> void:
	var s := _cur
	var wa := xf * a
	var wb := xf * b
	var wc := xf * c
	var nrm := (wb - wa).cross(wc - wa)
	if nrm.length_squared() < 1e-14:
		return
	nrm = nrm.normalized()
	var i := s.v.size()
	_vtx(s, wa, nrm, _planar_uv(wa, nrm))
	_vtx(s, wb, nrm, _planar_uv(wb, nrm))
	_vtx(s, wc, nrm, _planar_uv(wc, nrm))
	s.idx.append(i)
	s.idx.append(i + 2)
	s.idx.append(i + 1)


## Flat quad a,b,c,d CCW around the outward normal. Planar UVs (metres, mesh space).
func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var s := _cur
	var wa := xf * a
	var wb := xf * b
	var wc := xf * c
	var wd := xf * d
	var nrm := (wb - wa).cross(wc - wa) + (wc - wa).cross(wd - wa)
	if nrm.length_squared() < 1e-14:
		return
	nrm = nrm.normalized()
	var i := s.v.size()
	_vtx(s, wa, nrm, _planar_uv(wa, nrm))
	_vtx(s, wb, nrm, _planar_uv(wb, nrm))
	_vtx(s, wc, nrm, _planar_uv(wc, nrm))
	_vtx(s, wd, nrm, _planar_uv(wd, nrm))
	s.idx.append_array(PackedInt32Array([i, i + 2, i + 1, i, i + 3, i + 2]))


## Quad with explicit UVs (roofs: u along the eave, v up the slope).
func quad_uv(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2) -> void:
	var s := _cur
	var wa := xf * a
	var wb := xf * b
	var wc := xf * c
	var wd := xf * d
	var nrm := (wb - wa).cross(wc - wa) + (wc - wa).cross(wd - wa)
	if nrm.length_squared() < 1e-14:
		return
	nrm = nrm.normalized()
	var i := s.v.size()
	_vtx(s, wa, nrm, ua)
	_vtx(s, wb, nrm, ub)
	_vtx(s, wc, nrm, uc)
	_vtx(s, wd, nrm, ud)
	s.idx.append_array(PackedInt32Array([i, i + 2, i + 1, i, i + 3, i + 2]))


## Double-sided quad (thin sheets: glass panes, leaves, flags).
func quad2(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	quad(a, b, c, d)
	quad(d, c, b, a)


## Triangle with explicit per-vertex normals (smooth surfaces).
func tri_n(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, ua: Vector2, ub: Vector2, uc: Vector2) -> void:
	var s := _cur
	var i := s.v.size()
	_vtx(s, xf * a, (_nb * na).normalized(), ua)
	_vtx(s, xf * b, (_nb * nb).normalized(), ub)
	_vtx(s, xf * c, (_nb * nc).normalized(), uc)
	s.idx.append(i)
	s.idx.append(i + 2)
	s.idx.append(i + 1)


# ---------------------------------------------------------------------------------- boxes
## Axis-aligned (in current xf) box centred at `c`.
func box(c: Vector3, size: Vector3) -> void:
	var h := size * 0.5
	var x0 := c.x - h.x
	var x1 := c.x + h.x
	var y0 := c.y - h.y
	var y1 := c.y + h.y
	var z0 := c.z - h.z
	var z1 := c.z + h.z
	quad(Vector3(x0, y0, z1), Vector3(x1, y0, z1), Vector3(x1, y1, z1), Vector3(x0, y1, z1))   # +Z
	quad(Vector3(x1, y0, z0), Vector3(x0, y0, z0), Vector3(x0, y1, z0), Vector3(x1, y1, z0))   # -Z
	quad(Vector3(x1, y0, z1), Vector3(x1, y0, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1))   # +X
	quad(Vector3(x0, y0, z0), Vector3(x0, y0, z1), Vector3(x0, y1, z1), Vector3(x0, y1, z0))   # -X
	quad(Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x0, y1, z0))   # +Y
	quad(Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3(x0, y0, z1))   # -Y


## Box with optional faces skipped. mask bits: 1 +Z, 2 -Z, 4 +X, 8 -X, 16 +Y, 32 -Y (bit set = skip).
func box_open(c: Vector3, size: Vector3, skip_mask: int) -> void:
	var h := size * 0.5
	var x0 := c.x - h.x
	var x1 := c.x + h.x
	var y0 := c.y - h.y
	var y1 := c.y + h.y
	var z0 := c.z - h.z
	var z1 := c.z + h.z
	if skip_mask & 1 == 0:
		quad(Vector3(x0, y0, z1), Vector3(x1, y0, z1), Vector3(x1, y1, z1), Vector3(x0, y1, z1))
	if skip_mask & 2 == 0:
		quad(Vector3(x1, y0, z0), Vector3(x0, y0, z0), Vector3(x0, y1, z0), Vector3(x1, y1, z0))
	if skip_mask & 4 == 0:
		quad(Vector3(x1, y0, z1), Vector3(x1, y0, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1))
	if skip_mask & 8 == 0:
		quad(Vector3(x0, y0, z0), Vector3(x0, y0, z1), Vector3(x0, y1, z1), Vector3(x0, y1, z0))
	if skip_mask & 16 == 0:
		quad(Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x0, y1, z0))
	if skip_mask & 32 == 0:
		quad(Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3(x0, y0, z1))


## Box from min corner to max corner.
func box_mm(mn: Vector3, mx: Vector3) -> void:
	box((mn + mx) * 0.5, mx - mn)


## Oriented box: centre, size and rotation basis (applied inside the current xf).
func box_basis(c: Vector3, size: Vector3, b: Basis) -> void:
	push(Transform3D(b, c))
	box(Vector3.ZERO, size)
	pop()


## Long thin box from point a to point b (beams, rails, legs). `up` orients the cross-section.
func beam(a: Vector3, b: Vector3, w: float, h: float, up: Vector3 = Vector3.UP) -> void:
	var d := b - a
	var l := d.length()
	if l < 1e-5:
		return
	var z := d / l
	var upv := up
	if absf(z.dot(upv)) > 0.98:
		upv = Vector3.RIGHT if absf(z.dot(Vector3.RIGHT)) < 0.9 else Vector3.BACK
	var x := upv.cross(z).normalized()
	var y := z.cross(x).normalized()
	push(Transform3D(Basis(x, y, z), (a + b) * 0.5))
	box(Vector3.ZERO, Vector3(w, h, l))
	pop()


# ---------------------------------------------------------------------------------- round shapes
static func _frame_from_axis(axis: Vector3) -> Basis:
	var y := axis.normalized()
	var ref := Vector3.BACK if absf(y.dot(Vector3.BACK)) < 0.9 else Vector3.RIGHT
	var x := ref.cross(y).normalized()
	# z = y × x: the angle parameter then runs so that the index orders used by cylinder(),
	# lathe(), torus() and discs give Godot (clockwise) front faces on the outside.
	var z := y.cross(x).normalized()
	return Basis(x, y, z)


## Cylinder / cone frustum from p0 (radius r0) to p1 (radius r1). Smooth sides, flat caps.
func cylinder(p0: Vector3, p1: Vector3, r0: float, r1: float, segs: int, cap0: bool = true, cap1: bool = true) -> void:
	var axis := p1 - p0
	var length := axis.length()
	if length < 1e-6:
		return
	var b := _frame_from_axis(axis)
	var s := _cur
	segs = maxi(segs, 3)
	var slope := (r0 - r1) / length
	var base := s.v.size()
	var ravg := (r0 + r1) * 0.5
	for i in segs + 1:
		var a := TAU * float(i) / float(segs)
		var radial := b.x * cos(a) + b.z * sin(a)
		var nrm := (radial + b.y * slope).normalized()
		var u := a * ravg
		_vtx(s, xf * (p0 + radial * r0), (_nb * nrm).normalized(), Vector2(u, 0.0))
		_vtx(s, xf * (p1 + radial * r1), (_nb * nrm).normalized(), Vector2(u, -length))
	for i in segs:
		var k := base + i * 2
		# CCW outward: (k, k+2, k+3, k+1) -> flipped for Godot
		s.idx.append_array(PackedInt32Array([k, k + 3, k + 2, k, k + 1, k + 3]))
	if cap0 and r0 > 1e-4:
		_disc_raw(p0, -b.y, b, r0, segs)
	if cap1 and r1 > 1e-4:
		_disc_raw(p1, b.y, b, r1, segs)


func _disc_raw(c: Vector3, nrm_local: Vector3, b: Basis, r: float, segs: int) -> void:
	var s := _cur
	var wn := (_nb * nrm_local).normalized()
	var base := s.v.size()
	var wc := xf * c
	_vtx(s, wc, wn, _planar_uv(wc, wn))
	for i in segs:
		var a := TAU * float(i) / float(segs)
		var p := xf * (c + (b.x * cos(a) + b.z * sin(a)) * r)
		_vtx(s, p, wn, _planar_uv(p, wn))
	var flip := nrm_local.dot(b.y) > 0.0
	for i in segs:
		var i0 := base + 1 + i
		var i1 := base + 1 + (i + 1) % segs
		if flip:
			s.idx.append_array(PackedInt32Array([base, i1, i0]))
		else:
			s.idx.append_array(PackedInt32Array([base, i0, i1]))


## Flat disc facing `nrm` (in current xf).
func disc(c: Vector3, nrm: Vector3, r: float, segs: int) -> void:
	var b := _frame_from_axis(nrm)
	_disc_raw(c, nrm.normalized(), b, r, segs)


## UV ellipsoid (smooth). radii per axis; rings >= 2, segs >= 3.
func ellipsoid(c: Vector3, radii: Vector3, segs: int, rings: int) -> void:
	var s := _cur
	var base := s.v.size()
	for j in rings + 1:
		var t := PI * float(j) / float(rings)
		var sy := cos(t)
		var sr := sin(t)
		for i in segs + 1:
			var a := TAU * float(i) / float(segs)
			var unit := Vector3(cos(a) * sr, sy, sin(a) * sr)
			var p := c + unit * radii
			var nrm := Vector3(unit.x / maxf(radii.x, 1e-4), unit.y / maxf(radii.y, 1e-4), unit.z / maxf(radii.z, 1e-4)).normalized()
			_vtx(s, xf * p, (_nb * nrm).normalized(), Vector2(a * radii.x, t * radii.y))
	var row := segs + 1
	for j in rings:
		for i in segs:
			var k := base + j * row + i
			# grid (j,i) top-down; outward CCW is (k, k+1, k+row+1, k+row) seen from outside → flip
			s.idx.append_array(PackedInt32Array([k, k + row + 1, k + 1, k, k + row, k + row + 1]))


## Irregular rock/foliage blob: ellipsoid with per-vertex radial noise. `smooth_to` blends the
## normals towards the direction from `normal_center` (foliage crowns get soft, rounded shading).
func blob(c: Vector3, radii: Vector3, segs: int, rings: int, rng: RandomNumberGenerator, jitter: float, normal_center: Vector3 = Vector3.INF, smooth_to: float = 0.0) -> void:
	var s := _cur
	var base := s.v.size()
	var row := segs + 1
	var offs := PackedFloat32Array()
	offs.resize(row * (rings + 1))
	for j in rings + 1:
		for i in segs:
			offs[j * row + i] = 1.0 + rng.randf_range(-jitter, jitter)
		offs[j * row + segs] = offs[j * row]
	# poles share one offset so the mesh stays closed
	for i in row:
		offs[i] = offs[0]
		offs[rings * row + i] = offs[rings * row]
	var pts := PackedVector3Array()
	pts.resize(row * (rings + 1))
	for j in rings + 1:
		var t := PI * float(j) / float(rings)
		for i in row:
			var a := TAU * float(i) / float(segs)
			var unit := Vector3(cos(a) * sin(t), cos(t), sin(a) * sin(t))
			pts[j * row + i] = c + unit * radii * offs[j * row + i]
	for j in rings + 1:
		for i in row:
			var p := pts[j * row + i]
			var nrm: Vector3
			if j == 0:
				nrm = Vector3.UP
			elif j == rings:
				nrm = Vector3.DOWN
			else:
				var il := (i - 1 + segs) % segs
				var ir := (i + 1) % segs
				var du := pts[j * row + ir] - pts[j * row + il]
				var dv := pts[(j + 1) * row + i] - pts[(j - 1) * row + i]
				nrm = dv.cross(du).normalized()
				if nrm.dot(p - c) < 0.0:
					nrm = -nrm
			if smooth_to > 0.0:
				var sc := c if normal_center == Vector3.INF else normal_center
				nrm = nrm.lerp((p - sc).normalized(), smooth_to).normalized()
			_vtx(s, xf * p, (_nb * nrm).normalized(), Vector2(float(i) / float(segs) * 3.0 * radii.x, float(j) / float(rings) * 2.0 * radii.y))
	for j in rings:
		for i in segs:
			var k := base + j * row + i
			s.idx.append_array(PackedInt32Array([k, k + row + 1, k + 1, k, k + row, k + row + 1]))


## Torus around `axis` through `c` (tyres, rings). R = major radius, r = tube radius.
func torus(c: Vector3, axis: Vector3, big_r: float, small_r: float, segs: int, sides: int) -> void:
	var b := _frame_from_axis(axis)
	var s := _cur
	var base := s.v.size()
	for i in segs + 1:
		var a := TAU * float(i) / float(segs)
		var radial := b.x * cos(a) + b.z * sin(a)
		for j in sides + 1:
			var t := TAU * float(j) / float(sides)
			var nrm := radial * cos(t) + b.y * sin(t)
			var p := c + radial * big_r + nrm * small_r
			_vtx(s, xf * p, (_nb * nrm).normalized(), Vector2(a * big_r, t * small_r))
	var row := sides + 1
	for i in segs:
		for j in sides:
			var k := base + i * row + j
			s.idx.append_array(PackedInt32Array([k, k + 1, k + row + 1, k, k + row + 1, k + row]))


## Surface of revolution around `axis` through `c`: profile = Array of Vector2(radius, height).
## Smooth normals computed from the profile. Profile goes from bottom to top.
func lathe(c: Vector3, axis: Vector3, profile: PackedVector2Array, segs: int, cap_bottom: bool = false, cap_top: bool = false) -> void:
	var b := _frame_from_axis(axis)
	var s := _cur
	var base := s.v.size()
	var n_p := profile.size()
	var pn := PackedVector2Array()
	pn.resize(n_p)
	for k in n_p:
		var prev := profile[maxi(k - 1, 0)]
		var next := profile[mini(k + 1, n_p - 1)]
		var d := next - prev
		pn[k] = Vector2(d.y, -d.x).normalized()
	var vacc := PackedFloat32Array()
	vacc.resize(n_p)
	var acc := 0.0
	for k in n_p:
		if k > 0:
			acc += profile[k].distance_to(profile[k - 1])
		vacc[k] = acc
	for i in segs + 1:
		var a := TAU * float(i) / float(segs)
		var radial := b.x * cos(a) + b.z * sin(a)
		for k in n_p:
			var pr := profile[k]
			var p := c + radial * pr.x + b.y * pr.y
			var nrm := radial * pn[k].x + b.y * pn[k].y
			_vtx(s, xf * p, (_nb * nrm).normalized(), Vector2(a * maxf(pr.x, 0.05), -vacc[k]))
	for i in segs:
		for k in n_p - 1:
			var i0 := base + i * n_p + k
			var i1 := base + (i + 1) * n_p + k
			s.idx.append_array(PackedInt32Array([i0, i1 + 1, i1, i0, i0 + 1, i1 + 1]))
	if cap_bottom and profile[0].x > 1e-4:
		_disc_raw(c + b.y * profile[0].y, -b.y, b, profile[0].x, segs)
	if cap_top and profile[n_p - 1].x > 1e-4:
		_disc_raw(c + b.y * profile[n_p - 1].y, b.y, b, profile[n_p - 1].x, segs)


## Polygon (XY, CCW seen from +Z) extruded from z0 to z1 along +Z (sign boards, gable ends...).
func prism(poly: PackedVector2Array, z0: float, z1: float, sides: bool = true) -> void:
	var tris := Geometry2D.triangulate_polygon(poly)
	if tris.is_empty():
		return
	var n_p := poly.size()
	for k in range(0, tris.size(), 3):
		var a := poly[tris[k]]
		var b := poly[tris[k + 1]]
		var c := poly[tris[k + 2]]
		var area := (b - a).cross(c - a)
		if area < 0.0:
			var t := b
			b = c
			c = t
		tri(Vector3(a.x, a.y, z1), Vector3(b.x, b.y, z1), Vector3(c.x, c.y, z1))
		tri(Vector3(a.x, a.y, z0), Vector3(c.x, c.y, z0), Vector3(b.x, b.y, z0))
	if not sides:
		return
	var ccw := _poly_area(poly) > 0.0
	for k in n_p:
		var p := poly[k]
		var q := poly[(k + 1) % n_p]
		if ccw:
			quad(Vector3(p.x, p.y, z0), Vector3(q.x, q.y, z0), Vector3(q.x, q.y, z1), Vector3(p.x, p.y, z1))
		else:
			quad(Vector3(q.x, q.y, z0), Vector3(p.x, p.y, z0), Vector3(p.x, p.y, z1), Vector3(q.x, q.y, z1))


static func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for k in poly.size():
		var p := poly[k]
		var q := poly[(k + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5


## Smooth loft through `rings` (each PackedVector3Array with the same point count, already in
## local space). closed_ring: last point connects to the first. Outward side is detected
## automatically from each section's centroid. Optional end caps (fans around the centroid).
## `ring_colors` (optional, one Color per ring point, sRGB) overrides the current colour.
func loft(rings: Array[PackedVector3Array], closed_ring: bool, cap_start: bool, cap_end: bool, ring_colors: PackedColorArray = PackedColorArray()) -> void:
	var nr := rings.size()
	if nr < 2:
		return
	var m := rings[0].size()
	var s := _cur
	var cents := PackedVector3Array()
	cents.resize(nr)
	for r in nr:
		var acc := Vector3.ZERO
		for p in rings[r]:
			acc += p
		cents[r] = acc / float(m)
	var segs := m if closed_ring else m - 1
	# orientation test on the first non-degenerate quad
	var flip := false
	var found := false
	for r in nr - 1:
		if found:
			break
		for i in segs:
			var j := (i + 1) % m
			var a := rings[r][i]
			var b := rings[r + 1][i]
			var c := rings[r + 1][j]
			var nn := (b - a).cross(c - a)
			if nn.length_squared() > 1e-10:
				var mid := (a + c) * 0.5
				var outward := mid - (cents[r] + cents[r + 1]) * 0.5
				flip = nn.dot(outward) < 0.0
				found = true
				break
	# smooth normals: accumulate face normals per grid vertex
	var normals := PackedVector3Array()
	normals.resize(nr * m)
	for r in nr - 1:
		for i in segs:
			var j := (i + 1) % m
			var a := rings[r][i]
			var b := rings[r + 1][i]
			var c := rings[r + 1][j]
			var d := rings[r][j]
			var fn := (b - a).cross(c - a) + (c - a).cross(d - a)
			if flip:
				fn = -fn
			normals[r * m + i] += fn
			normals[(r + 1) * m + i] += fn
			normals[(r + 1) * m + j] += fn
			normals[r * m + j] += fn
	var base := s.v.size()
	var saved := _col
	var vacc := 0.0
	for r in nr:
		if r > 0:
			vacc += cents[r].distance_to(cents[r - 1])
		var uacc := 0.0
		for i in m:
			if i > 0:
				uacc += rings[r][i].distance_to(rings[r][i - 1])
			if not ring_colors.is_empty():
				set_color(ring_colors[i % ring_colors.size()])
			var nrm := normals[r * m + i]
			if nrm.length_squared() < 1e-12:
				nrm = (rings[r][i] - cents[r])
			_vtx(s, xf * rings[r][i], (_nb * nrm).normalized(), Vector2(uacc, -vacc))
	_col = saved
	for r in nr - 1:
		for i in segs:
			var j := (i + 1) % m
			var a := base + r * m + i
			var b := base + (r + 1) * m + i
			var c := base + (r + 1) * m + j
			var d := base + r * m + j
			if flip:
				s.idx.append_array(PackedInt32Array([a, b, c, a, c, d]))
			else:
				s.idx.append_array(PackedInt32Array([a, c, b, a, d, c]))
	if cap_start:
		_fan_cap(rings[0], cents[0], cents[0] - cents[1])
	if cap_end:
		_fan_cap(rings[nr - 1], cents[nr - 1], cents[nr - 1] - cents[nr - 2])


func _fan_cap(ring: PackedVector3Array, cent: Vector3, outward: Vector3) -> void:
	var m := ring.size()
	for i in m:
		var a := ring[i]
		var b := ring[(i + 1) % m]
		var nn := (a - cent).cross(b - cent)
		if nn.length_squared() < 1e-12:
			continue
		if nn.dot(outward) >= 0.0:
			tri(cent, a, b)
		else:
			tri(cent, b, a)


# ---------------------------------------------------------------------------------- post-process
## Appends every surface of `other` (transformed by `t`).
func append(other: MeshBuilder, t: Transform3D = Transform3D.IDENTITY) -> void:
	var nb := t.basis.inverse().transposed()
	for key: StringName in other._order:
		var src: Surf = other._surfs[key]
		if src.idx.is_empty():
			continue
		set_surface(key)
		var s := _cur
		var base := s.v.size()
		for i in src.v.size():
			s.v.append(t * src.v[i])
			s.n.append((nb * src.n[i]).normalized())
			s.uv.append(src.uv[i])
			s.c.append(src.c[i])
			if track_uv2:
				s.uv2.append(src.uv2[i] if i < src.uv2.size() else Vector2.ZERO)
		for k in src.idx:
			s.idx.append(base + k)


## Moves every surface into one surface `key` (far LODs: a single draw call).
func merge_all_into(key: StringName) -> void:
	var merged := Surf.new()
	for k: StringName in _order:
		var src: Surf = _surfs[k]
		var base := merged.v.size()
		merged.v.append_array(src.v)
		merged.n.append_array(src.n)
		merged.uv.append_array(src.uv)
		merged.c.append_array(src.c)
		merged.uv2.append_array(src.uv2)
		for i in src.idx:
			merged.idx.append(base + i)
	_surfs.clear()
	_order.clear()
	_surfs[key] = merged
	_order.append(key)
	_cur = merged
	_cur_key = key


## Crumples the mesh: displaces vertices with 3D noise, then re-shades it flat (wrecks, rubble).
## `weight` (optional Callable(Vector3) -> float) scales the displacement per position.
func crumple(noise: FastNoiseLite, amplitude: float, weight: Callable = Callable()) -> void:
	for key: StringName in _order:
		var s: Surf = _surfs[key]
		# weld positions so shared corners move together
		for i in s.v.size():
			var p := s.v[i]
			var w := 1.0 if not weight.is_valid() else float(weight.call(p))
			var d := Vector3(noise.get_noise_3d(p.x * 3.1, p.y * 3.1, p.z * 3.1), noise.get_noise_3d(p.y * 2.7 + 11.0, p.z * 2.7, p.x * 2.7), noise.get_noise_3d(p.z * 2.9 - 7.0, p.x * 2.9, p.y * 2.9))
			s.v[i] = p + d * amplitude * w
		_flatten(s)


func _flatten(s: Surf) -> void:
	var nv := PackedVector3Array()
	var nn := PackedVector3Array()
	var nuv := PackedVector2Array()
	var nuv2 := PackedVector2Array()
	var nc := PackedColorArray()
	var ni := PackedInt32Array()
	var has2 := s.uv2.size() == s.v.size()
	for k in range(0, s.idx.size(), 3):
		var i0 := s.idx[k]
		var i1 := s.idx[k + 1]
		var i2 := s.idx[k + 2]
		var a := s.v[i0]
		var b := s.v[i1]
		var c := s.v[i2]
		# Godot order is clockwise: outward normal = (c-a) x (b-a)
		var fn := (c - a).cross(b - a).normalized()
		var base := nv.size()
		for ii in [i0, i1, i2]:
			var vi: int = ii
			nv.append(s.v[vi])
			nn.append(fn)
			nuv.append(s.uv[vi])
			nc.append(s.c[vi])
			if has2:
				nuv2.append(s.uv2[vi])
		ni.append(base)
		ni.append(base + 1)
		ni.append(base + 2)
	s.v = nv
	s.n = nn
	s.uv = nuv
	s.uv2 = nuv2
	s.c = nc
	s.idx = ni


## Multiplies the vertex colours of every surface by `f` (RGB only) — scorch, dirt.
func darken_by_noise(noise: FastNoiseLite, strength: float, tint: Color) -> void:
	var lt := tint.srgb_to_linear()
	for key: StringName in _order:
		var s: Surf = _surfs[key]
		for i in s.c.size():
			var p := s.v[i]
			var f := clampf(noise.get_noise_3d(p.x * 1.7, p.y * 1.7, p.z * 1.7) * 0.5 + 0.5, 0.0, 1.0)
			var c := s.c[i]
			var t := clampf(strength * (0.45 + f), 0.0, 1.0)
			s.c[i] = Color(lerpf(c.r, lt.r, t), lerpf(c.g, lt.g, t), lerpf(c.b, lt.b, t), c.a)


## Wind bend weight (uv2.x) from vertex height: pow(clamp(y / height), exponent). Keeps uv2.y
## (per-primitive flutter weight). Used by tree generators after building.
func set_bend_from_height(height: float, exponent: float) -> void:
	for key: StringName in _order:
		var s: Surf = _surfs[key]
		if s.uv2.size() != s.v.size():
			continue
		for i in s.v.size():
			var w := pow(clampf(s.v[i].y / maxf(height, 0.01), 0.0, 1.0), exponent)
			s.uv2[i] = Vector2(w, s.uv2[i].y)


## Removes a surface (wrecks have no glass).
func drop_surface(key: StringName) -> void:
	if _surfs.has(key):
		_surfs.erase(key)
		_order.erase(key)
		if _cur_key == key:
			_cur = null
			_cur_key = &""
			set_surface(&"default")


func has_surface(key: StringName) -> bool:
	return _surfs.has(key) and not (_surfs[key] as Surf).idx.is_empty()


func get_aabb() -> AABB:
	var first := true
	var box_out := AABB()
	for key: StringName in _order:
		var s: Surf = _surfs[key]
		for p in s.v:
			if first:
				box_out = AABB(p, Vector3.ZERO)
				first = false
			else:
				box_out = box_out.expand(p)
	return box_out


# ---------------------------------------------------------------------------------- commit
## Builds the ArrayMesh: one surface per non-empty key, material = mats[key] (or mats[&"default"]).
func commit(mats: Dictionary, into: ArrayMesh = null) -> ArrayMesh:
	var mesh := into if into != null else ArrayMesh.new()
	for key: StringName in _order:
		var s: Surf = _surfs[key]
		if s.idx.is_empty():
			continue
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = s.v
		arr[Mesh.ARRAY_NORMAL] = s.n
		arr[Mesh.ARRAY_TEX_UV] = s.uv
		arr[Mesh.ARRAY_COLOR] = s.c
		if track_uv2 and s.uv2.size() == s.v.size():
			arr[Mesh.ARRAY_TEX_UV2] = s.uv2
		arr[Mesh.ARRAY_INDEX] = s.idx
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var si := mesh.get_surface_count() - 1
		var mat: Material = mats.get(key, mats.get(&"default", null))
		if mat != null:
			mesh.surface_set_material(si, mat)
		mesh.surface_set_name(si, String(key))
	return mesh


## Convex hull points of everything built so far (for ConvexPolygonShape3D colliders).
func all_points() -> PackedVector3Array:
	var out := PackedVector3Array()
	for key: StringName in _order:
		out.append_array((_surfs[key] as Surf).v)
	return out

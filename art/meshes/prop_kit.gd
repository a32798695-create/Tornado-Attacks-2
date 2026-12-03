class_name PropKit
extends RefCounted
## Base of the prop generators (StreetProps, NatureProps, InteriorProps, DebrisProps).
## One instance per mesh build → no shared state → safe on worker threads.
## Conventions: pivot bottom centre, +Y up, front +Z, metres.

var b := MeshBuilder.new()
var lod: int = 0
var variant: int = 0
var rng := RandomNumberGenerator.new()
## Vertex alpha written with every colour: 1 = gets wet in the rain, 0 = indoor.
var wet: float = 1.0

const PIXEL_FONT := {
	"S": ["111", "100", "111", "001", "111"], "T": ["111", "010", "010", "010", "010"],
	"O": ["111", "101", "101", "101", "111"], "P": ["111", "101", "111", "100", "100"],
	"B": ["110", "101", "110", "101", "110"], "U": ["101", "101", "101", "101", "111"],
	"A": ["010", "101", "111", "101", "101"], "R": ["110", "101", "110", "101", "101"],
	"E": ["111", "100", "110", "100", "111"], "N": ["101", "111", "111", "111", "101"],
	"Y": ["101", "101", "010", "010", "010"], "L": ["100", "100", "100", "100", "111"],
	"D": ["110", "101", "101", "101", "110"], "I": ["111", "010", "010", "010", "111"],
	"G": ["111", "100", "101", "101", "111"], "M": ["101", "111", "111", "101", "101"],
	"F": ["111", "100", "110", "100", "100"], "0": ["111", "101", "101", "101", "111"],
	"3": ["111", "001", "111", "001", "111"], "5": ["111", "100", "111", "001", "111"],
	"4": ["101", "101", "111", "001", "001"], "1": ["010", "110", "010", "010", "111"],
	"2": ["111", "001", "111", "100", "111"], "6": ["111", "100", "111", "101", "111"],
	"C": ["111", "100", "100", "100", "111"], "H": ["101", "101", "111", "101", "101"],
	"K": ["101", "110", "100", "110", "101"], "X": ["101", "101", "010", "101", "101"],
}


func setup(p_variant: int, p_lod: int, seed_value: int, indoor: bool) -> void:
	variant = p_variant
	lod = clampi(p_lod, 0, 2)
	rng.seed = seed_value
	wet = 0.0 if indoor else 1.0


## Selects surface `key` and colour `col` (sRGB) for the following primitives.
func c(key: StringName, col: Color) -> void:
	b.set_surface(key)
	b.set_color(Color(col.r, col.g, col.b, wet))


## Segment count for the current LOD.
func sg(n: int) -> int:
	if lod == 0:
		return n
	if lod == 1:
		return maxi(n >> 1, 6)
	return maxi(n >> 2, 4)


func hi() -> bool:
	return lod == 0


func cyl(p0: Vector3, p1: Vector3, r0: float, r1: float, n: int, caps: bool = true) -> void:
	b.cylinder(p0, p1, r0, r1, sg(n), caps, caps)


func vcyl(x: float, z: float, y0: float, y1: float, r: float, n: int, caps: bool = true) -> void:
	b.cylinder(Vector3(x, y0, z), Vector3(x, y1, z), r, r, sg(n), caps, caps)


func bx(center: Vector3, size: Vector3) -> void:
	b.box(center, size)


func bmm(mn: Vector3, mx: Vector3) -> void:
	b.box_mm(mn, mx)


func lathe(center: Vector3, profile: PackedVector2Array, n: int, cap_bottom: bool = false, cap_top: bool = false, axis: Vector3 = Vector3.UP) -> void:
	b.lathe(center, axis, profile, sg(n), cap_bottom, cap_top)


## Box with chamfered (soft, smooth-shaded) edges: cushions, appliance bodies, mattresses.
func soft_box(center: Vector3, size: Vector3, bev: float) -> void:
	var hx := size.x * 0.5
	var hz := size.z * 0.5
	var y0 := center.y - size.y * 0.5
	var y1 := center.y + size.y * 0.5
	bev = minf(bev, minf(minf(hx, hz), size.y * 0.5) * 0.9)
	if lod >= 2 or bev < 0.004:
		bx(center, size)
		return
	var rings: Array[PackedVector3Array] = [
		_soft_ring(center, hx, hz, y0, bev, bev),
		_soft_ring(center, hx, hz, y0 + bev, 0.0, bev),
		_soft_ring(center, hx, hz, y1 - bev, 0.0, bev),
		_soft_ring(center, hx, hz, y1, bev, bev),
	]
	b.loft(rings, true, true, true)


func _soft_ring(cn: Vector3, hx: float, hz: float, y: float, inset: float, k: float) -> PackedVector3Array:
	var x0 := -hx + inset
	var x1 := hx - inset
	var z0 := -hz + inset
	var z1 := hz - inset
	var kk := minf(k, minf(x1 - x0, z1 - z0) * 0.45)
	var o := Vector3(cn.x, y, cn.z)
	return PackedVector3Array([
		o + Vector3(x1, 0.0, z0 + kk), o + Vector3(x1, 0.0, z1 - kk), o + Vector3(x1 - kk, 0.0, z1), o + Vector3(x0 + kk, 0.0, z1),
		o + Vector3(x0, 0.0, z1 - kk), o + Vector3(x0, 0.0, z0 + kk), o + Vector3(x0 + kk, 0.0, z0), o + Vector3(x1 - kk, 0.0, z0),
	])


## Flat quad facing +Z (in the current transform) — sign faces, labels, screens.
func face_z(x0: float, y0: float, x1: float, y1: float, z: float) -> void:
	b.quad(Vector3(x0, y0, z), Vector3(x1, y0, z), Vector3(x1, y1, z), Vector3(x0, y1, z))


## Flat quad facing −Z.
func face_nz(x0: float, y0: float, x1: float, y1: float, z: float) -> void:
	b.quad(Vector3(x1, y0, z), Vector3(x0, y0, z), Vector3(x0, y1, z), Vector3(x1, y1, z))


## Flat quad facing +Y.
func face_y(x0: float, z0: float, x1: float, z1: float, y: float) -> void:
	b.quad(Vector3(x0, y, z1), Vector3(x1, y, z1), Vector3(x1, y, z0), Vector3(x0, y, z0))


## Blocky pixel text on a +Z facing plane, centred at (cx, cy). `px` = pixel size.
func pixel_text(text: String, cx: float, cy: float, z: float, px: float) -> void:
	if lod >= 2:
		return
	var n := text.length()
	var w := float(n) * 4.0 * px - px
	var x := cx - w * 0.5
	for ch_i in n:
		var ch := text.substr(ch_i, 1)
		if PIXEL_FONT.has(ch):
			var rows: Array = PIXEL_FONT[ch]
			for r in 5:
				var row: String = rows[r]
				for col_i in 3:
					if row.substr(col_i, 1) == "1":
						var px0 := x + float(col_i) * px
						var py1 := cy + 2.5 * px - float(r) * px
						face_z(px0, py1 - px, px0 + px, py1, z)
		x += 4.0 * px


## Random "printed text" bars (shop signs, labels, ads).
func text_bars(x0: float, x1: float, y: float, h: float, z: float) -> void:
	if lod >= 2:
		return
	var x := x0
	while x < x1 - 0.02:
		var w := rng.randf_range(0.03, 0.12) * h * 8.0
		w = minf(w, x1 - x)
		face_z(x, y - h * 0.5, x + w, y + h * 0.5, z)
		x += w + h * rng.randf_range(0.3, 0.9)


## Small wheel/caster along X axis.
func wheel_x(center: Vector3, r: float, w: float, tyre: Color, hub: Color) -> void:
	c(&"vc_rubber", tyre)
	b.cylinder(center + Vector3(-w * 0.5, 0, 0), center + Vector3(w * 0.5, 0, 0), r, r, sg(14), true, true)
	if hi():
		c(&"vc_metal", hub)
		b.cylinder(center + Vector3(-w * 0.55, 0, 0), center + Vector3(w * 0.55, 0, 0), r * 0.45, r * 0.45, sg(10), true, true)


## Hanging-down post with square tube section.
func square_post(x: float, z: float, y0: float, y1: float, s: float) -> void:
	bmm(Vector3(x - s * 0.5, y0, z - s * 0.5), Vector3(x + s * 0.5, y1, z + s * 0.5))


func result(mats: Dictionary) -> ArrayMesh:
	return b.commit(mats)

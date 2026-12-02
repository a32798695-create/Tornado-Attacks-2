class_name PowerLines
extends MeshInstance3D
## Sagging wires between power poles of one chunk. Poles live in the chunk's PropField
## (id `power_pole`), so Agent 4 can snap them; when a pole is detached the spans touching it
## drop (mesh rebuilt) and Events.power_line_sparked is emitted at the pole.

const SEGMENTS := 10
const WIRE_OFFSETS: Array[Vector2] = [Vector2(-0.95, 9.45), Vector2(0.0, 9.85), Vector2(0.95, 9.45)]
const WIRE_RADIUS := 0.03

var _spans: Array[Dictionary] = []
var _broken := {}          # span index -> true
var _origin := Vector3.ZERO


func setup(spans: Array[Dictionary], field: PropField, origin: Vector3) -> void:
	_spans = spans
	_origin = origin
	name = "PowerLines"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visibility_range_end = 260.0
	if field != null:
		field.prop_detached.connect(_on_prop_detached)
	_rebuild()


func get_span_count() -> int:
	return _spans.size()


func _on_prop_detached(index: int, id: StringName) -> void:
	if id != &"power_pole":
		return
	var hit := false
	for i in _spans.size():
		var sp := _spans[i]
		if int(sp["a"]) == index or int(sp["b"]) == index:
			if not _broken.has(i):
				_broken[i] = true
				hit = true
	if hit:
		for i in _spans.size():
			if int(_spans[i]["a"]) == index:
				Events.power_line_sparked.emit((_spans[i]["p0"] as Vector3) + _origin + Vector3(0.0, 9.5, 0.0))
				break
		_rebuild()


func _rebuild() -> void:
	var mb := MeshBatch.new()
	for i in _spans.size():
		if _broken.has(i):
			continue
		var sp := _spans[i]
		var p0: Vector3 = sp["p0"]
		var p1: Vector3 = sp["p1"]
		var basis := Basis(Vector3.UP, float(sp["yaw"]))
		for o in WIRE_OFFSETS:
			var a := p0 + basis * Vector3(o.x, o.y, 0.0)
			var b := p1 + basis * Vector3(o.x, o.y, 0.0)
			_wire(mb, a, b)
	mesh = mb.commit({&"wire": _wire_material()})


func _wire(mb: MeshBatch, a: Vector3, b: Vector3) -> void:
	var length := a.distance_to(b)
	var sag := 0.5 + length * 0.018
	var prev := a
	for k in range(1, SEGMENTS + 1):
		var t := float(k) / SEGMENTS
		var p := a.lerp(b, t) - Vector3(0.0, sag * 4.0 * t * (1.0 - t), 0.0)
		var dir := (p - prev).normalized()
		var side := dir.cross(Vector3.UP).normalized() * WIRE_RADIUS
		var up := side.cross(dir).normalized() * WIRE_RADIUS
		mb.add_quad(&"wire", prev - side, p - side, p + side, prev + side, up.normalized())
		mb.add_quad(&"wire", prev - up, p - up, p + up, prev + up, side.normalized())
		prev = p


static var _mat: StandardMaterial3D = null


static func _wire_material() -> StandardMaterial3D:
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.albedo_color = Color(0.06, 0.06, 0.07)
		_mat.roughness = 0.6
		_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _mat

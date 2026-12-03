class_name FarSkyline
extends MultiMeshInstance3D
## Far-LOD skyline: one MultiMesh of procedural "window" boxes for the buildings of every chunk
## that is NOT streamed in, up to Settings.q(&"view_distance"). Razed/collapsed buildings are
## excluded (WorldIndex.building_states). Instance data is computed on a WorkerThreadPool task
## from BuildingPlanner (same deterministic lots as the real chunks).

class Job:
	extends RefCounted
	var cache := {}                      # Vector2i -> Array[[Transform3D, Color, String uid]]
	var chunks: Array[Vector2i] = []
	var skip_uids := {}
	var buffer := PackedFloat32Array()
	var count := 0

	func run() -> void:
		var buf := PackedFloat32Array()
		var n := 0
		for c in chunks:
			var list: Array = cache.get(c, [])
			if not cache.has(c):
				list = _lite(c)
				cache[c] = list
			for e: Array in list:
				if skip_uids.has(e[2]):
					continue
				var t: Transform3D = e[0]
				var col: Color = e[1]
				var b := t.basis
				buf.append_array(PackedFloat32Array([b.x.x, b.y.x, b.z.x, t.origin.x, b.x.y, b.y.y, b.z.y, t.origin.y,
					b.x.z, b.y.z, b.z.z, t.origin.z, col.r, col.g, col.b, col.a]))
				n += 1
		buffer = buf
		count = n

	static func _lite(c: Vector2i) -> Array:
		var out: Array = []
		var o := CityLayout.chunk_origin(c)
		var bp := BuildingPlanner.plan(c)
		for d: Dictionary in bp["buildings"]:
			if not bool(d.get("far", true)):
				continue
			var fp: Vector2 = d["footprint"]
			var h: float = d["height"]
			var basis := Basis(Vector3.UP, float(d["yaw"])) * Basis.from_scale(Vector3(fp.x, h, fp.y))
			var col: Color = d["color"]
			var style: StringName = d["style"]
			var windows := 0.0 if style == &"barn" or style == &"warehouse" or style == &"shed" else 1.0
			out.append([Transform3D(basis, (d["pos"] as Vector3) + o), Color(col.r, col.g, col.b, windows), String(d["uid"])])
		return out

var _job := Job.new()
var _task := -1
var _dirty := false
var _center := Vector2i.ZERO
var _exclude := {}
var _radius_chunks := 5
var _enabled := true


func _init() -> void:
	# static instances never need interpolation (an interpolated MultiMesh whose instance_count drops
	# to 0 right after a buffer change makes the renderer upload to a freed buffer)
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _ready() -> void:
	name = "FarSkyline"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = WorldAssets.skyline_mesh()
	multimesh = mm


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


## Requests a rebuild around `center` excluding `exclude` (chunks that are streamed in).
func request(center: Vector2i, exclude: Dictionary, view_distance: float, enabled: bool) -> void:
	_center = center
	_exclude = exclude.duplicate()
	_radius_chunks = ceili(view_distance / GameConst.CHUNK_SIZE)
	_enabled = enabled
	_dirty = true


func is_busy() -> bool:
	return _dirty or _task >= 0


func get_instance_count() -> int:
	return multimesh.instance_count if multimesh != null else 0


func _process(_delta: float) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		multimesh.instance_count = _job.count
		if _job.count > 0:
			multimesh.buffer = _job.buffer
		visible = _enabled and _job.count > 0
	if not _dirty:
		return
	_dirty = false
	if not _enabled:
		multimesh.instance_count = 0
		visible = false
		return
	var list: Array[Vector2i] = []
	var r := _radius_chunks
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			if dx * dx + dz * dz > r * r:
				continue
			var c := _center + Vector2i(dx, dz)
			if CityLayout.is_valid_chunk(c) and not _exclude.has(c):
				list.append(c)
	_job.chunks = list
	var skip := {}
	for uid: String in WorldIndex.building_states:
		if int((WorldIndex.building_states[uid] as Dictionary).get("stage", 0)) >= GameConst.DamageStage.WALLS_COLLAPSED:
			skip[uid] = true
	_job.skip_uids = skip
	_task = WorkerThreadPool.add_task(_job.run, false, "FarSkyline")

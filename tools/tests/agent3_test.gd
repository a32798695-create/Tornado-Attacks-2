extends Node3D
## Agent 3 asset test + showroom.
##   tools/validate.sh --run res://tools/tests/agent3_test.tscn 300    (contract checks + timings)
##   tools/screenshot.sh res://tools/tests/agent3_test.tscn /abs/out.png 150 mobile 1280x720 -- --view=street
## Views (camera only, everything is always built): street (default), props, buildings, vehicles,
## people, tornado. Prints RUN_LOG lines; a contract violation prints "RUN_LOG FAIL ..." + push_error.

const STYLES: Array[Array] = [
	# construction, style, roof, footprint, floors, floor height, basement
	[GameConst.Construction.WOOD_FRAME, &"house", &"gable", Vector2(10.0, 9.0), 2, 3.0, true],
	[GameConst.Construction.WOOD_FRAME, &"house", &"hip", Vector2(11.0, 9.5), 1, 3.0, true],
	[GameConst.Construction.BRICK, &"house", &"hip", Vector2(9.0, 8.0), 2, 3.0, false],
	[GameConst.Construction.WOOD_FRAME, &"farmhouse", &"gable", Vector2(12.0, 10.0), 2, 3.1, true],
	[GameConst.Construction.WOOD_FRAME, &"cabin", &"gable", Vector2(7.0, 6.0), 1, 2.8, false],
	[GameConst.Construction.WOOD_FRAME, &"barn", &"gable", Vector2(14.0, 18.0), 1, 6.0, false],
	[GameConst.Construction.METAL_SHED, &"shed", &"gable", Vector2(6.0, 5.0), 1, 3.0, false],
	[GameConst.Construction.METAL_SHED, &"warehouse", &"flat", Vector2(24.0, 18.0), 1, 7.0, false],
	[GameConst.Construction.BRICK, &"shop", &"flat", Vector2(14.0, 12.0), 2, 3.8, true],
	[GameConst.Construction.BRICK, &"gas_station", &"flat", Vector2(12.0, 9.0), 1, 3.8, false],
	[GameConst.Construction.BRICK, &"office", &"flat", Vector2(16.0, 14.0), 3, 3.5, false],
	[GameConst.Construction.WOOD_FRAME, &"pavilion", &"hip", Vector2(8.0, 8.0), 1, 3.0, false],
	[GameConst.Construction.BRICK, &"apartment", &"flat", Vector2(18.0, 14.0), 5, 3.0, true],
	[GameConst.Construction.STEEL_CONCRETE, &"office_tower", &"flat", Vector2(22.0, 22.0), 14, 3.6, true],
]
const PAINTS: Array[Color] = [Color(0.62, 0.08, 0.07), Color(0.1, 0.22, 0.45), Color(0.92, 0.92, 0.9), Color(0.1, 0.1, 0.11), Color(0.5, 0.52, 0.55), Color(0.2, 0.4, 0.25), Color(0.95, 0.75, 0.1)]

var _fails := 0
var _warns := 0
var _view := "street"
var _cam: Camera3D
var _tornado: Node3D


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--view="):
			_view = a.substr(7)
	_environment()
	var t0 := Time.get_ticks_msec()
	_test_materials()
	_test_props()
	_test_buildings()
	_test_vehicles()
	_test_humanoids()
	_test_threads()
	_test_tornado()
	print("RUN_LOG agent3 checks done in %d ms: fails=%d warnings=%d" % [Time.get_ticks_msec() - t0, _fails, _warns])
	_showroom()


func _fail(msg: String) -> void:
	_fails += 1
	print("RUN_LOG FAIL %s" % msg)
	push_error("agent3_test: " + msg)


func _warn(msg: String) -> void:
	_warns += 1
	if _warns <= 25:
		print("RUN_LOG warn %s" % msg)


# ------------------------------------------------------------------------------ materials
func _test_materials() -> void:
	var t0 := Time.get_ticks_usec()
	for id: StringName in Assets.MATERIAL_COLORS:
		var m := Assets.get_material(id)
		if not (m is ShaderMaterial) or (m as ShaderMaterial).shader == null:
			_fail("material %s is not a ready ShaderMaterial" % id)
	var tinted := Assets.get_tinted_material(&"concrete", Color(1.1, 1.1, 1.1))
	if tinted == null or tinted == Assets.get_material(&"concrete") or Assets.get_tinted_material(&"concrete", Color(1.1, 1.1, 1.1)) != tinted:
		_fail("get_tinted_material must return a cached, separate material")
	var keep := int(Settings.preset)
	for p in [GameConst.QualityPreset.LOW, GameConst.QualityPreset.ULTRA, keep]:
		Events.quality_changed.emit(p)
	var tex: NoiseTexture2D = Assets.library.textures[&"detail"]
	var want := maxi(64, int(Settings.q_for(&"texture_size", keep)))
	if tex.width != want:
		_fail("texture size %d after quality change, expected %d" % [tex.width, want])
	print("RUN_LOG materials: %d contract ids, %d library keys, quality round trip ok (%.1f ms)" % [Assets.MATERIAL_COLORS.size(), Assets.library.mats.size(), (Time.get_ticks_usec() - t0) / 1000.0])


# ------------------------------------------------------------------------------ props
func _test_props() -> void:
	var t0 := Time.get_ticks_usec()
	var meshes := 0
	var slowest := ""
	var slow_ms := 0.0
	var verts := [0, 0, 0]
	for id: StringName in PropCatalog.DATA:
		var n := Assets.get_variant_count(id)
		if n < 1:
			_fail("variant count of %s < 1" % id)
		var size := PropCatalog.get_size(id)
		for v in n:
			var ts := Time.get_ticks_usec()
			var m := Assets.get_mesh(id, v)
			var ms := (Time.get_ticks_usec() - ts) / 1000.0
			if ms > slow_ms:
				slow_ms = ms
				slowest = "%s:%d" % [id, v]
			meshes += 1
			if m == null or m.get_surface_count() == 0:
				_fail("prop %s variant %d has no surfaces" % [id, v])
				continue
			var bb := m.get_aabb()
			var ratio := bb.size.length() / maxf(size.length(), 0.01)
			if ratio < 0.45 or ratio > 2.2:
				_warn("prop %s:%d size %s vs catalog %s" % [id, v, bb.size, size])
			if bb.position.y < -0.08 and PropCatalog.get_info(id).get("cat", &"") != PropCatalog.CAT_DEBRIS:
				_warn("prop %s:%d pivot not at the bottom (min y %.2f)" % [id, v, bb.position.y])
		var counts: Array[int] = []
		for lod in 3:
			var lm := Assets.get_mesh_lod(id, lod)
			var c := 0
			for s in lm.get_surface_count():
				c += lm.surface_get_array_len(s)
			counts.append(c)
			verts[lod] += c
		if Assets.get_mesh_lod(id, 0) != Assets.get_mesh(id):
			_fail("get_mesh_lod(%s, 0) must equal get_mesh(%s)" % [id, id])
		if counts[1] > counts[0] or counts[2] > counts[1]:
			_warn("LOD vertex counts of %s not decreasing %s" % [id, counts])
		var shape := Assets.get_collision_shape(id)
		if shape == null or Assets.get_collision_shapes(id).is_empty():
			_fail("no collision for %s" % id)
		var kit := PropMeshes._kit_for(id)
		kit.setup(0, 0, 1, false)
		if not bool(kit.call(&"make", id)):
			_fail("prop %s has no dedicated generator (generic fallback box)" % id)
	print("RUN_LOG props: %d ids, %d variant meshes, LOD verts %s, slowest %s %.1f ms, total %.0f ms" % [PropCatalog.DATA.size(), meshes, verts, slowest, slow_ms, (Time.get_ticks_usec() - t0) / 1000.0])


# ------------------------------------------------------------------------------ buildings
func _spec(row: Array, seed_value: int, lod: int = 0) -> Dictionary:
	return {"seed": seed_value, "construction": row[0], "style": row[1], "roof": row[2], "footprint": row[3],
		"floors": row[4], "floor_height": row[5], "has_basement": row[6], "color": Color(0.86, 0.84, 0.78), "lod": lod}


func _test_buildings() -> void:
	var worst := 0.0
	var worst_name := ""
	var total := 0.0
	var houses := 0.0
	var house_n := 0
	for i in STYLES.size():
		var row: Array = STYLES[i]
		var ts := Time.get_ticks_usec()
		var d := Assets.build_building(_spec(row, 100 + i))
		var ms := (Time.get_ticks_usec() - ts) / 1000.0
		total += ms
		if row[1] == &"house":
			houses += ms
			house_n += 1
		if ms > worst:
			worst = ms
			worst_name = String(row[1])
		var label := "%s/%s" % [row[1], row[2]]
		for k in ["walls", "roof", "floors", "foundation", "lod_mesh"]:
			if not (d.get(k) is Mesh):
				_fail("building %s: %s is not a Mesh" % [label, k])
		for k in ["wall_colliders", "roof_colliders", "floor_colliders", "window_transforms", "interior_slots", "extras"]:
			if not (d.get(k) is Array):
				_fail("building %s: %s missing" % [label, k])
		if (d["wall_colliders"] as Array).is_empty() or (d["floor_colliders"] as Array).is_empty():
			_fail("building %s: no wall / floor colliders" % label)
		if bool(row[6]) and (not (d.get("basement") is Mesh) or not (d.get("basement_hatch") is Transform3D) or (d["basement_colliders"] as Array).size() < 6):
			_fail("building %s: basement contract broken" % label)
		var door: Transform3D = d.get("door_transform", Transform3D())
		# the doorway and the first metre behind it must be free of wall colliders
		for probe: Vector3 in [Vector3(0.0, 1.1, 0.0), Vector3(0.0, 1.1, -1.0)]:
			var p := door * probe
			for c: Dictionary in d["wall_colliders"]:
				if _inside(c, p):
					_fail("building %s: door blocked at %s" % [label, p])
					break
		var ground := door * Vector3(0.0, -0.05, -1.0)
		var floored := _inside(d.get("foundation_collider", {}), ground)
		for c: Dictionary in d["floor_colliders"]:
			floored = floored or _inside(c, ground)
		if not floored:
			_fail("building %s: no floor collider behind the door" % label)
		for s: Dictionary in d["interior_slots"]:
			if not (s.get("transform") is Transform3D and s.get("size") is Vector2 and s.get("room") is StringName):
				_fail("building %s: bad interior slot %s" % [label, s])
				break
	var lod1 := Time.get_ticks_usec()
	Assets.build_building(_spec(STYLES[0], 1, 1))
	var lod1_ms := (Time.get_ticks_usec() - lod1) / 1000.0
	print("RUN_LOG buildings: %d styles, total %.0f ms, house avg %.1f ms, lod1 house %.1f ms, slowest %s %.1f ms" % [STYLES.size(), total, houses / maxf(house_n, 1.0), lod1_ms, worst_name, worst])


static func _verts(m: Mesh) -> int:
	var n := 0
	for s in m.get_surface_count():
		n += m.surface_get_array_len(s)
	return n


static func _inside(c: Dictionary, p: Vector3) -> bool:
	var shape: Variant = c.get("shape")
	if not (shape is BoxShape3D):
		return false
	var local: Vector3 = (c.get("transform", Transform3D()) as Transform3D).affine_inverse() * p
	var h := (shape as BoxShape3D).size * 0.5
	return absf(local.x) < h.x and absf(local.y) < h.y and absf(local.z) < h.z


# ------------------------------------------------------------------------------ vehicles
func _test_vehicles() -> void:
	var keys := ["body", "glass", "wheel", "interior", "wiper", "wheel_positions", "wheel_radius", "headlight_positions",
		"taillight_positions", "wiper_pivots", "driver_head", "exit_left", "collision", "collision_transform", "mass",
		"dimensions", "steering_wheel_pos"]
	var worst := 0.0
	for type: StringName in Assets.get_vehicle_types():
		var ts := Time.get_ticks_usec()
		var d := Assets.build_vehicle(type, PAINTS[0])
		var ms := (Time.get_ticks_usec() - ts) / 1000.0
		worst = maxf(worst, ms)
		for k: String in keys:
			if not d.has(k):
				_fail("vehicle %s: key %s missing" % [type, k])
		var dim: Vector3 = Assets.VEHICLE_DIMENSIONS[type]
		var r := float(d["wheel_radius"])
		var fl: Vector3 = d["wheel_positions"][0]
		if not fl.is_equal_approx(Vector3(dim.x * 0.5 - 0.15, -0.55 + r, dim.z * 0.5 - r - 0.35)):
			_fail("vehicle %s: front-left wheel %s off contract" % [type, fl])
		var bb := (d["body"] as Mesh).get_aabb()
		if absf(bb.position.y + 0.55 - 0.0) > 0.45 or absf(bb.size.z - dim.z) > 0.35 or absf(bb.size.x - dim.x) > 0.3:
			_warn("vehicle %s body aabb %s vs dimensions %s" % [type, bb, dim])
		var w := Assets.build_vehicle_wreck(type, PAINTS[0])
		if not bool(w.get("wrecked", false)) or not (w.get("body") is Mesh):
			_fail("vehicle wreck %s broken" % type)
		if Assets.build_vehicle(type, PAINTS[0])["body"] != d["body"]:
			_fail("vehicle %s: cache miss for the same colour" % type)
	print("RUN_LOG vehicles: %d types + wrecks ok, slowest build %.1f ms" % [Assets.get_vehicle_types().size(), worst])
	var sizes: Array[String] = []
	for type: StringName in [&"sedan", &"bus"]:
		var d := Assets.build_vehicle(type, PAINTS[2])
		for k in ["body", "glass", "wheel", "interior"]:
			sizes.append("%s.%s=%d" % [type, k, _verts(d[k])])
	print("RUN_LOG vehicle vertex counts: %s" % ", ".join(sizes))
	# parked-car proxies (WorldAssets, main thread): cost of a colour the Assets cache has not seen
	var tp := Time.get_ticks_usec()
	WorldAssets.vehicle_proxy(&"hatchback", Color(0.31, 0.47, 0.29))
	var cold := (Time.get_ticks_usec() - tp) / 1000.0
	Assets.build_vehicle(&"hatchback", Color(0.47, 0.31, 0.29))
	tp = Time.get_ticks_usec()
	WorldAssets.vehicle_proxy(&"hatchback", Color(0.47, 0.31, 0.29))
	print("RUN_LOG parked proxy per new colour: %.1f ms cold, %.1f ms with the Assets cache warm" % [cold, (Time.get_ticks_usec() - tp) / 1000.0])


# ------------------------------------------------------------------------------ humanoids
func _test_humanoids() -> void:
	var worst := 0.0
	for seed_value in 12:
		var ts := Time.get_ticks_usec()
		var h := Assets.build_humanoid(seed_value * 7 + 3)
		worst = maxf(worst, (Time.get_ticks_usec() - ts) / 1000.0)
		var parts: Dictionary = h["parts"]
		var s := float(h["height"]) / 1.75
		for k in ["head", "torso", "pelvis", "upper_arm", "lower_arm", "hand", "upper_leg", "lower_leg", "foot"]:
			if not (parts.get(k) is Mesh):
				_fail("humanoid part %s missing" % k)
		for k in ["neck", "shoulder_l", "shoulder_r", "elbow", "hip_l", "hip_r", "knee", "pelvis", "wrist", "ankle"]:
			if not (h["joints"] as Dictionary).has(k):
				_fail("humanoid joint %s missing" % k)
		var head := (parts["head"] as Mesh).get_aabb()
		var torso := (parts["torso"] as Mesh).get_aabb()
		var pelvis := (parts["pelvis"] as Mesh).get_aabb()
		var arm := (parts["upper_arm"] as Mesh).get_aabb()
		if absf(head.position.y) > 0.02 or absf(torso.position.y) > 0.02 or absf(pelvis.end.y - 0.18 * s) > 0.03:
			_fail("humanoid %d: head/torso/pelvis pivots off (%s %s %s)" % [seed_value, head.position.y, torso.position.y, pelvis.end.y])
		if arm.end.y > 0.08 * s or arm.position.y > -0.25 * s:
			_fail("humanoid %d: upper arm must hang down from its joint (%s)" % [seed_value, arm])
	print("RUN_LOG humanoids: 12 seeds ok, slowest %.1f ms" % worst)


# ------------------------------------------------------------------------------ threads
var _thread_out: Array = []


func _threaded_job(i: int) -> void:
	var r: Variant
	match i % 4:
		0:
			r = Assets.build_building(_spec(STYLES[i % STYLES.size()], 900 + i))
		1:
			r = Assets.build_vehicle(Assets.get_vehicle_types()[i % 7], PAINTS[(i + 2) % PAINTS.size()])
		2:
			r = Assets.get_mesh_lod(PropCatalog.DATA.keys()[(i * 5) % PropCatalog.DATA.size()], 1, 1)
		_:
			r = Assets.build_humanoid(5000 + i)
	_thread_out[i] = r != null


func _test_threads() -> void:
	var n := 8
	_thread_out.resize(n)
	_thread_out.fill(false)
	var ts := Time.get_ticks_usec()
	var gid := WorkerThreadPool.add_group_task(_threaded_job, n, 4)
	WorkerThreadPool.wait_for_group_task_completion(gid)
	for i in n:
		if not bool(_thread_out[i]):
			_fail("threaded job %d failed" % i)
	print("RUN_LOG threads: %d mixed jobs on WorkerThreadPool ok (%.0f ms)" % [n, (Time.get_ticks_usec() - ts) / 1000.0])


# ------------------------------------------------------------------------------ tornado
func _test_tornado() -> void:
	_tornado = Assets.instantiate_tornado_visual()
	if _tornado == null:
		_fail("tornado visual did not instantiate")
		return
	for m in [&"set_core_radius", &"set_intensity", &"set_formation", &"set_layers", &"set_ground_debris"]:
		if not _tornado.has_method(m):
			_fail("tornado visual lacks %s" % m)
	print("RUN_LOG tornado visual ok")


# ------------------------------------------------------------------------------ showroom
func _environment() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.3, 0.42, 0.58)
	sm.sky_horizon_color = Color(0.66, 0.7, 0.74)
	sky.sky_material = sm
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.7
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, -35.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400.0, 400.0)
	ground.mesh = pm
	ground.material_override = Assets.get_material(&"grass")
	add_child(ground)
	var road := MeshInstance3D.new()
	var rm := BoxMesh.new()
	rm.size = Vector3(160.0, 0.04, 9.0)
	road.mesh = rm
	road.position = Vector3(10.0, 0.0, 12.0)
	road.material_override = Assets.get_material(&"asphalt_wet")
	add_child(road)
	_cam = Camera3D.new()
	_cam.far = 900.0
	add_child(_cam)


func _add(mesh: Mesh, xf: Transform3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = xf
	add_child(mi)
	return mi


func _showroom() -> void:
	# street: houses facing the road (+Z), cars on it, people on the sidewalk
	for i in 4:
		var row: Array = STYLES[[0, 1, 2, 3][i]]
		var d := Assets.build_building(_spec(row, 300 + i))
		var at := Transform3D(Basis(), Vector3(-24.0 + 15.0 * float(i), 0.0, 0.0))
		for k in ["foundation", "walls", "windows", "roof", "floors", "interior_walls"]:
			if d.get(k) is Mesh:
				_add(d[k], at)
		for e: Dictionary in d["extras"]:
			_add(e["mesh"], at * (e["transform"] as Transform3D))
	var types := Assets.get_vehicle_types()
	for i in 5:
		var d := Assets.build_vehicle(types[i], PAINTS[i])
		var at := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(-22.0 + 9.0 * float(i), 0.55, 10.5))
		_add(d["body"], at)
		_add(d["glass"], at)
		_add(d["interior"], at)
		for wp: Vector3 in d["wheel_positions"]:
			_add(d["wheel"], at * Transform3D(Basis(Vector3.UP, PI) if wp.x < 0.0 else Basis(), wp))
	var wreck := Assets.build_vehicle_wreck(&"sedan", PAINTS[1])
	_add(wreck["body"], Transform3D(Basis(Vector3.UP, 2.4), Vector3(24.0, 0.55, 14.5)))
	for i in 6:
		_person(i, Transform3D(Basis(Vector3.UP, PI + 0.4 * float(i - 3)), Vector3(-14.0 + 4.0 * float(i), 0.0, 7.0)))
	# props: a grid behind the street
	var x := 0
	var z := 0
	for id: StringName in PropCatalog.DATA:
		var size := PropCatalog.get_size(id)
		_add(Assets.get_mesh(id, x % Assets.get_variant_count(id)), Transform3D(Basis(), Vector3(-40.0 + float(x) * 6.0, 0.0, -30.0 - float(z) * 8.0)))
		x += 1
		if x >= 14:
			x = 0
			z += 1
		if size.y > 8.0:
			x += 1
	# other building styles further back
	for i in range(4, STYLES.size()):
		var row: Array = STYLES[i]
		var d := Assets.build_building(_spec(row, 400 + i))
		var at := Transform3D(Basis(), Vector3(-90.0 + 30.0 * float(i - 4), 0.0, -110.0))
		for k in ["foundation", "walls", "windows", "roof"]:
			if d.get(k) is Mesh:
				_add(d[k], at)
		for e: Dictionary in d["extras"]:
			_add(e["mesh"], at * (e["transform"] as Transform3D))
	if _tornado != null:
		add_child(_tornado)
		_tornado.position = Vector3(60.0, 0.0, -170.0)
		_tornado.call(&"set_core_radius", 60.0)
		_tornado.call(&"set_intensity", 1.0)
		_tornado.call(&"set_formation", 1.0)
	match _view:
		"props":
			_cam.look_at_from_position(Vector3(5.0, 14.0, -12.0), Vector3(5.0, 0.0, -45.0))
		"buildings":
			_cam.look_at_from_position(Vector3(40.0, 30.0, -40.0), Vector3(40.0, 8.0, -110.0))
		"vehicles":
			_cam.look_at_from_position(Vector3(-4.0, 3.0, 20.0), Vector3(-6.0, 0.8, 10.5))
		"people":
			_cam.look_at_from_position(Vector3(-6.0, 1.7, 11.0), Vector3(-6.0, 1.0, 7.0))
		"tornado":
			_cam.look_at_from_position(Vector3(0.0, 20.0, 40.0), Vector3(60.0, 120.0, -170.0))
		_:
			_cam.look_at_from_position(Vector3(-2.0, 6.5, 30.0), Vector3(-6.0, 3.0, 0.0))


func _person(seed_value: int, at: Transform3D) -> void:
	var h := Assets.build_humanoid(seed_value * 13 + 1)
	var p: Dictionary = h["parts"]
	var j: Dictionary = h["joints"]
	var s := float(h["height"]) / 1.75
	var pelvis: Vector3 = j["pelvis"]
	_add(p["pelvis"], at * Transform3D(Basis(), pelvis - Vector3(0.0, 0.18 * s, 0.0)))
	_add(p["torso"], at * Transform3D(Basis(), pelvis))
	_add(p["head"], at * Transform3D(Basis(), j["neck"]))
	for side: String in ["l", "r"]:
		var sh: Vector3 = j["shoulder_" + side]
		var elbow: Vector3 = sh + (j["elbow"] as Vector3)
		var wrist: Vector3 = elbow + (j["wrist"] as Vector3)
		_add(p["upper_arm"], at * Transform3D(Basis(), sh))
		_add(p["lower_arm"], at * Transform3D(Basis(), elbow))
		_add(p["hand"], at * Transform3D(Basis(), wrist))
		var hip: Vector3 = j["hip_" + side]
		var knee: Vector3 = hip + (j["knee"] as Vector3)
		var ankle: Vector3 = knee + (j["ankle"] as Vector3)
		_add(p["upper_leg"], at * Transform3D(Basis(), hip))
		_add(p["lower_leg"], at * Transform3D(Basis(), knee))
		_add(p["foot"], at * Transform3D(Basis(), ankle))

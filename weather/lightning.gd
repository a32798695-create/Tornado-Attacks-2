class_name LightningSystem
extends Node3D
## Procedural lightning (Agent 5): branching bolts, return-stroke flicker, light flashes, events.
##
## WeatherSystem drives it every frame (scheduling knobs, camera, mesocyclone position), but it
## also works on its own: strike_at() / flash_at() fire an event immediately.
##
## Outputs
##  * Events.lightning_strike(ground_pos, intensity) when a cloud-to-ground return stroke hits
##    (Agent 8 plays the thunder delayed by distance); Events.lightning_flash(intensity) for
##    in-cloud and cloud-to-cloud discharges; Events.camera_shake for very close hits.
##  * get_flash() 0..1 and get_flash_direction() — WeatherSystem turns them into the
##    `lightning_flash` global uniform, in-cloud sky illumination and the light boost.
##
## Bolt geometry: midpoint-displaced channel + branches, built once per strike as camera-facing
## ribbons (core + wide glow) in a small ArrayMesh with an unshaded additive material. Vertices
## beyond the camera far plane are pulled radially toward the camera (screen position unchanged),
## so a strike 2 km away stays visible with a 380 m far plane.

const BOLT_SHADER_PATH := "res://weather/shaders/lightning_bolt.gdshader"
const MAX_BOLTS := 3
const CLOUD_BASE_MIN := 600.0
const CLOUD_BASE_MAX := 900.0
const NEAR_TARGET_RADIUS := 260.0
const NEAR_TARGET_MIN_DIST := 45.0
const NEAR_COOLDOWN := 25.0
const SIREN_POLE_HEIGHT := 9.0
const LIGHT_MAX_DISTANCE := 900.0
const CHANNEL_GLOW := 0.08
const AFTERGLOW := 0.3

## Scheduling knobs (WeatherSystem sets them from the disaster phase).
var active: bool = false
var interval_min: float = 3.0
var interval_max: float = 8.0
## Share of events placed around the mesocyclone / tornado.
var meso_chance: float = 0.5
## Share of cloud-to-ground strikes; ~12 % are cloud-to-cloud bolts, the rest in-cloud flashes.
var cg_chance: float = 0.55
## Chance that a CG strike hits a tall object (siren pole, tall building) near the camera.
var near_strike_chance: float = 0.0
## Random strikes happen up to this distance from the camera (m).
var max_distance: float = 2600.0

## Context (WeatherSystem sets these every frame).
var camera: Camera3D = null
var meso_position: Vector3 = Vector3.ZERO
var has_meso: bool = false

## Statistics (tests / debug overlay).
var strike_count: int = 0
var flash_count: int = 0

var _rng := RandomNumberGenerator.new()
var _timer: float = 2.0
var _near_cooldown: float = 0.0
var _bolt_shader: Shader = null
var _free_meshes: Array[MeshInstance3D] = []
var _bolts: Array[Dictionary] = []
var _flashes: Array[Dictionary] = []
var _light: OmniLight3D = null
var _flash: float = 0.0
var _flash_dir: Vector3 = Vector3.UP
var _sirens: Array[Vector3] = []
var _sirens_cached: bool = false


func _ready() -> void:
	_rng.randomize()
	_bolt_shader = load(BOLT_SHADER_PATH) as Shader
	for i in MAX_BOLTS:
		var mi := MeshInstance3D.new()
		mi.name = "Bolt%d" % i
		mi.top_level = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		var mat := ShaderMaterial.new()
		mat.shader = _bolt_shader
		mi.material_override = mat
		add_child(mi)
		_free_meshes.append(mi)
	_light = OmniLight3D.new()
	_light.name = "StrikeLight"
	_light.top_level = true
	_light.omni_range = 320.0
	_light.omni_attenuation = 1.2
	_light.light_color = Color(0.8, 0.82, 1.0)
	_light.shadow_enabled = false
	_light.light_energy = 0.0
	_light.visible = false
	add_child(_light)


func _process(delta: float) -> void:
	_near_cooldown = maxf(_near_cooldown - delta, 0.0)
	if not is_instance_valid(camera) or not camera.is_inside_tree():
		camera = get_viewport().get_camera_3d()
	if active and camera != null:
		_timer -= delta
		if _timer <= 0.0:
			_timer = _rng.randf_range(interval_min, maxf(interval_max, interval_min))
			_spawn_random_event()
	_flash = 0.0
	_update_bolts(delta)
	_update_flashes(delta)


## Current global flash level 0..1 (strongest active stroke/flash, distance-weighted).
func get_flash() -> float:
	return clampf(_flash, 0.0, 1.0)


## Unit direction from the camera toward the brightest current flash.
func get_flash_direction() -> Vector3:
	return _flash_dir


## Seconds until the next scheduled event (tests).
func get_time_to_next() -> float:
	return _timer


## Cloud-to-ground strike at `ground_pos` (bolt top in the cloud base above it).
func strike_at(ground_pos: Vector3, intensity: float = 1.0) -> void:
	var cam_pos := _camera_position()
	var top := Vector3(ground_pos.x + _rng.randf_range(-220.0, 220.0), _rng.randf_range(CLOUD_BASE_MIN, CLOUD_BASE_MAX), ground_pos.z + _rng.randf_range(-220.0, 220.0))
	var dist := Vector2(ground_pos.x - cam_pos.x, ground_pos.z - cam_pos.z).length()
	var rec := _start_bolt(top, ground_pos, true, intensity)
	rec["ground"] = ground_pos
	rec["dist"] = dist
	rec["light"] = dist < LIGHT_MAX_DISTANCE
	rec["flash_scale"] = clampf(1.35 - dist / 2200.0, 0.3, 1.0) * clampf(intensity, 0.2, 1.0)


## In-cloud flash (sheet lightning) around `sky_pos`: no bolt, flickering illumination only.
func flash_at(sky_pos: Vector3, intensity: float = 0.6) -> void:
	var cam_pos := _camera_position()
	var pulses := PackedFloat32Array()
	var t := 0.0
	for _k in _rng.randi_range(2, 5):
		var dur := _rng.randf_range(0.05, 0.14)
		pulses.append(t)
		pulses.append(dur)
		pulses.append(_rng.randf_range(0.45, 1.0) * intensity)
		t += dur + _rng.randf_range(0.02, 0.12)
	var dir := sky_pos - cam_pos
	_flashes.append({
		"t": 0.0,
		"pulses": pulses,
		"end": t,
		"dir": dir.normalized() if dir.length_squared() > 1.0 else Vector3.UP,
		"scale": clampf(1.1 - dir.length() / 3500.0, 0.25, 0.8),
	})
	flash_count += 1
	Events.lightning_flash.emit(intensity)


func _camera_position() -> Vector3:
	if is_instance_valid(camera) and camera.is_inside_tree():
		return camera.global_position
	return Vector3(0.0, 2.0, 0.0)


func _camera_far() -> float:
	if is_instance_valid(camera):
		return camera.far
	return float(Settings.q(&"view_distance"))


func _camera_yaw() -> float:
	if is_instance_valid(camera):
		var f := -camera.global_basis.z
		return atan2(f.z, f.x)
	return 0.0


# ------------------------------------------------------------------ event selection
func _spawn_random_event() -> void:
	var cam_pos := _camera_position()
	var r := _rng.randf()
	if r < cg_chance:
		if near_strike_chance > 0.0 and _near_cooldown <= 0.0 and _rng.randf() < near_strike_chance:
			var target := _pick_tall_target(cam_pos)
			if target != Vector3.INF:
				_near_cooldown = NEAR_COOLDOWN
				strike_at(target, 1.0)
				return
		strike_at(_pick_ground_point(cam_pos), _rng.randf_range(0.45, 1.0))
	elif r < cg_chance + 0.12:
		_spawn_cloud_to_cloud(cam_pos)
	else:
		flash_at(_pick_sky_point(cam_pos), _rng.randf_range(0.3, 0.8))


func _pick_ground_point(cam_pos: Vector3) -> Vector3:
	if has_meso and _rng.randf() < meso_chance:
		var am := _rng.randf() * TAU
		var rad := _rng.randf_range(120.0, 900.0)
		return Vector3(meso_position.x + cos(am) * rad, GameConst.GROUND_Y, meso_position.z + sin(am) * rad)
	var a := _camera_yaw() + _rng.randf_range(-1.1, 1.1) if _rng.randf() < 0.6 else _rng.randf() * TAU
	var dist := _rng.randf_range(300.0, maxf(max_distance, 400.0))
	return Vector3(cam_pos.x + cos(a) * dist, GameConst.GROUND_Y, cam_pos.z + sin(a) * dist)


func _pick_sky_point(cam_pos: Vector3) -> Vector3:
	var p := _pick_ground_point(cam_pos)
	p.y = _rng.randf_range(CLOUD_BASE_MIN, CLOUD_BASE_MAX + 300.0)
	return p


## Tallest building top or a siren pole between NEAR_TARGET_MIN_DIST and NEAR_TARGET_RADIUS
## from the camera; Vector3.INF if there is none.
func _pick_tall_target(cam_pos: Vector3) -> Vector3:
	var best := Vector3.INF
	var best_h := 18.0
	for b in WorldIndex.get_buildings_in_radius(cam_pos, NEAR_TARGET_RADIUS):
		if not is_instance_valid(b) or not b.has_method(&"get_world_aabb"):
			continue
		var bb: AABB = b.get_world_aabb()
		var c := bb.get_center()
		var d := Vector2(c.x - cam_pos.x, c.z - cam_pos.z).length()
		if d < NEAR_TARGET_MIN_DIST or d > NEAR_TARGET_RADIUS:
			continue
		if bb.end.y > best_h:
			best_h = bb.end.y
			best = Vector3(c.x, bb.end.y, c.z)
	if best != Vector3.INF:
		return best
	if not _sirens_cached:
		_sirens = CityLayout.get_siren_positions()
		_sirens_cached = true
	var candidates: Array[Vector3] = []
	for s in _sirens:
		var d := Vector2(s.x - cam_pos.x, s.z - cam_pos.z).length()
		if d >= NEAR_TARGET_MIN_DIST and d <= NEAR_TARGET_RADIUS:
			candidates.append(s + Vector3(0.0, SIREN_POLE_HEIGHT, 0.0))
	if candidates.is_empty():
		return Vector3.INF
	return candidates[_rng.randi_range(0, candidates.size() - 1)]


func _spawn_cloud_to_cloud(cam_pos: Vector3) -> void:
	var a := _pick_sky_point(cam_pos)
	var ang := _rng.randf() * TAU
	var span := _rng.randf_range(400.0, 1400.0)
	var b := a + Vector3(cos(ang) * span, _rng.randf_range(-120.0, 80.0), sin(ang) * span)
	var rec := _start_bolt(a, b, false, _rng.randf_range(0.4, 0.8))
	var dist := Vector2(a.x - cam_pos.x, a.z - cam_pos.z).length()
	rec["dist"] = dist
	rec["flash_scale"] = clampf(1.0 - dist / 3000.0, 0.25, 0.7)


# ------------------------------------------------------------------ bolt lifecycle
func _start_bolt(from: Vector3, to: Vector3, ground_strike: bool, intensity: float) -> Dictionary:
	if _free_meshes.is_empty():
		_release_bolt(0)
	var mi: MeshInstance3D = _free_meshes.pop_back()
	var cam_pos := _camera_position()
	mi.mesh = _build_bolt_mesh(from, to, cam_pos, _camera_far() * 0.9, ground_strike)
	mi.global_transform = Transform3D.IDENTITY
	mi.visible = true
	var mat := mi.material_override as ShaderMaterial
	mat.set_shader_parameter(&"intensity", 0.0)
	mat.set_shader_parameter(&"reveal", 0.0)
	mat.set_shader_parameter(&"branch_visibility", 1.0)
	# stroke schedule: stepped leader, then 2-4 return strokes separated by dark gaps
	var leader := _rng.randf_range(0.03, 0.07)
	var strokes := PackedFloat32Array()
	var t := leader
	var n := _rng.randi_range(2, 4)
	for k in n:
		var dur := _rng.randf_range(0.05, 0.09) if k == 0 else _rng.randf_range(0.035, 0.07)
		strokes.append(t)
		strokes.append(dur)
		strokes.append(1.0 if k == 0 else _rng.randf_range(0.55, 0.95))
		t += dur + _rng.randf_range(0.03, 0.11)
	var mid := (from + to) * 0.5
	var rec := {
		"mi": mi,
		"t": 0.0,
		"leader": leader,
		"strokes": strokes,
		"last_end": t,
		"end": t + AFTERGLOW,
		"ground_strike": ground_strike,
		"struck": false,
		"intensity": intensity,
		"ground": to,
		"dist": 0.0,
		"light": false,
		"flash_scale": 0.5,
		"dir": (Vector3(mid.x, maxf(mid.y, from.y * 0.6), mid.z) - cam_pos).normalized(),
	}
	_bolts.append(rec)
	return rec


func _release_bolt(i: int) -> void:
	var rec: Dictionary = _bolts[i]
	var mi: MeshInstance3D = rec["mi"]
	mi.visible = false
	mi.mesh = null
	_free_meshes.append(mi)
	_bolts.remove_at(i)


func _update_bolts(delta: float) -> void:
	var light_energy := 0.0
	for i in range(_bolts.size() - 1, -1, -1):
		var rec: Dictionary = _bolts[i]
		var t: float = float(rec["t"]) + delta
		rec["t"] = t
		if t >= float(rec["end"]):
			_release_bolt(i)
			continue
		var mi: MeshInstance3D = rec["mi"]
		var mat := mi.material_override as ShaderMaterial
		var leader: float = rec["leader"]
		var strokes: PackedFloat32Array = rec["strokes"]
		var level := 0.0
		var stroke := 0.0
		if t < leader:
			level = 0.22
			mat.set_shader_parameter(&"reveal", t / leader)
		else:
			mat.set_shader_parameter(&"reveal", 1.0)
			if not bool(rec["struck"]):
				rec["struck"] = true
				_on_return_stroke(rec)
			level = CHANNEL_GLOW
			for k in range(0, strokes.size(), 3):
				var s := strokes[k]
				var dur := strokes[k + 1]
				if t >= s and t < s + dur:
					stroke = strokes[k + 2] * pow(1.0 - (t - s) / dur, 0.6)
			var last_end: float = rec["last_end"]
			if t > last_end:
				level = CHANNEL_GLOW * (1.0 - (t - last_end) / AFTERGLOW)
		var first_end := strokes[0] + strokes[1]
		mat.set_shader_parameter(&"branch_visibility", 1.0 if t < first_end else 0.2)
		var inten: float = rec["intensity"]
		mat.set_shader_parameter(&"intensity", (level + stroke) * (0.6 + 0.4 * inten))
		var f := stroke * float(rec["flash_scale"])
		if f > _flash:
			_flash = f
			_flash_dir = rec["dir"]
		if bool(rec["light"]):
			light_energy = maxf(light_energy, (stroke * 10.0 + level * 3.0) * clampf(1.2 - float(rec["dist"]) / LIGHT_MAX_DISTANCE, 0.1, 1.0))
	_light.light_energy = light_energy
	_light.visible = light_energy > 0.01


func _on_return_stroke(rec: Dictionary) -> void:
	var inten: float = rec["intensity"]
	if bool(rec["ground_strike"]):
		strike_count += 1
		var ground: Vector3 = rec["ground"]
		if bool(rec["light"]):
			_light.global_position = ground + Vector3(0.0, 40.0, 0.0)
		Events.lightning_strike.emit(ground, inten)
		var dist: float = rec["dist"]
		if dist < 220.0:
			Events.camera_shake.emit(clampf(0.6 - dist / 500.0, 0.15, 0.6), 0.6)
	else:
		flash_count += 1
		Events.lightning_flash.emit(inten)


func _update_flashes(delta: float) -> void:
	for i in range(_flashes.size() - 1, -1, -1):
		var rec: Dictionary = _flashes[i]
		var t: float = float(rec["t"]) + delta
		rec["t"] = t
		if t >= float(rec["end"]):
			_flashes.remove_at(i)
			continue
		var pulses: PackedFloat32Array = rec["pulses"]
		var level := 0.0
		for k in range(0, pulses.size(), 3):
			var s := pulses[k]
			var dur := pulses[k + 1]
			if t >= s and t < s + dur:
				var x := (t - s) / dur
				level = maxf(level, pulses[k + 2] * sin(x * PI) * (1.0 - x * 0.5))
		var f := level * float(rec["scale"])
		if f > _flash:
			_flash = f
			_flash_dir = rec["dir"]


# ------------------------------------------------------------------ geometry
## Midpoint-displacement polyline from a to b (2^levels + 1 points). With `descending` (ground
## strikes) the displacement is mostly horizontal and every point stays inside a narrowing height
## band around the straight descent, so the channel never crawls along the ground.
func _channel(a: Vector3, b: Vector3, levels: int, roughness: float, floor_y: float, descending: bool = false) -> PackedVector3Array:
	var pts := PackedVector3Array([a, b])
	var disp := a.distance_to(b) * roughness
	var vertical_weight := 0.25 if descending else 1.0
	for _l in levels:
		var out := PackedVector3Array()
		out.resize(pts.size() * 2 - 1)
		for i in pts.size() - 1:
			var p0 := pts[i]
			var p1 := pts[i + 1]
			var dir := (p1 - p0).normalized()
			var ref := Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT
			var u := dir.cross(ref).normalized()
			var v := dir.cross(u)
			var off := u * _rng.randfn(0.0, disp) + v * _rng.randfn(0.0, disp)
			off.y *= vertical_weight
			out[i * 2] = p0
			out[i * 2 + 1] = (p0 + p1) * 0.5 + off
		out[out.size() - 1] = pts[pts.size() - 1]
		pts = out
		disp *= 0.5
	var n := pts.size()
	var height := absf(a.y - b.y)
	for i in range(1, n - 1):
		var p := pts[i]
		if descending:
			var f := float(i) / float(n - 1)
			var band := height * 0.06 * minf(1.0, (1.0 - f) * 4.0)
			var mid_y := lerpf(a.y, b.y, f)
			p.y = clampf(p.y, mid_y - band, mid_y + band)
		p.y = maxf(p.y, floor_y)
		pts[i] = p
	return pts


func _build_bolt_mesh(from: Vector3, to: Vector3, cam_pos: Vector3, limit: float, ground_strike: bool) -> ArrayMesh:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var floor_y := GameConst.GROUND_Y + 2.0 if ground_strike else minf(from.y, to.y) - 150.0
	var main := _channel(from, to, 7, 0.11 if ground_strike else 0.2, floor_y, ground_strike)
	_add_ribbon(main, cam_pos, 1.0, 0.0, 0.0, 1.0, 1.0, false, verts, cols, uvs, idx)
	_add_ribbon(main, cam_pos, 1.0, 0.0, 0.0, 1.0, 1.0, true, verts, cols, uvs, idx)
	var total := from.distance_to(to)
	var last := main.size() - 1
	for _k in _rng.randi_range(3, 7):
		var i0 := _rng.randi_range(int(last * 0.08), int(last * 0.7))
		var origin := main[i0]
		var main_dir := (main[mini(i0 + 4, last)] - origin).normalized()
		var lateral := Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)).normalized()
		var bdir := (main_dir + lateral * _rng.randf_range(0.5, 1.2)).normalized()
		var blen := total * _rng.randf_range(0.12, 0.35)
		var bend := origin + bdir * blen
		if ground_strike:
			bend.y = maxf(bend.y, GameConst.GROUND_Y + 25.0)
		var br := _channel(origin, bend, 5, 0.25, floor_y, ground_strike)
		var f0 := float(i0) / float(last)
		var f1 := minf(f0 + 0.35 * blen / maxf(total, 1.0) + 0.05, 1.0)
		_add_ribbon(br, cam_pos, 0.45, 0.5, f0, f1, 0.6, false, verts, cols, uvs, idx)
		_add_ribbon(br, cam_pos, 0.45, 0.5, f0, f1, 0.4, true, verts, cols, uvs, idx)
		if _rng.randf() < 0.4 and br.size() > 4:
			var j := _rng.randi_range(1, br.size() - 3)
			var sdir := (bdir + Vector3(_rng.randf_range(-1.0, 1.0), -0.3, _rng.randf_range(-1.0, 1.0)) * 0.7).normalized()
			var send := br[j] + sdir * blen * _rng.randf_range(0.3, 0.6)
			if ground_strike:
				send.y = maxf(send.y, GameConst.GROUND_Y + 25.0)
			var sb := _channel(br[j], send, 4, 0.25, floor_y, ground_strike)
			var fs := lerpf(f0, f1, float(j) / float(br.size() - 1))
			_add_ribbon(sb, cam_pos, 0.3, 1.0, fs, minf(fs + 0.1, 1.0), 0.45, false, verts, cols, uvs, idx)
	# keep every vertex inside the far plane without changing its screen position
	for i in verts.size():
		var rel := verts[i] - cam_pos
		var d := rel.length()
		if d > limit:
			verts[i] = cam_pos + rel * (limit / d)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Camera-facing strip along `pts`. Width grows with distance so the channel stays >= ~1.5 px.
func _add_ribbon(pts: PackedVector3Array, cam_pos: Vector3, width_mul: float, level: float, uv0: float, uv1: float,
		bright: float, glow: bool, verts: PackedVector3Array, cols: PackedColorArray, uvs: PackedVector2Array, idx: PackedInt32Array) -> void:
	var n := pts.size()
	if n < 2:
		return
	var base := verts.size()
	for i in n:
		var p := pts[i]
		var tangent := pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]
		var view := cam_pos - p
		var side := tangent.cross(view)
		if side.length_squared() < 0.000001:
			side = Vector3.RIGHT
		side = side.normalized()
		var f := float(i) / float(n - 1)
		var taper := (1.0 - f * f * 0.5) if level <= 0.0 else (1.0 - f * 0.85)
		var w := maxf(1.0, view.length() * 0.0022) * width_mul * taper * (7.0 if glow else 1.0)
		var c := Color(bright, level, 1.0 if glow else 0.0, (0.18 if glow else 1.0) * taper)
		var v := lerpf(uv0, uv1, f)
		verts.append(p - side * w)
		verts.append(p + side * w)
		cols.append(c)
		cols.append(c)
		uvs.append(Vector2(0.0, v))
		uvs.append(Vector2(1.0, v))
	for i in n - 1:
		var a := base + i * 2
		idx.append(a)
		idx.append(a + 1)
		idx.append(a + 2)
		idx.append(a + 1)
		idx.append(a + 3)
		idx.append(a + 2)

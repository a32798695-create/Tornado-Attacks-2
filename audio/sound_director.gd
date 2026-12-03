class_name SoundDirector
extends Node3D
## Ambience mixing, tornado roar, Doppler sirens, delayed thunder and event sounds (Agent 8).
## Instanced by game.tscn (A1) and by the main-menu background with `menu_mode = true`.
## Listens to Events only; other agents' nodes are touched through duck typing.

@export var menu_mode := false

const SIREN_RADIUS := 1500.0
const MAX_SIRENS := 4
const SIREN_HEIGHT := 11.0
const SIREN_REFRESH := 4.0
const SPEED_OF_SOUND := 343.0
const THUNDER_NEAR_DISTANCE := 900.0
const ROAR_MAX_DISTANCE := 3200.0
const IMPACTS_PER_SECOND := 14.0
const WEATHER_GROUP := &"weather_system"
const AMBIENT_IDS: Array[StringName] = [&"city_ambience_loop", &"birds_loop", &"wind_loop", &"rain_loop", &"rain_roof_loop", &"heartbeat_loop"]
const IMPACT_SOUNDS := {
	&"wood": &"wood_impact", &"metal": &"metal_impact", &"glass": &"glass_shatter",
	&"concrete": &"concrete_impact", &"dirt": &"concrete_impact", &"plastic": &"plastic_impact",
	&"paper": &"debris_small", &"fabric": &"debris_small", &"foliage": &"debris_small",
	&"flesh": &"body_impact",
}

var _listener := Vector3.ZERO
var _amb := {}                   # id -> AudioStreamPlayer
var _amb_gain := {}              # id -> current linear gain
var _amb_target := {}            # id -> target linear gain
var _amb_pitch := {}             # id -> target pitch
var _tornadoes := {}             # key (int) -> Dictionary
var _sirens := {}                # Vector3i -> Dictionary
var _siren_positions: Array[Vector3] = []
var _sirens_on := false
var _siren_timer := 0.0
var _thunders: Array[Dictionary] = []
var _thunder_players: Array[AudioStreamPlayer3D] = []
var _thunder_next := 0
var _impact_tokens := IMPACTS_PER_SECOND
var _last_by_key := {}
var _rain := 0.0
var _weather: Node = null
var _poll_timer := 0.0
var _sheltered := 0.0
var _in_vehicle := false
var _health_ratio := 1.0
var _phase: int = GameConst.DisasterPhase.CALM
var _wind_speed := 0.0
var _wind_ref := 0.0
var _gust_cooldown := 2.0
var _alarms := 0
var _menu_timer := 0.0
var _camera: Camera3D = null
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	for i in 3:
		var p := AudioStreamPlayer3D.new()
		p.name = "Thunder%d" % i
		p.top_level = true
		p.bus = Audio.BUS_AMBIENCE
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		p.max_distance = 0.0
		p.attenuation_filter_db = 0.0
		p.panning_strength = 0.6
		add_child(p)
		_thunder_players.append(p)
	_phase = Disaster.phase
	Events.disaster_phase_changed.connect(_on_phase_changed)
	Events.sirens_started.connect(_on_sirens_started)
	Events.sirens_stopped.connect(_on_sirens_stopped)
	Events.lightning_strike.connect(_on_lightning_strike)
	Events.lightning_flash.connect(_on_lightning_flash)
	Events.tornado_spawned.connect(_on_tornado_spawned)
	Events.tornado_dissipated.connect(_on_tornado_dissipated)
	Events.window_shattered.connect(_on_window_shattered)
	Events.debris_impact.connect(_on_debris_impact)
	Events.building_destroyed.connect(_on_building_destroyed)
	Events.building_damaged.connect(_on_building_damaged)
	Events.tree_uprooted.connect(_on_tree_uprooted)
	Events.pole_snapped.connect(_on_pole_snapped)
	Events.power_line_sparked.connect(_on_power_line_sparked)
	Events.vehicle_horn.connect(_on_vehicle_horn)
	Events.vehicle_wrecked.connect(_on_vehicle_wrecked)
	Events.npc_scream.connect(_on_npc_scream)
	Events.player_health_changed.connect(_on_player_health_changed)
	Events.player_damaged.connect(_on_player_damaged)
	Events.player_knocked_down.connect(_on_player_knocked_down)
	Events.player_died.connect(func(_c: StringName) -> void: _health_ratio = 1.0)
	Events.player_shelter_changed.connect(func(p: float) -> void: _sheltered = clampf(p, 0.0, 1.0))
	Events.player_entered_vehicle.connect(_on_entered_vehicle)
	Events.player_exited_vehicle.connect(_on_exited_vehicle)
	if Disaster.sirens_active and not menu_mode:
		_on_sirens_started()
	for t: Node in get_tree().get_nodes_in_group(GameConst.GROUP_TORNADO):
		if t is Node3D:
			_on_tornado_spawned(t as Node3D)


# =====================================================================================
# Frame update
# =====================================================================================
func _process(delta: float) -> void:
	_listener = Audio.get_listener_position()
	_impact_tokens = minf(IMPACTS_PER_SECOND, _impact_tokens + delta * IMPACTS_PER_SECOND)
	_poll_timer -= delta
	if _poll_timer <= 0.0:
		_poll_timer = 0.25
		_poll_slow()
	_update_ambience(delta)
	_update_thunder(delta)
	_update_sirens(delta)
	_update_tornado_mix(delta)
	if menu_mode:
		_update_menu(delta)


func _physics_process(_delta: float) -> void:
	# followers move on physics steps so the players' Doppler tracking sees smooth velocities
	for key: int in _tornadoes:
		var e: Dictionary = _tornadoes[key]
		var node := _tornado_node(key)
		if node != null:
			e["pos"] = node.global_position
		(e["follower"] as Node3D).global_position = (e["pos"] as Vector3) + Vector3(0.0, 40.0, 0.0)


## Tornado nodes are referenced by instance id (key) so a freed tornado never trips typed code.
func _tornado_node(key: int) -> Node3D:
	if key <= 0:
		return null
	return instance_from_id(key) as Node3D


## WeatherSystem (A5) is duck-typed through its group; cached and looked up again once freed.
func _weather_node() -> Node:
	if not is_instance_valid(_weather) or not _weather.is_inside_tree():
		_weather = get_tree().get_first_node_in_group(WEATHER_GROUP)
	return _weather


func _poll_slow() -> void:
	var ws := _weather_node()
	var rain: Variant = ws.get(&"rain_amount") if ws != null else null
	var hail: Variant = ws.get(&"hail_amount") if ws != null else null
	if rain != null:
		_rain = clampf(maxf(float(rain), float(hail) * 0.8 if hail != null else 0.0), 0.0, 1.0)
	else:
		_rain = clampf(Wind.storm_intensity, 0.0, 1.0)
	if menu_mode:
		_rain = maxf(_rain, 0.8)
	var w := Wind.get_wind(_listener).length()
	if menu_mode:
		w = maxf(w, 17.0)
	_wind_speed = w * (1.0 - _sheltered * 0.75)
	# gust one-shots on rising wind
	_gust_cooldown -= 0.25
	if _wind_speed - _wind_ref > 2.5 and _wind_speed > 12.0 and _gust_cooldown <= 0.0:
		_gust_cooldown = _rng.randf_range(3.0, 6.0)
		Audio.play_2d(&"wind_gust", clampf(-14.0 + _wind_speed * 0.35, -12.0, 0.0), _rng.randf_range(0.85, 1.15), Audio.BUS_AMBIENCE)
	_wind_ref = lerpf(_wind_ref, _wind_speed, 0.3)
	var cam := get_viewport().get_camera_3d()
	if cam != _camera:
		_camera = cam
		if cam != null and cam.doppler_tracking == Camera3D.DOPPLER_TRACKING_DISABLED:
			cam.doppler_tracking = Camera3D.DOPPLER_TRACKING_PHYSICS_STEP


func _update_ambience(delta: float) -> void:
	if _amb.is_empty():
		if not Audio.has_stream(&"wind_loop"):
			return
		for id in AMBIENT_IDS:
			var p := AudioStreamPlayer.new()
			p.name = String(id)
			p.stream = Audio.get_stream(id)
			p.bus = Audio.BUS_SFX if id == &"heartbeat_loop" else Audio.BUS_AMBIENCE
			p.volume_db = -80.0
			add_child(p)
			_amb[id] = p
			_amb_gain[id] = 0.0
	var shelter := maxf(_sheltered, 1.0 if _in_vehicle else 0.0)
	var calm := _phase == GameConst.DisasterPhase.CALM and Wind.storm_intensity < 0.25
	var city := 1.0
	if _phase >= GameConst.DisasterPhase.TORNADO_ACTIVE:
		city = 0.0
	elif _phase >= GameConst.DisasterPhase.TORNADO_FORMING:
		city = 0.1
	elif _phase >= GameConst.DisasterPhase.STORM_WARNING:
		city = 0.35
	_amb_target[&"city_ambience_loop"] = (0.12 if menu_mode else city) * (1.0 - shelter * 0.5)
	_amb_target[&"birds_loop"] = 1.0 if calm and not menu_mode else 0.0
	var wg := smoothstep(1.0, 30.0, _wind_speed)
	_amb_target[&"wind_loop"] = clampf(wg, 0.04, 1.0)
	_amb_pitch[&"wind_loop"] = 0.75 + clampf(_wind_speed / 50.0, 0.0, 0.75)
	_amb_target[&"rain_loop"] = _rain * (1.0 - shelter)
	_amb_target[&"rain_roof_loop"] = _rain * shelter
	var hb := 0.0
	if _health_ratio < 0.3 and _health_ratio > 0.0 and not menu_mode:
		hb = 0.5 + 0.5 * (1.0 - _health_ratio / 0.3)
	_amb_target[&"heartbeat_loop"] = hb
	_amb_pitch[&"heartbeat_loop"] = 1.0 + 0.4 * clampf(1.0 - _health_ratio / 0.3, 0.0, 1.0)
	for id: StringName in _amb:
		var p: AudioStreamPlayer = _amb[id]
		var g: float = move_toward(float(_amb_gain[id]), float(_amb_target.get(id, 0.0)), delta * 0.5)
		_amb_gain[id] = g
		if g < 0.003:
			if p.playing:
				p.stop()
			continue
		if not p.playing:
			p.play(_rng.randf() * p.stream.get_length() * 0.9)
		p.volume_db = linear_to_db(g) + Audio.get_base_db(id)
		p.pitch_scale = lerpf(p.pitch_scale, float(_amb_pitch.get(id, 1.0)), minf(delta * 1.5, 1.0))


# =====================================================================================
# Tornado roar
# =====================================================================================
func _on_tornado_spawned(t: Node3D) -> void:
	if t == null or not is_instance_valid(t) or _tornadoes.has(t.get_instance_id()):
		return
	_add_tornado_source(t.get_instance_id(), t, t.global_position)


func _add_tornado_source(key: int, node: Node3D, pos: Vector3) -> void:
	var follower := Node3D.new()
	follower.name = "TornadoSound"
	follower.top_level = true
	add_child(follower)
	follower.global_position = pos + Vector3(0.0, 40.0, 0.0)
	var roar := _loop_player(&"tornado_roar_loop", follower, AudioStreamPlayer3D.ATTENUATION_DISABLED, ROAR_MAX_DISTANCE)
	var far := _loop_player(&"tornado_roar_loop", follower, AudioStreamPlayer3D.ATTENUATION_DISABLED, ROAR_MAX_DISTANCE)
	far.pitch_scale = 0.55
	var debris := _loop_player(&"tornado_debris_loop", follower, AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE, 700.0)
	debris.unit_size = 40.0
	_tornadoes[key] = {"virtual": node == null, "pos": pos, "follower": follower, "roar": roar, "far": far, "debris": debris, "fade": 0.0, "dying": false}


func _loop_player(id: StringName, parent: Node3D, model: int, max_dist: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = Audio.get_stream(id)
	p.bus = Audio.BUS_SFX
	p.attenuation_model = model as AudioStreamPlayer3D.AttenuationModel
	p.max_distance = max_dist
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	p.volume_db = -80.0
	parent.add_child(p)
	return p


func _on_tornado_dissipated(t: Node3D) -> void:
	if t != null and is_instance_valid(t) and _tornadoes.has(t.get_instance_id()):
		_tornadoes[t.get_instance_id()]["dying"] = true


func _update_tornado_mix(delta: float) -> void:
	var dead: Array[int] = []
	for key: int in _tornadoes:
		var e: Dictionary = _tornadoes[key]
		var node := _tornado_node(key)
		var intensity := 0.85
		var core := 80.0
		if not e["virtual"]:
			if node == null:
				e["dying"] = true
			else:
				if node.has_method(&"get_intensity"):
					intensity = clampf(float(node.call(&"get_intensity")), 0.0, 1.0)
				if node.has_method(&"get_core_radius"):
					core = maxf(float(node.call(&"get_core_radius")), 10.0)
		var fade: float = e["fade"]
		fade = move_toward(fade, 0.0 if e["dying"] else 1.0, delta / (6.0 if e["dying"] else 2.0))
		e["fade"] = fade
		if e["dying"] and fade <= 0.0:
			dead.append(key)
			continue
		var d := _listener.distance_to(e["pos"] as Vector3)
		var level := maxf(intensity, 0.15) * fade
		var near := level / (1.0 + pow(maxf(d - core, 0.0) / (core * 3.0), 2.0))
		var far := level * 0.6 * clampf(1.0 - d / 2800.0, 0.0, 1.0)
		var roar: AudioStreamPlayer3D = e["roar"]
		var far_p: AudioStreamPlayer3D = e["far"]
		var debris: AudioStreamPlayer3D = e["debris"]
		_drive_loop(roar, &"tornado_roar_loop", near)
		_drive_loop(far_p, &"tornado_roar_loop", far)
		_drive_loop(debris, &"tornado_debris_loop", level if d < 700.0 else 0.0)
		roar.panning_strength = clampf(d / (core * 2.0), 0.15, 1.0)
		var k := clampf(d / 2000.0, 0.0, 1.0)
		_shape_filter(roar, d, lerpf(6000.0, 500.0, sqrt(k)), lerpf(-3.0, -30.0, k))
		_shape_filter(far_p, d, 300.0, -36.0)
	for key in dead:
		(_tornadoes[key]["follower"] as Node3D).queue_free()
		_tornadoes.erase(key)


func _drive_loop(p: AudioStreamPlayer3D, id: StringName, gain: float) -> void:
	if p.stream == null:
		p.stream = Audio.get_stream(id)
		if p.stream == null:
			return
	if gain < 0.002:
		if p.playing:
			p.stop()
		return
	if not p.playing:
		p.play(_rng.randf() * p.stream.get_length() * 0.9)
	p.volume_db = linear_to_db(gain) + Audio.get_base_db(id)


## Distance low-pass via the player's built-in high-shelf: Godot scales the shelf by
## (1 - linear attenuation); solve for attenuation_filter_db so the cut equals `shelf_db`.
func _shape_filter(p: AudioStreamPlayer3D, dist: float, cutoff_hz: float, shelf_db: float) -> void:
	p.attenuation_filter_cutoff_hz = cutoff_hz
	var m := db_to_linear(minf(p.volume_db, p.max_db))
	if p.max_distance > 0.0:
		m *= maxf(0.0, 1.0 - dist / p.max_distance)
	var room := 1.0 - minf(m, 1.0)
	p.attenuation_filter_db = clampf(shelf_db / maxf(room, 0.05), -80.0, 0.0)


func _update_menu(delta: float) -> void:
	_menu_timer += delta
	if _menu_timer > 2.5 and _tornadoes.is_empty() and _camera != null:
		# no menu tornado was announced: a distant virtual one on the horizon
		var fwd := -_camera.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized() if fwd.length_squared() > 0.001 else Vector3.FORWARD
		_add_tornado_source(-1, null, _camera.global_position + fwd * 1800.0)


# =====================================================================================
# Sirens (Doppler, rotating horns)
# =====================================================================================
func _on_sirens_started() -> void:
	_sirens_on = true
	_siren_timer = 0.0
	if not menu_mode:
		Audio.play_2d(&"emergency_alert", 0.0)
		Audio.duck(4.0, 2.5, 2.0)


func _on_sirens_stopped() -> void:
	_sirens_on = false
	for k: Vector3i in _sirens:
		_sirens[k]["state"] = &"down"


func _update_sirens(delta: float) -> void:
	if _sirens_on:
		_siren_timer -= delta
		if _siren_timer <= 0.0:
			_siren_timer = SIREN_REFRESH
			_refresh_sirens()
	var dead: Array[Vector3i] = []
	for k: Vector3i in _sirens:
		var e: Dictionary = _sirens[k]
		(e["horn"] as Node3D).rotate_y(float(e["spin"]) * delta)
		var p: AudioStreamPlayer3D = e["player"]
		var wind: float = e["wind"]
		if e["state"] == &"up":
			wind = minf(wind + delta / 3.5, 1.0)
		else:
			wind = maxf(wind - delta / 6.0, 0.0)
		e["wind"] = wind
		var ease_w := 1.0 - pow(1.0 - wind, 2.0)
		p.pitch_scale = lerpf(0.25, float(e["rate"]), ease_w)
		p.volume_db = Audio.get_base_db(&"siren_loop") + 4.0 + linear_to_db(maxf(ease_w, 0.001))
		if wind <= 0.0 and e["state"] == &"down":
			dead.append(k)
	for k in dead:
		(_sirens[k]["pole"] as Node3D).queue_free()
		_sirens.erase(k)


func _refresh_sirens() -> void:
	var stream := Audio.get_stream(&"siren_loop")
	if stream == null:
		_siren_timer = 0.5
		return
	if _siren_positions.is_empty():
		_siren_positions = CityLayout.get_siren_positions()
	var cand: Array = []
	for sp in _siren_positions:
		var d := Vector2(sp.x - _listener.x, sp.z - _listener.z).length()
		if d < SIREN_RADIUS:
			cand.append([d, sp])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var keep := {}
	for i in mini(MAX_SIRENS, cand.size()):
		var sp: Vector3 = cand[i][1]
		var key := Vector3i(roundi(sp.x), 0, roundi(sp.z))
		keep[key] = true
		if not _sirens.has(key):
			_sirens[key] = _make_siren(sp, stream)
		else:
			_sirens[key]["state"] = &"up"
	for k: Vector3i in _sirens:
		if not keep.has(k):
			_sirens[k]["state"] = &"down"


func _make_siren(pos: Vector3, stream: AudioStream) -> Dictionary:
	var pole := Node3D.new()
	pole.name = "Siren"
	pole.top_level = true
	add_child(pole)
	pole.global_position = pos + Vector3(0.0, SIREN_HEIGHT, 0.0)
	var horn := Node3D.new()
	horn.rotation.y = _rng.randf() * TAU
	pole.add_child(horn)
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.bus = Audio.BUS_SFX
	p.position = Vector3(0.0, 0.0, -0.6)
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.unit_size = 45.0
	p.max_distance = 2200.0
	p.max_db = 6.0
	p.emission_angle_enabled = true
	p.emission_angle_degrees = 65.0
	p.emission_angle_filter_attenuation_db = -14.0
	p.attenuation_filter_cutoff_hz = 2500.0
	p.attenuation_filter_db = -18.0
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	p.pitch_scale = 0.25
	p.volume_db = -60.0
	horn.add_child(p)
	p.play(_rng.randf() * stream.get_length() * 0.95)
	var spin := TAU / _rng.randf_range(9.0, 14.0) * (1.0 if _rng.randf() < 0.5 else -1.0)
	return {"pole": pole, "horn": horn, "player": p, "spin": spin, "wind": 0.0, "state": &"up", "rate": _rng.randf_range(0.96, 1.04)}


# =====================================================================================
# Thunder (delayed by distance / speed of sound)
# =====================================================================================
func _on_lightning_strike(pos: Vector3, intensity: float) -> void:
	var d := _listener.distance_to(pos)
	var near := d < THUNDER_NEAR_DISTANCE
	var vol := linear_to_db(clampf(intensity, 0.1, 1.5)) - 20.0 * log(1.0 + d / 1200.0) / log(10.0) + (3.0 if near else 0.0)
	var dir := (pos - _listener).normalized() if d > 1.0 else Vector3.FORWARD
	_thunders.append({"t": minf(d / SPEED_OF_SOUND, 14.0), "id": &"thunder_near" if near else &"thunder_far", "dir": dir, "vol": vol, "duck": d < 400.0})


func _on_lightning_flash(intensity: float) -> void:
	var a := _rng.randf() * TAU
	_thunders.append({"t": _rng.randf_range(2.5, 7.0), "id": &"thunder_far", "dir": Vector3(cos(a), 0.15, sin(a)).normalized(), "vol": -8.0 + linear_to_db(clampf(intensity, 0.1, 1.5)), "duck": false})


func _update_thunder(delta: float) -> void:
	for i in range(_thunders.size() - 1, -1, -1):
		var e: Dictionary = _thunders[i]
		e["t"] = float(e["t"]) - delta
		if float(e["t"]) > 0.0:
			continue
		_thunders.remove_at(i)
		var s := Audio.get_stream(e["id"])
		if s == null:
			continue
		var p := _thunder_players[_thunder_next]
		_thunder_next = (_thunder_next + 1) % _thunder_players.size()
		p.stop()
		p.stream = s
		p.global_position = _listener + (e["dir"] as Vector3) * 30.0
		p.volume_db = float(e["vol"]) + Audio.get_base_db(e["id"])
		p.pitch_scale = _rng.randf_range(0.9, 1.1)
		p.play()
		if e["duck"]:
			Audio.duck(5.0, 1.0, 2.0)


# =====================================================================================
# Event sounds
# =====================================================================================
func _allow(key: StringName, interval: float) -> bool:
	var now := Time.get_ticks_msec() * 0.001
	if now - float(_last_by_key.get(key, -100.0)) < interval:
		return false
	_last_by_key[key] = now
	return true


func _take_token() -> bool:
	if _impact_tokens < 1.0:
		return false
	_impact_tokens -= 1.0
	return true


func _on_phase_changed(phase: int, _previous: int) -> void:
	_phase = phase


func _on_window_shattered(pos: Vector3, _normal: Vector3, count: int) -> void:
	if not _take_token():
		return
	Audio.play_3d(&"glass_shatter", pos, clampf(-6.0 + 3.0 * log(maxf(count, 1)) / log(2.0), -6.0, 4.0), _rng.randf_range(0.9, 1.15), 130.0)


func _on_debris_impact(pos: Vector3, impulse: float, material: StringName) -> void:
	if impulse < 5.0 or not _take_token():
		return
	var lg := log(maxf(impulse, 1.0)) / log(10.0)
	var id: StringName = IMPACT_SOUNDS.get(material, &"debris_small")
	if id == &"wood_impact" and impulse > 3000.0 and _rng.randf() < 0.3:
		id = &"wood_crack"
	var vol := clampf(-20.0 + 8.0 * (lg - 1.0), -20.0, 2.0)
	if id == &"glass_shatter":
		vol -= 6.0
	var pitch := clampf(1.25 - 0.1 * lg, 0.7, 1.3) * _rng.randf_range(0.93, 1.07)
	Audio.play_3d(id, pos, vol, pitch, 60.0 + 25.0 * lg)


func _on_building_destroyed(b: Node3D) -> void:
	if b == null or not is_instance_valid(b):
		return
	var pos: Vector3 = b.call(&"get_center") if b.has_method(&"get_center") else b.global_position
	Audio.play_3d(&"building_collapse", pos, 0.0, _rng.randf_range(0.9, 1.05), 700.0)
	if pos.distance_to(_listener) < 150.0:
		Audio.duck(3.0, 1.5, 2.0)


func _on_building_damaged(b: Node3D, stage: int) -> void:
	if b == null or not is_instance_valid(b) or not _allow(&"bdmg", 0.15):
		return
	var pos: Vector3 = b.call(&"get_center") if b.has_method(&"get_center") else b.global_position
	if stage == GameConst.DamageStage.ROOF_TORN:
		Audio.play_3d(&"wood_crack", pos, 0.0, _rng.randf_range(0.8, 1.0), 260.0)
	elif stage == GameConst.DamageStage.WALLS_COLLAPSED:
		Audio.play_3d(&"concrete_impact", pos, 3.0, _rng.randf_range(0.6, 0.75), 320.0)


func _on_tree_uprooted(pos: Vector3) -> void:
	Audio.play_3d(&"tree_crack", pos, 0.0, _rng.randf_range(0.9, 1.1), 250.0)


func _on_pole_snapped(pos: Vector3) -> void:
	Audio.play_3d(&"metal_impact", pos, 0.0, _rng.randf_range(0.6, 0.72), 220.0)
	Audio.play_3d(&"wood_crack", pos + Vector3.UP * 4.0, -4.0, _rng.randf_range(0.8, 1.0), 200.0)


func _on_power_line_sparked(pos: Vector3) -> void:
	Audio.play_3d(&"power_spark", pos, 0.0, _rng.randf_range(0.9, 1.1), 160.0)
	if _allow(&"transformer", 4.0) and _rng.randf() < 0.3:
		Audio.play_3d(&"transformer_explode", pos, 0.0, _rng.randf_range(0.9, 1.05), 900.0)
		if pos.distance_to(_listener) < 200.0:
			Audio.duck(4.0, 0.8, 1.5)


func _on_vehicle_horn(pos: Vector3, duration: float) -> void:
	var pitch := _rng.randf_range(0.95, 1.06)
	if duration <= 0.85:
		Audio.play_3d(&"car_horn", pos, 0.0, pitch, 250.0)
		return
	var p := Audio.play_3d(&"car_horn_loop", pos, 0.0, pitch, 250.0)
	if p != null:
		get_tree().create_timer(duration).timeout.connect(Audio.stop_if_serial.bind(p, int(p.get_meta(&"serial", -1))))


func _on_vehicle_wrecked(v: Node3D) -> void:
	if v == null or not is_instance_valid(v):
		return
	Audio.play_3d(&"car_crash", v.global_position, 0.0, _rng.randf_range(0.9, 1.1), 300.0)
	if _alarms < 2 and _rng.randf() < 0.4:
		var p := Audio.play_attached(&"car_alarm_loop", v, true)
		if p != null:
			_alarms += 1
			get_tree().create_timer(25.0).timeout.connect(_end_alarm.bind(p))


func _end_alarm(p: AudioStreamPlayer3D) -> void:
	_alarms = maxi(_alarms - 1, 0)
	if is_instance_valid(p):
		p.queue_free()


func _on_npc_scream(pos: Vector3) -> void:
	if not _allow(&"scream", 0.25):
		return
	var id := &"npc_scream" if _rng.randf() < 0.6 else &"npc_shout"
	Audio.play_3d(id, pos, 0.0, _rng.randf_range(0.85, 1.35), 140.0)


func _on_player_health_changed(health: float, max_health: float) -> void:
	_health_ratio = clampf(health / maxf(max_health, 1.0), 0.0, 1.0)


func _on_player_damaged(amount: float, _source: StringName) -> void:
	if amount >= 4.0 and _allow(&"hurt", 0.4):
		Audio.play_2d(&"player_hurt", clampf(-6.0 + amount * 0.2, -6.0, 2.0), _rng.randf_range(0.95, 1.08))


func _on_player_knocked_down() -> void:
	Audio.play_2d(&"body_impact", 0.0, _rng.randf_range(0.9, 1.1))


func _on_entered_vehicle(v: Node3D) -> void:
	_in_vehicle = true
	if v != null and is_instance_valid(v):
		Audio.play_3d(&"car_door", v.global_position, 0.0, _rng.randf_range(0.95, 1.05), 40.0)


func _on_exited_vehicle(v: Node3D) -> void:
	_in_vehicle = false
	if v != null and is_instance_valid(v):
		Audio.play_3d(&"car_door", v.global_position, 0.0, _rng.randf_range(0.95, 1.05), 40.0)


## Debug / tests: number of active siren emitters and tornado roar sources.
func get_debug_counts() -> Dictionary:
	return {"sirens": _sirens.size(), "tornadoes": _tornadoes.size(), "pending_thunder": _thunders.size(), "ambience": _amb.size()}

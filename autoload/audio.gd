extends Node
## Autoload `Audio` — sound playback API + procedural sound bank.
## OWNER: Agent 8 (Audio/VFX/Optimization). Consumers: everyone.
##
## The game ships with no audio files: every sound id of docs/ARCHITECTURE.md §7 is synthesised
## by `SoundBank` (res://audio/) on the WorkerThreadPool at startup and cached in
## user://sound_cache (versioned) — later launches just load the cache.
## Buses (created at runtime): Master (hard limiter), SFX, Ambience, UI. `set_muffle(amount)`
## low-passes SFX + Ambience (not UI) when the listener is indoors / in a vehicle / in a basement.
##
## Contract (unchanged; trailing optional parameters only were added):
##   play_3d(id, pos, volume_db, pitch, max_distance) -> AudioStreamPlayer3D (pooled one-shot, may be null)
##   play_attached(id, node, loop, volume_db, bus, max_distance = profile) -> AudioStreamPlayer3D
##       (follows node; caller stops/frees loops)
##   play_2d(id, volume_db, pitch, bus) -> AudioStreamPlayer
##   play_ui(id)
##   register_stream(id, stream), get_stream(id), has_stream(id)
##   set_muffle(amount 0..1)
## Extras: duck(amount_db, hold, release), get_listener_position(), get_base_db(id),
##   stop_if_serial(player, serial), signal bank_ready, bank_loaded, bank_stats.
##
## Mixing rules applied to every play_* call: per-id base level (PROFILES), per-id voice cap,
## retrigger de-duplication (same id at the same spot within `min_interval`), distance culling,
## priority-based voice stealing and distance-dependent air absorption (high-shelf cut-off).

signal bank_ready

const BUS_SFX := &"SFX"
const BUS_AMBIENCE := &"Ambience"
const BUS_UI := &"UI"
const POOL_3D := 32
const POOL_2D := 8

## id -> [base_db, max_voices, min_retrigger_s, default_max_distance (0 = 2D / unlimited)]
const PROFILES := {
	&"ui_click": [-4.0, 3, 0.03, 0.0],
	&"ui_back": [-4.0, 2, 0.03, 0.0],
	&"ui_toggle": [-4.0, 2, 0.03, 0.0],
	&"wind_loop": [0.0, 2, 0.0, 0.0],
	&"wind_gust": [-3.0, 2, 0.8, 0.0],
	&"rain_loop": [-2.0, 2, 0.0, 0.0],
	&"rain_roof_loop": [-2.0, 2, 0.0, 0.0],
	&"tornado_roar_loop": [0.0, 4, 0.0, 3200.0],
	&"tornado_debris_loop": [0.0, 4, 0.0, 600.0],
	&"siren_loop": [0.0, 6, 0.0, 2000.0],
	&"thunder_near": [0.0, 2, 0.3, 0.0],
	&"thunder_far": [-2.0, 3, 0.3, 0.0],
	&"glass_shatter": [-1.0, 5, 0.03, 120.0],
	&"metal_impact": [-2.0, 5, 0.03, 160.0],
	&"wood_impact": [-3.0, 5, 0.03, 120.0],
	&"wood_crack": [-1.0, 3, 0.08, 200.0],
	&"concrete_impact": [-2.0, 5, 0.03, 150.0],
	&"plastic_impact": [-5.0, 4, 0.03, 80.0],
	&"debris_small": [-7.0, 6, 0.02, 60.0],
	&"building_collapse": [3.0, 3, 0.2, 700.0],
	&"tree_crack": [0.0, 3, 0.1, 250.0],
	&"power_spark": [-3.0, 3, 0.1, 150.0],
	&"transformer_explode": [4.0, 2, 0.5, 900.0],
	&"car_horn": [-3.0, 4, 0.1, 250.0],
	&"car_horn_loop": [-3.0, 4, 0.1, 250.0],
	&"car_engine_loop": [-6.0, 12, 0.0, 90.0],
	&"car_door": [-5.0, 2, 0.15, 40.0],
	&"car_crash": [1.0, 3, 0.1, 300.0],
	&"car_alarm_loop": [-6.0, 3, 0.5, 220.0],
	&"footstep_concrete": [-12.0, 4, 0.05, 30.0],
	&"footstep_grass": [-12.0, 4, 0.05, 30.0],
	&"footstep_wood": [-12.0, 4, 0.05, 30.0],
	&"player_hurt": [-3.0, 1, 0.25, 0.0],
	&"npc_scream": [-4.0, 3, 0.15, 140.0],
	&"npc_shout": [-5.0, 3, 0.1, 100.0],
	&"body_impact": [-3.0, 4, 0.05, 60.0],
	&"wiper": [-8.0, 2, 0.1, 20.0],
	&"heartbeat_loop": [-2.0, 1, 0.0, 0.0],
	&"emergency_alert": [-6.0, 1, 1.0, 0.0],
	&"birds_loop": [-8.0, 2, 0.0, 0.0],
	&"city_ambience_loop": [-6.0, 2, 0.0, 0.0],
}
const DEFAULT_PROFILE := [0.0, 6, 0.0, 150.0]
const BENCHMARK_SCRIPT := "res://optimization/benchmark.gd"

var _streams := {}               # StringName -> AudioStream
var _pool3d: Array[AudioStreamPlayer3D] = []
var _pool2d: Array[AudioStreamPlayer] = []
var _warned := {}
var _muffle_sfx: AudioEffectLowPassFilter
var _muffle_amb: AudioEffectLowPassFilter
var muffle: float = 0.0

## True once every bank sound is registered (cache load or synthesis finished).
var bank_loaded: bool = false
## {count, ms, from_cache, per_id_ms}
var bank_stats := {}

var _bank: SoundBank
var _bank_pending_save := {}
var _last_progress := -1.0
var _listener_pos := Vector3.ZERO
var _has_listener := false
var _serial: int = 0
var _last_play := {}             # id -> [time_s, Vector3]
var _amb_base_db: float = 0.0
var _duck_db: float = 0.0
var _duck_target: float = 0.0
var _duck_hold: float = 0.0
var _duck_release: float = 1.5


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_buses()
	for i in POOL_3D:
		var p := AudioStreamPlayer3D.new()
		p.name = "Voice3D_%d" % i
		p.bus = BUS_SFX
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		# pooled voices teleport between uses: Doppler tracking would read that as a huge velocity
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		p.process_mode = Node.PROCESS_MODE_PAUSABLE
		add_child(p)
		_pool3d.append(p)
	for i in POOL_2D:
		var p := AudioStreamPlayer.new()
		p.name = "Voice2D_%d" % i
		p.bus = BUS_SFX
		add_child(p)
		_pool2d.append(p)
	Events.audio_settings_changed.connect(apply_volumes)
	apply_volumes()
	_init_bank()
	_maybe_start_benchmark.call_deferred()


func _exit_tree() -> void:
	# never leave worker tasks running while the engine shuts down
	if _bank != null and _bank.is_running():
		_bank.finish()


func _setup_buses() -> void:
	for bus_name: StringName in [BUS_SFX, BUS_AMBIENCE, BUS_UI]:
		if AudioServer.get_bus_index(bus_name) == -1:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, &"Master")
	_muffle_sfx = AudioEffectLowPassFilter.new()
	_muffle_sfx.cutoff_hz = 20000.0
	_muffle_amb = AudioEffectLowPassFilter.new()
	_muffle_amb.cutoff_hz = 20000.0
	var sfx := AudioServer.get_bus_index(BUS_SFX)
	var amb := AudioServer.get_bus_index(BUS_AMBIENCE)
	AudioServer.add_bus_effect(sfx, _muffle_sfx)
	AudioServer.add_bus_effect(amb, _muffle_amb)
	AudioServer.set_bus_effect_enabled(sfx, AudioServer.get_bus_effect_count(sfx) - 1, false)
	AudioServer.set_bus_effect_enabled(amb, AudioServer.get_bus_effect_count(amb) - 1, false)
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -0.5
	AudioServer.add_bus_effect(AudioServer.get_bus_index(&"Master"), limiter)


func apply_volumes() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(Settings.master_volume, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS_SFX), linear_to_db(maxf(Settings.sfx_volume, 0.0001)))
	_amb_base_db = linear_to_db(maxf(Settings.ambience_volume, 0.0001))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS_AMBIENCE), _amb_base_db + _duck_db)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS_UI), linear_to_db(maxf(Settings.ui_volume, 0.0001)))


# =====================================================================================
# Sound bank
# =====================================================================================
func _init_bank() -> void:
	_bank = SoundBank.new()
	if not _should_build_bank():
		return
	var cached := _bank.load_cache()
	if not cached.is_empty():
		_register_bank(cached)
		return
	_bank.start()
	Events.loading_progress.emit(0.0, "Синтез звуков…")


## Command-line tools (`--script`, e.g. tools/check_scripts.gd) never need sounds.
func _should_build_bank() -> bool:
	var args := OS.get_cmdline_args()
	return not (args.has("--script") or args.has("-s"))


func _register_bank(streams: Dictionary) -> void:
	for id: StringName in streams:
		register_stream(id, streams[id])
	bank_loaded = true
	bank_stats = {
		"count": streams.size(),
		"ms": _bank.total_ms,
		"from_cache": _bank.from_cache,
		"per_id_ms": _bank.gen_ms.duplicate(),
	}
	print_verbose("Audio: %d sounds ready in %.0f ms (cache: %s)" % [streams.size(), _bank.total_ms, _bank.from_cache])
	bank_ready.emit()


## Synthesises the whole bank again (ignores and rewrites the cache). Used by tests/tools.
func regenerate_bank() -> void:
	if _bank.is_running():
		return
	bank_loaded = false
	_bank.start()


func get_bank() -> SoundBank:
	return _bank


func _poll_bank() -> void:
	if _bank.is_running():
		var p := _bank.get_progress()
		var done := _bank.is_finished()
		if p - _last_progress >= 0.05 or done:
			_last_progress = p
			Events.loading_progress.emit(p, "Синтез звуков… %d%%" % int(p * 100.0))
		if done:
			var streams := _bank.finish()
			_register_bank(streams)
			_bank_pending_save = streams
	elif not _bank_pending_save.is_empty():
		if _bank.save_cache_step(_bank_pending_save):
			_bank_pending_save = {}


func _maybe_start_benchmark() -> void:
	if not ResourceLoader.exists(BENCHMARK_SCRIPT):
		return
	var script := load(BENCHMARK_SCRIPT) as GDScript
	if script == null or not bool(script.call(&"should_run")):
		return
	var node := script.new() as Node
	node.name = "FirstLaunchBenchmark"
	add_child(node)


# =====================================================================================
# Per-frame
# =====================================================================================
func _process(delta: float) -> void:
	_poll_bank()
	_update_listener()
	_update_duck(delta)


func _update_listener() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam != null and cam.is_inside_tree():
		_listener_pos = cam.global_position
		_has_listener = true
	elif is_instance_valid(GameState.focus_node):
		_listener_pos = GameState.focus_node.global_position
		_has_listener = true
	else:
		_has_listener = false


func get_listener_position() -> Vector3:
	return _listener_pos


func has_listener() -> bool:
	return _has_listener


## Temporarily lowers the Ambience bus (thunder claps, explosions, alerts).
func duck(amount_db: float, hold: float = 0.4, release: float = 1.5) -> void:
	_duck_target = minf(_duck_target, -absf(amount_db))
	_duck_hold = maxf(_duck_hold, hold)
	_duck_release = maxf(release, 0.05)


func _update_duck(delta: float) -> void:
	if _duck_target == 0.0 and _duck_db == 0.0:
		return
	if _duck_target < _duck_db:
		_duck_db = maxf(_duck_db - 60.0 * delta, _duck_target)
	elif _duck_hold > 0.0:
		_duck_hold -= delta
	else:
		_duck_target = 0.0
		_duck_db = minf(_duck_db + delta * 12.0 / _duck_release, 0.0)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS_AMBIENCE), _amb_base_db + _duck_db)


# =====================================================================================
# Streams
# =====================================================================================
func register_stream(id: StringName, stream: AudioStream) -> void:
	_streams[id] = stream


func has_stream(id: StringName) -> bool:
	return _streams.has(id)


func get_stream(id: StringName) -> AudioStream:
	var s: AudioStream = _streams.get(id)
	if s == null and bank_loaded and not _warned.has(id):
		_warned[id] = true
		push_warning("Audio: no stream registered for '%s'" % id)
	return s


func _profile(id: StringName) -> Array:
	return PROFILES.get(id, DEFAULT_PROFILE)


## Base mix level (dB) of an id; directors add it to their own players.
func get_base_db(id: StringName) -> float:
	return float(_profile(id)[0])


func get_default_max_distance(id: StringName) -> float:
	return float(_profile(id)[3])


# =====================================================================================
# Playback
# =====================================================================================
func play_3d(id: StringName, pos: Vector3, volume_db := 0.0, pitch := 1.0, max_distance := 150.0) -> AudioStreamPlayer3D:
	var s := get_stream(id)
	if s == null:
		return null
	var prof := _profile(id)
	var dist := _listener_pos.distance_to(pos) if _has_listener else 0.0
	if max_distance > 0.0 and dist > max_distance:
		return null
	if not _retrigger_ok(id, pos, float(prof[2])):
		return null
	var vol := volume_db + float(prof[0])
	var unit := maxf(max_distance / 12.0, 1.0) if max_distance > 0.0 else 10.0
	var est := vol - 20.0 * log(maxf(dist, unit) / unit) / log(10.0)
	var p := _acquire_3d(id, est, int(prof[1]))
	if p == null:
		return null
	p.stop()
	p.stream = s
	p.global_position = pos
	p.volume_db = vol
	p.pitch_scale = pitch
	p.max_distance = max_distance
	p.unit_size = unit
	p.attenuation_filter_db = -24.0
	p.attenuation_filter_cutoff_hz = _air_cutoff(dist, max_distance if max_distance > 0.0 else 300.0)
	_mark(p, id, est)
	p.play()
	return p


func play_attached(id: StringName, node: Node3D, loop := false, volume_db := 0.0, bus := BUS_SFX, max_distance := -1.0) -> AudioStreamPlayer3D:
	var s := get_stream(id)
	if s == null or node == null or not is_instance_valid(node):
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = s
	p.bus = bus
	p.volume_db = volume_db + get_base_db(id)
	var md := max_distance if max_distance > 0.0 else get_default_max_distance(id)
	if md <= 0.0:
		md = 150.0
	p.max_distance = md
	p.unit_size = maxf(md / 12.0, 1.0)
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	node.add_child(p)
	var from := 0.0
	if loop:
		var wav := s as AudioStreamWAV
		if wav != null and wav.loop_mode == AudioStreamWAV.LOOP_DISABLED:
			p.finished.connect(p.play)
		else:
			from = randf() * s.get_length() * 0.9   # desynchronise identical loops
	else:
		p.finished.connect(p.queue_free)
	_serial += 1
	p.set_meta(&"serial", _serial)
	p.play(from)
	return p


func play_2d(id: StringName, volume_db := 0.0, pitch := 1.0, bus := BUS_SFX) -> AudioStreamPlayer:
	var s := get_stream(id)
	if s == null:
		return null
	var prof := _profile(id)
	if not _retrigger_ok(id, Vector3.ZERO, float(prof[2])):
		return null
	var p := _acquire_2d(id, int(prof[1]))
	p.stop()
	p.stream = s
	p.bus = bus
	p.process_mode = Node.PROCESS_MODE_ALWAYS if bus == BUS_UI else Node.PROCESS_MODE_PAUSABLE
	p.volume_db = volume_db + float(prof[0])
	p.pitch_scale = pitch
	_serial += 1
	p.set_meta(&"id", id)
	p.set_meta(&"serial", _serial)
	p.play()
	return p


func play_ui(id: StringName) -> void:
	play_2d(id, 0.0, 1.0, BUS_UI)


## Stops a pooled voice only if it still plays the sound that returned `serial`
## (pooled voices get reused — never stop a voice you no longer own).
func stop_if_serial(p: Node, serial: int) -> void:
	if is_instance_valid(p) and int(p.get_meta(&"serial", -1)) == serial:
		if p is AudioStreamPlayer3D:
			(p as AudioStreamPlayer3D).stop()
		elif p is AudioStreamPlayer:
			(p as AudioStreamPlayer).stop()


## 0 = open air, 1 = deep basement. Low-passes the SFX and Ambience buses (UI stays clear).
func set_muffle(amount: float) -> void:
	muffle = clampf(amount, 0.0, 1.0)
	var cutoff := 20000.0 * pow(600.0 / 20000.0, muffle)
	_muffle_sfx.cutoff_hz = cutoff
	_muffle_amb.cutoff_hz = cutoff
	var on := muffle > 0.01
	for bus_name: StringName in [BUS_SFX, BUS_AMBIENCE]:
		var idx := AudioServer.get_bus_index(bus_name)
		for e in AudioServer.get_bus_effect_count(idx):
			if AudioServer.get_bus_effect(idx, e) is AudioEffectLowPassFilter:
				AudioServer.set_bus_effect_enabled(idx, e, on)


# =====================================================================================
# Voice management
# =====================================================================================
func _now() -> float:
	return Time.get_ticks_msec() * 0.001


func _retrigger_ok(id: StringName, pos: Vector3, min_interval: float) -> bool:
	if min_interval <= 0.0:
		return true
	var now := _now()
	var last: Array = _last_play.get(id, [])
	if not last.is_empty() and now - float(last[0]) < min_interval and (last[1] as Vector3).distance_squared_to(pos) < 9.0:
		return false
	_last_play[id] = [now, pos]
	return true


## Air absorption: far one-shots lose their highs (built-in high-shelf of AudioStreamPlayer3D).
func _air_cutoff(dist: float, max_distance: float) -> float:
	return 16000.0 * pow(0.08, clampf(dist / maxf(max_distance, 1.0), 0.0, 1.0))


func _mark(p: AudioStreamPlayer3D, id: StringName, est: float) -> void:
	_serial += 1
	p.set_meta(&"id", id)
	p.set_meta(&"est", est)
	p.set_meta(&"t", _now())
	p.set_meta(&"serial", _serial)


## Importance of a playing voice: its estimated level minus 6 dB per second of age.
func _importance(p: Node) -> float:
	return float(p.get_meta(&"est", -100.0)) - 6.0 * (_now() - float(p.get_meta(&"t", 0.0)))


func _acquire_3d(id: StringName, est: float, max_voices: int) -> AudioStreamPlayer3D:
	var same := 0
	var weakest_same: AudioStreamPlayer3D = null
	var weakest: AudioStreamPlayer3D = null
	var free: AudioStreamPlayer3D = null
	for p in _pool3d:
		if not p.playing:
			if free == null:
				free = p
			continue
		var imp := _importance(p)
		if p.get_meta(&"id", &"") == id:
			same += 1
			if weakest_same == null or imp < _importance(weakest_same):
				weakest_same = p
		if weakest == null or imp < _importance(weakest):
			weakest = p
	if same >= max_voices:
		return weakest_same if weakest_same != null and _importance(weakest_same) < est else null
	if free != null:
		return free
	return weakest if weakest != null and _importance(weakest) < est else null


func _acquire_2d(id: StringName, max_voices: int) -> AudioStreamPlayer:
	var same: Array[AudioStreamPlayer] = []
	var free: AudioStreamPlayer = null
	for p in _pool2d:
		if p.playing:
			if p.get_meta(&"id", &"") == id:
				same.append(p)
		elif free == null:
			free = p
	if same.size() >= max_voices:
		return same[0]
	if free != null:
		return free
	var oldest := _pool2d.pop_front() as AudioStreamPlayer
	_pool2d.append(oldest)
	return oldest

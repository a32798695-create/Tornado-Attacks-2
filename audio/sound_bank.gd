class_name SoundBank
extends RefCounted
## Procedural sound bank (Agent 8): synthesises every sound id on WorkerThreadPool and caches
## the results in user://sound_cache/*.res (versioned) so later launches only load them.
##
## Usage (Audio autoload):
##   var bank := SoundBank.new()
##   var cached := bank.load_cache()          # {} when missing / outdated
##   if cached.is_empty(): bank.start()       # async; poll is_finished() / get_progress()
##   var streams := bank.finish()             # id -> AudioStreamWAV
##   bank.save_cache_step(streams)            # call once per frame until it returns true

## Bump whenever a recipe changes: the cache is rebuilt.
const VERSION := 3
const CACHE_DIR := "user://sound_cache"
const MANIFEST_PATH := "user://sound_cache/manifest.cfg"

## id -> [mix_rate, loop, approx_seconds]  (every id of ARCHITECTURE §7 + internal helpers)
const SPECS := {
	&"ui_click": [44100, false, 0.05],
	&"ui_back": [44100, false, 0.12],
	&"ui_toggle": [44100, false, 0.1],
	&"wind_loop": [22050, true, 4.5],
	&"wind_gust": [22050, false, 2.8],
	&"rain_loop": [22050, true, 3.3],
	&"rain_roof_loop": [22050, true, 3.3],
	&"tornado_roar_loop": [22050, true, 4.5],
	&"tornado_debris_loop": [22050, true, 3.3],
	&"siren_loop": [22050, true, 4.3],
	&"thunder_near": [22050, false, 6.5],
	&"thunder_far": [22050, false, 5.0],
	&"glass_shatter": [44100, false, 1.3],
	&"metal_impact": [44100, false, 1.4],
	&"wood_impact": [44100, false, 0.45],
	&"wood_crack": [44100, false, 0.9],
	&"concrete_impact": [44100, false, 0.7],
	&"plastic_impact": [44100, false, 0.3],
	&"debris_small": [44100, false, 0.4],
	&"building_collapse": [22050, false, 5.5],
	&"tree_crack": [22050, false, 2.4],
	&"power_spark": [44100, false, 0.9],
	&"transformer_explode": [22050, false, 3.2],
	&"car_horn": [22050, false, 0.9],
	&"car_horn_loop": [22050, true, 1.0],
	&"car_engine_loop": [22050, true, 1.1],
	&"car_door": [44100, false, 0.6],
	&"car_crash": [44100, false, 1.8],
	&"car_alarm_loop": [22050, true, 2.0],
	&"footstep_concrete": [44100, false, 0.2],
	&"footstep_grass": [44100, false, 0.28],
	&"footstep_wood": [44100, false, 0.25],
	&"player_hurt": [22050, false, 0.6],
	&"npc_scream": [22050, false, 1.5],
	&"npc_shout": [22050, false, 0.75],
	&"body_impact": [44100, false, 0.35],
	&"wiper": [22050, false, 0.9],
	&"heartbeat_loop": [22050, true, 1.2],
	&"emergency_alert": [22050, false, 3.0],
	&"birds_loop": [22050, true, 4.3],
	&"city_ambience_loop": [22050, true, 4.4],
}

var gen_ms := {}                 ## id -> generation time (ms) of the last async run
var total_ms: float = 0.0
var from_cache: bool = false

var _ids: Array[StringName] = []
var _results := {}
var _mutex := Mutex.new()
var _group: int = -1
var _t0: int = 0
var _save_queue: Array[StringName] = []
var _saved_ok: bool = true


static func all_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in SPECS:
		out.append(id)
	return out


## Synthesises one sound synchronously (thread-safe).
static func build(id: StringName) -> AudioStreamWAV:
	var spec: Array = SPECS.get(id, [22050, false, 0.1])
	var fs: int = spec[0]
	return SynthDSP.to_wav(SoundRecipes.render(id, fs), fs, bool(spec[1]))


# ------------------------------------------------------------------ async generation
## Starts generating `ids` (default: all) on the WorkerThreadPool, longest sounds first.
func start(ids: Array[StringName] = []) -> void:
	_ids = ids.duplicate() if not ids.is_empty() else all_ids()
	_ids.sort_custom(func(a: StringName, b: StringName) -> bool: return _cost(a) > _cost(b))
	_results.clear()
	gen_ms.clear()
	from_cache = false
	_t0 = Time.get_ticks_usec()
	var tasks := maxi(OS.get_processor_count() - 1, 1)
	_group = WorkerThreadPool.add_group_task(_task, _ids.size(), tasks, true, "SoundBank")


static func _cost(id: StringName) -> float:
	var spec: Array = SPECS.get(id, [22050, false, 0.1])
	return float(spec[0]) * float(spec[2])


func _task(i: int) -> void:
	var id := _ids[i]
	var t := Time.get_ticks_usec()
	var s := build(id)
	var dt := (Time.get_ticks_usec() - t) / 1000.0
	_mutex.lock()
	_results[id] = s
	gen_ms[id] = dt
	_mutex.unlock()


func is_running() -> bool:
	return _group != -1


func is_finished() -> bool:
	return _group == -1 or WorkerThreadPool.is_group_task_completed(_group)


func get_progress() -> float:
	if _group == -1 or _ids.is_empty():
		return 1.0
	return float(WorkerThreadPool.get_group_processed_element_count(_group)) / _ids.size()


## Joins the worker tasks (blocks if still running) and returns id -> AudioStreamWAV.
func finish() -> Dictionary:
	if _group != -1:
		WorkerThreadPool.wait_for_group_task_completion(_group)
		_group = -1
		total_ms = (Time.get_ticks_usec() - _t0) / 1000.0
	_mutex.lock()
	var out := _results.duplicate()
	_mutex.unlock()
	return out


# ------------------------------------------------------------------ cache
## Returns all streams from the cache, or {} when it is missing, outdated or incomplete.
func load_cache() -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(MANIFEST_PATH) != OK or int(cfg.get_value("bank", "version", -1)) != VERSION:
		return {}
	var t := Time.get_ticks_usec()
	var out := {}
	for id: StringName in SPECS:
		var path := "%s/%s.res" % [CACHE_DIR, id]
		if not ResourceLoader.exists(path):
			return {}
		var s := ResourceLoader.load(path, "AudioStreamWAV", ResourceLoader.CACHE_MODE_IGNORE) as AudioStreamWAV
		if s == null or s.data.is_empty():
			return {}
		out[id] = s
	from_cache = true
	total_ms = (Time.get_ticks_usec() - t) / 1000.0
	return out


## Writes one cached file per call (spreads disk I/O over frames). Returns true when done.
## Files are written to a temporary name and renamed, so concurrent processes never read
## half-written data; the manifest is written last.
func save_cache_step(streams: Dictionary) -> bool:
	if _save_queue.is_empty():
		if streams.is_empty():
			return true
		DirAccess.make_dir_recursive_absolute(CACHE_DIR)
		for id: StringName in streams:
			_save_queue.append(id)
		_save_queue.append(&"__manifest__")
		_saved_ok = true
	var id := _save_queue.pop_front() as StringName
	if id == &"__manifest__":
		if _saved_ok:
			var cfg := ConfigFile.new()
			cfg.set_value("bank", "version", VERSION)
			cfg.set_value("bank", "count", streams.size())
			var tmp := "%s/manifest.%d.cfg.tmp" % [CACHE_DIR, OS.get_process_id()]
			if cfg.save(tmp) == OK:
				DirAccess.rename_absolute(tmp, MANIFEST_PATH)
		return true
	var s: AudioStreamWAV = streams.get(id)
	if s != null:
		var tmp_path := "%s/%s.%d.tmp.res" % [CACHE_DIR, id, OS.get_process_id()]
		if ResourceSaver.save(s, tmp_path) == OK:
			if DirAccess.rename_absolute(tmp_path, "%s/%s.res" % [CACHE_DIR, id]) != OK:
				_saved_ok = false
				DirAccess.remove_absolute(tmp_path)
		else:
			_saved_ok = false
	return _save_queue.is_empty()


static func clear_cache() -> void:
	var d := DirAccess.open(CACHE_DIR)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)

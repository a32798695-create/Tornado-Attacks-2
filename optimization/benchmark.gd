class_name PerfBenchmark
extends Node
## First-launch micro-benchmark (Agent 8). Started by the Audio autoload when `should_run()` is true:
## it waits until the main menu's 3D background is up and the sound bank is ready, warms up for a
## few seconds, measures real frame times (+ GPU time where available) for ~4 s, then compares the
## result with the target of the preset Settings.detect_recommended_preset() chose and moves the
## preset down (or one step up within the running renderer) via Settings.set_preset().
## The verdict is announced in Russian (Events.hud_message + its own toast, the menu has no HUD) and
## stored in user://benchmark.cfg. Interrupted runs stay "pending" and resume on the next launch;
## a preset picked by the player in the meantime always wins.
## QA / profiling: launching with `-- --benchmark` runs a dry sweep over every preset that uses the
## running renderer (nothing saved, the original preset is restored) and prints RUN_LOG lines.

const MARKER_PATH := "user://benchmark.cfg"
const VERSION := 1
const DRY_RUN_ARG := "--benchmark"
const WARMUP := 2.5
const MEASURE := 4.0
const MAX_HITCH := 0.35          # a frame longer than this (loading) restarts the measurement
const MAX_ATTEMPTS := 4
const GIVE_UP_AFTER := 120.0
const DRY_GIVE_UP_AFTER := 420.0
const TOAST_TIME := 5.0

enum Stage { WAIT, WARMUP, MEASURE, DONE }

var result := {}
var dry_run := false
var sweep_results: Array[Dictionary] = []
var _sweep: Array[int] = []
var _sweep_i := 0
var _orig_preset := -1
var _stage := Stage.WAIT
var _t := 0.0
var _alive := 0.0
var _attempts := 0
var _last_us := 0
var _frames := PackedFloat32Array()
var _gpu := 0.0
var _gpu_n := 0
var _vp_rid: RID
var _own_change := false


## True when the benchmark still has to run on this install (first launch, or an interrupted run),
## and the game was started normally (not headless, no scene override, no tool/test arguments);
## or when a dry run was requested with `--benchmark`.
static func should_run() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	var user_args := OS.get_cmdline_user_args()
	if user_args.has(DRY_RUN_ARG):
		return true
	if not user_args.is_empty():
		return false
	for a: String in OS.get_cmdline_args():
		if a.ends_with(".tscn") or a.ends_with(".scn") or a == "--script" or a == "-s":
			return false
	var cfg := ConfigFile.new()
	if cfg.load(MARKER_PATH) == OK:
		return int(cfg.get_value("benchmark", "version", 0)) == VERSION and bool(cfg.get_value("benchmark", "pending", false))
	return Settings.first_launch


## Preset the measurement `m` ({fps, p90_ms, gpu_ms}) taken at preset `current` calls for.
static func choose_preset(m: Dictionary, current: int) -> int:
	var fps := float(m.get("fps", 0.0))
	var p90_ms := float(m.get("p90_ms", 0.0))
	var gpu_ms := float(m.get("gpu_ms", 0.0))
	var target := float(PerfMonitor.target_fps_for(current))
	var budget_ms := 1000.0 / target
	var chosen := current
	if fps < target * 0.55:
		chosen = current - 2
	elif fps < target * 0.85 or p90_ms > budget_ms * 1.7:
		chosen = current - 1
	elif fps >= target * 0.95 and gpu_ms > 0.0 and gpu_ms < budget_ms * 0.4 and p90_ms < budget_ms * 1.15:
		var up := current + 1
		if up <= GameConst.QualityPreset.ULTRA and up <= Settings.detect_recommended_preset() + 1 \
				and str(Settings.q_for(&"renderer", up)) == Settings.get_running_renderer():
			chosen = up
	return clampi(chosen, GameConst.QualityPreset.LOW, GameConst.QualityPreset.ULTRA)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	dry_run = OS.get_cmdline_user_args().has(DRY_RUN_ARG)
	if dry_run:
		_orig_preset = Settings.preset
		var running := Settings.get_running_renderer()
		for p in range(GameConst.QualityPreset.LOW, GameConst.QualityPreset.ULTRA + 1):
			if str(Settings.q_for(&"renderer", p)) == running:
				_sweep.append(p)
		if _sweep.is_empty():
			_sweep.append(_orig_preset)
		_set_preset_quiet(_sweep[0])
	else:
		_write_marker(true)
	Events.quality_changed.connect(_on_quality_changed)


func _process(_delta: float) -> void:
	if _stage == Stage.DONE:
		return
	var now := Time.get_ticks_usec()
	var dt := float(now - _last_us) / 1000000.0 if _last_us > 0 else 0.0
	_last_us = now
	_alive += dt
	if _alive > (DRY_GIVE_UP_AFTER if dry_run else GIVE_UP_AFTER) and _stage != Stage.MEASURE:
		_stop()          # still pending: retried on the next launch
		return
	if not _scene_ready():
		if _stage != Stage.WAIT:
			_stage = Stage.WAIT
		return
	match _stage:
		Stage.WAIT:
			_stage = Stage.WARMUP
			_t = 0.0
		Stage.WARMUP:
			_t = 0.0 if dt > MAX_HITCH else _t + dt
			if _t >= WARMUP:
				_vp_rid = get_viewport().get_viewport_rid()
				RenderingServer.viewport_set_measure_render_time(_vp_rid, true)
				_frames.clear()
				_gpu = 0.0
				_gpu_n = 0
				_t = 0.0
				_stage = Stage.MEASURE
		Stage.MEASURE:
			if dt > MAX_HITCH:
				_attempts += 1
				if _attempts >= MAX_ATTEMPTS:
					_stop()
				else:
					_stage = Stage.WARMUP
					_t = 0.0
				return
			_frames.append(dt)
			var g := RenderingServer.viewport_get_measured_render_time_gpu(_vp_rid)
			if g > 0.0:
				_gpu += g
				_gpu_n += 1
			_t += dt
			if _t >= MEASURE:
				_finish_measure()


func _scene_ready() -> bool:
	if get_tree().paused or not Audio.bank_loaded:
		return false
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path != GameState.SCENE_MAIN_MENU:
		return false
	return get_viewport().get_camera_3d() != null


func _measurement() -> Dictionary:
	var n := _frames.size()
	var total := 0.0
	for f in _frames:
		total += f
	var sorted := _frames.duplicate()
	sorted.sort()
	return {
		"fps": float(n) / maxf(total, 0.001),
		"p90_ms": sorted[clampi(int(n * 0.9), 0, n - 1)] * 1000.0,
		"gpu_ms": _gpu / float(_gpu_n) if _gpu_n > 0 else 0.0,
		"frames": n,
	}


func _finish_measure() -> void:
	RenderingServer.viewport_set_measure_render_time(_vp_rid, false)
	var m := _measurement()
	if not dry_run:
		_stage = Stage.DONE
		_apply_verdict(m)
		return
	m["preset"] = Settings.preset
	sweep_results.append(m)
	print("RUN_LOG PerfBenchmark preset %s: %.1f fps, p90 %.1f ms, GPU %.1f ms, %d frames, renderer %s, adapter %s" % [
		Settings.get_preset_name(Settings.preset), float(m["fps"]), float(m["p90_ms"]), float(m["gpu_ms"]), int(m["frames"]),
		Settings.get_running_renderer(), RenderingServer.get_video_adapter_name()])
	_sweep_i += 1
	if _sweep_i < _sweep.size():
		_set_preset_quiet(_sweep[_sweep_i])
		_attempts = 0
		_t = 0.0
		_stage = Stage.WARMUP
		return
	_stage = Stage.DONE
	_set_preset_quiet(_orig_preset)
	var base: Dictionary = sweep_results[0]
	for r in sweep_results:
		if int(r["preset"]) == _orig_preset:
			base = r
	var verdict := choose_preset(base, int(base["preset"]))
	var parts := PackedStringArray()
	for r in sweep_results:
		parts.append("%s — %d кадр/с" % [Settings.get_preset_name(int(r["preset"])), roundi(float(r["fps"]))])
	print("RUN_LOG PerfBenchmark dry run: verdict for %s -> %s" % [Settings.get_preset_name(int(base["preset"])), Settings.get_preset_name(verdict)])
	_show_toast("Пробный тест: %s. Рекомендация: «%s»" % [", ".join(parts), Settings.get_preset_name(verdict)])


func _apply_verdict(m: Dictionary) -> void:
	var current := Settings.preset
	var chosen := choose_preset(m, current)
	var fps := float(m["fps"])
	var msg: String
	if chosen != current:
		_own_change = true
		Settings.set_preset(chosen)
		_own_change = false
		msg = "Тест производительности: %d кадр/с — качество графики: «%s»" % [roundi(fps), Settings.get_preset_name(chosen)]
		if Settings.needs_restart():
			msg += ". Перезапустите игру, чтобы сменить рендерер"
	else:
		msg = "Тест производительности: %d кадр/с — качество «%s» подходит" % [roundi(fps), Settings.get_preset_name(current)]
	result = m.duplicate()
	result["target_fps"] = PerfMonitor.target_fps_for(current)
	result["from_preset"] = current
	result["to_preset"] = chosen
	result["recommended"] = Settings.detect_recommended_preset()
	print("PerfBenchmark: %s" % str(result))
	_write_marker(false)
	Events.hud_message.emit(msg, TOAST_TIME)
	_show_toast(msg)


func _set_preset_quiet(p: int) -> void:
	if p < 0 or p == Settings.preset:
		return
	_own_change = true
	Settings.set_preset(p, false)
	_own_change = false


func _on_quality_changed(_p: int) -> void:
	if _own_change or _stage == Stage.DONE:
		return
	# the player chose a preset himself: never override it
	_stage = Stage.DONE
	if not dry_run:
		_write_marker(false)
	queue_free()


func _stop() -> void:
	_stage = Stage.DONE
	if _vp_rid.is_valid() and _scene_ready():
		RenderingServer.viewport_set_measure_render_time(_vp_rid, false)
	if dry_run:
		_set_preset_quiet(_orig_preset)
	queue_free()


func _write_marker(pending: bool) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("benchmark", "version", VERSION)
	cfg.set_value("benchmark", "pending", pending)
	cfg.set_value("benchmark", "adapter", RenderingServer.get_video_adapter_name())
	cfg.set_value("benchmark", "date", Time.get_datetime_string_from_system())
	for k: String in result:
		cfg.set_value("result", k, result[k])
	var err := cfg.save(MARKER_PATH)
	if err != OK:
		push_warning("PerfBenchmark: cannot write %s (error %d)" % [MARKER_PATH, err])


func _show_toast(text: String) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 110
	add_child(layer)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.07, 0.8)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(14)
	panel.add_theme_stylebox_override(&"panel", sb)
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var vs := get_viewport().get_visible_rect().size
	var ls := LabelSettings.new()
	ls.font_size = clampi(roundi(vs.y / 32.0), 14, 30)
	ls.font_color = Color(0.95, 0.96, 0.92)
	label.label_settings = ls
	panel.add_child(label)
	layer.add_child(panel)
	var w := minf(vs.x - 32.0, 760.0)
	panel.custom_minimum_size = Vector2(w, 0)
	panel.position = Vector2((vs.x - w) * 0.5, vs.y * 0.78)
	panel.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(panel, "modulate:a", 1.0, 0.35)
	tw.tween_interval(TOAST_TIME)
	tw.tween_property(panel, "modulate:a", 0.0, 0.6)
	tw.tween_callback(queue_free)

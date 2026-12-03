class_name PerfMonitor
extends CanvasLayer
## Agent 8 performance module, instanced by game.tscn:
##  • debug overlay (Settings.show_fps, toggled with the `debug_overlay` action / F3): FPS, frame,
##    render-CPU and GPU time, draw calls, primitives, objects, physics bodies, pooled debris and
##    remnants, NPCs, nodes, memory, 3D render scale and physics-LOD state;
##  • adaptive 3D resolution: when the average FPS stays under 90 % of the target (30 on mobile or
##    Low/Medium, 60 otherwise) for 3 s and the GPU is the bottleneck, Viewport.scaling_3d_scale
##    drops by 0.05 (never below 0.6× the preset's render_scale); with steady FPS and GPU headroom
##    it climbs back. Reset on every quality change; disabled in headless / screenshot runs;
##  • PhysicsLOD child: when the CPU is the bottleneck instead, far resting debris is retired.

const UPDATE_INTERVAL := 0.25
const STEP := 0.05
const MIN_FACTOR := 0.6
const LOWER_AFTER := 3          # consecutive seconds under 90 % of the target
const RAISE_AFTER := 5          # consecutive seconds at target with measured GPU headroom
const RAISE_AFTER_BLIND := 10   # same, when the GPU time cannot be measured
const SETTLE_SECONDS := 3       # no decision this long after a start / change
const CEILING_HOLD := 30        # seconds a scale we had to leave stays off-limits

var adaptive_enabled := true
var overlay_forced := false

var _panel: PanelContainer
var _label: Label
var _lod: PhysicsLOD
var _vp_rid: RID
var _has_action := false
var _last_us := 0
var _upd := 0.0
var _win_time := 0.0
var _win_frames := 0
var _win_worst := 0.0
var _sec_time := 0.0
var _sec_frames := 0
var _sec_gpu := 0.0
var _sec_gpu_n := 0
var _fps_hist := PackedFloat32Array()
var _gpu_hist := PackedFloat32Array()
var _settle := SETTLE_SECONDS
var _preset_scale := 1.0
var _scale := 1.0
var _ceiling := 1.0
var _ceiling_t := 0
var _fps := 0.0
var _frame_ms := 0.0
var _worst_ms := 0.0
var _gpu_ms := 0.0
var _cpu_ms := 0.0
var _changes := 0


func _ready() -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS
	_has_action = InputMap.has_action(&"debug_overlay")
	_build_overlay()
	_lod = PhysicsLOD.new()
	_lod.name = "PhysicsLOD"
	add_child(_lod)
	adaptive_enabled = _adaptive_allowed()
	_reset_scale()
	Events.quality_changed.connect(func(_p: int) -> void: _reset_scale.call_deferred())
	Settings.preferences_changed.connect(_refresh_visibility)
	_refresh_visibility()


func _exit_tree() -> void:
	if _vp_rid.is_valid():
		RenderingServer.viewport_set_measure_render_time(_vp_rid, false)


func _input(event: InputEvent) -> void:
	if _has_action and event.is_action_pressed(&"debug_overlay"):
		overlay_forced = not overlay_forced
		_refresh_visibility()


# =====================================================================================
# Public API
# =====================================================================================
## Frame-rate target of a preset: 30 on mobile devices or Low/Medium, otherwise 60 (capped by max_fps).
static func target_fps_for(p: int) -> int:
	var t := 30 if (OS.has_feature("mobile") or p <= GameConst.QualityPreset.MEDIUM) else 60
	if Engine.max_fps > 0:
		t = mini(t, Engine.max_fps)
	return t


func set_adaptive_enabled(enabled: bool) -> void:
	adaptive_enabled = enabled
	if not enabled and absf(_scale - _preset_scale) > 0.001:
		_apply_scale(_preset_scale)


func set_overlay_visible(show: bool) -> void:
	overlay_forced = show != Settings.show_fps
	_refresh_visibility()


func get_physics_lod() -> PhysicsLOD:
	return _lod


func get_stats() -> Dictionary:
	return {
		"fps": _fps, "frame_ms": _frame_ms, "worst_ms": _worst_ms, "gpu_ms": _gpu_ms, "render_cpu_ms": _cpu_ms,
		"scale": _scale, "preset_scale": _preset_scale, "min_scale": _min_scale(),
		"target_fps": target_fps_for(Settings.preset), "scale_changes": _changes, "adaptive": adaptive_enabled,
		"lod_pressure": _lod.pressure, "lod_retired": _lod.retired_total, "overlay": _panel.visible,
	}


# =====================================================================================
# Frame accounting
# =====================================================================================
func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_us == 0:
		_last_us = now
		return
	var dt := float(now - _last_us) / 1000000.0
	_last_us = now
	_win_time += dt
	_win_frames += 1
	_win_worst = maxf(_win_worst, dt)
	_sec_time += dt
	_sec_frames += 1
	if _vp_rid.is_valid():
		var g := RenderingServer.viewport_get_measured_render_time_gpu(_vp_rid)
		if g > 0.0:
			_sec_gpu += g
			_sec_gpu_n += 1
	if _sec_time >= 1.0:
		_on_second()
	_upd -= dt
	if _upd > 0.0:
		return
	_upd = UPDATE_INTERVAL
	_vp_rid = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp_rid, true)
	_cpu_ms = RenderingServer.viewport_get_measured_render_time_cpu(_vp_rid)
	_fps = float(_win_frames) / maxf(_win_time, 0.0001)
	_frame_ms = _win_time / float(maxi(_win_frames, 1)) * 1000.0
	_worst_ms = _win_worst * 1000.0
	_win_time = 0.0
	_win_frames = 0
	_win_worst = 0.0
	if _panel.visible:
		_label.text = _compose()


func _on_second() -> void:
	var fps := float(_sec_frames) / _sec_time
	_gpu_ms = _sec_gpu / float(_sec_gpu_n) if _sec_gpu_n > 0 else 0.0
	_sec_time = 0.0
	_sec_frames = 0
	_sec_gpu = 0.0
	_sec_gpu_n = 0
	_push(_fps_hist, fps)
	_push(_gpu_hist, _gpu_ms)
	if _ceiling_t > 0:
		_ceiling_t -= 1
		if _ceiling_t == 0:
			_ceiling = _preset_scale
	_adapt()


static func _push(arr: PackedFloat32Array, v: float) -> void:
	arr.append(v)
	if arr.size() > 12:
		arr.remove_at(0)


static func _tail_all(arr: PackedFloat32Array, count: int, threshold: float, below: bool) -> bool:
	if arr.size() < count:
		return false
	for i in range(arr.size() - count, arr.size()):
		if (arr[i] >= threshold) if below else (arr[i] < threshold):
			return false
	return true


static func _tail_avg(arr: PackedFloat32Array, count: int) -> float:
	var n := mini(count, arr.size())
	if n == 0:
		return 0.0
	var s := 0.0
	for i in range(arr.size() - n, arr.size()):
		s += arr[i]
	return s / float(n)


# =====================================================================================
# Adaptive resolution + CPU pressure
# =====================================================================================
func _adapt() -> void:
	if get_tree().paused:
		_fps_hist.clear()
		_gpu_hist.clear()
		return
	if _settle > 0:
		_settle -= 1
		return
	var target := float(target_fps_for(Settings.preset))
	var budget_ms := 1000.0 / target
	if _tail_all(_fps_hist, LOWER_AFTER, target * 0.9, true):
		var gpu := _tail_avg(_gpu_hist, LOWER_AFTER)
		var gpu_bound := gpu <= 0.0 or gpu > budget_ms * 0.75
		if gpu_bound and adaptive_enabled and _scale > _min_scale() + 0.001:
			_ceiling = _scale
			_ceiling_t = CEILING_HOLD
			_apply_scale(_scale - STEP)
		else:
			var deficit := clampf((target - _tail_avg(_fps_hist, LOWER_AFTER)) / target * 2.0, 0.0, 1.0)
			_lod.pressure = maxf(_lod.pressure, deficit)
		return
	if _tail_avg(_fps_hist, 2) >= target * 0.95:
		_lod.pressure = maxf(_lod.pressure - 0.2, 0.0)
	if not adaptive_enabled:
		return
	var gpu5 := _tail_avg(_gpu_hist, RAISE_AFTER)
	var need := RAISE_AFTER if gpu5 > 0.0 else RAISE_AFTER_BLIND
	if not _tail_all(_fps_hist, need, target * 0.97, false):
		return
	if gpu5 > 0.0 and gpu5 > budget_ms * 0.6:
		return
	var limit := _preset_scale if _ceiling_t <= 0 else _ceiling - STEP * 0.5
	if _scale + STEP <= minf(limit, _preset_scale) + 0.001:
		_apply_scale(_scale + STEP)


func _apply_scale(s: float) -> void:
	_scale = clampf(snappedf(s, 0.01), _min_scale(), _preset_scale)
	var vp := get_viewport()
	var fsr := _scale < 0.999 and Settings.preset >= GameConst.QualityPreset.HIGH and Settings.get_running_renderer() != "gl_compatibility"
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if fsr else Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = _scale
	_settle = SETTLE_SECONDS
	_fps_hist.clear()
	_gpu_hist.clear()
	_changes += 1


func _reset_scale() -> void:
	_preset_scale = float(Settings.q(&"render_scale"))
	_scale = _preset_scale
	_ceiling = _preset_scale
	_ceiling_t = 0
	_settle = SETTLE_SECONDS
	_fps_hist.clear()
	_gpu_hist.clear()
	_lod.pressure = 0.0


func _min_scale() -> float:
	return maxf(_preset_scale * MIN_FACTOR, 0.3)


func _adaptive_allowed() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--screenshot") or a == "--no-adaptive":
			return false
	return true


# =====================================================================================
# Overlay
# =====================================================================================
func _build_overlay() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Overlay"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.position = Vector2(8, 8)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.02, 0.03, 0.05, 0.62)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(8)
	_panel.add_theme_stylebox_override(&"panel", sb)
	add_child(_panel)
	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ls := LabelSettings.new()
	var h := get_viewport().get_visible_rect().size.y
	ls.font_size = clampi(roundi(h / 50.0), 12, 22)
	ls.font_color = Color(0.86, 0.95, 0.88)
	ls.outline_size = 3
	ls.outline_color = Color(0, 0, 0, 0.85)
	_label.label_settings = ls
	_panel.add_child(_label)


func _refresh_visibility() -> void:
	_panel.visible = Settings.show_fps != overlay_forced
	if _panel.visible:
		_label.text = _compose()


func _compose() -> String:
	var target := target_fps_for(Settings.preset)
	var lines := PackedStringArray()
	lines.append("FPS %d (цель %d)   кадр %.1f мс, худший %.1f мс" % [roundi(_fps), target, _frame_ms, _worst_ms])
	lines.append("Рендер: CPU %.1f мс, GPU %s" % [_cpu_ms, ("%.1f мс" % _gpu_ms) if _gpu_ms > 0.0 else "—"])
	lines.append("Вызовы отрисовки %d   примитивы %s   объекты %d" % [
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		_thousands(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))])
	lines.append("Физика: активных тел %d, пар %d, шаг %.1f мс" % [
		int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS)),
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0])
	lines.append("Обломки в пуле %d / %d   останки %d" % [Pools.get_active_count(), Pools.get_budget(), Pools.get_remnant_count()])
	lines.append("Жители %d   узлы %d" % [get_tree().get_node_count_in_group(GameConst.GROUP_NPC), int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])
	lines.append("Память %s   видеопамять %s" % [_mb(Performance.get_monitor(Performance.MEMORY_STATIC)), _mb(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))])
	var mode := "авто" if adaptive_enabled else "авто выкл."
	lines.append("3D-разрешение %d %% (пресет %d %%, мин. %d %%, %s)" % [roundi(_scale * 100.0), roundi(_preset_scale * 100.0), roundi(_min_scale() * 100.0), mode])
	if _lod.pressure > 0.0 or _lod.retired_total > 0:
		lines.append("Физ. LOD: нагрузка %.2f, дальше %d м, убрано %d" % [_lod.pressure, roundi(_lod.get_retire_distance()), _lod.retired_total])
	return "\n".join(lines)


static func _mb(bytes: float) -> String:
	return "—" if bytes <= 0.0 else "%d МБ" % roundi(bytes / 1048576.0)


static func _thousands(v: float) -> String:
	return "%.1f тыс." % (v / 1000.0) if v >= 1000.0 else str(int(v))

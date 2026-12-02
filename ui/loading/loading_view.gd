class_name LoadingView
extends Control
## Full-screen loading visuals shared by the loading screen and the gameplay scene's
## world-generation overlay: storm gradient, animated procedural funnel, smoothed progress bar
## with moving stripes, status text and rotating survival tips (the tip carries over between
## the two screens so the hand-off is seamless).

signal faded_out

const TIP_PERIOD := 5.5
const BG_SHADER := """
shader_type canvas_item;
uniform float time = 0.0;
void fragment() {
	vec3 top = vec3(0.075, 0.09, 0.11);
	vec3 bottom = vec3(0.012, 0.016, 0.022);
	vec3 c = mix(top, bottom, smoothstep(0.0, 1.0, UV.y));
	float bands = sin(UV.x * 7.0 + UV.y * 3.0 + time * 0.25) * sin(UV.x * 3.0 - time * 0.17 + UV.y * 9.0);
	c += vec3(0.02, 0.024, 0.03) * bands * (1.0 - UV.y);
	vec2 p = UV - vec2(0.72, 0.42);
	p.x *= 1.7;
	c += vec3(0.05, 0.055, 0.06) * smoothstep(0.55, 0.0, length(p));
	COLOR = vec4(c, 1.0);
}
"""

static var tip_index: int = -1

var _bg: ColorRect
var _bg_mat: ShaderMaterial
var _status: Label
var _percent: Label
var _tip: Label
var _tip_panel: PanelContainer
var _margin: MarginContainer
var _time: float = 0.0
var _tip_timer: float = TIP_PERIOD
var _target: float = 0.0
var _shown: float = 0.0
var _range_from: float = 0.0
var _range_to: float = 1.0
var _bar_rect: Rect2 = Rect2()
var _fading: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = UITheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_bg = ColorRect.new()
	var sh := Shader.new()
	sh.code = BG_SHADER
	_bg_mat = ShaderMaterial.new()
	_bg_mat.shader = sh
	_bg.material = _bg_mat
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_bg)
	_bg.show_behind_parent = true
	add_child(_bg)
	_margin = MarginContainer.new()
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_margin)
	add_child(_margin)
	UITheme.apply_safe_margins(_margin, 96.0)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override(&"separation", 10)
	_margin.add_child(col)
	var title := UITheme.label("Tornado Attacks", 64, UITheme.C_TEXT, false)
	title.add_theme_font_override(&"font", UITheme.font_title())
	col.add_child(title)
	var sub := UITheme.label("Штормовое предупреждение", UITheme.FONT_SIZE_SMALL, UITheme.C_ACCENT, true)
	col.add_child(sub)
	var filler := Control.new()
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	filler.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(filler)
	_tip_panel = PanelContainer.new()
	_tip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip_panel.add_theme_stylebox_override(&"panel", UITheme.box(Color(UITheme.C_PANEL, 0.75), 16, Color(1, 1, 1, 0.06), 2, 28.0, 18.0))
	_tip_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_tip_panel.custom_minimum_size = Vector2(980, 0)
	var tip_box := VBoxContainer.new()
	tip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip_panel.add_child(tip_box)
	tip_box.add_child(UITheme.label("СОВЕТ ПО ВЫЖИВАНИЮ", UITheme.FONT_SIZE_TINY, UITheme.C_ACCENT, true))
	_tip = UITheme.label("", UITheme.FONT_SIZE_SMALL + 2, UITheme.C_TEXT)
	_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip.custom_minimum_size = Vector2(920, 0)
	tip_box.add_child(_tip)
	col.add_child(_tip_panel)
	col.add_child(UITheme.spacer(26))
	var status_row := HBoxContainer.new()
	status_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status = UITheme.label("Загрузка…", UITheme.FONT_SIZE, UITheme.C_TEXT)
	status_row.add_child(_status)
	status_row.add_child(UITheme.hspacer())
	_percent = UITheme.label("0 %", UITheme.FONT_SIZE, UITheme.C_ACCENT, true)
	status_row.add_child(_percent)
	col.add_child(status_row)
	col.add_child(UITheme.spacer(54))
	if tip_index < 0:
		tip_index = SurvivalTips.random_index()
	_tip.text = SurvivalTips.get_tip(tip_index)


## Maps incoming 0..1 progress into a sub-range of the bar (loading screen 0..0.25, world 0.25..1).
func set_range(from: float, to: float) -> void:
	_range_from = clampf(from, 0.0, 1.0)
	_range_to = clampf(to, _range_from, 1.0)
	_target = maxf(_target, _range_from)
	_shown = maxf(_shown, _range_from)


func set_progress(ratio: float, status: String = "") -> void:
	_target = maxf(_target, lerpf(_range_from, _range_to, clampf(ratio, 0.0, 1.0)))
	if status != "":
		_status.text = status


func set_status(status: String) -> void:
	_status.text = status


func get_shown_progress() -> float:
	return _shown


## Completes the bar, fades out, emits `faded_out` and frees itself.
func finish_and_fade(duration: float = 0.6) -> void:
	if _fading:
		return
	_fading = true
	_target = 1.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(0.25)
	tw.tween_property(self, ^"modulate:a", 0.0, duration).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(func() -> void:
		faded_out.emit()
		queue_free())


func _process(delta: float) -> void:
	_time += delta
	_bg_mat.set_shader_parameter(&"time", _time)
	_shown = move_toward(_shown, _target, delta * maxf(0.35, (_target - _shown) * 4.0))
	_percent.text = "%d %%" % roundi(_shown * 100.0)
	_tip_timer -= delta
	if _tip_timer <= 0.0:
		_tip_timer = TIP_PERIOD
		_next_tip()
	queue_redraw()


func _next_tip() -> void:
	tip_index += 1
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_tip, ^"modulate:a", 0.0, 0.25)
	tw.tween_callback(func() -> void: _tip.text = SurvivalTips.get_tip(tip_index))
	tw.tween_property(_tip, ^"modulate:a", 1.0, 0.35)


func _draw() -> void:
	_draw_funnel()
	_draw_bar()


func _draw_funnel() -> void:
	var c := Vector2(size.x * 0.74, size.y * 0.16)
	var rings := 14
	var height := size.y * 0.5
	for i in rings:
		var t := float(i) / float(rings - 1)
		var y := c.y + t * height
		var rx := lerpf(250.0, 26.0, pow(t, 0.75))
		var sway := sin(_time * 0.9 + t * 3.2) * 34.0 * t
		var rot := _time * (2.2 + t * 2.5) + t * 5.0
		draw_set_transform(Vector2(c.x + sway, y), 0.0, Vector2(1.0, 0.26))
		var a := 0.22 + 0.4 * (1.0 - absf(t - 0.4))
		draw_arc(Vector2.ZERO, rx, rot, rot + PI * 1.35, 36, Color(0.72, 0.76, 0.8, a * 0.55), 7.0 + 9.0 * (1.0 - t), true)
		draw_arc(Vector2.ZERO, rx * 0.82, rot + PI, rot + PI * 1.9, 24, Color(0.45, 0.5, 0.55, a * 0.4), 5.0, true)
	draw_set_transform(Vector2.ZERO)
	# debris orbiting near the ground
	var ground := Vector2(c.x + sin(_time * 0.9 + 3.2) * 34.0, c.y + height)
	for k in 12:
		var ang := _time * (2.6 + float(k % 3) * 0.7) + float(k) * 1.9
		var r := 50.0 + float((k * 37) % 70)
		var p := ground + Vector2(cos(ang) * r, sin(ang) * r * 0.3 - float((k * 13) % 40))
		draw_rect(Rect2(p, Vector2(5.0 + float(k % 3) * 2.0, 3.0 + float(k % 2) * 2.0)), Color(0.55, 0.5, 0.45, 0.7))


func _draw_bar() -> void:
	var m := UITheme.get_safe_insets(self)
	var left := 96.0 + m.x
	var right := 96.0 + m.z
	var bottom := 72.0 + m.w
	_bar_rect = Rect2(Vector2(left, size.y - bottom - 22.0), Vector2(size.x - left - right, 22.0))
	draw_style_box(UITheme.box(Color(1, 1, 1, 0.09), 11, Color(0, 0, 0, 0), 0, 0.0, 0.0), _bar_rect)
	var fill_w := _bar_rect.size.x * clampf(_shown, 0.0, 1.0)
	if fill_w < 2.0:
		return
	var fill := Rect2(_bar_rect.position, Vector2(fill_w, _bar_rect.size.y))
	draw_style_box(UITheme.box(UITheme.C_ACCENT, 11, Color(0, 0, 0, 0), 0, 0.0, 0.0), fill)
	# moving hazard stripes inside the fill
	var stripe := 34.0
	var off := fmod(_time * 60.0, stripe)
	var x := fill.position.x - stripe + off
	while x < fill.end.x:
		var x0 := maxf(x, fill.position.x)
		var x1 := minf(x + stripe * 0.45, fill.end.x)
		if x1 > x0:
			draw_rect(Rect2(Vector2(x0, fill.position.y + 4.0), Vector2(x1 - x0, fill.size.y - 8.0)), Color(1, 1, 1, 0.16))
		x += stripe
	draw_circle(Vector2(fill.end.x - 2.0, fill.get_center().y), 15.0, Color(1.0, 0.85, 0.55, 0.35), true, -1.0, true)

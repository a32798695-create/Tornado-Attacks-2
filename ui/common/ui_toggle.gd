class_name UIToggle
extends Button
## Full-width settings row with a label on the left and an animated switch on the right.
## Emits the regular `toggled(on)` signal; plays `ui_toggle`.

var _knob_t: float = 0.0
const TRACK_SIZE := Vector2(104.0, 54.0)


static func create(text_value: String, value: bool) -> UIToggle:
	var t := UIToggle.new()
	t.text = text_value
	t.toggle_mode = true
	t.set_pressed_no_signal(value)
	return t


func _ready() -> void:
	toggle_mode = true
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	custom_minimum_size.y = maxf(custom_minimum_size.y, 96.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_knob_t = 1.0 if button_pressed else 0.0
	var normal := UITheme.button_box(Color(UITheme.C_PANEL_LIGHT, 0.55))
	var hover := UITheme.button_box(Color(UITheme.C_PANEL_HOVER, 0.75))
	for s: StyleBoxFlat in [normal, hover]:
		s.content_margin_right = TRACK_SIZE.x + 48.0
	add_theme_stylebox_override(&"normal", normal)
	add_theme_stylebox_override(&"hover", hover)
	add_theme_stylebox_override(&"pressed", normal)
	add_theme_stylebox_override(&"hover_pressed", hover)
	add_theme_font_override(&"font", UITheme.font_regular())
	add_theme_color_override(&"font_pressed_color", UITheme.C_TEXT)
	add_theme_color_override(&"font_hover_pressed_color", UITheme.C_TEXT)
	toggled.connect(_on_toggled)


func _on_toggled(on: bool) -> void:
	Audio.play_ui(&"ui_toggle")
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_method(func(v: float) -> void:
		_knob_t = v
		queue_redraw(), _knob_t, 1.0 if on else 0.0, 0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


## Sets the value without emitting `toggled` (keeps the knob in sync).
func set_value_silently(on: bool) -> void:
	set_pressed_no_signal(on)
	_knob_t = 1.0 if on else 0.0
	queue_redraw()


func _draw() -> void:
	var r := Rect2(Vector2(size.x - TRACK_SIZE.x - 28.0, (size.y - TRACK_SIZE.y) * 0.5), TRACK_SIZE)
	var track_col := Color(1, 1, 1, 0.16).lerp(UITheme.C_ACCENT, _knob_t)
	var track := UITheme.box(track_col, int(TRACK_SIZE.y * 0.5))
	draw_style_box(track, r)
	var knob_r := TRACK_SIZE.y * 0.5 - 6.0
	var x := lerpf(r.position.x + TRACK_SIZE.y * 0.5, r.end.x - TRACK_SIZE.y * 0.5, _knob_t)
	draw_circle(Vector2(x, r.get_center().y + 2.0), knob_r, Color(0, 0, 0, 0.3), true, -1.0, true)
	draw_circle(Vector2(x, r.get_center().y), knob_r, UITheme.C_TEXT, true, -1.0, true)

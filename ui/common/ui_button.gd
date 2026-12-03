class_name UIButton
extends Button
## Touch-friendly menu button: big hit area, procedural vector icon, press/hover animation and
## UI click sound. Used by the main menu, settings, pause and result screens.

enum Kind { NORMAL, PRIMARY, DANGER, GHOST }

## Visual flavour of the button.
var kind: int = Kind.NORMAL
## Vector icon drawn left of the text: &"play", &"settings", &"exit", &"back", &"home",
## &"restart", &"close" or &"" for none.
var icon_kind: StringName = &""
## Plays `ui_back` instead of `ui_click`.
var is_back: bool = false

var _hover_t: float = 0.0
var _press_tween: Tween = null
const ICON_SIZE := 40.0


static func create(text_value: String, icon_id: StringName = &"", kind_value: int = Kind.NORMAL, min_width: float = 520.0) -> UIButton:
	var b := UIButton.new()
	b.text = text_value
	b.icon_kind = icon_id
	b.kind = kind_value
	b.custom_minimum_size = Vector2(min_width, UITheme.BUTTON_HEIGHT)
	return b


func _ready() -> void:
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	focus_mode = Control.FOCUS_ALL
	if custom_minimum_size.y < UITheme.BUTTON_HEIGHT * 0.8:
		custom_minimum_size.y = UITheme.BUTTON_HEIGHT
	_apply_styles()
	button_down.connect(_on_down)
	button_up.connect(_on_up)
	pressed.connect(func() -> void: UITheme.play_click(is_back))
	mouse_entered.connect(func() -> void: _animate_hover(1.0))
	mouse_exited.connect(func() -> void: _animate_hover(0.0))
	focus_entered.connect(func() -> void: _animate_hover(1.0))
	focus_exited.connect(func() -> void: _animate_hover(0.0))
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	pivot_offset = size * 0.5


## Changes the visual flavour at runtime (e.g. the selected tab becomes PRIMARY).
func set_kind(new_kind: int) -> void:
	if kind == new_kind:
		return
	kind = new_kind
	if is_inside_tree():
		_apply_styles()
		queue_redraw()


func _apply_styles() -> void:
	var bg := UITheme.C_PANEL
	var bg_hover := UITheme.C_PANEL_HOVER
	var bar := Color(0, 0, 0, 0)
	var font_c := UITheme.C_TEXT
	match kind:
		Kind.PRIMARY:
			bg = UITheme.C_ACCENT
			bg_hover = UITheme.C_ACCENT.lightened(0.12)
			font_c = Color(0.06, 0.05, 0.04)
		Kind.DANGER:
			bar = UITheme.C_DANGER
		Kind.GHOST:
			bg = Color(UITheme.C_PANEL, 0.55)
			bg_hover = Color(UITheme.C_PANEL_HOVER, 0.8)
		_:
			bar = Color(UITheme.C_ACCENT, 0.0)
	var pad_left := 34.0 + (ICON_SIZE + 26.0 if icon_kind != &"" else 0.0)
	var normal := UITheme.button_box(bg, bar)
	var hover := UITheme.button_box(bg_hover, bar if kind != Kind.NORMAL else UITheme.C_ACCENT)
	var pressed_box := UITheme.button_box(bg.darkened(0.18), bar if kind != Kind.NORMAL else UITheme.C_ACCENT)
	var disabled_box := UITheme.button_box(Color(bg, bg.a * 0.45), bar)
	for s: StyleBoxFlat in [normal, hover, pressed_box, disabled_box]:
		s.content_margin_left = pad_left
		if kind == Kind.PRIMARY:
			s.shadow_color = Color(UITheme.C_ACCENT, 0.28)
			s.shadow_size = 18
	add_theme_stylebox_override(&"normal", normal)
	add_theme_stylebox_override(&"hover", hover)
	add_theme_stylebox_override(&"pressed", pressed_box)
	add_theme_stylebox_override(&"hover_pressed", pressed_box)
	add_theme_stylebox_override(&"disabled", disabled_box)
	add_theme_font_size_override(&"font_size", 40 if kind == Kind.PRIMARY else UITheme.FONT_SIZE + 2)
	for item: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color", &"font_focus_color"]:
		if kind == Kind.PRIMARY:
			add_theme_color_override(item, font_c)
		else:
			remove_theme_color_override(item)


func _animate_hover(target: float) -> void:
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_method(func(v: float) -> void:
		_hover_t = v
		queue_redraw(), _hover_t, target, 0.15)


func _on_down() -> void:
	if _press_tween != null and _press_tween.is_valid():
		_press_tween.kill()
	_press_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_press_tween.tween_property(self, ^"scale", Vector2(0.96, 0.96), 0.07).set_trans(Tween.TRANS_QUAD)


func _on_up() -> void:
	if _press_tween != null and _press_tween.is_valid():
		_press_tween.kill()
	_press_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_press_tween.tween_property(self, ^"scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _draw() -> void:
	if icon_kind == &"":
		return
	var col: Color = get_theme_color(&"font_color") if kind != Kind.PRIMARY else Color(0.06, 0.05, 0.04)
	if disabled:
		col = Color(col, 0.4)
	elif _hover_t > 0.0 and kind != Kind.PRIMARY:
		col = col.lerp(UITheme.C_ACCENT, _hover_t * 0.85)
	var c := Vector2(34.0 + ICON_SIZE * 0.5 + _hover_t * 6.0, size.y * 0.5)
	draw_icon_shape(self, icon_kind, c, ICON_SIZE, col)


## Draws one of the shared vector icons centred at `c` (also used by HUD buttons).
static func draw_icon_shape(ci: CanvasItem, id: StringName, c: Vector2, s: float, col: Color) -> void:
	var h := s * 0.5
	var w := maxf(s * 0.09, 2.5)
	match id:
		&"play":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-h * 0.6, -h * 0.8), c + Vector2(h * 0.85, 0), c + Vector2(-h * 0.6, h * 0.8)]), col)
		&"settings":
			var pts := PackedVector2Array()
			var teeth := 8
			for i in teeth * 4:
				var a := TAU * float(i) / float(teeth * 4) + PI / float(teeth * 4)
				var r := h if (i % 4) < 2 else h * 0.72
				pts.append(c + Vector2(cos(a), sin(a)) * r)
			ci.draw_colored_polygon(pts, col)
			ci.draw_circle(c, h * 0.26, Color(0.05, 0.06, 0.08, 0.92), true, -1.0, true)
		&"exit":
			ci.draw_polyline(PackedVector2Array([c + Vector2(h * 0.2, -h * 0.9), c + Vector2(-h * 0.8, -h * 0.9), c + Vector2(-h * 0.8, h * 0.9), c + Vector2(h * 0.2, h * 0.9)]), col, w, true)
			ci.draw_line(c + Vector2(-h * 0.2, 0), c + Vector2(h * 0.95, 0), col, w, true)
			ci.draw_polyline(PackedVector2Array([c + Vector2(h * 0.55, -h * 0.4), c + Vector2(h * 0.95, 0), c + Vector2(h * 0.55, h * 0.4)]), col, w, true)
		&"back":
			ci.draw_line(c + Vector2(-h * 0.8, 0), c + Vector2(h * 0.85, 0), col, w, true)
			ci.draw_polyline(PackedVector2Array([c + Vector2(-h * 0.15, -h * 0.65), c + Vector2(-h * 0.8, 0), c + Vector2(-h * 0.15, h * 0.65)]), col, w, true)
		&"home":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -h * 0.95), c + Vector2(h * 0.95, -h * 0.05), c + Vector2(h * 0.62, -h * 0.05),
				c + Vector2(h * 0.62, h * 0.85), c + Vector2(h * 0.18, h * 0.85), c + Vector2(h * 0.18, h * 0.3), c + Vector2(-h * 0.18, h * 0.3),
				c + Vector2(-h * 0.18, h * 0.85), c + Vector2(-h * 0.62, h * 0.85), c + Vector2(-h * 0.62, -h * 0.05), c + Vector2(-h * 0.95, -h * 0.05)]), col)
		&"restart":
			ci.draw_arc(c, h * 0.72, -PI * 0.35, PI * 1.45, 28, col, w, true)
			var tip := c + Vector2(cos(-PI * 0.35), sin(-PI * 0.35)) * h * 0.72
			ci.draw_colored_polygon(PackedVector2Array([tip + Vector2(-h * 0.42, -h * 0.12), tip + Vector2(h * 0.12, -h * 0.42), tip + Vector2(h * 0.18, h * 0.22)]), col)
		&"close":
			ci.draw_line(c + Vector2(-h * 0.65, -h * 0.65), c + Vector2(h * 0.65, h * 0.65), col, w, true)
			ci.draw_line(c + Vector2(-h * 0.65, h * 0.65), c + Vector2(h * 0.65, -h * 0.65), col, w, true)
		&"pause":
			ci.draw_rect(Rect2(c + Vector2(-h * 0.55, -h * 0.7), Vector2(h * 0.38, h * 1.4)), col)
			ci.draw_rect(Rect2(c + Vector2(h * 0.17, -h * 0.7), Vector2(h * 0.38, h * 1.4)), col)
		&"camera":
			ci.draw_rect(Rect2(c + Vector2(-h * 0.85, -h * 0.45), Vector2(h * 1.3, h * 0.95)), col, false, w)
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(h * 0.5, -h * 0.05), c + Vector2(h * 0.95, -h * 0.4), c + Vector2(h * 0.95, h * 0.45), c + Vector2(h * 0.5, h * 0.1)]), col)
		&"jump":
			ci.draw_polyline(PackedVector2Array([c + Vector2(-h * 0.7, h * 0.05), c + Vector2(0, -h * 0.7), c + Vector2(h * 0.7, h * 0.05)]), col, w * 1.3, true)
			ci.draw_line(c + Vector2(-h * 0.6, h * 0.7), c + Vector2(h * 0.6, h * 0.7), col, w, true)
		&"sprint":
			for k in 2:
				var o := Vector2(-h * 0.35 + k * h * 0.6, 0)
				ci.draw_polyline(PackedVector2Array([c + o + Vector2(-h * 0.3, -h * 0.6), c + o + Vector2(h * 0.25, 0), c + o + Vector2(-h * 0.3, h * 0.6)]), col, w * 1.2, true)
		&"hand":
			ci.draw_circle(c, h * 0.75, col, false, w, true)
			ci.draw_circle(c, h * 0.2, col)
		&"horn":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-h * 0.85, -h * 0.25), c + Vector2(-h * 0.35, -h * 0.25), c + Vector2(h * 0.25, -h * 0.75),
				c + Vector2(h * 0.25, h * 0.75), c + Vector2(-h * 0.35, h * 0.25), c + Vector2(-h * 0.85, h * 0.25)]), col)
			ci.draw_arc(c + Vector2(h * 0.25, 0), h * 0.4, -0.8, 0.8, 10, col, w, true)
			ci.draw_arc(c + Vector2(h * 0.25, 0), h * 0.68, -0.8, 0.8, 12, col, w, true)
		&"handbrake":
			ci.draw_circle(c, h * 0.62, col, false, w, true)
			ci.draw_arc(c, h * 0.92, PI * 0.65, PI * 1.35, 10, col, w, true)
			ci.draw_arc(c, h * 0.92, -PI * 0.35, PI * 0.35, 10, col, w, true)
			ci.draw_string(UITheme.font_bold(), c + Vector2(-h * 0.25, h * 0.3), "P", HORIZONTAL_ALIGNMENT_LEFT, -1, int(h * 0.95), col)
		&"door":
			ci.draw_rect(Rect2(c + Vector2(-h * 0.55, -h * 0.85), Vector2(h * 1.1, h * 1.7)), col, false, w)
			ci.draw_circle(c + Vector2(h * 0.25, h * 0.05), h * 0.1, col)
		_:
			ci.draw_circle(c, h * 0.3, col, true, -1.0, true)

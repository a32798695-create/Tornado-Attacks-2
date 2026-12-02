class_name UITheme
extends RefCounted
## Shared look of every Agent 1 screen (menu, settings, loading, HUD, pause, result).
##
## Everything is procedural: SystemFont, StyleBoxFlat, tiny generated textures. Call
## `UITheme.get_theme()` once on the root Control of a screen; helpers below build styled
## widgets, compute safe-area margins (notches) and run the shared appear/press animations.

const BASE_SIZE := Vector2(1920.0, 1080.0)

# ------------------------------------------------------------------ palette
const C_BG := Color(0.03, 0.04, 0.055, 0.88)
const C_DIM := Color(0.0, 0.01, 0.02, 0.62)
const C_PANEL := Color(0.06, 0.075, 0.1, 0.9)
const C_PANEL_LIGHT := Color(0.11, 0.13, 0.17, 0.94)
const C_PANEL_HOVER := Color(0.15, 0.17, 0.22, 0.96)
const C_ACCENT := Color(1.0, 0.6, 0.13)
const C_ACCENT_DARK := Color(0.62, 0.31, 0.03)
const C_COOL := Color(0.45, 0.78, 1.0)
const C_DANGER := Color(0.96, 0.25, 0.2)
const C_SUCCESS := Color(0.38, 0.9, 0.52)
const C_TEXT := Color(0.95, 0.96, 0.98)
const C_TEXT_DIM := Color(0.64, 0.68, 0.75)
const C_OUTLINE := Color(0.0, 0.0, 0.0, 0.8)
## Colour of each Enhanced Fujita rating (index = EF 0..5).
const EF_COLORS: Array[Color] = [
	Color(0.55, 0.85, 1.0), Color(0.45, 0.95, 0.55), Color(1.0, 0.92, 0.3),
	Color(1.0, 0.62, 0.16), Color(1.0, 0.32, 0.22), Color(0.95, 0.25, 0.85),
]

# ------------------------------------------------------------------ metrics (1920x1080 canvas units)
const FONT_SIZE := 34
const FONT_SIZE_SMALL := 26
const FONT_SIZE_TINY := 22
const FONT_SIZE_BIG := 48
const FONT_SIZE_HUGE := 92
const BUTTON_HEIGHT := 112.0
const RADIUS := 16
const SCREEN_MARGIN := 64.0

const _REGULAR_FONTS: PackedStringArray = ["Inter", "Roboto", "Segoe UI", "SF Pro Text", "Helvetica Neue", "Arial", "Noto Sans", "DejaVu Sans", "sans-serif"]
const _TITLE_FONTS: PackedStringArray = ["Inter Display", "Inter", "Arial Black", "Roboto", "SF Pro Display", "Helvetica Neue", "Segoe UI", "DejaVu Sans", "sans-serif"]

static var _font_regular: SystemFont = null
static var _font_bold: SystemFont = null
static var _font_title: SystemFont = null
static var _theme: Theme = null
static var _circle_cache := {}


# ------------------------------------------------------------------ fonts
static func _make_font(weight: int, names: PackedStringArray) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = names
	f.font_weight = weight
	f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	f.hinting = TextServer.HINTING_LIGHT
	f.generate_mipmaps = false
	f.allow_system_fallback = true
	return f


static func font_regular() -> Font:
	if _font_regular == null:
		_font_regular = _make_font(500, _REGULAR_FONTS)
	return _font_regular


static func font_bold() -> Font:
	if _font_bold == null:
		_font_bold = _make_font(750, _REGULAR_FONTS)
	return _font_bold


static func font_title() -> Font:
	if _font_title == null:
		_font_title = _make_font(900, _TITLE_FONTS)
	return _font_title


# ------------------------------------------------------------------ style boxes
static func box(bg: Color, radius: int = RADIUS, border: Color = Color(0, 0, 0, 0), border_w: int = 0,
		margin_h: float = 24.0, margin_v: float = 14.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	s.corner_detail = 6
	s.anti_aliasing = true
	if border_w > 0:
		s.border_color = border
		s.set_border_width_all(border_w)
	s.content_margin_left = margin_h
	s.content_margin_right = margin_h
	s.content_margin_top = margin_v
	s.content_margin_bottom = margin_v
	return s


static func panel_box(alpha: float = 0.9) -> StyleBoxFlat:
	var s := box(Color(C_PANEL, alpha), 22, Color(1, 1, 1, 0.07), 2, 36.0, 28.0)
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 24
	s.shadow_offset = Vector2(0, 8)
	return s


static func button_box(bg: Color, accent_left: Color = Color(0, 0, 0, 0)) -> StyleBoxFlat:
	var s := box(bg, 14, Color(1, 1, 1, 0.08), 2, 34.0, 12.0)
	if accent_left.a > 0.0:
		s.border_color = accent_left
		s.border_width_left = 8
		s.border_width_top = 0
		s.border_width_right = 0
		s.border_width_bottom = 0
	return s


static func empty_box() -> StyleBoxEmpty:
	return StyleBoxEmpty.new()


## Anti-aliased filled circle (with optional ring) as a texture — slider grabbers etc.
static func circle_texture(diameter: int, fill: Color, ring: Color, ring_px: float = 4.0) -> ImageTexture:
	var key := "%d_%s_%s_%f" % [diameter, fill.to_html(), ring.to_html(), ring_px]
	if _circle_cache.has(key):
		return _circle_cache[key]
	var img := Image.create_empty(diameter, diameter, false, Image.FORMAT_RGBA8)
	var r := diameter * 0.5
	for y in diameter:
		for x in diameter:
			var d := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			var outer := clampf(r - d, 0.0, 1.0)
			if outer <= 0.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var inner := clampf(r - ring_px - d, 0.0, 1.0)
			var c := ring.lerp(fill, inner)
			c.a *= outer
			img.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(img)
	_circle_cache[key] = tex
	return tex


# ------------------------------------------------------------------ theme
static func get_theme() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	t.default_font = font_regular()
	t.default_font_size = FONT_SIZE

	# Label
	t.set_color(&"font_color", &"Label", C_TEXT)
	t.set_color(&"font_shadow_color", &"Label", Color(0, 0, 0, 0.55))
	t.set_color(&"font_outline_color", &"Label", C_OUTLINE)
	t.set_constant(&"shadow_offset_x", &"Label", 0)
	t.set_constant(&"shadow_offset_y", &"Label", 2)
	t.set_constant(&"line_spacing", &"Label", 2)

	# Button (base look; UIButton draws its own accents on top)
	t.set_stylebox(&"normal", &"Button", button_box(C_PANEL))
	t.set_stylebox(&"hover", &"Button", button_box(C_PANEL_HOVER))
	t.set_stylebox(&"pressed", &"Button", button_box(C_PANEL_LIGHT.darkened(0.2)))
	t.set_stylebox(&"hover_pressed", &"Button", button_box(C_PANEL_LIGHT.darkened(0.1)))
	t.set_stylebox(&"disabled", &"Button", button_box(Color(C_PANEL, 0.5)))
	var focus := box(Color(0, 0, 0, 0), 14, Color(C_ACCENT, 0.8), 3)
	focus.draw_center = false
	t.set_stylebox(&"focus", &"Button", focus)
	t.set_color(&"font_color", &"Button", C_TEXT)
	t.set_color(&"font_hover_color", &"Button", Color.WHITE)
	t.set_color(&"font_pressed_color", &"Button", C_ACCENT)
	t.set_color(&"font_hover_pressed_color", &"Button", C_ACCENT)
	t.set_color(&"font_focus_color", &"Button", C_TEXT)
	t.set_color(&"font_disabled_color", &"Button", Color(C_TEXT_DIM, 0.5))
	t.set_font(&"font", &"Button", font_bold())
	t.set_font_size(&"font_size", &"Button", FONT_SIZE)

	# Panels
	t.set_stylebox(&"panel", &"PanelContainer", panel_box())
	t.set_stylebox(&"panel", &"Panel", panel_box())

	# Sliders
	var track := box(Color(1, 1, 1, 0.13), 10, Color(0, 0, 0, 0), 0, 0.0, 7.0)
	t.set_stylebox(&"slider", &"HSlider", track)
	t.set_stylebox(&"grabber_area", &"HSlider", box(C_ACCENT, 10, Color(0, 0, 0, 0), 0, 0.0, 7.0))
	t.set_stylebox(&"grabber_area_highlight", &"HSlider", box(C_ACCENT.lightened(0.15), 10, Color(0, 0, 0, 0), 0, 0.0, 7.0))
	t.set_icon(&"grabber", &"HSlider", circle_texture(52, C_TEXT, C_ACCENT, 6.0))
	t.set_icon(&"grabber_highlight", &"HSlider", circle_texture(52, Color.WHITE, C_ACCENT.lightened(0.2), 6.0))
	t.set_icon(&"grabber_disabled", &"HSlider", circle_texture(52, C_TEXT_DIM, C_PANEL_LIGHT, 6.0))

	# Scroll bars
	t.set_stylebox(&"scroll", &"VScrollBar", box(Color(1, 1, 1, 0.04), 6, Color(0, 0, 0, 0), 0, 5.0, 0.0))
	t.set_stylebox(&"grabber", &"VScrollBar", box(Color(1, 1, 1, 0.22), 6, Color(0, 0, 0, 0), 0, 5.0, 0.0))
	t.set_stylebox(&"grabber_highlight", &"VScrollBar", box(Color(1, 1, 1, 0.34), 6, Color(0, 0, 0, 0), 0, 5.0, 0.0))
	t.set_stylebox(&"grabber_pressed", &"VScrollBar", box(Color(C_ACCENT, 0.7), 6, Color(0, 0, 0, 0), 0, 5.0, 0.0))
	t.set_stylebox(&"panel", &"ScrollContainer", empty_box())

	# Progress bars
	t.set_stylebox(&"background", &"ProgressBar", box(Color(1, 1, 1, 0.1), 10, Color(0, 0, 0, 0), 0, 0.0, 0.0))
	t.set_stylebox(&"fill", &"ProgressBar", box(C_ACCENT, 10, Color(0, 0, 0, 0), 0, 0.0, 0.0))
	t.set_color(&"font_color", &"ProgressBar", C_TEXT)
	_theme = t
	return _theme


# ------------------------------------------------------------------ widget helpers
static func label(text: String, size: int = FONT_SIZE, color: Color = C_TEXT, bold: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override(&"font_size", size)
	l.add_theme_color_override(&"font_color", color)
	if bold:
		l.add_theme_font_override(&"font", font_bold())
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func outlined(l: Label, outline_px: int = 8) -> Label:
	l.add_theme_constant_override(&"outline_size", outline_px)
	l.add_theme_color_override(&"font_outline_color", C_OUTLINE)
	return l


static func spacer(height: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, height)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


static func hspacer() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


static func full_rect(c: Control) -> Control:
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return c


## Full-screen dimmer that also swallows clicks behind an overlay.
static func dimmer(alpha: float = 0.62) -> ColorRect:
	var r := ColorRect.new()
	r.color = Color(C_DIM, alpha)
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	full_rect(r)
	return r


## Horizontal gradient strip (used behind the left-aligned main menu for legibility).
static func side_gradient(from_alpha: float, to_alpha: float, width_ratio: float) -> TextureRect:
	var g := Gradient.new()
	g.set_color(0, Color(0.0, 0.01, 0.02, from_alpha))
	g.set_color(1, Color(0.0, 0.01, 0.02, to_alpha))
	g.add_point(width_ratio * 0.55, Color(0.0, 0.01, 0.02, lerpf(from_alpha, to_alpha, 0.35)))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 256
	gt.height = 4
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(width_ratio, 0)
	var tr := TextureRect.new()
	tr.texture = gt
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	full_rect(tr)
	return tr


# ------------------------------------------------------------------ safe area
## Safe-area insets (left, top, right, bottom) in canvas units of `ctrl`'s viewport.
## Only mobile devices report notches/cut-outs; desktop returns zero insets.
static func get_safe_insets(ctrl: Control) -> Vector4:
	if not OS.has_feature("mobile") or ctrl == null or not ctrl.is_inside_tree():
		return Vector4.ZERO
	var win := DisplayServer.window_get_size()
	if win.x <= 0 or win.y <= 0:
		return Vector4.ZERO
	var safe := DisplayServer.get_display_safe_area()
	var screen_pos := DisplayServer.window_get_position()
	var vis := ctrl.get_viewport().get_visible_rect().size
	var k := Vector2(vis.x / float(win.x), vis.y / float(win.y))
	var left := maxf(float(safe.position.x - screen_pos.x), 0.0)
	var top := maxf(float(safe.position.y - screen_pos.y), 0.0)
	var right := maxf(float(screen_pos.x + win.x - safe.end.x), 0.0)
	var bottom := maxf(float(screen_pos.y + win.y - safe.end.y), 0.0)
	return Vector4(left * k.x, top * k.y, right * k.x, bottom * k.y)


## Applies safe-area + base margins to a MarginContainer.
static func apply_safe_margins(mc: MarginContainer, base: float = SCREEN_MARGIN) -> void:
	var ins := get_safe_insets(mc)
	mc.add_theme_constant_override(&"margin_left", int(base + ins.x))
	mc.add_theme_constant_override(&"margin_top", int(base * 0.75 + ins.y))
	mc.add_theme_constant_override(&"margin_right", int(base + ins.z))
	mc.add_theme_constant_override(&"margin_bottom", int(base * 0.75 + ins.w))


# ------------------------------------------------------------------ animations
## Slide + fade a control in (after layout). `from_offset` in canvas units.
static func animate_appear(c: Control, delay: float = 0.0, from_offset: Vector2 = Vector2(-60, 0), duration: float = 0.45) -> void:
	c.modulate.a = 0.0
	var tw := c.create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(delay)
	tw.tween_callback(func() -> void:
		c.position += from_offset)
	tw.tween_property(c, ^"modulate:a", 1.0, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(c, ^"position", -from_offset, duration).as_relative().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Pop-in for overlays (scale from 0.92 around the centre + fade).
static func animate_pop(c: Control, duration: float = 0.28) -> void:
	c.pivot_offset = c.size * 0.5
	c.scale = Vector2(0.94, 0.94)
	c.modulate.a = 0.0
	var tw := c.create_tween().set_parallel(true)
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(c, ^"scale", Vector2.ONE, duration).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, ^"modulate:a", 1.0, duration * 0.8)


static func format_time(seconds: float) -> String:
	var s := maxi(int(seconds), 0)
	return "%d:%02d" % [s / 60, s % 60]


static func ef_color(ef: int) -> Color:
	if ef < 0:
		return C_TEXT_DIM
	return EF_COLORS[clampi(ef, 0, EF_COLORS.size() - 1)]


## Drops the cached theme/fonts/textures (called by GameState on shutdown so nothing leaks).
static func release_cache() -> void:
	_theme = null
	_font_regular = null
	_font_bold = null
	_font_title = null
	_circle_cache.clear()


static func play_click(back: bool = false) -> void:
	Audio.play_ui(&"ui_back" if back else &"ui_click")

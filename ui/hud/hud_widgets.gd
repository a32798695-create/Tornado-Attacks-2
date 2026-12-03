class_name HudWidgets
extends RefCounted
## Small custom-drawn HUD info widgets (health bar, tornado compass). Created by `HUD`.


## Health bar with a heart icon; shakes and flashes when the value drops.
class HealthBar:
	extends Control

	var value: float = 100.0
	var max_value: float = 100.0
	var _shown: float = 1.0
	var _trail: float = 1.0
	var _shake: float = 0.0
	var _time: float = 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(460, 54)

	func set_health(v: float, max_v: float) -> void:
		var before := value
		max_value = maxf(max_v, 1.0)
		value = clampf(v, 0.0, max_value)
		if value < before - 0.5:
			_shake = 1.0

	func _process(delta: float) -> void:
		_time += delta
		var ratio := value / max_value
		_shown = move_toward(_shown, ratio, delta * 2.5)
		_trail = move_toward(_trail, _shown, delta * (0.35 if _trail > _shown else 5.0))
		_shake = maxf(_shake - delta * 3.0, 0.0)
		queue_redraw()

	func _draw() -> void:
		var off := Vector2(sin(_time * 70.0) * 6.0 * _shake, 0.0)
		var low := value / max_value < 0.3
		var heart_c := Vector2(26, 27) + off
		var beat := 1.0 + (0.12 * maxf(sin(_time * 8.0), 0.0) if low else 0.0)
		var hc := UITheme.C_DANGER
		draw_circle(heart_c + Vector2(-8, -6) * beat, 11.0 * beat, hc, true, -1.0, true)
		draw_circle(heart_c + Vector2(8, -6) * beat, 11.0 * beat, hc, true, -1.0, true)
		draw_colored_polygon(PackedVector2Array([heart_c + Vector2(-18.5, -2) * beat, heart_c + Vector2(18.5, -2) * beat, heart_c + Vector2(0, 19) * beat]), hc)
		var bar := Rect2(Vector2(62, 14) + off, Vector2(size.x - 62.0, 26))
		draw_style_box(UITheme.box(Color(0.0, 0.0, 0.0, 0.5), 13, Color(1, 1, 1, 0.18), 2, 0.0, 0.0), bar)
		var inner := bar.grow(-4.0)
		if _trail > _shown:
			draw_style_box(UITheme.box(Color(1.0, 0.85, 0.7, 0.75), 9, Color(0, 0, 0, 0), 0, 0.0, 0.0), Rect2(inner.position, Vector2(inner.size.x * _trail, inner.size.y)))
		var col := UITheme.C_SUCCESS.lerp(UITheme.C_ACCENT, clampf((0.65 - _shown) / 0.35, 0.0, 1.0))
		col = col.lerp(UITheme.C_DANGER, clampf((0.35 - _shown) / 0.2, 0.0, 1.0))
		if _shown > 0.005:
			draw_style_box(UITheme.box(col, 9, Color(0, 0, 0, 0), 0, 0.0, 0.0), Rect2(inner.position, Vector2(maxf(inner.size.x * _shown, 18.0), inner.size.y)))
		var txt := "%d" % ceili(value)
		draw_string_outline(UITheme.font_bold(), Vector2(bar.position.x + 14.0, bar.end.y - 5.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, 6, Color(0, 0, 0, 0.8))
		draw_string(UITheme.font_bold(), Vector2(bar.position.x + 14.0, bar.end.y - 5.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color.WHITE)


## Compass that points from the camera heading to the nearest tornado, with the distance.
class TornadoCompass:
	extends Control

	var has_target: bool = false
	var angle: float = 0.0          ## radians, 0 = straight ahead, + = to the right
	var distance: float = 0.0       ## metres
	var danger: float = 0.0         ## 0..1 (closeness), colours the arrow
	var _shown_angle: float = 0.0
	var _time: float = 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(150, 150)

	func set_target(found: bool, rel_angle: float, dist: float, danger_level: float) -> void:
		has_target = found
		angle = rel_angle
		distance = dist
		danger = clampf(danger_level, 0.0, 1.0)

	func _process(delta: float) -> void:
		_time += delta
		_shown_angle = lerp_angle(_shown_angle, angle, 1.0 - exp(-delta * 10.0))
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 4.0
		draw_circle(c, r, Color(0.02, 0.03, 0.05, 0.55), true, -1.0, true)
		draw_arc(c, r, 0.0, TAU, 48, Color(1, 1, 1, 0.25), 3.0, true)
		for k in 12:
			var a := float(k) * TAU / 12.0
			var d := Vector2(cos(a), sin(a))
			draw_line(c + d * (r - 10.0), c + d * (r - 3.0), Color(1, 1, 1, 0.3), 2.0, true)
		# "ahead" marker
		draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r - 2), c + Vector2(-8, -r + 12), c + Vector2(8, -r + 12)]), Color(1, 1, 1, 0.75))
		if not has_target:
			draw_string(UITheme.font_bold(), Vector2(0, c.y + 10.0), "—", HORIZONTAL_ALIGNMENT_CENTER, size.x, 32, Color(1, 1, 1, 0.5))
			return
		var col := UITheme.C_ACCENT.lerp(UITheme.C_DANGER, danger)
		var pulse := 1.0 + 0.08 * sin(_time * (4.0 + danger * 10.0)) * danger
		var dir := Vector2(sin(_shown_angle), -cos(_shown_angle))
		var side := Vector2(-dir.y, dir.x)
		var tip := c + dir * (r - 16.0) * pulse
		var tail := c - dir * (r * 0.35)
		draw_colored_polygon(PackedVector2Array([tip, c + side * 20.0 + dir * 4.0, tail, c - side * 20.0 + dir * 4.0]), col)
		draw_circle(c, 7.0, Color(1, 1, 1, 0.9), true, -1.0, true)

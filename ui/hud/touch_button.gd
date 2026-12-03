class_name TouchButton
extends TouchControl
## Round or pill/pedal-shaped HUD button. While a finger holds it, its InputMap `action`
## (if any) is held through PlayerInput, so the player sees normal pressed/just_pressed states.

signal pressed_touch
signal released_touch

enum Shape { ROUND, PILL, PEDAL }

var action: StringName = &""
var label_text: String = ""
var icon_id: StringName = &""
var shape: int = Shape.ROUND
var accent: Color = Color(1, 1, 1, 1)
var _press_t: float = 0.0
var _tween: Tween = null


static func make_round(action_name: StringName, icon: StringName, text: String, radius: float) -> TouchButton:
	var b := TouchButton.new()
	b.action = action_name
	b.icon_id = icon
	b.label_text = text
	b.shape = Shape.ROUND
	b.size = Vector2(radius * 2.0, radius * 2.0)
	return b


static func make_pill(action_name: StringName, icon: StringName, text: String, pill_size: Vector2, pill_shape: int = Shape.PILL) -> TouchButton:
	var b := TouchButton.new()
	b.action = action_name
	b.icon_id = icon
	b.label_text = text
	b.shape = pill_shape
	b.size = pill_size
	return b


func set_label(text: String) -> void:
	if text != label_text:
		label_text = text
		queue_redraw()


func get_radius() -> float:
	return minf(size.x, size.y) * 0.5


func accepts_point(p: Vector2) -> bool:
	if not is_visible_in_tree() or active_index != -1:
		return false
	if shape == Shape.ROUND:
		return p.distance_to(get_center_global()) <= get_radius() + hit_margin
	return get_global_rect().grow(hit_margin).has_point(p)


func touch_down(index: int, p: Vector2) -> void:
	super(index, p)
	if action != &"":
		PlayerInput.press_action(action)
	pressed_touch.emit()
	_animate(1.0)


func touch_up(index: int, p: Vector2) -> void:
	var was_held := index == active_index
	super(index, p)
	if not was_held:
		return
	if action != &"":
		PlayerInput.release_action(action)
	released_touch.emit()
	_animate(0.0)


func _animate(target: float) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_method(func(v: float) -> void:
		_press_t = v
		queue_redraw(), _press_t, target, 0.08 if target > 0.5 else 0.2)


func _draw() -> void:
	var held := _press_t
	var fill := Color(0.02, 0.03, 0.05, 0.42).lerp(Color(UITheme.C_ACCENT, 0.62), held)
	var ring := Color(1, 1, 1, 0.38).lerp(Color(1.0, 0.85, 0.55, 0.95), held)
	var fg := Color(1, 1, 1, 0.92)
	var c := size * 0.5
	var s := 1.0 - 0.07 * held
	draw_set_transform(c * (1.0 - s), 0.0, Vector2(s, s))
	match shape:
		Shape.ROUND:
			var r := get_radius() - 3.0
			draw_circle(c, r, fill, true, -1.0, true)
			draw_arc(c, r, 0.0, TAU, 48, ring, 4.0, true)
			var icon_c := c - Vector2(0.0, r * 0.16) if label_text != "" else c
			var icon_col := fg if accent == Color.WHITE else fg.lerp(accent, 0.7)
			UIButton.draw_icon_shape(self, icon_id, icon_c, r * 0.62, icon_col)
			if label_text != "":
				var fs := int(clampf(r * 0.26, 16.0, 26.0))
				draw_string(UITheme.font_bold(), Vector2(0.0, c.y + r * 0.58), label_text, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs, fg)
		_:
			var radius := 22 if shape == Shape.PEDAL else int(size.y * 0.5)
			var sb := UITheme.box(fill, radius, ring, 3, 0.0, 0.0)
			draw_style_box(sb, Rect2(Vector2.ZERO, size))
			var fs2 := 30
			if shape == Shape.PEDAL:
				# ribbed pedal surface
				for k in 5:
					var y := size.y * (0.22 + 0.11 * k)
					draw_line(Vector2(size.x * 0.22, y), Vector2(size.x * 0.78, y), Color(1, 1, 1, 0.18 + 0.2 * held), 4.0, true)
				draw_string(UITheme.font_bold(), Vector2(0.0, size.y * 0.88), label_text, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs2, fg)
			else:
				var text_x := 0.0
				var text_w := size.x
				if icon_id != &"":
					UIButton.draw_icon_shape(self, icon_id, Vector2(size.y * 0.55, size.y * 0.5), size.y * 0.42, fg)
					text_x = size.y * 0.95
					text_w = size.x - text_x - size.y * 0.3
				var font := UITheme.font_bold()
				var fs3 := fs2
				while fs3 > 18 and font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs3).x > text_w:
					fs3 -= 2
				var baseline := size.y * 0.5 + font.get_ascent(fs3) * 0.36
				draw_string(font, Vector2(text_x, baseline), label_text, HORIZONTAL_ALIGNMENT_CENTER, text_w, fs3, fg)
	draw_set_transform(Vector2.ZERO)

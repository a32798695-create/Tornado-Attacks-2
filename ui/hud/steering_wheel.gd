class_name SteeringWheel
extends TouchControl
## Touch steering wheel: rotate it by dragging around its centre (or sideways near the hub).
## Springs back to centre when released. Writes `PlayerInput.steer_axis` (−1 left … +1 right).

var max_angle: float = deg_to_rad(120.0)
var return_speed: float = 5.5
var value: float = 0.0
var _angle: float = 0.0
var _last_finger_angle: float = 0.0
var _last_p: Vector2 = Vector2.ZERO


func get_radius() -> float:
	return minf(size.x, size.y) * 0.5


func accepts_point(p: Vector2) -> bool:
	return is_visible_in_tree() and active_index == -1 and p.distance_to(get_center_global()) <= get_radius() + hit_margin * 2.0


func touch_down(index: int, p: Vector2) -> void:
	super(index, p)
	_last_p = p
	_last_finger_angle = (p - get_center_global()).angle()


func touch_drag(index: int, p: Vector2, relative: Vector2) -> void:
	if index != active_index:
		return
	super(index, p, relative)
	var to_finger := p - get_center_global()
	if to_finger.length() > get_radius() * 0.3:
		var a := to_finger.angle()
		_angle += wrapf(a - _last_finger_angle, -PI, PI)
		_last_finger_angle = a
	else:
		_angle += (p.x - _last_p.x) / get_radius() * 1.6
		_last_finger_angle = to_finger.angle()
	_last_p = p
	_angle = clampf(_angle, -max_angle, max_angle)
	_apply()


func _process(delta: float) -> void:
	if not is_held() and absf(_angle) > 0.0001:
		_angle = move_toward(_angle, 0.0, delta * return_speed * maxf(absf(_angle), 0.4))
		_apply()


func _apply() -> void:
	value = _angle / max_angle
	PlayerInput.steer_axis = value
	queue_redraw()


func reset_wheel() -> void:
	_angle = 0.0
	value = 0.0
	queue_redraw()


func _draw() -> void:
	var c := size * 0.5
	var r := get_radius() - 8.0
	var held := 1.0 if is_held() else 0.0
	draw_circle(c, r + 4.0, Color(0.02, 0.03, 0.05, 0.3), true, -1.0, true)
	draw_arc(c, r - 10.0, 0.0, TAU, 64, Color(0.08, 0.09, 0.11, 0.85), 26.0, true)
	draw_arc(c, r - 10.0, 0.0, TAU, 64, Color(1, 1, 1, 0.35 + 0.3 * held), 3.0, true)
	for k in 3:
		var a := _angle + PI * 0.5 + float(k) * TAU / 3.0
		var dir := Vector2(cos(a), sin(a))
		draw_line(c + dir * r * 0.18, c + dir * (r - 20.0), Color(0.12, 0.13, 0.16, 0.9), 22.0, true)
	draw_circle(c, r * 0.24, Color(0.1, 0.11, 0.13, 0.95), true, -1.0, true)
	draw_circle(c, r * 0.24, Color(1, 1, 1, 0.4), false, 3.0, true)
	var top := Vector2(cos(_angle - PI * 0.5), sin(_angle - PI * 0.5))
	draw_arc(c, r - 10.0, _angle - PI * 0.5 - 0.16, _angle - PI * 0.5 + 0.16, 10, UITheme.C_ACCENT, 26.0, true)
	draw_circle(c + top * (r - 10.0), 6.0, Color(1, 1, 1, 0.9), true, -1.0, true)

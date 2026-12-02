class_name TouchJoystick
extends TouchControl
## Floating virtual joystick: the control covers the whole left movement zone; the stick base
## appears where the finger lands and follows the finger if it is dragged far away.
## Writes `PlayerInput.touch_move` (x = right, y = forward).

var radius: float = 150.0
var deadzone: float = 0.12
## Where the faint idle stick is drawn when nobody touches it (local coordinates).
var idle_center: Vector2 = Vector2(200, 200)
var output: Vector2 = Vector2.ZERO
var _base: Vector2 = Vector2.ZERO
var _knob: Vector2 = Vector2.ZERO
var _alpha: float = 0.0


func _ready() -> void:
	set_process(true)


func touch_down(index: int, p: Vector2) -> void:
	super(index, p)
	var local := p - global_position
	_base = Vector2(clampf(local.x, radius * 0.8, maxf(size.x - radius * 0.8, radius * 0.8)), clampf(local.y, radius * 0.8, maxf(size.y - radius * 0.8, radius * 0.8)))
	_knob = local
	_update_output()


func touch_drag(index: int, p: Vector2, relative: Vector2) -> void:
	if index != active_index:
		return
	super(index, p, relative)
	_knob = p - global_position
	var d := _knob - _base
	if d.length() > radius * 1.35:
		_base = _knob - d.normalized() * radius * 1.35
	_update_output()


func touch_up(index: int, p: Vector2) -> void:
	var mine := index == active_index
	super(index, p)
	if mine:
		output = Vector2.ZERO
		PlayerInput.touch_move = Vector2.ZERO


func _update_output() -> void:
	var v := ((_knob - _base) / radius).limit_length(1.0)
	var l := v.length()
	if l < deadzone:
		v = Vector2.ZERO
	else:
		v = v / l * ((l - deadzone) / (1.0 - deadzone))
	output = Vector2(v.x, -v.y)
	PlayerInput.touch_move = output
	queue_redraw()


func _process(delta: float) -> void:
	var target := 1.0 if is_held() else 0.0
	if not is_equal_approx(_alpha, target):
		_alpha = move_toward(_alpha, target, delta * 6.0)
		queue_redraw()


func _draw() -> void:
	var idle_a := 1.0 - _alpha
	if idle_a > 0.01:
		draw_circle(idle_center, radius, Color(0.02, 0.03, 0.05, 0.22 * idle_a), true, -1.0, true)
		draw_arc(idle_center, radius, 0.0, TAU, 56, Color(1, 1, 1, 0.22 * idle_a), 3.0, true)
		draw_circle(idle_center, radius * 0.38, Color(1, 1, 1, 0.22 * idle_a), true, -1.0, true)
	if _alpha > 0.01:
		var knob := _base + (_knob - _base).limit_length(radius)
		draw_circle(_base, radius, Color(0.02, 0.03, 0.05, 0.38 * _alpha), true, -1.0, true)
		draw_arc(_base, radius, 0.0, TAU, 56, Color(1, 1, 1, 0.4 * _alpha), 4.0, true)
		if output.length() > 0.02:
			var a := Vector2(output.x, -output.y).angle()
			draw_arc(_base, radius, a - 0.5, a + 0.5, 16, Color(UITheme.C_ACCENT, 0.9 * _alpha), 8.0, true)
		draw_circle(knob, radius * 0.4, Color(1, 1, 1, 0.55 * _alpha), true, -1.0, true)
		draw_arc(knob, radius * 0.4, 0.0, TAU, 40, Color(1, 1, 1, 0.85 * _alpha), 3.0, true)

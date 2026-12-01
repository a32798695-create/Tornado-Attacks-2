extends Node
## Autoload `PlayerInput` — unifies touch HUD, keyboard/mouse and gamepad into one API.
## OWNER: Agent 1 (Core / HUD). Consumers: Agent 6 (player, vehicles, camera).
##
## * Movement: `get_move_vector()` → Vector2 (x = right, y = forward), length ≤ 1.
## * Look: `consume_look_delta()` → accumulated pixels since last call (touch drag / mouse).
## * Buttons: plain InputMap actions (`jump`, `sprint`, `interact`, `toggle_camera`, `horn`,
##   `handbrake`, `pause`, `accelerate`, `brake`). Touch buttons call `press_action()/release_action()`.
## * Vehicle pedals/steering from touch: `steer_axis`, `throttle_axis` (−1..1) written by the HUD.

enum Context { MENU, ON_FOOT, IN_VEHICLE, KNOCKED_DOWN, DEAD }

signal context_changed(context: int)

var context: int = Context.MENU:
	set(value):
		if context != value:
			context = value
			context_changed.emit(value)

## Virtual joystick vector written by the touch HUD (Agent 1).
var touch_move: Vector2 = Vector2.ZERO
## Touch steering/throttle for vehicles written by the touch HUD.
var steer_axis: float = 0.0
var throttle_axis: float = 0.0
var _look_accum: Vector2 = Vector2.ZERO
var mouse_captured: bool = false


## Input actions are registered in code (keeps project.godot readable). action -> [keycodes]
const KEY_BINDINGS := {
	&"move_forward": [KEY_W, KEY_UP], &"move_back": [KEY_S, KEY_DOWN],
	&"move_left": [KEY_A, KEY_LEFT], &"move_right": [KEY_D, KEY_RIGHT],
	&"jump": [KEY_SPACE], &"sprint": [KEY_SHIFT], &"crouch": [KEY_CTRL],
	&"interact": [KEY_E, KEY_F], &"toggle_camera": [KEY_V, KEY_C],
	&"accelerate": [], &"brake": [], &"handbrake": [KEY_SPACE], &"horn": [KEY_H],
	&"pause": [KEY_ESCAPE, KEY_P], &"debug_skip_phase": [KEY_F9], &"debug_overlay": [KEY_F3],
}
const PAD_BUTTONS := {
	&"jump": JOY_BUTTON_A, &"interact": JOY_BUTTON_X, &"toggle_camera": JOY_BUTTON_Y,
	&"sprint": JOY_BUTTON_LEFT_STICK, &"pause": JOY_BUTTON_START, &"horn": JOY_BUTTON_RIGHT_STICK,
	&"handbrake": JOY_BUTTON_B,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_actions()


func _ensure_actions() -> void:
	for action: StringName in KEY_BINDINGS:
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.2)
		for key: Key in KEY_BINDINGS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)
	for action: StringName in PAD_BUTTONS:
		var jb := InputEventJoypadButton.new()
		jb.button_index = PAD_BUTTONS[action]
		InputMap.action_add_event(action, jb)
	var axes := {&"move_left": [JOY_AXIS_LEFT_X, -1.0], &"move_right": [JOY_AXIS_LEFT_X, 1.0],
		&"move_forward": [JOY_AXIS_LEFT_Y, -1.0], &"move_back": [JOY_AXIS_LEFT_Y, 1.0],
		&"accelerate": [JOY_AXIS_TRIGGER_RIGHT, 1.0], &"brake": [JOY_AXIS_TRIGGER_LEFT, 1.0]}
	for action: StringName in axes:
		var jm := InputEventJoypadMotion.new()
		jm.axis = axes[action][0]
		jm.axis_value = axes[action][1]
		InputMap.action_add_event(action, jm)


func get_move_vector() -> Vector2:
	var kb := Vector2(
		Input.get_action_strength(&"move_right") - Input.get_action_strength(&"move_left"),
		Input.get_action_strength(&"move_forward") - Input.get_action_strength(&"move_back"))
	var v := kb + touch_move
	return v.limit_length(1.0)


## Vehicle steering: −1 = left, +1 = right.
func get_steer() -> float:
	var kb := Input.get_action_strength(&"move_right") - Input.get_action_strength(&"move_left")
	return clampf(kb + steer_axis + touch_move.x, -1.0, 1.0)


## Vehicle throttle: +1 = full gas, −1 = brake/reverse.
func get_throttle() -> float:
	var kb := Input.get_action_strength(&"accelerate") + Input.get_action_strength(&"move_forward") \
		- Input.get_action_strength(&"brake") - Input.get_action_strength(&"move_back")
	return clampf(kb + throttle_axis + touch_move.y, -1.0, 1.0)


func add_look_delta(delta_pixels: Vector2) -> void:
	_look_accum += delta_pixels


## Returns and clears accumulated look input (already scaled by sensitivity / invert).
func consume_look_delta() -> Vector2:
	var d := _look_accum * Settings.look_sensitivity
	if Settings.invert_y:
		d.y = -d.y
	_look_accum = Vector2.ZERO
	return d


func press_action(action: StringName) -> void:
	Input.action_press(action)


func release_action(action: StringName) -> void:
	Input.action_release(action)


func set_mouse_captured(captured: bool) -> void:
	mouse_captured = captured
	if not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and mouse_captured:
		add_look_delta(event.relative)

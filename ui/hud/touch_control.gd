class_name TouchControl
extends Control
## Base of every HUD touch widget. The HUD dispatches true multi-touch centrally
## (InputEventScreenTouch / InputEventScreenDrag by finger index): the widget that accepted a
## finger receives all of that finger's drag and release events, so several widgets can be held
## at once (joystick + look + jump). Positions are in the HUD canvas coordinates.

## Extra hit area around the visual (fat-finger tolerance), canvas units.
var hit_margin: float = 18.0
## Finger currently holding this widget, -1 when free.
var active_index: int = -1


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Whether a new finger landing at `p` should be owned by this widget.
func accepts_point(p: Vector2) -> bool:
	return is_visible_in_tree() and active_index == -1 and get_global_rect().grow(hit_margin).has_point(p)


func touch_down(index: int, _p: Vector2) -> void:
	active_index = index
	queue_redraw()


func touch_drag(_index: int, _p: Vector2, _relative: Vector2) -> void:
	queue_redraw()


func touch_up(index: int, _p: Vector2) -> void:
	if index == active_index:
		active_index = -1
	queue_redraw()


## Force-release (pause, context switch, HUD hidden).
func release() -> void:
	if active_index != -1:
		touch_up(active_index, Vector2.INF)


func is_held() -> bool:
	return active_index != -1


## Centre of the widget in HUD canvas coordinates.
func get_center_global() -> Vector2:
	return global_position + size * 0.5

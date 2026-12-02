class_name LookPad
extends TouchControl
## Invisible camera-look area (lowest priority): any finger that lands on no other widget and
## outside the movement zone drags the camera via `PlayerInput.add_look_delta()`.

## Multiplier from HUD canvas units to the "pixel" units consumed by the camera rig.
var look_scale: float = 1.0


func accepts_point(p: Vector2) -> bool:
	return is_visible_in_tree() and active_index == -1 and get_global_rect().has_point(p)


func touch_drag(index: int, p: Vector2, relative: Vector2) -> void:
	if index != active_index:
		return
	PlayerInput.add_look_delta(relative * look_scale)
	super(index, p, relative)

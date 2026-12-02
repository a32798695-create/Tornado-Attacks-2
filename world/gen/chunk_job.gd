class_name ChunkJob
extends RefCounted
## One chunk planning request executed on the WorkerThreadPool.
## The worker only touches this object and pure planners (no scene tree access).

var coord := Vector2i.ZERO
var menu_mode := false
var task_id := -1
var plan: ChunkPlan = null
var requested_usec := 0


func _init(c: Vector2i, menu: bool) -> void:
	coord = c
	menu_mode = menu
	requested_usec = Time.get_ticks_usec()


func execute() -> void:
	plan = ChunkPlanner.plan_chunk(coord, menu_mode)

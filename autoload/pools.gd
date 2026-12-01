extends Node
## Autoload `Pools` — object pooling + budget for every free-flying physics body
## (loose props promoted from MultiMesh, furniture, building debris, uprooted trees…).
## OWNER: Agent 4 (Destruction). Consumers: A2 (world props), A4, A7.
##
## Contract:
##   spawn_prop(id, xform, lin_vel, ang_vel) -> RigidBody3D or null (budget exhausted / not physical)
##   spawn_debris(id, xform, lin_vel, ang_vel, scale) -> RigidBody3D or null  (tagged as debris: hurts on impact)
##   release(body)            — return body to the pool
##   get_active_count(), get_budget()  (budget = Settings.q(&"max_debris"))
##   clear_all()              — on session start/end
## Bodies carry metadata: "prop_id" (StringName), "spawn_time" (float), "is_debris" (bool).
## Wind is applied centrally here (one tight loop) instead of one script per body.

const FAR_RELEASE_DISTANCE := 700.0
const KILL_Y := -60.0
const SETTLE_SPEED := 0.4
const SETTLE_TIME := 4.0

var _free := {}                         # StringName -> Array[RigidBody3D]
var _active: Array[RigidBody3D] = []
var _container: Node3D
var _settle_timers := {}                # RigidBody3D -> float


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_container = Node3D.new()
	_container.name = "PooledBodies"
	add_child(_container)
	Events.game_session_started.connect(clear_all)


func get_budget() -> int:
	return int(Settings.q(&"max_debris"))


func get_active_count() -> int:
	return _active.size()


func get_active_bodies() -> Array[RigidBody3D]:
	return _active


func spawn_prop(id: StringName, xform: Transform3D, lin_vel := Vector3.ZERO, ang_vel := Vector3.ZERO) -> RigidBody3D:
	return _spawn(id, xform, lin_vel, ang_vel, Vector3.ONE, false)


func spawn_debris(id: StringName, xform: Transform3D, lin_vel := Vector3.ZERO, ang_vel := Vector3.ZERO, scale := Vector3.ONE) -> RigidBody3D:
	return _spawn(id, xform, lin_vel, ang_vel, scale, true)


func release(body: RigidBody3D) -> void:
	if body == null or not is_instance_valid(body):
		return
	_active.erase(body)
	_settle_timers.erase(body)
	var id: StringName = body.get_meta(&"prop_id", &"")
	body.freeze = true
	body.visible = false
	body.process_mode = Node.PROCESS_MODE_DISABLED
	body.collision_layer = 0
	body.collision_mask = 0
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.global_position = Vector3(0, -1000, 0)
	if not _free.has(id):
		_free[id] = []
	_free[id].append(body)


func clear_all() -> void:
	for b in _active.duplicate():
		release(b)


func _spawn(id: StringName, xform: Transform3D, lin_vel: Vector3, ang_vel: Vector3, scale: Vector3, debris: bool) -> RigidBody3D:
	if not PropCatalog.is_physical(id):
		return null
	if _active.size() >= get_budget() and not _recycle_one():
		return null
	var body: RigidBody3D = null
	var list: Array = _free.get(id, [])
	if not list.is_empty():
		body = list.pop_back()
	else:
		body = _create_body(id)
	body.scale = Vector3.ONE
	var mi := body.get_node(^"Mesh") as MeshInstance3D
	var cs := body.get_node(^"Shape") as CollisionShape3D
	mi.scale = scale
	cs.scale = scale
	body.mass = PropCatalog.get_mass(id) * scale.x * scale.y * scale.z
	body.global_transform = xform
	body.visible = true
	body.process_mode = Node.PROCESS_MODE_INHERIT
	body.collision_layer = GameConst.LAYER_DEBRIS if debris else GameConst.LAYER_PROP
	body.collision_mask = GameConst.MASK_DEBRIS
	body.freeze = false
	body.sleeping = false
	body.linear_velocity = lin_vel
	body.angular_velocity = ang_vel
	body.set_meta(&"spawn_time", Time.get_ticks_msec() * 0.001)
	body.set_meta(&"is_debris", debris)
	body.set_meta(&"area", PropCatalog.get_frontal_area(id) * scale.x * scale.y)
	_active.append(body)
	_settle_timers[body] = 0.0
	if debris:
		Events.debris_spawned.emit(body)
	return body


func _create_body(id: StringName) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = "Pooled_%s" % id
	body.set_meta(&"prop_id", id)
	body.add_to_group(GameConst.GROUP_WIND_BODY)
	body.continuous_cd = false
	body.contact_monitor = true
	body.max_contacts_reported = 2
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = Assets.get_mesh(id)
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	cs.shape = Assets.get_collision_shape(id)
	cs.transform = Assets.get_collision_transform(id)
	body.add_child(cs)
	body.body_entered.connect(_on_body_impact.bind(body))
	_container.add_child(body)
	return body


## Frees budget by releasing the oldest settled body (or the oldest body overall).
func _recycle_one() -> bool:
	if _active.is_empty():
		return false
	var victim: RigidBody3D = null
	for b in _active:
		if b.sleeping or b.freeze:
			victim = b
			break
	if victim == null:
		victim = _active[0]
	release(victim)
	return true


func _on_body_impact(other: Node, body: RigidBody3D) -> void:
	if not is_instance_valid(body):
		return
	var speed := body.linear_velocity.length()
	if speed < 4.0:
		return
	var impulse := speed * body.mass
	var mat := PropCatalog.get_material(body.get_meta(&"prop_id", &""))
	Events.debris_impact.emit(body.global_position, impulse, mat)
	if bool(body.get_meta(&"is_debris", false)) and other.has_method(&"apply_debris_hit"):
		other.apply_debris_hit(impulse, body.global_position, body.linear_velocity)


func _physics_process(delta: float) -> void:
	var focus := GameState.focus_node.global_position if is_instance_valid(GameState.focus_node) else Vector3.ZERO
	for i in range(_active.size() - 1, -1, -1):
		var b := _active[i]
		if not is_instance_valid(b):
			_active.remove_at(i)
			continue
		var p := b.global_position
		if p.y < KILL_Y or p.distance_squared_to(focus) > FAR_RELEASE_DISTANCE * FAR_RELEASE_DISTANCE:
			release(b)
			continue
		if b.freeze:
			continue
		var w := Wind.get_wind(p)
		var id: StringName = b.get_meta(&"prop_id", &"")
		Aero.apply_wind(b, w, float(b.get_meta(&"area", 1.0)), PropCatalog.get_drag_cd(id), 0.4 if PropCatalog.get_size(id).y < 0.25 else 0.0)
		# settle: resting bodies far from strong wind are frozen to save CPU (they stay as obstacles)
		if b.linear_velocity.length() < SETTLE_SPEED and w.length() < PropCatalog.get_wind_threshold(id) * 0.5:
			_settle_timers[b] = _settle_timers.get(b, 0.0) + delta
			if _settle_timers[b] > SETTLE_TIME:
				b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
				b.freeze = true
		else:
			_settle_timers[b] = 0.0


## Unfreezes settled bodies near `pos` (e.g. the tornado arrives).
func wake_in_radius(pos: Vector3, radius: float) -> void:
	var r2 := radius * radius
	for b in _active:
		if b.freeze and b.global_position.distance_squared_to(pos) < r2:
			b.freeze = false
			b.sleeping = false
			_settle_timers[b] = 0.0

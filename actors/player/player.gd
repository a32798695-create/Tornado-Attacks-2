class_name Player
extends CharacterBody3D
## The player character (Agent 6) — group `player`, layer LAYER_PLAYER, mask MASK_CHARACTER.
## Feet at the origin, facing −Z. Spawned by game.tscn; announces itself with Events.player_spawned
## (deferred, so the spawner can place it first).
##
## On foot: camera-relative walk 4 m/s / sprint 7.5 m/s (stamina) / crouch (toggle) / jump, footsteps by
## surface. Wind: effective wind = Wind.get_wind(pos) · (1 − WorldIndex.get_protection_at(pos)):
## headwind slows, tailwind pushes, side drift; above GameConst.STAGGER_WIND_SPEED the player staggers;
## above GameConst.KNOCKDOWN_WIND_SPEED (×1.15 crouched), a heavy debris hit, a car hit or a hard fall
## the player is KNOCKED DOWN: a PlayerTumbleBody (rigid capsule) inherits the velocity and is pushed by
## Aero.apply_wind incl. the tornado updraft; impacts above 8 m/s Δv hurt ∝ Δv²; being lifted into the
## core is almost certainly lethal. Recovery after ~1.5 s nearly at rest in weaker wind.
## Vehicles: Vehicle.interact() calls enter_vehicle()/exit_vehicle(); the body sits at the seat transform
## and PlayerInput drives Vehicle.set_controls().
## Public API: health, max_health, current_vehicle, is_in_vehicle(), is_knocked_down(), is_dead(),
## get_protection(), apply_debris_hit(), take_damage(), teleport_to(), enter_vehicle(), exit_vehicle().

const HUMANOID_RIG_SCENE := "res://ai/humanoid/humanoid_rig.tscn"
## Visual layer of the player's own body; the first-person camera culls it.
const AVATAR_LAYER := 1 << 19

const WALK_SPEED := 4.0
const SPRINT_SPEED := 7.5
const CROUCH_SPEED := 2.0
const JUMP_VELOCITY := 4.6
const GROUND_ACCEL := 16.0
const GROUND_DECEL := 22.0
const AIR_ACCEL := 2.0
const STAND_HEIGHT := 1.75
const CROUCH_HEIGHT := 1.15
const RADIUS := 0.3
const EYE_HEIGHT := 1.62
const CROUCH_EYE_HEIGHT := 1.05
const STAMINA_MAX := 100.0
const STAMINA_DRAIN := 17.0
const STAMINA_REGEN := 12.0
const STAMINA_REGEN_DELAY := 0.9
const STAMINA_MIN_TO_SPRINT := 20.0
const INTERACT_RADIUS := 2.5
const INTERACT_SCAN_INTERVAL := 0.15
const BODY_AREA := 0.7
const BODY_CD := 1.0
const BODY_LIFT_CL := 0.15
const TUMBLE_MAX_ACCEL := 90.0
const TUMBLE_CENTER := 0.9
const CROUCH_WIND_BONUS := 1.15
const KNOCKDOWN_DELAY := 0.25
const RECOVER_TIME := 1.5
const RECOVER_WIND_FACTOR := 0.85
const IMPACT_SAFE_DV := 8.0
const FALL_SAFE_DV := 9.0
const FALL_KNOCKDOWN_DV := 13.0
const IMPACT_DAMAGE_K := 0.3
const DEBRIS_DAMAGE_K := 0.045
const DEBRIS_KNOCKDOWN_IMPULSE := 450.0
const VEHICLE_HIT_SPEED := 5.0
const VEHICLE_HIT_DAMAGE_K := 0.18
const BAIL_OUT_SPEED := 7.0
const CORE_LIFT_HEIGHT := 5.0
const REGEN_RATE := 1.5
const REGEN_DELAY := 4.0
const REGEN_MIN_PROTECTION := 0.45
const VEHICLE_WIND_SHIELD := 0.9
const VEHICLE_PROTECTION := 0.35
const KILL_Y := -60.0

@export var avatar_seed: int = 4207

var health: float = GameConst.PLAYER_MAX_HEALTH
var max_health: float = GameConst.PLAYER_MAX_HEALTH
var stamina: float = STAMINA_MAX
## The vehicle the player is driving, or null.
var current_vehicle: Vehicle = null
## Wind acting on the player after shelter protection (m/s).
var effective_wind: Vector3 = Vector3.ZERO
## Unsheltered wind speed at the player (m/s).
var raw_wind_speed: float = 0.0
## 0..1 how much the wind is throwing the player around (drives camera sway).
var stagger: float = 0.0
var crouching: bool = false
var sprinting: bool = false
var first_person: bool = false

var _protection := 0.0
var _world_protection := 0.0
var _dead := false
var _knocked := false
var _tumble: PlayerTumbleBody = null
var _tumble_prev_vel := Vector3.ZERO
var _tumble_expected_dv := Vector3.ZERO
var _rest_time := 0.0
var _over_time := 0.0
var _has_pending_knock := false
var _pending_knock := Vector3.ZERO
var _pending_knock_cause: StringName = &""
var _pending_impulse := Vector3.ZERO
var _collision: CollisionShape3D
var _capsule: CapsuleShape3D
var _visual_root: Node3D
var _avatar: Node3D
var _avatar_pose: StringName = &""
var _visual_yaw := 0.0
var _eye_height := EYE_HEIGHT
var _gravity := 9.8
var _since_damage := 100.0
var _hurt_sound_cd := 0.0
var _dot_accum := 0.0
var _regen_accum := 0.0
var _last_prot_emitted := -1.0
var _last_basement_emitted := false
var _stat_timer := 0.0
var _last_stat_pos := Vector3.ZERO
var _interact_timer := 0.0
var _interact_target: Node3D = null
var _interact_text := ""
var _step_accum := 0.0
var _sprint_locked := false
var _stamina_delay := 0.0
var _horn_timer := 0.0
var _time := 0.0
var _noise := FastNoiseLite.new()
var _floor_collider: Object = null
var _vehicle_query := PhysicsShapeQueryParameters3D.new()
var _stand_query := PhysicsShapeQueryParameters3D.new()
var _spawned := false


func _ready() -> void:
	add_to_group(GameConst.GROUP_PLAYER)
	collision_layer = GameConst.LAYER_PLAYER
	collision_mask = GameConst.MASK_CHARACTER
	floor_snap_length = 0.3
	floor_max_angle = deg_to_rad(50.0)
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	_capsule = CapsuleShape3D.new()
	_capsule.radius = RADIUS
	_capsule.height = STAND_HEIGHT
	_collision = CollisionShape3D.new()
	_collision.shape = _capsule
	_collision.position = Vector3(0.0, STAND_HEIGHT * 0.5, 0.0)
	add_child(_collision)
	var sphere := SphereShape3D.new()
	sphere.radius = 3.5
	_vehicle_query.shape = sphere
	_vehicle_query.collision_mask = GameConst.LAYER_VEHICLE
	var stand := CapsuleShape3D.new()
	stand.radius = RADIUS - 0.02
	stand.height = STAND_HEIGHT - 0.1
	_stand_query.shape = stand
	_stand_query.collision_mask = GameConst.MASK_STATIC | GameConst.LAYER_PROP | GameConst.LAYER_VEHICLE
	_stand_query.exclude = [get_rid()]
	_noise.seed = 913
	_noise.frequency = 0.6
	_build_visual()
	Events.camera_mode_changed.connect(_on_camera_mode_changed)
	_announce_spawn.call_deferred()


func _exit_tree() -> void:
	if _interact_text != "":
		Events.interaction_available.emit("")


# =====================================================================================
# Public API
# =====================================================================================
func is_in_vehicle() -> bool:
	return current_vehicle != null


func is_knocked_down() -> bool:
	return _knocked


func is_dead() -> bool:
	return _dead


## 0 = exposed … 1 = safe (shelter zones; a car counts as weak cover).
func get_protection() -> float:
	return _protection


func is_in_basement() -> bool:
	return global_position.y < GameConst.BASEMENT_FLOOR_Y + 2.5 and _world_protection > 0.0


## Velocity of whatever currently carries the player (vehicle, tumble body or the character).
func get_motion_velocity() -> Vector3:
	if current_vehicle != null:
		return current_vehicle.linear_velocity
	if _tumble != null:
		return _tumble.linear_velocity
	return velocity


func get_ground_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func get_eye_height() -> float:
	return _eye_height


## Interpolated point the third-person camera orbits around (render-frame smooth).
func get_camera_focus_position() -> Vector3:
	if _tumble != null:
		return _tumble.get_global_transform_interpolated().origin + Vector3.UP * 0.3
	return get_global_transform_interpolated().origin + Vector3.UP * (_eye_height - 0.1)


## Interpolated first-person eye point.
func get_eye_position() -> Vector3:
	return get_global_transform_interpolated().origin + Vector3.UP * _eye_height


func get_facing_yaw() -> float:
	return _visual_yaw


func get_tumble_body() -> RigidBody3D:
	return _tumble


## Damage from any source. Emits player_damaged / player_health_changed, kills at 0.
func take_damage(amount: float, source: StringName = &"generic") -> void:
	if _dead or amount <= 0.0:
		return
	health = maxf(health - amount, 0.0)
	_since_damage = 0.0
	Events.player_damaged.emit(amount, source)
	Events.player_health_changed.emit(health, max_health)
	if amount >= 3.0:
		Events.camera_shake.emit(clampf(amount / 40.0, 0.15, 1.0), 0.35)
		if _hurt_sound_cd <= 0.0:
			_hurt_sound_cd = 0.45
			_play_sound(&"player_hurt", get_motion_origin(), -2.0)
	if health <= 0.0:
		_die(source)


## Debris contact (called by Pools on the character or, while tumbling, through the tumble body).
func apply_debris_hit(impulse: float, position: Vector3, debris_velocity: Vector3) -> void:
	if _dead or current_vehicle != null:
		return
	take_damage(impulse * DEBRIS_DAMAGE_K * (1.0 - _world_protection * 0.5), &"debris")
	var dir := debris_velocity.normalized() if debris_velocity.length_squared() > 0.01 else (get_motion_origin() - position).normalized()
	if _knocked:
		_pending_impulse += dir * minf(impulse * 0.6, 1200.0)
	elif impulse > DEBRIS_KNOCKDOWN_IMPULSE:
		_queue_knockdown(dir * clampf(impulse / PlayerTumbleBody.BODY_MASS, 2.0, 14.0), &"debris")
	else:
		velocity += dir * clampf(impulse / PlayerTumbleBody.BODY_MASS, 0.0, 3.0)


## Basement hatches etc.: moves the player (and stands it up if it was tumbling).
func teleport_to(xform: Transform3D) -> void:
	if current_vehicle != null or _dead:
		return
	if _knocked:
		_end_tumble()
	var f := -xform.basis.z
	f.y = 0.0
	if f.length_squared() > 0.0001:
		_visual_yaw = atan2(-f.x, -f.z)
	global_transform = Transform3D(Basis(Vector3.UP, _visual_yaw), xform.origin)
	velocity = Vector3.ZERO
	reset_physics_interpolation()
	_last_stat_pos = global_position
	_interact_timer = 0.0


## Called by Vehicle.interact(); returns false when the vehicle refuses.
func enter_vehicle(vehicle: Vehicle) -> bool:
	if vehicle == null or current_vehicle != null or _knocked or _dead:
		return false
	if not vehicle.enter(self):
		return false
	current_vehicle = vehicle
	_set_crouch(false)
	sprinting = false
	velocity = Vector3.ZERO
	_collision.set_deferred(&"disabled", true)
	global_position = vehicle.get_seat_transform().origin
	reset_physics_interpolation()
	PlayerInput.context = PlayerInput.Context.IN_VEHICLE
	_set_avatar_pose(&"drive")
	_refresh_interaction()
	Events.player_entered_vehicle.emit(vehicle)
	return true


## Called by Vehicle.interact() when the driver presses «Выйти».
func exit_vehicle() -> void:
	var vehicle := current_vehicle
	if vehicle == null:
		return
	var car_velocity := vehicle.linear_velocity if is_instance_valid(vehicle) else Vector3.ZERO
	var spot := vehicle.exit() if is_instance_valid(vehicle) else global_position
	current_vehicle = null
	global_position = spot
	reset_physics_interpolation()
	_collision.set_deferred(&"disabled", false)
	velocity = Vector3.ZERO
	_last_stat_pos = spot
	if is_instance_valid(vehicle):
		var f := vehicle.global_basis.z
		f.y = 0.0
		if f.length_squared() > 0.0001:
			_visual_yaw = atan2(-f.x, -f.z)
	PlayerInput.context = PlayerInput.Context.ON_FOOT if not _dead else PlayerInput.Context.DEAD
	_set_avatar_pose(&"idle")
	Events.player_exited_vehicle.emit(vehicle)
	if car_velocity.length() > BAIL_OUT_SPEED and not _dead:
		_queue_knockdown(car_velocity, &"vehicle_exit")
	_refresh_interaction()


# =====================================================================================
# Setup
# =====================================================================================
func _build_visual() -> void:
	_visual_root = Node3D.new()
	_visual_root.name = "Visual"
	_visual_root.top_level = true
	_visual_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_visual_root)
	_avatar = _instantiate_rig()
	_visual_root.add_child(_avatar)
	_avatar.call(&"setup", avatar_seed)
	_set_avatar_pose(&"idle")
	_apply_avatar_layers.call_deferred()


func _instantiate_rig() -> Node3D:
	if ResourceLoader.exists(HUMANOID_RIG_SCENE):
		var ps := load(HUMANOID_RIG_SCENE) as PackedScene
		if ps != null:
			var inst := ps.instantiate()
			if inst is Node3D and inst.has_method(&"setup") and inst.has_method(&"set_pose") and inst.has_method(&"set_locomotion"):
				return inst as Node3D
			if inst != null:
				inst.free()
	return PlayerAvatar.new()


func _apply_avatar_layers() -> void:
	_set_layers(_avatar)


func _set_layers(n: Node) -> void:
	if n is VisualInstance3D:
		(n as VisualInstance3D).layers = AVATAR_LAYER
	for c in n.get_children():
		_set_layers(c)


func _announce_spawn() -> void:
	_spawned = true
	_visual_yaw = global_rotation.y
	_last_stat_pos = global_position
	reset_physics_interpolation()
	PlayerInput.context = PlayerInput.Context.ON_FOOT
	Events.player_spawned.emit(self)
	Events.player_health_changed.emit(health, max_health)


func _on_camera_mode_changed(fp: bool) -> void:
	first_person = fp


# =====================================================================================
# Simulation
# =====================================================================================
func _physics_process(delta: float) -> void:
	if not _spawned:
		return
	_time += delta
	_since_damage += delta
	_hurt_sound_cd -= delta
	_sample_environment()
	if _has_pending_knock:
		_has_pending_knock = false
		_knock_down(_pending_knock, _pending_knock_cause)
	if current_vehicle != null:
		_physics_vehicle(delta)
	elif _tumble != null:
		_physics_tumble(delta)
	elif not _dead:
		_physics_on_foot(delta)
	if not _dead:
		_update_core_hazard(delta)
		_update_regen(delta)
		_update_stats(delta)
		_update_interaction(delta)


func _sample_environment() -> void:
	var probe := get_motion_origin()
	var raw := Wind.get_wind(probe)
	raw_wind_speed = raw.length()
	_world_protection = WorldIndex.get_protection_at(probe)
	if current_vehicle != null:
		_protection = maxf(_world_protection, VEHICLE_PROTECTION)
		effective_wind = raw * (1.0 - maxf(_world_protection, VEHICLE_WIND_SHIELD))
	else:
		_protection = _world_protection
		effective_wind = raw * (1.0 - _world_protection)
	var basement := is_in_basement()
	if absf(_protection - _last_prot_emitted) >= 0.05 or (_protection <= 0.001) != (_last_prot_emitted <= 0.001) \
			or basement != _last_basement_emitted:
		_last_prot_emitted = _protection
		_last_basement_emitted = basement
		Events.player_shelter_changed.emit(_protection)


## World point at the middle of the player's body, wherever it is.
func get_motion_origin() -> Vector3:
	if current_vehicle != null:
		return current_vehicle.get_seat_transform().origin + Vector3.UP * 0.4
	if _tumble != null:
		return _tumble.global_position
	return global_position + Vector3.UP * TUMBLE_CENTER


func _physics_on_foot(delta: float) -> void:
	var input_on := PlayerInput.context == PlayerInput.Context.ON_FOOT
	var mv := PlayerInput.get_move_vector() if input_on else Vector2.ZERO
	if input_on and Input.is_action_just_pressed(&"crouch"):
		_set_crouch(not crouching)
	var vb := _get_view_basis()
	var wish := vb.x * mv.x - vb.z * mv.y
	var wish_len := minf(wish.length(), 1.0)
	var wish_dir := wish / wish.length() if wish.length() > 0.01 else Vector3.ZERO
	# ---- sprint & stamina
	var want_sprint := input_on and Input.is_action_pressed(&"sprint") and wish_len > 0.3
	if want_sprint and crouching:
		_set_crouch(false)
	sprinting = want_sprint and not crouching and not _sprint_locked and stamina > 0.0
	if sprinting:
		stamina = maxf(stamina - STAMINA_DRAIN * delta, 0.0)
		_stamina_delay = STAMINA_REGEN_DELAY
		if stamina <= 0.0:
			_sprint_locked = true
	else:
		_stamina_delay -= delta
		if _stamina_delay <= 0.0:
			stamina = minf(stamina + STAMINA_REGEN * delta, STAMINA_MAX)
		if _sprint_locked and stamina >= STAMINA_MIN_TO_SPRINT:
			_sprint_locked = false
	var speed := (SPRINT_SPEED if sprinting else (CROUCH_SPEED if crouching else WALK_SPEED)) * wish_len
	# ---- wind: headwind slows, tailwind pushes, side drift, stagger
	var threshold := GameConst.KNOCKDOWN_WIND_SPEED * (CROUCH_WIND_BONUS if crouching else 1.0)
	var ew := effective_wind.length()
	var stagger_target := clampf((ew - GameConst.STAGGER_WIND_SPEED) / (threshold - GameConst.STAGGER_WIND_SPEED), 0.0, 1.0)
	stagger = move_toward(stagger, stagger_target, delta * 2.5)
	var wh := Vector3(effective_wind.x, 0.0, effective_wind.z)
	var ws := wh.length()
	var push := Vector3.ZERO
	var sway := Vector3.ZERO
	if ws > 0.01:
		var wdir := wh / ws
		if wish_dir != Vector3.ZERO:
			var along := wish_dir.dot(wh)
			if along < 0.0:
				speed *= 1.0 - clampf(-along / (GameConst.KNOCKDOWN_WIND_SPEED * 1.25), 0.0, 0.75)
			else:
				speed *= 1.0 + clampf(along / (GameConst.KNOCKDOWN_WIND_SPEED * 2.5), 0.0, 0.3)
		push = wdir * pow(maxf(ws - 8.0, 0.0), 2.0) * 0.0045 * (0.5 if crouching else 1.0)
		sway = Vector3(-wdir.z, 0.0, wdir.x) * _noise.get_noise_1d(_time * 1.3) * stagger * 1.4
	speed *= 1.0 - 0.3 * stagger
	var target := wish_dir * speed + push + sway
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var accel := AIR_ACCEL
	if is_on_floor():
		accel = GROUND_ACCEL if target.length() > hv.length() else GROUND_DECEL
	hv = hv.move_toward(target, accel * delta)
	velocity.x = hv.x
	velocity.z = hv.z
	if not is_on_floor():
		velocity.y -= _gravity * delta
	if input_on and is_on_floor() and Input.is_action_just_pressed(&"jump"):
		if crouching:
			_set_crouch(false)
		else:
			velocity.y = JUMP_VELOCITY * (1.0 - 0.4 * stagger)
	var vy_before := velocity.y
	var was_on_floor := is_on_floor()
	var pos_before := global_position
	move_and_slide()
	_after_slide(delta)
	if not was_on_floor and is_on_floor():
		_on_landed(-vy_before)
	# ---- facing
	if first_person:
		_visual_yaw = _camera_yaw(_visual_yaw)
	elif wish_dir != Vector3.ZERO:
		_visual_yaw = lerp_angle(_visual_yaw, atan2(-wish_dir.x, -wish_dir.z), 1.0 - exp(-10.0 * delta))
	_eye_height = move_toward(_eye_height, CROUCH_EYE_HEIGHT if crouching else EYE_HEIGHT, delta * 3.0)
	# ---- footsteps
	if is_on_floor():
		var moved := Vector2(global_position.x - pos_before.x, global_position.z - pos_before.z).length()
		_step_accum += moved
		var stride := 1.05 if sprinting else (0.6 if crouching else 0.78)
		if _step_accum >= stride:
			_step_accum = 0.0
			_play_sound(_footstep_sound(), global_position, -14.0 if crouching else (-4.0 if sprinting else -8.0))
	# ---- knockdown by wind, vehicles, falling out of the world
	if ew > threshold:
		_over_time += delta
	else:
		_over_time = maxf(_over_time - delta * 2.0, 0.0)
	if _over_time > KNOCKDOWN_DELAY or ew > threshold * 1.3:
		_knock_down(wh * 0.12 + Vector3.UP * 0.5, &"wind")
		return
	_check_vehicle_hits(delta)
	if global_position.y < KILL_Y:
		_die(&"fall")


func _after_slide(delta: float) -> void:
	_floor_collider = null
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		var n := c.get_normal()
		var col := c.get_collider()
		if n.y > 0.7:
			_floor_collider = col
		elif col is RigidBody3D and not (col is Vehicle):
			var rb := col as RigidBody3D
			if not rb.freeze and rb.mass < 300.0:
				rb.apply_central_impulse(-n * clampf(velocity.length(), 0.0, 6.0) * 6.0 * delta)


func _on_landed(impact_speed: float) -> void:
	if impact_speed > 2.5:
		_play_sound(_footstep_sound(), global_position, -2.0)
	if impact_speed > FALL_SAFE_DV:
		take_damage((impact_speed * impact_speed - FALL_SAFE_DV * FALL_SAFE_DV) * IMPACT_DAMAGE_K, &"fall")
		if impact_speed > FALL_KNOCKDOWN_DV and not _dead:
			_knock_down(Vector3(velocity.x, 0.0, velocity.z), &"fall")


func _check_vehicle_hits(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var chest := global_position + Vector3.UP * TUMBLE_CENTER
	_vehicle_query.transform = Transform3D(Basis(), chest)
	for hit in space.intersect_shape(_vehicle_query, 6):
		var body := hit.get("collider") as RigidBody3D
		if body == null:
			continue
		var closest := body.global_position
		if body.has_method(&"get_interaction_position"):
			closest = body.call(&"get_interaction_position", self)
		var to_me := chest - closest
		to_me.y = 0.0
		var dist := to_me.length() - RADIUS
		if to_me.length_squared() < 0.0001:
			continue
		var n := to_me.normalized()
		var point_velocity := body.linear_velocity + body.angular_velocity.cross(closest - body.global_position)
		var approach := point_velocity.dot(n)
		if approach > VEHICLE_HIT_SPEED and dist < approach * delta * 2.5 + 0.15:
			var closing := maxf((point_velocity - velocity).dot(n), approach)
			take_damage(closing * closing * VEHICLE_HIT_DAMAGE_K, &"vehicle")
			if not _dead:
				_knock_down(point_velocity * 1.05 + Vector3.UP * (1.5 + closing * 0.1), &"vehicle")
			return


func _physics_vehicle(delta: float) -> void:
	var v := current_vehicle
	if not is_instance_valid(v):
		current_vehicle = null
		_collision.set_deferred(&"disabled", false)
		PlayerInput.context = PlayerInput.Context.ON_FOOT if not _dead else PlayerInput.Context.DEAD
		_set_avatar_pose(&"idle")
		Events.player_exited_vehicle.emit(null)
		return
	global_position = v.get_seat_transform().origin
	velocity = v.linear_velocity
	if _dead:
		v.set_controls(0.0, 0.0, 1.0, true)
		return
	if PlayerInput.context == PlayerInput.Context.IN_VEHICLE:
		v.set_controls(PlayerInput.get_throttle(), PlayerInput.get_steer(), 0.0, Input.is_action_pressed(&"handbrake"))
		_horn_timer -= delta
		if Input.is_action_pressed(&"horn") and _horn_timer <= 0.0:
			_horn_timer = 0.4
			v.honk(0.5)


func _physics_tumble(delta: float) -> void:
	var tb := _tumble
	if _pending_impulse != Vector3.ZERO:
		tb.apply_central_impulse(_pending_impulse)
		_tumble_prev_vel += _pending_impulse / tb.mass
		_pending_impulse = Vector3.ZERO
	var v := tb.linear_velocity
	var dv := (v - _tumble_prev_vel - _tumble_expected_dv).length()
	if dv > IMPACT_SAFE_DV and not _dead:
		take_damage((dv * dv - IMPACT_SAFE_DV * IMPACT_SAFE_DV) * IMPACT_DAMAGE_K, &"impact")
		_play_sound(&"body_impact", tb.global_position, linear_to_db(clampf(dv / 25.0, 0.3, 1.0)))
	_tumble_prev_vel = v
	# wind (incl. tornado updraft) on the tumbling body; mirror Aero.apply_wind for the impact baseline
	var w := effective_wind
	Aero.apply_wind(tb, w, BODY_AREA, BODY_CD, BODY_LIFT_CL, TUMBLE_MAX_ACCEL)
	var f := Aero.drag_force(w, v, BODY_AREA, BODY_CD) + Aero.plate_lift(w, v, BODY_AREA, BODY_LIFT_CL)
	var max_f := TUMBLE_MAX_ACCEL * tb.mass
	if f.length() > max_f:
		f = f.normalized() * max_f
	if f.length() <= 1.0:
		f = Vector3.ZERO
	_tumble_expected_dv = (f / tb.mass + Vector3.DOWN * _gravity) * delta
	# the character body shadows the tumble body (queries, streaming, stats)
	global_position = tb.global_position - Vector3.UP * TUMBLE_CENTER
	if tb.global_position.y < KILL_Y:
		_die(&"fall")
		return
	if _dead:
		return
	# a body on the ground does not roll like a cylinder: strong damping while grounded, little in the air
	var grounded := _tumble_on_ground()
	var calm := effective_wind.length() < GameConst.KNOCKDOWN_WIND_SPEED * RECOVER_WIND_FACTOR
	tb.angular_damp = 4.0 if grounded else 0.6
	tb.linear_damp = (1.6 if calm else 0.3) if grounded else 0.05
	var resting := grounded and v.length() < 0.9 and tb.angular_velocity.length() < 2.0
	if calm and resting:
		_rest_time += delta
	else:
		_rest_time = 0.0
	if _rest_time >= RECOVER_TIME:
		_end_tumble()


func _tumble_on_ground() -> bool:
	var p := _tumble.global_position
	var q := PhysicsRayQueryParameters3D.create(p, p + Vector3.DOWN * 1.2, GameConst.MASK_STATIC | GameConst.LAYER_PROP | GameConst.LAYER_VEHICLE, [_tumble.get_rid()])
	return not get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _queue_knockdown(extra_velocity: Vector3, cause: StringName) -> void:
	_has_pending_knock = true
	_pending_knock = extra_velocity
	_pending_knock_cause = cause


func _knock_down(extra_velocity: Vector3, cause: StringName) -> void:
	if _knocked or current_vehicle != null:
		return
	_knocked = true
	_over_time = 0.0
	_rest_time = 0.0
	sprinting = false
	_set_crouch(false)
	_collision.set_deferred(&"disabled", true)
	_tumble = PlayerTumbleBody.new()
	_tumble.player = self
	_tumble.top_level = true
	add_child(_tumble)
	_tumble.global_transform = Transform3D(Basis(Vector3.UP, _visual_yaw), global_position + Vector3.UP * TUMBLE_CENTER)
	var start_velocity := velocity + extra_velocity + Vector3.UP * 1.0
	_tumble.linear_velocity = start_velocity
	var hdir := Vector3(extra_velocity.x + effective_wind.x, 0.0, extra_velocity.z + effective_wind.z)
	if hdir.length_squared() < 0.01:
		hdir = -Basis(Vector3.UP, _visual_yaw).z
	_tumble.angular_velocity = Vector3.UP.cross(hdir.normalized()) * 3.0 + Vector3.UP * randf_range(-1.0, 1.0)
	_tumble.reset_physics_interpolation()
	_tumble_prev_vel = start_velocity
	_tumble_expected_dv = Vector3.ZERO
	_set_avatar_pose(&"limp" if _dead else &"fall")
	if not _dead:
		PlayerInput.context = PlayerInput.Context.KNOCKED_DOWN
		Events.player_knocked_down.emit()
		Events.camera_shake.emit(0.5, 0.4)
		_play_sound(&"body_impact", global_position, -3.0)
	_refresh_interaction()
	if cause == &"wind":
		_since_damage = 0.0


func _end_tumble() -> void:
	if _tumble == null:
		return
	var p := _tumble.global_position
	var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.5, p + Vector3.DOWN * 2.5, GameConst.MASK_STATIC | GameConst.LAYER_PROP | GameConst.LAYER_VEHICLE, [_tumble.get_rid(), get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var ground := (hit["position"] as Vector3) if not hit.is_empty() else p - Vector3.UP * 0.3
	var f := -_tumble.global_basis.y
	f.y = 0.0
	if f.length_squared() > 0.01:
		_visual_yaw = atan2(-f.x, -f.z)
	_tumble.queue_free()
	_tumble = null
	_knocked = false
	global_transform = Transform3D(Basis(Vector3.UP, _visual_yaw), ground + Vector3.UP * 0.05)
	velocity = Vector3.ZERO
	reset_physics_interpolation()
	_collision.set_deferred(&"disabled", false)
	_rest_time = 0.0
	_set_avatar_pose(&"idle")
	PlayerInput.context = PlayerInput.Context.ON_FOOT
	Events.player_recovered.emit()


func _die(cause: StringName) -> void:
	if _dead:
		return
	_dead = true
	health = 0.0
	sprinting = false
	if current_vehicle == null and _tumble == null:
		_knock_down(velocity * 0.5, cause)
	elif current_vehicle != null:
		current_vehicle.set_controls(0.0, 0.0, 1.0, true)
	_set_avatar_pose(&"limp" if current_vehicle == null else &"sit")
	PlayerInput.context = PlayerInput.Context.DEAD
	_interact_text = ""
	_interact_target = null
	Events.interaction_available.emit("")
	Events.player_health_changed.emit(0.0, max_health)
	Events.player_died.emit(cause)


func _update_core_hazard(delta: float) -> void:
	if current_vehicle == null and _tumble == null:
		return
	var p := get_motion_origin()
	var src := Wind.get_nearest_source(p)
	if src == null:
		return
	var core := float(src.call(&"get_core_radius")) if src.has_method(&"get_core_radius") else 0.0
	var dx := p.x - src.global_position.x
	var dz := p.z - src.global_position.z
	var height := p.y - WorldIndex.get_ground_height(p.x, p.z)
	if dx * dx + dz * dz < core * core * 1.3 and height > CORE_LIFT_HEIGHT:
		var intensity := float(src.call(&"get_intensity")) if src.has_method(&"get_intensity") else 1.0
		_dot_accum += (10.0 + height * 1.3) * maxf(intensity, 0.3) * delta
		if _dot_accum >= 2.0:
			var chunk := _dot_accum
			_dot_accum = 0.0
			take_damage(chunk, &"tornado")


func _update_regen(delta: float) -> void:
	if _knocked or health >= max_health or _since_damage < REGEN_DELAY or _world_protection < REGEN_MIN_PROTECTION:
		return
	var gain := minf(REGEN_RATE * delta, max_health - health)
	health += gain
	_regen_accum += gain
	if _regen_accum >= 1.0 or health >= max_health:
		_regen_accum = 0.0
		Events.player_health_changed.emit(health, max_health)


func _update_stats(delta: float) -> void:
	var p := current_vehicle.global_position if current_vehicle != null else get_motion_origin()
	var step := Vector2(p.x - _last_stat_pos.x, p.z - _last_stat_pos.z).length()
	if step < 60.0:
		GameState.stats["distance_travelled"] = float(GameState.stats.get("distance_travelled", 0.0)) + step
	_last_stat_pos = p
	_stat_timer -= delta
	if _stat_timer > 0.0:
		return
	_stat_timer = 0.25
	GameState.record_stat_max("max_wind_survived", raw_wind_speed)
	var src := Wind.get_nearest_source(p)
	if src != null:
		GameState.record_stat_min("closest_approach", Vector2(p.x - src.global_position.x, p.z - src.global_position.z).length())


# =====================================================================================
# Interaction
# =====================================================================================
func _update_interaction(delta: float) -> void:
	_interact_timer -= delta
	if _interact_timer <= 0.0:
		_interact_timer = INTERACT_SCAN_INTERVAL
		_refresh_interaction()
	if _interact_target == null or not Input.is_action_just_pressed(&"interact"):
		return
	var ctx := PlayerInput.context
	if ctx != PlayerInput.Context.ON_FOOT and ctx != PlayerInput.Context.IN_VEHICLE:
		return
	if is_instance_valid(_interact_target) and _interact_target.has_method(&"interact"):
		_interact_target.interact(self)
	_refresh_interaction()


func _refresh_interaction() -> void:
	var target: Node3D = null
	var text := ""
	if _dead or _knocked:
		target = null
	elif current_vehicle != null:
		if is_instance_valid(current_vehicle):
			target = current_vehicle
			text = current_vehicle.get_interaction_text(self)
	else:
		var chest := global_position + Vector3.UP * TUMBLE_CENTER
		var fwd := -Basis(Vector3.UP, _camera_yaw(_visual_yaw)).z
		var best_score := INF
		for n in get_tree().get_nodes_in_group(GameConst.GROUP_INTERACTABLE):
			var node := n as Node3D
			if node == null or node == self or not node.has_method(&"get_interaction_text"):
				continue
			if node.global_position.distance_squared_to(chest) > 225.0:
				continue
			var p := node.global_position
			if node.has_method(&"get_interaction_position"):
				p = node.call(&"get_interaction_position", self)
			var to := p - chest
			var d := to.length()
			if d > INTERACT_RADIUS:
				continue
			var facing := fwd.dot(Vector3(to.x, 0.0, to.z).normalized()) if d > 0.05 else 1.0
			var score := d - facing * 0.8
			if score >= best_score:
				continue
			var t: String = node.get_interaction_text(self)
			if t == "":
				continue
			best_score = score
			target = node
			text = t
	_interact_target = target
	if text != _interact_text:
		_interact_text = text
		Events.interaction_available.emit(text)


# =====================================================================================
# Helpers
# =====================================================================================
func _get_view_basis() -> Basis:
	return Basis(Vector3.UP, _camera_yaw(_visual_yaw))


func _camera_yaw(fallback: float) -> float:
	var cam := GameState.active_camera
	if not is_instance_valid(cam):
		return fallback
	var f := -cam.global_basis.z
	f.y = 0.0
	if f.length_squared() < 0.0001:
		return fallback
	return atan2(-f.x, -f.z)


func _set_crouch(on: bool) -> void:
	if on == crouching:
		return
	if not on:
		_stand_query.transform = Transform3D(Basis(), global_position + Vector3.UP * (STAND_HEIGHT * 0.5 + 0.04))
		if not get_world_3d().direct_space_state.intersect_shape(_stand_query, 1).is_empty():
			return
	crouching = on
	_capsule.height = CROUCH_HEIGHT if on else STAND_HEIGHT
	_collision.position = Vector3(0.0, _capsule.height * 0.5, 0.0)


func _footstep_sound() -> StringName:
	var p := global_position
	if p.y < GameConst.BASEMENT_FLOOR_Y + 2.5:
		return &"footstep_concrete"
	if _world_protection > 0.05:
		return &"footstep_wood"
	var body := _floor_collider as CollisionObject3D
	if body != null:
		if body.collision_layer & GameConst.LAYER_BUILDING:
			return &"footstep_wood"
		if body.collision_layer & (GameConst.LAYER_VEHICLE | GameConst.LAYER_PROP):
			return &"footstep_concrete"
	if CityLayout.is_on_road(p):
		return &"footstep_concrete"
	var sw := GameConst.SIDEWALK_WIDTH + 0.5
	if CityLayout.is_urban(CityLayout.world_to_chunk(p)) and (CityLayout.is_on_road(p + Vector3(sw, 0.0, 0.0)) or CityLayout.is_on_road(p - Vector3(sw, 0.0, 0.0)) \
			or CityLayout.is_on_road(p + Vector3(0.0, 0.0, sw)) or CityLayout.is_on_road(p - Vector3(0.0, 0.0, sw))):
		return &"footstep_concrete"
	return &"footstep_grass"


func _play_sound(id: StringName, at: Vector3, volume_db: float) -> void:
	if Audio.has_stream(id):
		Audio.play_3d(id, at, volume_db, randf_range(0.9, 1.1), 40.0)


## Pose names follow the HumanoidRig contract; Agent 7's rig is seated with its own seat_at()
## (its origin stays at the feet), the fallback PlayerAvatar puts its pelvis at the seat origin itself.
func _set_avatar_pose(pose: StringName) -> void:
	if _avatar == null:
		return
	var rig_pose := pose
	if pose == &"limp" and not (_avatar is PlayerAvatar):
		rig_pose = &"lying"
	if rig_pose == _avatar_pose:
		return
	var was_seated := _avatar_pose == &"drive" or _avatar_pose == &"sit"
	_avatar_pose = rig_pose
	var seated := rig_pose == &"drive" or rig_pose == &"sit"
	if seated and current_vehicle != null and _avatar.has_method(&"seat_at"):
		_visual_root.global_transform = current_vehicle.get_global_transform_interpolated() * current_vehicle.get_seat_local_transform()
		_avatar.call(&"seat_at", _visual_root.global_transform, -_visual_root.global_basis.z)
	elif was_seated and not seated:
		_avatar.transform = Transform3D.IDENTITY
	_avatar.call(&"set_pose", rig_pose)


func _process(_delta: float) -> void:
	if _visual_root == null or _avatar == null:
		return
	var steer := 0.0
	if current_vehicle != null and is_instance_valid(current_vehicle):
		_visual_root.global_transform = current_vehicle.get_global_transform_interpolated() * current_vehicle.get_seat_local_transform()
		if not _dead:
			steer = PlayerInput.get_steer()
			_set_avatar_pose(&"drive")
		_avatar.call(&"set_locomotion", 0.0, true)
	elif _tumble != null:
		_visual_root.global_transform = _tumble.get_global_transform_interpolated() * Transform3D(Basis(), Vector3.DOWN * TUMBLE_CENTER)
		_set_avatar_pose(&"limp" if _dead else &"fall")
		_avatar.call(&"set_locomotion", 0.0, false)
	else:
		_visual_root.global_transform = Transform3D(Basis(Vector3.UP, _visual_yaw), get_global_transform_interpolated().origin)
		var hs := get_ground_speed()
		if not _dead:
			if crouching:
				_set_avatar_pose(&"crouch")
			elif hs < 0.2:
				_set_avatar_pose(&"idle")
			else:
				_set_avatar_pose(&"run" if hs > 5.5 else &"walk")
		_avatar.call(&"set_locomotion", hs, is_on_floor())
	if _avatar.has_method(&"set_lean"):
		var lean := Vector2.ZERO
		if current_vehicle == null and _tumble == null:
			var wh := Vector3(effective_wind.x, 0.0, effective_wind.z)
			if wh.length_squared() > 1.0:
				var local := Basis(Vector3.UP, _visual_yaw).inverse() * wh.normalized()
				var amount := stagger * 0.45 + clampf(wh.length() / GameConst.KNOCKDOWN_WIND_SPEED, 0.0, 1.0) * 0.15
				lean = Vector2(-local.x, local.z) * amount
		_avatar.call(&"set_lean", lean)
	if _avatar.has_method(&"set_steer"):
		_avatar.call(&"set_steer", steer)

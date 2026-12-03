class_name Vehicle
extends VehicleBody3D
## Drivable / parked car (Agent 6) built from `Assets.build_vehicle(vehicle_type, paint_color)`.
## Groups `vehicle` + `interactable`, layer LAYER_VEHICLE, mask MASK_VEHICLE.
##
## AXES (verified empirically in tools/tests/agent6_test): FRONT = +Z — a positive engine force moves
## the body toward its +Z. Godot's positive `steering` turns toward +X = the car's LEFT, so the
## steer input (+1 = right) is negated internally.
##
## Same API for the Player and AI drivers (Agent 7):
##   enter(driver) -> bool, exit() -> Vector3 (free spot by the left door, other side if blocked),
##   has_driver(), driver, is_drivable(),
##   set_controls(throttle −1..1 (negative = brake, then reverse), steer −1..1 (+ = right),
##                brake 0..1, handbrake: bool),
##   set_lights(on), honk(duration), apply_debris_hit(impulse, position, velocity),
##   wreck(), is_wrecked(), get_speed_kmh(),
##   get_seat_transform() -> Transform3D: world pose of the driver — origin = top of the seat cushion
##     under the hips, −Z = the vehicle's front (humanoid convention). Drivers place their own body there.
##   get_interaction_text(actor) / interact(actor) (group `interactable`).
## A driver may implement `take_damage(amount, source)`: crashes and debris through broken glass hurt it.
##
## Wind: anisotropic drag (frontal / side / plan areas from the dimensions, via Aero.drag_force) plus
## crosswind lift (Aero.plate_lift) applied at the centre of pressure → on dry roads a sedan starts to
## slide at ~50 m/s of crosswind (hundreds of metres from an EF5 funnel), rolls and flies near the core.
## Parked cars start asleep and wake on player proximity (< 40 m), wind > 20 m/s or impact.

enum Drive { FWD, RWD, AWD }

## Per-type tuning. torque: peak engine torque (N·m); steer: max wheel angle at walking pace (rad);
## stiffness: suspension (accel per metre of compression — the engine multiplies by mass, so every
## type sags ≈ g / (4·stiffness)); grip: tyre friction coefficient (dry).
const SPECS := {
	&"sedan": {"torque": 260.0, "drive": Drive.FWD, "top_kmh": 190.0, "stiffness": 48.0, "grip": 1.85, "redline": 6500.0, "idle": 850.0, "final": 3.6, "steer": 0.6},
	&"hatchback": {"torque": 190.0, "drive": Drive.FWD, "top_kmh": 175.0, "stiffness": 50.0, "grip": 1.85, "redline": 6800.0, "idle": 900.0, "final": 3.9, "steer": 0.62},
	&"suv": {"torque": 400.0, "drive": Drive.AWD, "top_kmh": 180.0, "stiffness": 40.0, "grip": 1.75, "redline": 6000.0, "idle": 800.0, "final": 3.7, "steer": 0.56},
	&"pickup": {"torque": 480.0, "drive": Drive.RWD, "top_kmh": 170.0, "stiffness": 36.0, "grip": 1.7, "redline": 5500.0, "idle": 750.0, "final": 3.73, "steer": 0.55},
	&"van": {"torque": 380.0, "drive": Drive.RWD, "top_kmh": 150.0, "stiffness": 38.0, "grip": 1.65, "redline": 5500.0, "idle": 750.0, "final": 4.1, "steer": 0.55},
	&"bus": {"torque": 1000.0, "drive": Drive.RWD, "top_kmh": 95.0, "stiffness": 32.0, "grip": 1.5, "redline": 2600.0, "idle": 600.0, "final": 4.6, "steer": 0.5},
	&"police": {"torque": 420.0, "drive": Drive.RWD, "top_kmh": 220.0, "stiffness": 55.0, "grip": 2.0, "redline": 6800.0, "idle": 900.0, "final": 3.5, "steer": 0.6},
}
const GEARS: Array[float] = [3.4, 2.15, 1.5, 1.12, 0.88]
const REVERSE_RATIO := 3.3
const DRIVETRAIN_EFFICIENCY := 0.85
const WHEEL_REST := 0.24
const WHEEL_TRAVEL := 0.2
const STEER_MIN_ANGLE := 0.12
const STEER_FADE_KMH := 120.0
const STEER_RATE := 2.4
const REVERSE_MAX_KMH := 28.0
const ENTER_MAX_SPEED := 6.0
const BRAKE_DECEL := 9.5
const HANDBRAKE_GRIP := 0.42
const WET_GRIP_LOSS := 0.22
const WRECK_GRIP := 0.55
const ROLLING_RESISTANCE := 0.013
const CD_FRONT := 0.36
const CD_SIDE := 1.1
const CD_VERTICAL := 1.0
const CL_BASE := 0.1
const CL_CROSS := 0.45
const AERO_MAX_ACCEL := 60.0
const AERO_IDLE_WIND := 18.0
const WAKE_DISTANCE := 40.0
const WAKE_WIND := 20.0
const SLEEP_DELAY := 2.0
const CRASH_DV := 3.5
const DRIVER_CRASH_DV := 9.0
const ALARM_DURATION := 20.0
const DETAIL_DISTANCE := 70.0
const ENGINE_AUDIO_DISTANCE := 75.0
const WEATHER_GROUP := &"weather_system"
const PARTS_CACHE_MAX := 64
const MAX_DENTS := 14

@export var vehicle_type: StringName = &"sedan"
@export var paint_color: Color = Color(0.6, 0.1, 0.1)
@export var parked: bool = false

## Whoever is driving (Player, AI driver node) or null.
var driver: Node3D = null
var health: float = 100.0
var max_health: float = 100.0
## Outer size (x width, y height, z length) from Assets.
var dimensions: Vector3 = Vector3(1.8, 1.45, 4.6)
## First-person eye point in local space (Assets `driver_head`).
var driver_head_local: Vector3 = Vector3.ZERO
## Driver pose in local space (see get_seat_transform()).
var seat_local: Transform3D = Transform3D.IDENTITY
var exit_left_local: Vector3 = Vector3.ZERO
## Engine state, readable by the HUD.
var rpm: float = 0.0
var gear: int = 1

static var _parts_cache := {}
static var _rain_cached := 0.0
static var _rain_cached_ms := -100000
static var _physics_material: PhysicsMaterial = null

var _parts: Dictionary = {}
var _spec: Dictionary = {}
var _wheels: Array[VehicleWheel3D] = []
var _wheel_meshes: Array[MeshInstance3D] = []
var _wheel_front: Array[bool] = []
var _hardpoints := PackedVector3Array()
var _spin := PackedFloat32Array()
var _wheel_radius := 0.36
var _ride_height := 0.55
var _traction_count := 0
var _body_mi: MeshInstance3D = null
var _glass_mi: MeshInstance3D = null
var _interior_mi: MeshInstance3D = null
var _dressing: VehicleDressing = null
var _a_front := 2.2
var _a_side := 5.3
var _a_plan := 7.5
var _cop_height := 0.25
var _throttle := 0.0
var _steer_input := 0.0
var _brake_input := 0.0
var _handbrake := false
var _steer_angle := 0.0
var _braking := false
var _engine_on := false
var _wrecked := false
var _glass_broken := false
var _grip_scale := 1.0
var _rain := 0.0
var _prev_velocity := Vector3.ZERO
var _prev_position := Vector3.ZERO
var _expected_dv := Vector3.ZERO
var _shift_timer := 0.0
var _alarm_time := 0.0
var _horn_time := 0.0
var _dent_cooldown := 0.0
var _dents := 0
var _auto_timer := 0.0
var _wake_timer := 0.0
var _still_time := 0.0
var _was_near := false
var _near_camera := true
var _player_driven := false
var _lights_mode := -1
var _lights_on := false
var _pending_snap := false
var _sleep_ticks := 0
var _wake_requested := false
var _pending_impulse := Vector3.ZERO
var _pending_impulse_at := Vector3.ZERO
var _grounded_wheels := 0
var _last_wind_speed := 0.0
var _engine_player: AudioStreamPlayer3D = null
var _alarm_player: AudioStreamPlayer3D = null
var _horn_player: AudioStreamPlayer3D = null


func _ready() -> void:
	add_to_group(GameConst.GROUP_VEHICLE)
	add_to_group(GameConst.GROUP_INTERACTABLE)
	collision_layer = GameConst.LAYER_VEHICLE
	collision_mask = GameConst.MASK_VEHICLE
	_build()
	_pending_snap = parked
	_prev_position = global_position
	_auto_timer = randf() * 0.5
	_wake_timer = randf() * 0.35


# =====================================================================================
# Public API
# =====================================================================================
## throttle: −1..1 (negative brakes while rolling forward, then engages reverse); steer: −1..1, + = right;
## brake: 0..1 extra service brake; handbrake: locks the rear wheels and drops their grip.
func set_controls(throttle: float, steer: float, brake: float = 0.0, handbrake: bool = false) -> void:
	_throttle = clampf(throttle, -1.0, 1.0)
	_steer_input = clampf(steer, -1.0, 1.0)
	_brake_input = clampf(brake, 0.0, 1.0)
	_handbrake = handbrake


func has_driver() -> bool:
	return driver != null and is_instance_valid(driver)


func is_drivable() -> bool:
	return not _wrecked and global_basis.y.y > 0.5


func is_wrecked() -> bool:
	return _wrecked


func is_glass_broken() -> bool:
	return _glass_broken


func is_alarm_active() -> bool:
	return _alarm_time > 0.0


func get_speed_kmh() -> float:
	return linear_velocity.length() * 3.6


## Takes the wheel. Fails when occupied, wrecked, upside down or moving faster than 6 m/s.
func enter(new_driver: Node3D) -> bool:
	if new_driver == null or not _can_enter():
		return false
	driver = new_driver
	parked = false
	_stop_alarm()
	wake_up()
	_engine_on = true
	gear = 1
	set_controls(0.0, 0.0, 0.0, false)
	_player_driven = new_driver.is_in_group(GameConst.GROUP_PLAYER)
	if _player_driven:
		_dressing.ensure_cockpit()
	_play_3d(&"car_door", global_position, -4.0)
	_update_auto()
	return true


## Releases the wheel; returns the world position (on the ground) where the driver should stand.
func exit() -> Vector3:
	if driver == null:
		return global_position
	var spot := _find_exit_point()
	driver = null
	_player_driven = false
	_dressing.hide_cockpit()
	set_controls(0.0, 0.0, 0.0, false)
	_engine_on = false
	_free_player(_engine_player)
	_engine_player = null
	_play_3d(&"car_door", spot, -4.0)
	_update_auto()
	return spot


## World pose of the driver: origin on the seat cushion under the hips, −Z toward the vehicle front.
func get_seat_transform() -> Transform3D:
	return global_transform * seat_local


func get_seat_local_transform() -> Transform3D:
	return seat_local


func get_driver_head_position() -> Vector3:
	return global_transform * driver_head_local


## Lights: true/false overrides; the default (auto) turns them on while driven in a storm.
## Headlights currently lit (manual override or automatic: driver + storm).
func are_lights_on() -> bool:
	return _lights_on


## Wipers currently sweeping (driver aboard, not wrecked, rain > 0.05).
func are_wipers_on() -> bool:
	return has_driver() and not _wrecked and _rain > 0.05


func set_lights(on: bool) -> void:
	_lights_mode = 1 if on else 0
	_lights_on = _compute_lights()


func honk(duration: float) -> void:
	if _wrecked or duration <= 0.0:
		return
	if _horn_player == null and Audio.has_stream(&"car_horn"):
		_horn_player = Audio.play_attached(&"car_horn", self, true, 0.0)
	_horn_time = maxf(_horn_time, duration)
	Events.vehicle_horn.emit(global_position, duration)


## Debris contact (called by Pools): damage, dents, broken glass, alarm on parked cars.
func apply_debris_hit(impulse: float, position: Vector3, velocity: Vector3) -> void:
	_wake_requested = true
	_damage(impulse * 0.012)
	if impulse > 120.0:
		_dent(to_local(position), clampf(impulse / 2500.0, 0.03, 0.15))
	if impulse > 250.0 and randf() < clampf(impulse / 1500.0, 0.2, 1.0):
		_break_glass()
	if impulse > 60.0:
		_play_3d(&"metal_impact", position, linear_to_db(clampf(impulse / 1200.0, 0.2, 1.0)))
	if has_driver() and _glass_broken and impulse > 300.0 and driver.has_method(&"take_damage"):
		driver.take_damage(impulse * 0.004, &"debris")
	if parked and not has_driver():
		_trigger_alarm()
	if velocity.length_squared() > 1.0 and impulse > 2000.0:
		_pending_impulse += velocity.normalized() * impulse * 0.15
		_pending_impulse_at = position - global_position


## Totals the car: wreck mesh (Assets.build_vehicle_wreck when available) or charred paint,
## no glass, engine dead, flat tyres.
func wreck() -> void:
	if _wrecked:
		return
	_wrecked = true
	health = 0.0
	_engine_on = false
	_free_player(_engine_player)
	_engine_player = null
	_stop_alarm()
	_dressing.set_wrecked()
	_lights_on = false
	var built := false
	if Assets.has_method(&"build_vehicle_wreck"):
		var res: Variant = Assets.call(&"build_vehicle_wreck", vehicle_type, paint_color)
		if res is Dictionary:
			var d: Dictionary = res
			if d.get("body") is Mesh:
				_body_mi.mesh = d["body"]
				built = true
			if d.get("glass") is Mesh:
				_glass_mi.mesh = d["glass"]
			else:
				_glass_mi.visible = false
		elif res is Mesh:
			_body_mi.mesh = res
			_glass_mi.visible = false
			built = true
	if not built:
		_body_mi.material_override = _make_charred_material()
		_glass_mi.visible = false
	_glass_broken = true
	_grip_scale = WRECK_GRIP
	for w in _wheels:
		w.wheel_rest_length = WHEEL_REST * 0.55
	set_controls(0.0, 0.0, 0.0, false)
	_play_3d(&"car_crash", global_position, 0.0)
	Events.vehicle_wrecked.emit(self)


func wake_up() -> void:
	_sleep_ticks = 0
	if sleeping:
		sleeping = false
	_still_time = 0.0
	_prev_velocity = linear_velocity
	_prev_position = global_position
	_expected_dv = Vector3.ZERO


# ------------------------------------------------------------------ interactable
func get_interaction_text(actor: Node3D) -> String:
	if actor != null and actor == driver:
		return "Выйти"
	if _can_enter():
		return "Сесть в машину"
	return ""


func interact(actor: Node3D) -> void:
	if actor == null:
		return
	if actor == driver:
		if actor.has_method(&"exit_vehicle"):
			actor.exit_vehicle()
		else:
			exit()
	elif _can_enter():
		if actor.has_method(&"enter_vehicle"):
			actor.enter_vehicle(self)
		else:
			enter(actor)


## Closest point of the car's box to the actor's chest (used for the 2.5 m interaction radius).
func get_interaction_position(actor: Node3D) -> Vector3:
	var he := dimensions * 0.5
	var local := to_local(actor.global_position + Vector3.UP * 0.9).clamp(-he, he)
	return to_global(local)


## Rain 0..1 from the WeatherSystem (group `weather_system`, its `rain_amount` — the value it
## publishes as the `rain_intensity` shader global; reading the global back is editor-only).
static func get_rain_intensity() -> float:
	var now := Time.get_ticks_msec()
	if now - _rain_cached_ms > 1000:
		_rain_cached_ms = now
		_rain_cached = 0.0
		var tree := Engine.get_main_loop() as SceneTree
		var weather: Node = tree.get_first_node_in_group(WEATHER_GROUP) if tree != null else null
		if weather != null:
			var v: Variant = weather.get(&"rain_amount")
			if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
				_rain_cached = clampf(float(v), 0.0, 1.0)
	return _rain_cached


# =====================================================================================
# Construction
# =====================================================================================
func _build() -> void:
	# parked/traffic cars come from small colour palettes: share the (never mutated) built parts —
	# dents and wrecks swap in their own meshes / material overrides per car
	var key := "%s|%s" % [vehicle_type, paint_color.to_html()]
	if _parts_cache.has(key):
		_parts = _parts_cache[key]
	else:
		_parts = Assets.build_vehicle(vehicle_type, paint_color)
		if _parts_cache.size() >= PARTS_CACHE_MAX:
			_parts_cache.clear()
		_parts_cache[key] = _parts
	_spec = SPECS.get(vehicle_type, SPECS[&"sedan"])
	dimensions = _parts.get("dimensions", dimensions)
	mass = float(_parts.get("mass", 1400.0))
	max_health = 60.0 + mass * 0.03
	health = max_health
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, -0.12, 0.0)
	can_sleep = true
	angular_damp = 0.3
	if _physics_material == null:
		_physics_material = PhysicsMaterial.new()
		_physics_material.friction = 0.55
		_physics_material.bounce = 0.05
	physics_material_override = _physics_material
	var cs := CollisionShape3D.new()
	cs.shape = _parts.get("collision")
	cs.transform = _parts.get("collision_transform", Transform3D.IDENTITY)
	add_child(cs)
	_body_mi = _add_mesh(_parts.get("body"))
	_glass_mi = _add_mesh(_parts.get("glass"))
	_interior_mi = _add_mesh(_parts.get("interior"))
	_interior_mi.visibility_range_end = 45.0
	_interior_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_glass_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_a_front = dimensions.x * dimensions.y * 0.85
	_a_side = dimensions.z * dimensions.y * 0.8
	_a_plan = dimensions.x * dimensions.z * 0.9
	_cop_height = clampf(dimensions.y * 0.18, 0.15, 0.6)
	driver_head_local = _parts.get("driver_head", Vector3(dimensions.x * 0.22, 0.75, 0.0))
	seat_local = Transform3D(Basis(Vector3.UP, PI), driver_head_local + Vector3(0.0, -0.67, -0.1))
	exit_left_local = _parts.get("exit_left", Vector3(dimensions.x * 0.5 + 0.9, -0.45, 0.0))
	_build_wheels()
	_dressing = VehicleDressing.new()
	add_child(_dressing)
	_dressing.build(vehicle_type, _parts, _body_mi)


func _build_wheels() -> void:
	_wheel_radius = float(_parts.get("wheel_radius", 0.36))
	var r := _wheel_radius
	var positions: Array = _parts.get("wheel_positions", [])
	var stiffness := float(_spec["stiffness"])
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	# Godot's raycast suspension reports length = hit·(rest + r)/(rest + 2r) − r, so the hard point
	# that rests the chassis at the asset's ride height is solved from the static sag g / (4·stiffness).
	var static_length := WHEEL_REST - g / (4.0 * stiffness)
	var ray_k := (WHEEL_REST + r) / (WHEEL_REST + 2.0 * r)
	var hardpoint_height := (static_length + r) / ray_k - r
	var drive: int = _spec["drive"]
	var wheel_mesh: Mesh = _parts.get("wheel")
	_traction_count = 0
	for i in positions.size():
		var wp: Vector3 = positions[i]
		var ride := r - wp.y
		var front := wp.z > 0.0
		var w := VehicleWheel3D.new()
		w.position = Vector3(wp.x, hardpoint_height - ride, wp.z)
		w.wheel_radius = r
		w.wheel_rest_length = WHEEL_REST
		w.suspension_travel = WHEEL_TRAVEL
		w.suspension_stiffness = stiffness
		w.suspension_max_force = mass * g * 2.5
		w.damping_compression = 0.35 * sqrt(stiffness)
		w.damping_relaxation = 0.55 * sqrt(stiffness)
		w.wheel_roll_influence = 0.12
		w.wheel_friction_slip = float(_spec["grip"])
		w.use_as_steering = front
		w.use_as_traction = drive == Drive.AWD or (drive == Drive.FWD and front) or (drive == Drive.RWD and not front)
		if w.use_as_traction:
			_traction_count += 1
		add_child(w)
		_wheels.append(w)
		_wheel_front.append(front)
		_hardpoints.append(w.position)
		_spin.append(0.0)
		var mi := _add_mesh(wheel_mesh)
		mi.position = wp
		_wheel_meshes.append(mi)
		_ride_height = ride


func _add_mesh(mesh: Mesh) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	add_child(mi)
	return mi


func _make_charred_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(paint_color.r * 0.22 + 0.03, paint_color.g * 0.2 + 0.03, paint_color.b * 0.2 + 0.03)
	m.roughness = 0.95
	m.metallic = 0.15
	return m


# =====================================================================================
# Simulation
# =====================================================================================
func _physics_process(delta: float) -> void:
	_update_timers(delta)
	if _wake_requested:
		_wake_requested = false
		wake_up()
	if _pending_impulse != Vector3.ZERO:
		apply_impulse(_pending_impulse, _pending_impulse_at)
		_pending_impulse = Vector3.ZERO
	if _pending_snap:
		_pending_snap = false
		_snap_to_ground()
		return
	if _sleep_ticks > 0:
		# the teleport of the snap re-activates the body in Jolt: request the sleep a few ticks later
		_sleep_ticks -= 1
		if _sleep_ticks == 0 and not has_driver():
			linear_velocity = Vector3.ZERO
			angular_velocity = Vector3.ZERO
			sleeping = true
		return
	if sleeping:
		_wake_timer -= delta
		if _wake_timer <= 0.0:
			_wake_timer = 0.3 + randf() * 0.1
			_check_wake()
		_prev_velocity = Vector3.ZERO
		_prev_position = global_position
		_expected_dv = Vector3.ZERO
		return
	_detect_impacts(delta)
	_grounded_wheels = 0
	for w in _wheels:
		if w.is_in_contact():
			_grounded_wheels += 1
	_update_drive(delta)
	_apply_aero(delta)
	_maybe_sleep(delta)
	_auto_timer -= delta
	if _auto_timer <= 0.0:
		_auto_timer = 0.5
		_update_auto()
	if _engine_player != null:
		var red := float(_spec["redline"])
		_engine_player.pitch_scale = 0.6 + clampf(rpm / red, 0.0, 1.2) * 1.3
		_engine_player.volume_db = -10.0 + absf(_throttle) * 5.0
	if _near_camera:
		_update_visuals(delta)


func _update_timers(delta: float) -> void:
	if _dent_cooldown > 0.0:
		_dent_cooldown -= delta
	if _horn_time > 0.0:
		_horn_time -= delta
		if _horn_time <= 0.0:
			_free_player(_horn_player)
			_horn_player = null
	var blink := false
	if _alarm_time > 0.0:
		_alarm_time -= delta
		blink = fmod(_alarm_time, 0.7) < 0.35
		if _alarm_time <= 0.0:
			_stop_alarm()
	var tail := VehicleDressing.Tail.OFF
	if _braking:
		tail = VehicleDressing.Tail.BRAKE
	elif _lights_on or blink:
		tail = VehicleDressing.Tail.RUNNING
	_dressing.set_state(_lights_on or blink, tail)
	if vehicle_type == &"police":
		_dressing.set_siren(has_driver() and (Disaster.sirens_active or Disaster.is_storm()))


func _snap_to_ground() -> void:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3.UP * 2.0
	var q := PhysicsRayQueryParameters3D.create(from, global_position + Vector3.DOWN * 6.0, GameConst.MASK_STATIC, [get_rid()])
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		var p := global_position
		p.y = (hit["position"] as Vector3).y + _ride_height
		global_position = p
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	reset_physics_interpolation()
	_prev_position = global_position
	_sleep_ticks = 2


func _check_wake() -> void:
	var focus := GameState.focus_node
	var near := false
	if is_instance_valid(focus):
		near = focus.global_position.distance_squared_to(global_position) < WAKE_DISTANCE * WAKE_DISTANCE
	if near and not _was_near:
		wake_up()
	_was_near = near
	if sleeping and Wind.get_wind(global_position).length() > WAKE_WIND:
		wake_up()


func _maybe_sleep(delta: float) -> void:
	if has_driver() or _alarm_time > 0.0 or _horn_time > 0.0:
		_still_time = 0.0
		return
	if linear_velocity.length_squared() < 0.04 and angular_velocity.length_squared() < 0.02 \
			and _grounded_wheels >= 3 and _last_wind_speed < AERO_IDLE_WIND:
		_still_time += delta
		if _still_time > SLEEP_DELAY:
			_still_time = 0.0
			sleeping = true
	else:
		_still_time = 0.0


func _detect_impacts(delta: float) -> void:
	var v := linear_velocity
	var p := global_position
	var moved := (p - _prev_position).length()
	var teleported := moved > maxf(v.length(), _prev_velocity.length()) * delta * 3.0 + 1.0
	if not teleported:
		var dv := v - _prev_velocity - _expected_dv
		var mag := dv.length()
		if mag > CRASH_DV:
			_on_crash(dv, mag)
	_prev_velocity = v
	_prev_position = p


func _on_crash(dv: Vector3, mag: float) -> void:
	var local_dir := global_basis.inverse() * (-dv / mag)
	var he := dimensions * 0.5
	var m := maxf(maxf(absf(local_dir.x) / he.x, absf(local_dir.y) / he.y), absf(local_dir.z) / he.z)
	var point := local_dir / maxf(m, 0.001)
	_damage((mag - CRASH_DV) * (mag - CRASH_DV))
	if mag > 5.0:
		_play_3d(&"car_crash", global_position, linear_to_db(clampf(mag / 20.0, 0.25, 1.0)))
	else:
		_play_3d(&"metal_impact", global_position, -6.0)
	if mag > 6.0:
		_dent(point, clampf(mag * 0.012, 0.03, 0.18))
	if mag > 13.0:
		_break_glass()
	if has_driver():
		if mag > DRIVER_CRASH_DV and driver.has_method(&"take_damage"):
			var x := mag - DRIVER_CRASH_DV
			driver.take_damage(x * (2.0 + x * 0.5), &"vehicle_crash")
		if driver == GameState.player:
			Events.camera_shake.emit(clampf(mag / 22.0, 0.15, 1.0), 0.45)
	elif parked:
		_trigger_alarm()


func _damage(amount: float) -> void:
	if _wrecked or amount <= 0.0:
		return
	health -= amount
	if health <= 0.0:
		wreck()


func _update_drive(delta: float) -> void:
	var controlled := has_driver() and not _wrecked
	var thr := _throttle if controlled else 0.0
	var hb := _handbrake if controlled else false
	var brake_amt := _brake_input if controlled else 0.0
	var b := global_basis
	var fwd := linear_velocity.dot(b.z)
	var speed := linear_velocity.length()
	var kmh := speed * 3.6
	var drive_dir := 0.0
	if thr > 0.02:
		if fwd < -1.0:
			brake_amt = maxf(brake_amt, thr)
		else:
			if gear <= 0:
				gear = 1
			drive_dir = thr
	elif thr < -0.02:
		if fwd > 1.0:
			brake_amt = maxf(brake_amt, -thr)
		else:
			gear = -1
			drive_dir = thr
	if not controlled:
		brake_amt = 1.0 if speed < 2.5 else 0.12
	elif absf(thr) <= 0.02 and brake_amt <= 0.0:
		brake_amt = 0.04
	_braking = controlled and (brake_amt > 0.1 or hb)
	# ---- gearbox / engine
	var r := _wheel_radius
	var final_drive := float(_spec["final"])
	var idle := float(_spec["idle"])
	var redline := float(_spec["redline"])
	var ratio := 0.0
	if gear > 0:
		ratio = GEARS[gear - 1] * final_drive
	elif gear < 0:
		ratio = REVERSE_RATIO * final_drive
	var engine_rpm := absf(fwd) / r * 9.5493 * ratio
	if _shift_timer > 0.0:
		_shift_timer -= delta
	elif gear > 0 and controlled:
		if engine_rpm > redline * 0.9 and gear < GEARS.size():
			gear += 1
			_shift_timer = 0.3
		elif engine_rpm < redline * 0.42 and gear > 1:
			gear -= 1
			_shift_timer = 0.2
	var rpm_target := 0.0
	if _engine_on:
		var free_rev := idle + absf(drive_dir) * (redline * 0.55 - idle)
		rpm_target = maxf(engine_rpm, free_rev if engine_rpm < free_rev else idle)
	rpm = move_toward(rpm, minf(rpm_target, redline), delta * 9000.0)
	var force := 0.0
	if controlled and _engine_on and absf(drive_dir) > 0.0 and ratio > 0.0:
		var x := clampf(maxf(engine_rpm, idle) / redline, 0.0, 1.2)
		var curve := 0.62 + 0.38 * sin(clampf(x / 0.65, 0.0, 1.0) * PI * 0.5) if x <= 0.65 else 1.0 - 0.3 * pow((x - 0.65) / 0.35, 2.0)
		var torque := float(_spec["torque"]) * maxf(curve, 0.0) * absf(drive_dir)
		if engine_rpm >= redline:
			torque = 0.0
		if (gear > 0 and kmh > float(_spec["top_kmh"])) or (gear < 0 and kmh > REVERSE_MAX_KMH):
			torque = 0.0
		force = torque * ratio * DRIVETRAIN_EFFICIENCY / r * signf(drive_dir)
		if _shift_timer > 0.0:
			force *= 0.3
	var per_wheel := force / float(maxi(_traction_count, 1))
	var max_brake := mass * BRAKE_DECEL * 0.25 * delta
	var grip := float(_spec["grip"]) * (1.0 - WET_GRIP_LOSS * _rain) * _grip_scale
	for i in _wheels.size():
		var w := _wheels[i]
		var rear_locked := hb and not _wheel_front[i]
		w.engine_force = per_wheel if w.use_as_traction and not rear_locked else 0.0
		w.brake = maxf(brake_amt * max_brake, max_brake * 1.3 if rear_locked else 0.0)
		w.wheel_friction_slip = grip * (HANDBRAKE_GRIP if rear_locked else 1.0)
	# ---- speed-sensitive steering (Godot: + = left)
	var steer_max := lerpf(float(_spec["steer"]), STEER_MIN_ANGLE, clampf(kmh / STEER_FADE_KMH, 0.0, 1.0))
	var target := -_steer_input * steer_max if controlled else 0.0
	_steer_angle = move_toward(_steer_angle, target, STEER_RATE * delta)
	steering = _steer_angle


func _apply_aero(delta: float) -> void:
	_expected_dv = Vector3.ZERO
	var b := global_basis
	var w := Wind.get_wind(global_position + b.y * 0.3)
	_last_wind_speed = w.length()
	var v := linear_velocity
	if not has_driver() and v.length_squared() < 1.0 and _last_wind_speed < AERO_IDLE_WIND:
		return
	var rel := w - v
	if rel.length_squared() < 0.25:
		return
	var inv := b.inverse()
	# per-axis drag: 0.5·ρ·|v_rel|·v_rel scaled by Cd·A of the face the flow hits
	var unit_local := inv * Aero.drag_force(w, v, 1.0, 1.0)
	var f := b * Vector3(unit_local.x * CD_SIDE * _a_side, unit_local.y * CD_VERTICAL * _a_plan, unit_local.z * CD_FRONT * _a_front)
	var rel_local := inv * rel
	var hs := Vector2(rel_local.x, rel_local.z).length()
	if hs > 1.0:
		var cross := absf(rel_local.x) / hs
		f += Aero.plate_lift(w, v, _a_plan, CL_BASE + CL_CROSS * cross * cross)
	if _grounded_wheels > 0 and v.length_squared() > 0.09:
		var hv := Vector3(v.x, 0.0, v.z)
		if hv.length_squared() > 0.0001:
			f -= hv.normalized() * ROLLING_RESISTANCE * mass * 9.8
	var max_f := AERO_MAX_ACCEL * mass
	var fl := f.length()
	if fl > max_f:
		f *= max_f / fl
		fl = max_f
	if fl < 1.0:
		return
	apply_force(f, b.y * _cop_height)
	if _grounded_wheels == 0 and fl > mass * 2.0:
		var axis := rel.cross(Vector3.UP)
		if axis.length_squared() > 0.0001:
			apply_torque(axis.normalized() * fl * 0.03 * sqrt(_a_side))
	_expected_dv = f / mass * delta


func _update_auto() -> void:
	_rain = get_rain_intensity()
	var cam := GameState.active_camera
	var cam_pos := cam.global_position if is_instance_valid(cam) else global_position
	var d2 := cam_pos.distance_squared_to(global_position)
	_near_camera = d2 < DETAIL_DISTANCE * DETAIL_DISTANCE
	var want_audio := _engine_on and d2 < ENGINE_AUDIO_DISTANCE * ENGINE_AUDIO_DISTANCE
	if want_audio and _engine_player == null and Audio.has_stream(&"car_engine_loop"):
		_engine_player = Audio.play_attached(&"car_engine_loop", self, true, -8.0)
	elif not want_audio and _engine_player != null:
		_free_player(_engine_player)
		_engine_player = null
	_lights_on = _compute_lights()


func _compute_lights() -> bool:
	if _wrecked:
		return false
	if _lights_mode >= 0:
		return _lights_mode == 1
	return has_driver() and Disaster.is_storm()


func _update_visuals(delta: float) -> void:
	var fwd := linear_velocity.dot(global_basis.z)
	for i in _wheels.size():
		var w := _wheels[i]
		var hp := _hardpoints[i]
		var y := hp.y - WHEEL_REST
		if w.is_in_contact():
			var cp := to_local(w.get_contact_point())
			y = clampf(cp.y + _wheel_radius, hp.y - WHEEL_REST - WHEEL_TRAVEL, hp.y - WHEEL_REST + WHEEL_TRAVEL)
		var locked := (_handbrake and not _wheel_front[i]) or (not has_driver() and absf(fwd) < 3.0)
		if not locked:
			_spin[i] = wrapf(_spin[i] + fwd / _wheel_radius * delta, -PI, PI)
		var steer := _steer_angle if _wheel_front[i] else 0.0
		_wheel_meshes[i].transform = Transform3D(Basis(Vector3.UP, steer) * Basis(Vector3.RIGHT, _spin[i]), Vector3(hp.x, y, hp.z))
	var wipers := has_driver() and not _wrecked and _rain > 0.05
	_dressing.animate(delta, _steer_angle, wipers, _player_driven)
	if _player_driven:
		_dressing.update_gauges(delta, get_speed_kmh(), rpm, float(_spec["redline"]), float(_spec["top_kmh"]), _engine_on and not _wrecked)


# =====================================================================================
# Helpers
# =====================================================================================
func _can_enter() -> bool:
	return not has_driver() and is_drivable() and linear_velocity.length() < ENTER_MAX_SPEED


func _find_exit_point() -> Vector3:
	var space := get_world_3d().direct_space_state
	var he := dimensions * 0.5
	var low := -_ride_height + 0.05
	var candidates: Array[Vector3] = [
		Vector3(exit_left_local.x, low, exit_left_local.z),
		Vector3(-exit_left_local.x, low, exit_left_local.z),
		Vector3(0.0, low, -he.z - 0.9),
		Vector3(0.0, low, he.z + 0.9),
	]
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.3
	capsule.height = 1.7
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = capsule
	q.collision_mask = GameConst.MASK_STATIC | GameConst.LAYER_PROP | GameConst.LAYER_VEHICLE | GameConst.LAYER_NPC
	q.exclude = [get_rid()]
	for c in candidates:
		var spot := global_transform * c
		var down := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 1.5, spot + Vector3.DOWN * 3.0, GameConst.MASK_STATIC, [get_rid()])
		var hit := space.intersect_ray(down)
		if not hit.is_empty():
			spot = (hit["position"] as Vector3) + Vector3.UP * 0.02
		q.transform = Transform3D(Basis(), spot + Vector3.UP * 0.95)
		if space.intersect_shape(q, 1).is_empty():
			return spot
	return global_position + Vector3.UP * (he.y + 1.2)


func _dent(local_point: Vector3, depth: float) -> void:
	if _dent_cooldown > 0.0 or _dents >= MAX_DENTS or not _near_camera or _body_mi == null:
		return
	var src := _body_mi.mesh as ArrayMesh
	if src == null:
		return
	_dent_cooldown = 0.25
	_dents += 1
	var radius := clampf(depth * 7.0, 0.45, 1.0)
	var centre := Vector3(0.0, dimensions.y * 0.1, 0.0)
	var out := ArrayMesh.new()
	for s in src.get_surface_count():
		var arrays := src.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in verts.size():
			var d := verts[i].distance_to(local_point)
			if d < radius:
				var k := 1.0 - d / radius
				verts[i] += (centre - verts[i]).normalized() * depth * k * k
		arrays[Mesh.ARRAY_VERTEX] = verts
		out.add_surface_from_arrays(src.surface_get_primitive_type(s), arrays)
		out.surface_set_material(s, src.surface_get_material(s))
	_body_mi.mesh = out


func _break_glass() -> void:
	if _glass_broken or _glass_mi == null:
		return
	_glass_broken = true
	_glass_mi.visible = false
	var at := global_position + global_basis.y * 0.5
	_play_3d(&"glass_shatter", at, -2.0)
	Events.window_shattered.emit(at, global_basis.x, 4)


func _trigger_alarm() -> void:
	if _wrecked or has_driver() or _alarm_time > 0.0:
		return
	_alarm_time = ALARM_DURATION
	if Audio.has_stream(&"car_alarm_loop"):
		_alarm_player = Audio.play_attached(&"car_alarm_loop", self, true, -4.0)


func _stop_alarm() -> void:
	_alarm_time = 0.0
	_free_player(_alarm_player)
	_alarm_player = null


func _play_3d(id: StringName, at: Vector3, volume_db: float) -> void:
	if Audio.has_stream(id):
		Audio.play_3d(id, at, volume_db, randf_range(0.92, 1.08), 120.0)


func _free_player(p: AudioStreamPlayer3D) -> void:
	if p != null and is_instance_valid(p):
		p.stop()
		p.queue_free()

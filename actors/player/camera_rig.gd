class_name CameraRig
extends Node3D
## Gameplay camera (Agent 6). Follows GameState.focus_node (the Player, or the Vehicle it drives).
##  * Third person: orbit from PlayerInput.consume_look_delta() with sphere-cast collision against the
##    static world (SpringArm-style: snaps in, eases out); behind vehicles it auto-aligns at speed.
##  * First person: eye height + head bob on foot (own body culled); driver's eye point in vehicles with
##    the cockpit visible and a limited look-around that recentres while driving.
##  * `toggle_camera` action → set_first_person() → Events.camera_mode_changed.
##  * Shake: Events.camera_shake + automatic shake from local wind speed and tornado proximity.
##  * FOV kick at speed; sets GameState.active_camera, applies Settings.apply_camera (and on
##    quality_changed); muffles audio (indoors by protection, vehicle 0.35, basement 0.8).

const TP_DISTANCE := 3.6
const TP_CROUCH_DISTANCE := 3.0
const TP_KNOCKED_DISTANCE := 4.6
const TP_SHOULDER := 0.35
const VEHICLE_BASE_DISTANCE := 3.2
const VEHICLE_LENGTH_FACTOR := 0.75
const LOOK_SCALE := 0.0045
const PITCH_MIN := -1.25
const PITCH_MAX := 0.95
const FP_PITCH_LIMIT := 1.45
const FP_VEHICLE_YAW_LIMIT := 2.2
const FP_VEHICLE_PITCH_MIN := -0.9
const FP_VEHICLE_PITCH_MAX := 0.75
const COLLISION_RADIUS := 0.22
const MIN_DISTANCE := 0.35
const FOV_TP := 64.0
const FOV_FP := 70.0
const FOV_KICK := 12.0
const AUTO_ALIGN_DELAY := 1.2
const AUTO_ALIGN_SPEED := 4.0
const SNAP_DISTANCE := 8.0
const ALL_LAYERS := 0xFFFFF

var camera: Camera3D
var first_person: bool = false

var _target: Node3D = null
var _yaw := 0.0
var _pitch := -0.22
var _fp_yaw := 0.0
var _fp_pitch := 0.0
var _dist := TP_DISTANCE
var _idle_look := 10.0
var _trauma := 0.0
var _trauma_decay := 1.0
var _shake_time := 0.0
var _ambient_shake := 0.0
var _tornado_shake := 0.0
var _prox_timer := 0.0
var _fov := FOV_TP
var _muffle := 0.0
var _bob_phase := 0.0
var _anchor_y := 0.0
var _last_anchor := Vector3.INF
var _noise := FastNoiseLite.new()
var _cast := PhysicsShapeQueryParameters3D.new()
var _sphere := SphereShape3D.new()


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.fov = FOV_TP
	camera.near = 0.1
	add_child(camera)
	camera.current = true
	Settings.apply_camera(camera)
	GameState.active_camera = camera
	_sphere.radius = COLLISION_RADIUS
	_cast.shape = _sphere
	_cast.collision_mask = GameConst.MASK_STATIC
	_noise.seed = 31337
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 1.0
	Events.camera_shake.connect(add_shake)
	Events.quality_changed.connect(_on_quality_changed)
	if is_instance_valid(GameState.focus_node):
		set_target(GameState.focus_node)


func _exit_tree() -> void:
	if GameState.active_camera == camera:
		GameState.active_camera = null
	if _muffle > 0.0:
		Audio.set_muffle(0.0)


## Follow a node (Player or Vehicle; anything else gets a plain orbit).
func set_target(node: Node3D) -> void:
	var previous := _target
	_target = node
	_last_anchor = Vector3.INF
	_fp_yaw = 0.0
	_fp_pitch = 0.0
	if node is Vehicle:
		var f := (node as Vehicle).global_basis.z
		f.y = 0.0
		if f.length_squared() > 0.0001:
			_yaw = atan2(-f.x, -f.z)
		_pitch = -0.2
		_dist = MIN_DISTANCE
	elif node is Player and previous == null:
		_yaw = (node as Player).get_facing_yaw()
		_pitch = -0.22
	if node != null:
		_snap_camera.call_deferred()


## Points the view at a world position (e.g. to frame the funnel); the player can look away freely.
func look_toward(world_pos: Vector3, pitch: float = -0.05) -> void:
	var from := _target.global_position if is_instance_valid(_target) else global_position
	var d := world_pos - from
	d.y = 0.0
	if d.length_squared() < 0.01:
		return
	_yaw = atan2(-d.x, -d.z)
	_pitch = clampf(pitch, PITCH_MIN, PITCH_MAX)
	_fp_yaw = 0.0
	_fp_pitch = 0.0


func set_first_person(enabled: bool) -> void:
	if enabled == first_person:
		return
	first_person = enabled
	_pitch = clampf(_pitch, -FP_PITCH_LIMIT, FP_PITCH_LIMIT) if enabled else clampf(_pitch, PITCH_MIN, PITCH_MAX)
	_fp_yaw = 0.0
	_fp_pitch = 0.0
	Events.camera_mode_changed.emit(first_person)


func toggle_camera() -> void:
	set_first_person(not first_person)


func is_first_person() -> bool:
	return first_person


## Adds trauma (0..1) that decays over `duration` seconds.
func add_shake(intensity: float, duration: float) -> void:
	_trauma = clampf(maxf(_trauma, intensity), 0.0, 1.0)
	_trauma_decay = maxf(intensity / maxf(duration, 0.05), 0.2)


func _on_quality_changed(_preset: int) -> void:
	Settings.apply_camera(camera)


func _snap_camera() -> void:
	_last_anchor = Vector3.INF
	_process(0.0)


func _process(delta: float) -> void:
	var focus := GameState.focus_node
	if is_instance_valid(focus) and focus != _target:
		set_target(focus)
	var look := PlayerInput.consume_look_delta()
	if not is_instance_valid(_target):
		return
	var player := GameState.player as Player
	if Input.is_action_just_pressed(&"toggle_camera") and _can_toggle():
		toggle_camera()
	if look.length_squared() > 0.0:
		_idle_look = 0.0
	else:
		_idle_look += delta
	var vehicle := _target as Vehicle
	var helpless := player != null and (player.is_knocked_down() or player.is_dead())
	var fp := first_person and not helpless
	var xf: Transform3D
	var speed := 0.0
	if vehicle != null:
		speed = vehicle.linear_velocity.length()
		xf = _vehicle_fp(vehicle, look, delta, speed) if fp else _vehicle_tp(vehicle, look, delta, speed)
	elif player != null and _target == player:
		speed = player.get_motion_velocity().length()
		xf = _foot_fp(player, look, delta) if fp else _foot_tp(player, look, delta, helpless)
	else:
		xf = _orbit(_target.get_global_transform_interpolated().origin + Vector3.UP * 1.5, look, TP_DISTANCE, 0.0, [], delta)
	_update_shake(delta, player, xf.origin, vehicle != null)
	camera.global_transform = _apply_shake(xf)
	var base_fov := FOV_FP if fp else FOV_TP
	_fov = lerpf(_fov, base_fov + clampf((speed - 12.0) / 30.0, 0.0, 1.0) * FOV_KICK, 1.0 - exp(-3.0 * delta)) if delta > 0.0 else base_fov
	camera.fov = _fov
	camera.near = 0.05 if fp else 0.1
	var mask := ALL_LAYERS & ~Player.AVATAR_LAYER if fp else ALL_LAYERS
	if camera.cull_mask != mask:
		camera.cull_mask = mask
	_update_muffle(delta, player, vehicle)


func _can_toggle() -> bool:
	var ctx := PlayerInput.context
	return ctx == PlayerInput.Context.ON_FOOT or ctx == PlayerInput.Context.IN_VEHICLE or ctx == PlayerInput.Context.MENU


# ------------------------------------------------------------------ modes
func _foot_tp(player: Player, look: Vector2, delta: float, helpless: bool) -> Transform3D:
	var anchor := player.get_camera_focus_position()
	var dist := TP_KNOCKED_DISTANCE if helpless else (TP_CROUCH_DISTANCE if player.crouching else TP_DISTANCE)
	var excludes: Array[RID] = [player.get_rid()]
	var tb := player.get_tumble_body()
	if tb != null:
		excludes.append(tb.get_rid())
	return _orbit(anchor, look, dist, 0.0 if helpless else TP_SHOULDER, excludes, delta)


func _vehicle_tp(vehicle: Vehicle, look: Vector2, delta: float, speed: float) -> Transform3D:
	var vxf := vehicle.get_global_transform_interpolated()
	if speed > AUTO_ALIGN_SPEED and _idle_look > AUTO_ALIGN_DELAY and delta > 0.0:
		var f := vxf.basis.z
		f.y = 0.0
		if f.length_squared() > 0.01:
			var k := 1.0 - exp(-2.5 * delta)
			_yaw = lerp_angle(_yaw, atan2(-f.x, -f.z), k)
			_pitch = lerpf(_pitch, -0.2, k)
	var dims := vehicle.dimensions
	var anchor := vxf.origin + Vector3.UP * (dims.y * 0.55 + 0.55)
	var excludes: Array[RID] = [vehicle.get_rid()]
	return _orbit(anchor, look, VEHICLE_BASE_DISTANCE + dims.z * VEHICLE_LENGTH_FACTOR, 0.0, excludes, delta)


func _orbit(anchor: Vector3, look: Vector2, dist: float, shoulder: float, excludes: Array[RID], delta: float) -> Transform3D:
	_yaw = wrapf(_yaw - look.x * LOOK_SCALE, -PI, PI)
	_pitch = clampf(_pitch - look.y * LOOK_SCALE, PITCH_MIN, PITCH_MAX)
	# keep horizontal tracking crisp, smooth vertical motion (jumps, crouch, suspension)
	if _last_anchor == Vector3.INF or _last_anchor.distance_to(anchor) > SNAP_DISTANCE or delta <= 0.0:
		_anchor_y = anchor.y
	else:
		_anchor_y = lerpf(_anchor_y, anchor.y, 1.0 - exp(-12.0 * delta))
	_last_anchor = anchor
	var pivot_base := Vector3(anchor.x, _anchor_y, anchor.z)
	var basis := Basis.from_euler(Vector3(_pitch, _yaw, 0.0))
	var pivot := pivot_base + basis.x * shoulder
	var allowed := _collide(pivot, pivot + basis.z * dist, excludes)
	if allowed < _dist or delta <= 0.0:
		_dist = allowed
	else:
		_dist = move_toward(_dist, allowed, delta * 5.0)
	return Transform3D(basis, pivot + basis.z * _dist)


func _foot_fp(player: Player, look: Vector2, delta: float) -> Transform3D:
	_yaw = wrapf(_yaw - look.x * LOOK_SCALE, -PI, PI)
	_pitch = clampf(_pitch - look.y * LOOK_SCALE, -FP_PITCH_LIMIT, FP_PITCH_LIMIT)
	var hs := player.get_ground_speed()
	var k := clampf(hs / 7.5, 0.0, 1.0)
	if player.is_on_floor():
		_bob_phase = fmod(_bob_phase + hs * delta * PI / 1.6, TAU)
	else:
		k = 0.0
	var yaw_basis := Basis(Vector3.UP, _yaw)
	var bob := Vector3.UP * (absf(sin(_bob_phase)) * 0.06 - 0.03) * k + yaw_basis.x * cos(_bob_phase) * 0.035 * k
	var sway := player.stagger
	var roll := _noise.get_noise_2d(_shake_time * 1.7, 7.0) * sway * 0.12
	bob += yaw_basis.x * _noise.get_noise_2d(_shake_time * 1.3, 11.0) * sway * 0.12
	var basis := Basis.from_euler(Vector3(_pitch, _yaw, roll))
	_last_anchor = Vector3.INF
	return Transform3D(basis, player.get_eye_position() + bob)


func _vehicle_fp(vehicle: Vehicle, look: Vector2, delta: float, speed: float) -> Transform3D:
	_fp_yaw = clampf(_fp_yaw - look.x * LOOK_SCALE, -FP_VEHICLE_YAW_LIMIT, FP_VEHICLE_YAW_LIMIT)
	_fp_pitch = clampf(_fp_pitch - look.y * LOOK_SCALE, FP_VEHICLE_PITCH_MIN, FP_VEHICLE_PITCH_MAX)
	if speed > 3.0 and _idle_look > 1.5 and delta > 0.0:
		var k := 1.0 - exp(-2.0 * delta)
		_fp_yaw = lerpf(_fp_yaw, 0.0, k)
		_fp_pitch = lerpf(_fp_pitch, 0.0, k)
	var vxf := vehicle.get_global_transform_interpolated()
	var basis := (vxf.basis * Basis(Vector3.UP, PI) * Basis.from_euler(Vector3(_fp_pitch, _fp_yaw, 0.0))).orthonormalized()
	# keep the orbit yaw consistent for when the player switches back to third person
	var f := vxf.basis.z
	f.y = 0.0
	if f.length_squared() > 0.0001:
		_yaw = atan2(-f.x, -f.z)
	_last_anchor = Vector3.INF
	return Transform3D(basis, vxf * vehicle.driver_head_local)


func _collide(from: Vector3, to: Vector3, excludes: Array[RID]) -> float:
	var motion := to - from
	var length := motion.length()
	if length < 0.01:
		return length
	_cast.transform = Transform3D(Basis(), from)
	_cast.motion = motion
	_cast.exclude = excludes
	var res := get_world_3d().direct_space_state.cast_motion(_cast)
	var frac := 1.0 if res.is_empty() else res[0]
	return maxf(length * frac, MIN_DISTANCE)


# ------------------------------------------------------------------ shake / audio
func _update_shake(delta: float, player: Player, cam_pos: Vector3, in_vehicle: bool) -> void:
	_shake_time += delta
	_trauma = maxf(_trauma - _trauma_decay * delta, 0.0)
	var wind := player.effective_wind.length() if player != null else Wind.get_wind(cam_pos).length()
	var wind_shake := clampf((wind - 12.0) / 55.0, 0.0, 0.45)
	_prox_timer -= delta
	if _prox_timer <= 0.0:
		_prox_timer = 0.2
		_tornado_shake = 0.0
		var src := Wind.get_nearest_source(cam_pos)
		if src != null:
			var core := float(src.call(&"get_core_radius")) if src.has_method(&"get_core_radius") else 60.0
			var intensity := float(src.call(&"get_intensity")) if src.has_method(&"get_intensity") else 1.0
			var d := Vector2(cam_pos.x - src.global_position.x, cam_pos.z - src.global_position.z).length()
			var s := clampf(1.0 - maxf(d - core, 0.0) / (core * 6.0 + 150.0), 0.0, 1.0)
			_tornado_shake = s * s * clampf(intensity, 0.2, 1.0) * 0.75
	var target := maxf(wind_shake, _tornado_shake) * (0.6 if in_vehicle else 1.0)
	_ambient_shake = lerpf(_ambient_shake, target, 1.0 - exp(-3.0 * delta))


func _apply_shake(xf: Transform3D) -> Transform3D:
	var amount := maxf(_trauma, _ambient_shake)
	if amount < 0.002:
		return xf
	var a2 := amount * amount
	var t := _shake_time * 22.0
	var rot := Vector3(_noise.get_noise_2d(t, 0.0) * 0.06, _noise.get_noise_2d(t, 50.0) * 0.06, _noise.get_noise_2d(t, 100.0) * 0.05) * a2
	var offset := Vector3(_noise.get_noise_2d(t, 150.0), _noise.get_noise_2d(t, 200.0), _noise.get_noise_2d(t, 250.0)) * 0.12 * a2
	return Transform3D(xf.basis * Basis.from_euler(rot), xf.origin + xf.basis * offset)


func _update_muffle(delta: float, player: Player, vehicle: Vehicle) -> void:
	var target := 0.0
	if vehicle != null:
		target = 0.12 if vehicle.is_glass_broken() else 0.35
	elif player != null:
		target = 0.8 if player.is_in_basement() else player.get_protection() * 0.65
	_muffle = move_toward(_muffle, target, delta * 1.5) if delta > 0.0 else target
	if absf(_muffle - Audio.muffle) > 0.003:
		Audio.set_muffle(_muffle)

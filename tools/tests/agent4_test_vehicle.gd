extends RigidBody3D
## TEST-ONLY duck-typed vehicle (Agent 6 `Vehicle` subset): pushes itself with the wind like the real
## Vehicle does, and implements wreck() / is_wrecked() / apply_debris_hit() for Agent 4's test.

var vehicle_type: StringName = &"sedan"
var paint_color := Color(0.2, 0.35, 0.7)
var parked := true
var hits := 0
var hit_impulse := 0.0

var _wrecked := false
var _body_mesh: MeshInstance3D
var _area := 8.0


func _ready() -> void:
	add_to_group(GameConst.GROUP_VEHICLE)
	collision_layer = GameConst.LAYER_VEHICLE
	collision_mask = GameConst.MASK_VEHICLE
	var data := Assets.build_vehicle(vehicle_type, paint_color)
	mass = float(data["mass"])
	var dim: Vector3 = data["dimensions"]
	_area = dim.z * dim.y
	_body_mesh = MeshInstance3D.new()
	_body_mesh.mesh = data["body"]
	add_child(_body_mesh)
	var glass := MeshInstance3D.new()
	glass.mesh = data["glass"]
	add_child(glass)
	var cs := CollisionShape3D.new()
	cs.shape = data["collision"]
	cs.transform = data["collision_transform"]
	add_child(cs)
	if parked:
		_park.call_deferred()


func _park() -> void:
	sleeping = true


func _physics_process(_delta: float) -> void:
	if sleeping or freeze:
		return
	Aero.apply_wind(self, Wind.get_wind(global_position + Vector3.UP), _area, 0.9, 0.2)


func wreck() -> void:
	if _wrecked:
		return
	_wrecked = true
	var m := StandardMaterial3D.new()
	m.albedo_color = paint_color.darkened(0.6)
	m.roughness = 1.0
	_body_mesh.material_override = m
	Events.vehicle_wrecked.emit(self)


func is_wrecked() -> bool:
	return _wrecked


func apply_debris_hit(impulse: float, _position: Vector3, _velocity: Vector3) -> void:
	hits += 1
	hit_impulse += impulse

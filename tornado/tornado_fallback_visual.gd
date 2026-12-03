extends Node3D
## Procedural stand-in funnel used only while Agent 3's `res://art/tornado/tornado_visual.tscn`
## is missing (keeps tests and screenshots meaningful). Same API as the real visual:
##   set_core_radius(r), set_intensity(i), set_formation(f), set_layers(n), set_ground_debris(on)
## OWNER: Agent 4. Built entirely in code, no external assets.

const CLOUD_BASE := 620.0
const MAX_LAYERS := 5
const LAYER_SPEEDS: Array[float] = [0.55, -0.35, 0.8, 0.25, -0.6]

var _core_radius := 60.0
var _intensity := 1.0
var _formation := 1.0
var _layers := 3
var _ground_debris := true
var _funnel: Array[MeshInstance3D] = []
var _debris_cloud: MeshInstance3D
var _wall_cloud: MeshInstance3D
var _dirty := true


func _ready() -> void:
	for i in MAX_LAYERS:
		var mi := MeshInstance3D.new()
		mi.name = "FunnelLayer%d" % i
		var cyl := CylinderMesh.new()
		cyl.cap_top = false
		cyl.cap_bottom = false
		cyl.radial_segments = 24
		cyl.rings = 6
		cyl.height = 1.0
		mi.mesh = cyl
		var m := StandardMaterial3D.new()
		var shade := 0.30 + 0.05 * float(i)
		m.albedo_color = Color(shade, shade * 1.02, shade * 1.06, 0.55 - 0.07 * float(i))
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.roughness = 1.0
		m.disable_receive_shadows = true
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_funnel.append(mi)
	_debris_cloud = MeshInstance3D.new()
	_debris_cloud.name = "DebrisCloud"
	var dc := CylinderMesh.new()
	dc.cap_top = false
	dc.cap_bottom = false
	dc.radial_segments = 24
	dc.height = 1.0
	_debris_cloud.mesh = dc
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(0.33, 0.27, 0.2, 0.6)
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.cull_mode = BaseMaterial3D.CULL_DISABLED
	dm.disable_receive_shadows = true
	_debris_cloud.material_override = dm
	_debris_cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_debris_cloud)
	_wall_cloud = MeshInstance3D.new()
	_wall_cloud.name = "WallCloud"
	var wc := CylinderMesh.new()
	wc.top_radius = 900.0
	wc.bottom_radius = 650.0
	wc.height = 90.0
	wc.radial_segments = 32
	_wall_cloud.mesh = wc
	var wm := StandardMaterial3D.new()
	wm.albedo_color = Color(0.16, 0.17, 0.19)
	wm.roughness = 1.0
	_wall_cloud.material_override = wm
	_wall_cloud.position = Vector3(0.0, CLOUD_BASE + 45.0, 0.0)
	_wall_cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_wall_cloud)
	_rebuild()


func set_core_radius(r: float) -> void:
	_core_radius = maxf(r, 3.0)
	_dirty = true


func set_intensity(i: float) -> void:
	_intensity = clampf(i, 0.0, 1.0)
	_dirty = true


func set_formation(f: float) -> void:
	_formation = clampf(f, 0.0, 1.0)
	_dirty = true


func set_layers(n: int) -> void:
	_layers = clampi(n, 1, MAX_LAYERS)
	_dirty = true


func set_ground_debris(enabled: bool) -> void:
	_ground_debris = enabled
	_dirty = true


func _process(delta: float) -> void:
	if _dirty:
		_rebuild()
	for i in _funnel.size():
		if _funnel[i].visible:
			_funnel[i].rotate_y(LAYER_SPEEDS[i] * delta * (0.4 + _intensity))
	_debris_cloud.rotate_y(0.9 * delta)


func _rebuild() -> void:
	_dirty = false
	# the funnel hangs from the cloud base; formation 0 = stub in the cloud, 1 = touching the ground
	var bottom_y := lerpf(CLOUD_BASE * 0.82, 0.0, _formation)
	var length := maxf(CLOUD_BASE - bottom_y, 4.0)
	for i in _funnel.size():
		var mi := _funnel[i]
		mi.visible = i < _layers
		var cyl := mi.mesh as CylinderMesh
		var widen := 1.0 + 0.12 * float(i)
		cyl.bottom_radius = _core_radius * 0.8 * widen
		cyl.top_radius = maxf(_core_radius * 2.6 * widen, _core_radius + 60.0)
		mi.scale = Vector3(1.0, length, 1.0)
		mi.position = Vector3(0.0, bottom_y + length * 0.5, 0.0)
	var dc := _debris_cloud.mesh as CylinderMesh
	dc.bottom_radius = _core_radius * 1.5
	dc.top_radius = _core_radius * 2.1
	_debris_cloud.scale = Vector3(1.0, 35.0 + 25.0 * _intensity, 1.0)
	_debris_cloud.position = Vector3(0.0, _debris_cloud.scale.y * 0.5, 0.0)
	_debris_cloud.visible = _ground_debris and _formation > 0.95

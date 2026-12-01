extends Node
## Autoload `Audio` — sound playback API + procedural sound bank.
## OWNER: Agent 8 (Audio/VFX/Optimization). Consumers: everyone.
##
## The game ships with no audio files: Agent 8 synthesises every sound (AudioStreamWAV / generators)
## at startup and registers it under the ids listed in docs/ARCHITECTURE.md ("Sound ids").
## Buses (created at runtime): Master, SFX, Ambience, UI. `set_muffle(amount)` low-passes SFX+Ambience
## when the listener is indoors / in a vehicle / in a basement.
##
## Contract:
##   play_3d(id, pos, volume_db, pitch, max_distance) -> AudioStreamPlayer3D (pooled one-shot)
##   play_attached(id, node, loop, volume_db) -> AudioStreamPlayer3D (follows node; caller stops/frees loops)
##   play_2d(id, volume_db, pitch, bus) -> AudioStreamPlayer
##   play_ui(id)
##   register_stream(id, stream), get_stream(id), has_stream(id)
##   set_muffle(amount 0..1)

const BUS_SFX := &"SFX"
const BUS_AMBIENCE := &"Ambience"
const BUS_UI := &"UI"
const POOL_3D := 32
const POOL_2D := 8

var _streams := {}               # StringName -> AudioStream
var _pool3d: Array[AudioStreamPlayer3D] = []
var _pool2d: Array[AudioStreamPlayer] = []
var _warned := {}
var _muffle_fx: AudioEffectLowPassFilter
var muffle: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_buses()
	for i in POOL_3D:
		var p := AudioStreamPlayer3D.new()
		p.bus = BUS_SFX
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
		add_child(p)
		_pool3d.append(p)
	for i in POOL_2D:
		var p := AudioStreamPlayer.new()
		p.bus = BUS_SFX
		add_child(p)
		_pool2d.append(p)
	Events.audio_settings_changed.connect(apply_volumes)
	apply_volumes()


func _setup_buses() -> void:
	for bus_name in [BUS_SFX, BUS_AMBIENCE, BUS_UI]:
		if AudioServer.get_bus_index(bus_name) == -1:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, &"Master")
	_muffle_fx = AudioEffectLowPassFilter.new()
	_muffle_fx.cutoff_hz = 20000.0
	AudioServer.add_bus_effect(AudioServer.get_bus_index(&"Master"), _muffle_fx)


func apply_volumes() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(Settings.master_volume, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS_SFX), linear_to_db(maxf(Settings.sfx_volume, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS_AMBIENCE), linear_to_db(maxf(Settings.ambience_volume, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS_UI), linear_to_db(maxf(Settings.ui_volume, 0.0001)))


func register_stream(id: StringName, stream: AudioStream) -> void:
	_streams[id] = stream


func has_stream(id: StringName) -> bool:
	return _streams.has(id)


func get_stream(id: StringName) -> AudioStream:
	var s: AudioStream = _streams.get(id)
	if s == null and not _warned.has(id):
		_warned[id] = true
		push_warning("Audio: no stream registered for '%s'" % id)
	return s


func play_3d(id: StringName, pos: Vector3, volume_db := 0.0, pitch := 1.0, max_distance := 150.0) -> AudioStreamPlayer3D:
	var s := get_stream(id)
	if s == null:
		return null
	var p := _get_free_3d()
	p.stream = s
	p.global_position = pos
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.max_distance = max_distance
	p.unit_size = maxf(max_distance / 12.0, 1.0)
	p.play()
	return p


func play_attached(id: StringName, node: Node3D, loop := false, volume_db := 0.0, bus := BUS_SFX) -> AudioStreamPlayer3D:
	var s := get_stream(id)
	if s == null or node == null:
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = s
	p.bus = bus
	p.volume_db = volume_db
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	node.add_child(p)
	if not loop:
		p.finished.connect(p.queue_free)
	p.play()
	return p


func play_2d(id: StringName, volume_db := 0.0, pitch := 1.0, bus := BUS_SFX) -> AudioStreamPlayer:
	var s := get_stream(id)
	if s == null:
		return null
	var p := _get_free_2d()
	p.stream = s
	p.bus = bus
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()
	return p


func play_ui(id: StringName) -> void:
	play_2d(id, 0.0, 1.0, BUS_UI)


## 0 = open air, 1 = deep basement. Low-passes the master bus.
func set_muffle(amount: float) -> void:
	muffle = clampf(amount, 0.0, 1.0)
	_muffle_fx.cutoff_hz = lerpf(20000.0, 600.0, muffle)


func _get_free_3d() -> AudioStreamPlayer3D:
	for p in _pool3d:
		if not p.playing:
			return p
	# steal the oldest-started (first) one
	var p := _pool3d.pop_front() as AudioStreamPlayer3D
	_pool3d.append(p)
	return p


func _get_free_2d() -> AudioStreamPlayer:
	for p in _pool2d:
		if not p.playing:
			return p
	var p := _pool2d.pop_front() as AudioStreamPlayer
	_pool2d.append(p)
	return p

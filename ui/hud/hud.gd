class_name HUD
extends CanvasLayer
## Gameplay HUD with true multi-touch controls and survival information.
##
## Touch (phones/tablets, touchscreens or `--touch`): every InputEventScreenTouch/Drag is routed
## by finger index to the widget that accepted it — floating joystick (left zone) →
## PlayerInput.touch_move, look area → PlayerInput.add_look_delta, buttons hold InputMap
## actions, and in a vehicle a steering wheel → steer_axis and pedals → throttle_axis.
## Desktop without touch: the mouse is captured for looking, touch widgets are hidden.
##
## Info: health, shelter, disaster phase + timer, wind at the player in км/ч + EF, tornado
## distance + compass, siren alert, message banners, danger vignette, damage flash, FPS.
##
## Public API: set_session_active(active), show_message(text, duration),
## set_touch_controls_enabled(enabled), flash_damage(strength), is_touch_mode().

const INFO_INTERVAL := 0.1
const FPS_INTERVAL := 0.5
const SIREN_ALERT_TIME := 9.0
const MARGIN := 36.0
const JOY_ZONE_WIDTH := 0.45
const JOY_ZONE_TOP := 0.28
const VIGNETTE_SHADER := """
shader_type canvas_item;
uniform float danger = 0.0;
uniform float flash = 0.0;
uniform float time = 0.0;
void fragment() {
	vec2 p = UV - vec2(0.5);
	p.x *= 1.5;
	float r = length(p);
	float pulse = 0.86 + 0.14 * sin(time * 5.5);
	float edge = smoothstep(0.42 - danger * 0.14, 0.98, r);
	float a = edge * danger * pulse * 0.8 + flash * (0.18 + edge * 0.6);
	COLOR = vec4(0.5, 0.015, 0.015, clamp(a, 0.0, 0.9));
}
"""

var _root: Control
var _touch_enabled: bool = false
var _session_active: bool = false
var _touch_owner := {}                       # finger index -> TouchControl
var _touch_controls: Array[TouchControl] = []

# touch widgets
var _joystick: TouchJoystick
var _look: LookPad
var _btn_pause: TouchButton
var _btn_jump: TouchButton
var _btn_sprint: TouchButton
var _btn_action: TouchButton
var _btn_camera: TouchButton
var _wheel: SteeringWheel
var _btn_gas: TouchButton
var _btn_brake: TouchButton
var _btn_handbrake: TouchButton
var _btn_horn: TouchButton
var _btn_exit: TouchButton
var _btn_camera_car: TouchButton
var _foot_group: Array[Control] = []
var _car_group: Array[Control] = []

# info widgets
var _info: Control
var _health_bar: HudWidgets.HealthBar
var _shelter_label: Label
var _phase_panel: PanelContainer
var _phase_title: Label
var _phase_timer: Label
var _phase_sub: Label
var _phase_progress: ColorRect
var _phase_progress_bg: ColorRect
var _wind_panel: PanelContainer
var _wind_value: Label
var _ef_badge: Label
var _compass: HudWidgets.TornadoCompass
var _distance_label: Label
var _fps_label: Label
var _siren_panel: PanelContainer
var _siren_label: Label
var _message_panel: PanelContainer
var _message_label: Label
var _overlay_panel: PanelContainer
var _overlay_title: Label
var _overlay_sub: Label
var _vignette: ColorRect
var _vignette_mat: ShaderMaterial

# state
var _health: float = GameConst.PLAYER_MAX_HEALTH
var _max_health: float = GameConst.PLAYER_MAX_HEALTH
var _protection: float = 0.0
var _damage_flash: float = 0.0
var _danger: float = 0.0
var _interaction_text: String = ""
var _first_person: bool = false
var _gas_held: bool = false
var _brake_held: bool = false
var _info_timer: float = 0.0
var _fps_timer: float = 0.0
var _wind_shown: float = 0.0
var _eff_wind: float = 0.0
var _time: float = 0.0
var _siren_time: float = -1.0
var _sirens_on: bool = false
var _message_queue: Array[Array] = []
var _message_time: float = 0.0
var _last_phase: int = -1


func _ready() -> void:
	layer = 10
	_root = Control.new()
	_root.name = "HUDRoot"
	_root.theme = UITheme.get_theme()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	_build_vignette()
	_build_touch_widgets()
	_build_info()
	_build_banners()
	_root.resized.connect(_layout)
	get_viewport().size_changed.connect(_layout)
	_connect_events()
	_touch_enabled = PlayerInput.use_touch_controls()
	_apply_context(PlayerInput.context)
	_update_fps_visibility()
	_layout.call_deferred()
	_root.visible = false


# ------------------------------------------------------------------ public API
## Shows the HUD for a running session (or hides it); captures the mouse on desktop.
func set_session_active(active: bool) -> void:
	_session_active = active
	_release_all()
	if active:
		_touch_enabled = PlayerInput.use_touch_controls()
		_root.visible = true
		_root.modulate.a = 0.0
		var tw := create_tween()
		tw.tween_property(_root, ^"modulate:a", 1.0, 0.5)
		PlayerInput.set_mouse_captured(not _touch_enabled)
		_apply_context(PlayerInput.context)
		_layout()
	else:
		var tw := create_tween()
		tw.tween_property(_root, ^"modulate:a", 0.0, 0.4)
		tw.tween_callback(func() -> void: _root.visible = _session_active)


func set_touch_controls_enabled(enabled: bool) -> void:
	_touch_enabled = enabled
	_release_all()
	_apply_context(PlayerInput.context)


func is_touch_mode() -> bool:
	return _touch_enabled


## Big centred banner; queued if another message is showing.
func show_message(text: String, duration: float = 3.0) -> void:
	if text.strip_edges() == "":
		return
	_message_queue.append([text, maxf(duration, 0.8)])
	if _message_time <= 0.0:
		_next_message()


## Red screen flash (0..1), e.g. on a debris hit.
func flash_damage(strength: float) -> void:
	_damage_flash = clampf(_damage_flash + strength, 0.0, 1.0)


# ------------------------------------------------------------------ building
func _build_vignette() -> void:
	_vignette = ColorRect.new()
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = VIGNETTE_SHADER
	_vignette_mat = ShaderMaterial.new()
	_vignette_mat.shader = sh
	_vignette.material = _vignette_mat
	UITheme.full_rect(_vignette)
	_root.add_child(_vignette)


func _build_touch_widgets() -> void:
	_look = LookPad.new()
	_look.name = "LookPad"
	_root.add_child(_look)
	_joystick = TouchJoystick.new()
	_joystick.name = "Joystick"
	_root.add_child(_joystick)
	_wheel = SteeringWheel.new()
	_wheel.name = "SteeringWheel"
	_wheel.size = Vector2(360, 360)
	_root.add_child(_wheel)

	_btn_pause = _add_button(TouchButton.make_round(&"", &"pause", "", 46.0))
	_btn_pause.pressed_touch.connect(_on_pause_pressed)
	_btn_jump = _add_button(TouchButton.make_round(&"jump", &"jump", "Прыжок", 98.0))
	_btn_sprint = _add_button(TouchButton.make_round(&"sprint", &"sprint", "Бег", 76.0))
	_btn_camera = _add_button(TouchButton.make_round(&"toggle_camera", &"camera", "3-е лицо", 62.0))
	_btn_action = _add_button(TouchButton.make_pill(&"interact", &"hand", "Действие", Vector2(440, 100)))
	_btn_action.accent = UITheme.C_ACCENT
	_btn_gas = _add_button(TouchButton.make_pill(&"", &"", "Газ", Vector2(160, 290), TouchButton.Shape.PEDAL))
	_btn_gas.pressed_touch.connect(func() -> void: _gas_held = true)
	_btn_gas.released_touch.connect(func() -> void: _gas_held = false)
	_btn_brake = _add_button(TouchButton.make_pill(&"", &"", "Тормоз", Vector2(160, 220), TouchButton.Shape.PEDAL))
	_btn_brake.pressed_touch.connect(func() -> void: _brake_held = true)
	_btn_brake.released_touch.connect(func() -> void: _brake_held = false)
	_btn_handbrake = _add_button(TouchButton.make_round(&"handbrake", &"handbrake", "Ручник", 68.0))
	_btn_horn = _add_button(TouchButton.make_round(&"horn", &"horn", "Сигнал", 62.0))
	_btn_exit = _add_button(TouchButton.make_pill(&"interact", &"door", "Выйти", Vector2(300, 96)))
	_btn_camera_car = _add_button(TouchButton.make_round(&"toggle_camera", &"camera", "3-е лицо", 58.0))

	_foot_group = [_joystick, _btn_jump, _btn_sprint, _btn_camera, _btn_action]
	_car_group = [_wheel, _btn_gas, _btn_brake, _btn_handbrake, _btn_horn, _btn_exit, _btn_camera_car]
	# dispatch priority: small/explicit widgets first, big zones last
	_touch_controls = [_btn_pause, _btn_action, _btn_exit, _btn_jump, _btn_sprint, _btn_camera,
		_btn_horn, _btn_handbrake, _btn_gas, _btn_brake, _btn_camera_car, _wheel, _joystick, _look]


func _add_button(b: TouchButton) -> TouchButton:
	_root.add_child(b)
	return b


func _build_info() -> void:
	_info = Control.new()
	_info.name = "Info"
	_info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_info)
	_root.add_child(_info)

	# top-left: health + shelter
	var hp_box := VBoxContainer.new()
	hp_box.name = "HealthBox"
	hp_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_box.add_theme_constant_override(&"separation", 4)
	_info.add_child(hp_box)
	_health_bar = HudWidgets.HealthBar.new()
	hp_box.add_child(_health_bar)
	_shelter_label = UITheme.outlined(UITheme.label("", UITheme.FONT_SIZE_SMALL, UITheme.C_TEXT_DIM, true), 6)
	hp_box.add_child(_shelter_label)

	# top-centre: phase banner
	_phase_panel = PanelContainer.new()
	_phase_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_phase_panel.add_theme_stylebox_override(&"panel", UITheme.box(Color(0.02, 0.03, 0.05, 0.62), 16, Color(1, 1, 1, 0.08), 2, 28.0, 10.0))
	_info.add_child(_phase_panel)
	var pv := VBoxContainer.new()
	pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_theme_constant_override(&"separation", 2)
	_phase_panel.add_child(pv)
	var ph := HBoxContainer.new()
	ph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ph.alignment = BoxContainer.ALIGNMENT_CENTER
	ph.add_theme_constant_override(&"separation", 18)
	pv.add_child(ph)
	_phase_title = UITheme.label("", UITheme.FONT_SIZE, UITheme.C_TEXT, true)
	ph.add_child(_phase_title)
	_phase_timer = UITheme.label("0:00", UITheme.FONT_SIZE, UITheme.C_ACCENT, true)
	ph.add_child(_phase_timer)
	_phase_sub = UITheme.label("", UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM)
	_phase_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pv.add_child(_phase_sub)
	var prog_holder := Control.new()
	prog_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prog_holder.custom_minimum_size = Vector2(0, 6)
	pv.add_child(prog_holder)
	_phase_progress_bg = ColorRect.new()
	_phase_progress_bg.color = Color(1, 1, 1, 0.1)
	_phase_progress_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_phase_progress_bg)
	prog_holder.add_child(_phase_progress_bg)
	_phase_progress = ColorRect.new()
	_phase_progress.color = UITheme.C_ACCENT
	_phase_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_phase_progress.anchor_bottom = 1.0
	prog_holder.add_child(_phase_progress)

	# top-right: wind + compass
	_wind_panel = PanelContainer.new()
	_wind_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wind_panel.add_theme_stylebox_override(&"panel", UITheme.box(Color(0.02, 0.03, 0.05, 0.62), 16, Color(1, 1, 1, 0.08), 2, 22.0, 12.0))
	_info.add_child(_wind_panel)
	var wv := VBoxContainer.new()
	wv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wv.add_theme_constant_override(&"separation", 2)
	_wind_panel.add_child(wv)
	var wh := HBoxContainer.new()
	wh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wh.add_theme_constant_override(&"separation", 12)
	wv.add_child(wh)
	wh.add_child(UITheme.label("ВЕТЕР", UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM, true))
	wh.add_child(UITheme.hspacer())
	_ef_badge = UITheme.label("", UITheme.FONT_SIZE_TINY, Color(0.05, 0.05, 0.06), true)
	_ef_badge.add_theme_constant_override(&"shadow_offset_y", 0)
	_ef_badge.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0))
	wh.add_child(_ef_badge)
	_wind_value = UITheme.label("0 км/ч", UITheme.FONT_SIZE_BIG, UITheme.C_TEXT, true)
	wv.add_child(_wind_value)
	var ch := HBoxContainer.new()
	ch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ch.add_theme_constant_override(&"separation", 14)
	wv.add_child(ch)
	_compass = HudWidgets.TornadoCompass.new()
	_compass.custom_minimum_size = Vector2(118, 118)
	ch.add_child(_compass)
	var dv := VBoxContainer.new()
	dv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dv.alignment = BoxContainer.ALIGNMENT_CENTER
	ch.add_child(dv)
	dv.add_child(UITheme.label("ТОРНАДО", UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM, true))
	_distance_label = UITheme.label("—", UITheme.FONT_SIZE, UITheme.C_TEXT, true)
	dv.add_child(_distance_label)
	_fps_label = UITheme.outlined(UITheme.label("", UITheme.FONT_SIZE_TINY, UITheme.C_SUCCESS, true), 5)
	_info.add_child(_fps_label)


func _build_banners() -> void:
	_siren_panel = PanelContainer.new()
	_siren_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_siren_panel.add_theme_stylebox_override(&"panel", UITheme.box(Color(0.55, 0.04, 0.03, 0.88), 14, Color(1.0, 0.55, 0.45, 0.9), 3, 30.0, 12.0))
	_siren_label = UITheme.outlined(UITheme.label("ТРЕВОГА! Торнадо приближается — найдите укрытие!", UITheme.FONT_SIZE, Color.WHITE, true), 6)
	_siren_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_siren_panel.add_child(_siren_label)
	_siren_panel.visible = false
	_info.add_child(_siren_panel)

	_message_panel = PanelContainer.new()
	_message_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_message_panel.add_theme_stylebox_override(&"panel", UITheme.box(Color(0.02, 0.03, 0.05, 0.72), 18, Color(UITheme.C_ACCENT, 0.7), 2, 36.0, 16.0))
	_message_label = UITheme.outlined(UITheme.label("", UITheme.FONT_SIZE_BIG - 6, UITheme.C_TEXT, true), 6)
	_message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message_panel.add_child(_message_label)
	_message_panel.visible = false
	_info.add_child(_message_panel)

	_overlay_panel = PanelContainer.new()
	_overlay_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_panel.add_theme_stylebox_override(&"panel", UITheme.box(Color(0.02, 0.0, 0.0, 0.55), 22, Color(UITheme.C_DANGER, 0.6), 2, 48.0, 22.0))
	var ov := VBoxContainer.new()
	ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_panel.add_child(ov)
	_overlay_title = UITheme.outlined(UITheme.label("", 72, UITheme.C_DANGER), 10)
	_overlay_title.add_theme_font_override(&"font", UITheme.font_title())
	_overlay_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ov.add_child(_overlay_title)
	_overlay_sub = UITheme.outlined(UITheme.label("", UITheme.FONT_SIZE, UITheme.C_TEXT), 6)
	_overlay_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ov.add_child(_overlay_sub)
	_overlay_panel.visible = false
	_info.add_child(_overlay_panel)


func _connect_events() -> void:
	PlayerInput.context_changed.connect(_apply_context)
	Settings.preferences_changed.connect(_update_fps_visibility)
	Events.player_health_changed.connect(_on_health_changed)
	Events.player_damaged.connect(func(amount: float, _source: StringName) -> void:
		flash_damage(clampf(amount / 30.0, 0.15, 0.8)))
	Events.player_shelter_changed.connect(func(protection: float) -> void:
		_protection = clampf(protection, 0.0, 1.0)
		_update_shelter())
	Events.player_spawned.connect(func(_p: Node3D) -> void:
		_health = _max_health
		_health_bar.set_health(_health, _max_health))
	Events.interaction_available.connect(_on_interaction_available)
	Events.camera_mode_changed.connect(func(first_person: bool) -> void:
		_first_person = first_person
		var t := "1-е лицо" if first_person else "3-е лицо"
		_btn_camera.set_label(t)
		_btn_camera_car.set_label(t))
	Events.hud_message.connect(show_message)
	Events.sirens_started.connect(_on_sirens_started)
	Events.sirens_stopped.connect(_on_sirens_stopped)
	Events.disaster_phase_changed.connect(func(phase: int, _prev: int) -> void: _on_phase_changed(phase))
	Events.pause_changed.connect(func(_paused: bool) -> void: _release_all())


# ------------------------------------------------------------------ layout
func _layout() -> void:
	var s := _root.size
	if s.x < 10.0:
		return
	var ins := UITheme.get_safe_insets(_root)
	var l := ins.x + MARGIN
	var t := ins.y + MARGIN * 0.6
	var r := s.x - ins.z - MARGIN
	var b := s.y - ins.w - MARGIN

	_look.position = Vector2.ZERO
	_look.size = s
	_joystick.position = Vector2(0.0, s.y * JOY_ZONE_TOP)
	_joystick.size = Vector2(s.x * JOY_ZONE_WIDTH, s.y * (1.0 - JOY_ZONE_TOP))
	_joystick.idle_center = Vector2(l + 190.0, b - 190.0 - _joystick.position.y)

	_place_round(_btn_pause, Vector2(r - 46.0, t + 46.0))
	var jump_c := Vector2(r - 104.0, b - 104.0)
	_place_round(_btn_jump, jump_c)
	_place_round(_btn_sprint, jump_c + Vector2(-232.0, 34.0))
	_place_round(_btn_camera, jump_c + Vector2(30.0, -238.0))
	_btn_action.position = Vector2(jump_c.x - 540.0, jump_c.y - 250.0)

	_wheel.position = Vector2(l + 10.0, b - _wheel.size.y)
	_btn_gas.position = Vector2(r - _btn_gas.size.x, b - _btn_gas.size.y)
	_btn_brake.position = Vector2(_btn_gas.position.x - 34.0 - _btn_brake.size.x, b - _btn_brake.size.y)
	_place_round(_btn_handbrake, Vector2(_btn_brake.position.x + _btn_brake.size.x * 0.5, _btn_brake.position.y - 96.0))
	_place_round(_btn_horn, Vector2(_btn_gas.position.x + _btn_gas.size.x * 0.5, _btn_gas.position.y - 90.0))
	_btn_exit.position = Vector2(r - _btn_exit.size.x, _btn_gas.position.y - 290.0)
	_place_round(_btn_camera_car, Vector2(_btn_brake.position.x - 110.0, b - 64.0))

	var hp := _info.get_node(^"HealthBox") as Control
	hp.position = Vector2(l, t)
	_phase_panel.reset_size()
	_phase_panel.custom_minimum_size = Vector2(560, 0)
	_phase_panel.position = Vector2((s.x - maxf(_phase_panel.size.x, 560.0)) * 0.5, t)
	_wind_panel.custom_minimum_size = Vector2(330, 0)
	_wind_panel.reset_size()
	_wind_panel.position = Vector2(r - 92.0 - 16.0 - _wind_panel.size.x, t)
	_fps_label.position = Vector2(l, t + 112.0)
	_siren_panel.reset_size()
	_siren_panel.position = Vector2((s.x - _siren_panel.size.x) * 0.5, t + 150.0)
	_message_panel.custom_minimum_size = Vector2(minf(1100.0, s.x - 2.0 * MARGIN), 0)
	_message_panel.reset_size()
	_message_panel.position = Vector2((s.x - _message_panel.size.x) * 0.5, s.y * 0.3)
	_overlay_panel.reset_size()
	_overlay_panel.position = (s - _overlay_panel.size) * 0.5


func _place_round(btn: TouchButton, center: Vector2) -> void:
	btn.position = center - btn.size * 0.5


# ------------------------------------------------------------------ touch dispatch
func _input(event: InputEvent) -> void:
	if not _touch_enabled or not _session_active or not _root.visible:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if _touch_owner.has(st.index):
				var stale: TouchControl = _touch_owner[st.index]
				_touch_owner.erase(st.index)
				stale.touch_up(st.index, st.position)
			for c in _touch_controls:
				if c.accepts_point(st.position):
					_touch_owner[st.index] = c
					c.touch_down(st.index, st.position)
					get_viewport().set_input_as_handled()
					return
		else:
			var owner: TouchControl = _touch_owner.get(st.index)
			if owner != null:
				_touch_owner.erase(st.index)
				owner.touch_up(st.index, st.position)
				get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		var owner: TouchControl = _touch_owner.get(sd.index)
		if owner != null:
			owner.touch_drag(sd.index, sd.position, sd.relative)
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	# desktop: clicking the game window while playing re-captures the mouse for looking
	if _touch_enabled or not _session_active or not GameState.is_playing():
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed and not PlayerInput.mouse_captured:
		PlayerInput.set_mouse_captured(true)


func _release_all() -> void:
	for idx: int in _touch_owner.keys():
		var c: TouchControl = _touch_owner[idx]
		c.release()
	_touch_owner.clear()
	for c in _touch_controls:
		c.release()
	_gas_held = false
	_brake_held = false
	_wheel.reset_wheel()
	PlayerInput.reset_touch()


func _on_pause_pressed() -> void:
	if GameState.is_playing():
		UITheme.play_click()
		GameState.set_paused(true)


# ------------------------------------------------------------------ context
func _apply_context(ctx: int) -> void:
	_release_all()
	var show_touch := _touch_enabled and _session_active
	for c in _foot_group:
		c.visible = show_touch and ctx == PlayerInput.Context.ON_FOOT
	for c in _car_group:
		c.visible = show_touch and ctx == PlayerInput.Context.IN_VEHICLE
	_look.visible = show_touch and (ctx == PlayerInput.Context.ON_FOOT or ctx == PlayerInput.Context.IN_VEHICLE)
	_btn_pause.visible = show_touch and ctx != PlayerInput.Context.DEAD
	_btn_action.visible = _btn_action.visible and _interaction_text != ""
	if ctx == PlayerInput.Context.IN_VEHICLE:
		_btn_exit.set_label(_interaction_text if _interaction_text != "" else "Выйти")
	match ctx:
		PlayerInput.Context.KNOCKED_DOWN:
			_show_overlay("Вас сбило с ног!", "Держитесь… вы поднимаетесь")
		PlayerInput.Context.DEAD:
			_show_overlay("Вы погибли", "")
		_:
			_overlay_panel.visible = false


func _show_overlay(title: String, sub: String) -> void:
	_overlay_title.text = title
	_overlay_sub.text = sub
	_overlay_sub.visible = sub != ""
	_overlay_panel.visible = true
	_overlay_panel.reset_size()
	_overlay_panel.position = (_root.size - _overlay_panel.size) * 0.5
	UITheme.animate_pop(_overlay_panel, 0.3)


func _on_interaction_available(text: String) -> void:
	_interaction_text = text
	_btn_action.set_label(text)
	var ctx := PlayerInput.context
	_btn_action.visible = _touch_enabled and _session_active and ctx == PlayerInput.Context.ON_FOOT and text != ""
	if ctx == PlayerInput.Context.IN_VEHICLE:
		_btn_exit.set_label(text if text != "" else "Выйти")


# ------------------------------------------------------------------ events
func _on_health_changed(health: float, max_health: float) -> void:
	_health = health
	_max_health = maxf(max_health, 1.0)
	_health_bar.set_health(health, _max_health)


func _update_shelter() -> void:
	var pct := roundi(_protection * 100.0)
	if _protection >= 0.75:
		_shelter_label.text = "Надёжное укрытие · %d %%" % pct
		_shelter_label.add_theme_color_override(&"font_color", UITheme.C_SUCCESS)
	elif _protection >= 0.3:
		_shelter_label.text = "Частичное укрытие · %d %%" % pct
		_shelter_label.add_theme_color_override(&"font_color", UITheme.C_ACCENT)
	else:
		_shelter_label.text = "На открытом месте"
		_shelter_label.add_theme_color_override(&"font_color", UITheme.C_TEXT_DIM if not Disaster.is_storm() else UITheme.C_DANGER)


func _on_sirens_started() -> void:
	_sirens_on = true
	_siren_time = SIREN_ALERT_TIME
	_siren_panel.visible = true
	_siren_label.text = "ТРЕВОГА! Торнадо приближается — найдите укрытие!"
	_siren_panel.reset_size()
	_layout()
	UITheme.animate_pop(_siren_panel, 0.35)


func _on_sirens_stopped() -> void:
	_sirens_on = false
	_siren_time = -1.0
	_siren_panel.visible = false


func _on_phase_changed(phase: int) -> void:
	if phase == _last_phase:
		return
	_last_phase = phase
	_phase_panel.pivot_offset = _phase_panel.size * 0.5
	var tw := create_tween()
	tw.tween_property(_phase_panel, ^"scale", Vector2(1.08, 1.08), 0.12)
	tw.tween_property(_phase_panel, ^"scale", Vector2.ONE, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_update_shelter()


func _next_message() -> void:
	if _message_queue.is_empty():
		_message_panel.visible = false
		_message_time = 0.0
		return
	var m: Array = _message_queue.pop_front()
	_message_label.text = str(m[0])
	_message_time = float(m[1])
	_message_panel.visible = true
	_message_panel.modulate.a = 1.0
	_layout()
	UITheme.animate_pop(_message_panel, 0.25)


func _update_fps_visibility() -> void:
	_fps_label.visible = Settings.show_fps


# ------------------------------------------------------------------ per frame
func _process(delta: float) -> void:
	_time += delta
	_damage_flash = maxf(_damage_flash - delta * 2.4, 0.0)
	if _session_active and _touch_enabled and PlayerInput.context == PlayerInput.Context.IN_VEHICLE:
		var target := (1.0 if _gas_held else 0.0) - (1.0 if _brake_held else 0.0)
		PlayerInput.throttle_axis = move_toward(PlayerInput.throttle_axis, target, delta * 5.0)
	_info_timer -= delta
	if _info_timer <= 0.0:
		_info_timer = INFO_INTERVAL
		_update_info()
	if Settings.show_fps:
		_fps_timer -= delta
		if _fps_timer <= 0.0:
			_fps_timer = FPS_INTERVAL
			_fps_label.text = "%d FPS · %s" % [Engine.get_frames_per_second(), Settings.get_preset_name(Settings.preset)]
	_update_banners(delta)
	var low_health := clampf((0.35 - _health / _max_health) / 0.35, 0.0, 1.0)
	var target_danger := clampf((_eff_wind - 16.0) / 40.0, 0.0, 1.0) * 0.75 + low_health * 0.45
	_danger = lerpf(_danger, clampf(target_danger, 0.0, 1.0), 1.0 - exp(-delta * 3.0))
	_vignette_mat.set_shader_parameter(&"danger", _danger)
	_vignette_mat.set_shader_parameter(&"flash", _damage_flash)
	_vignette_mat.set_shader_parameter(&"time", _time)


func _update_banners(delta: float) -> void:
	if _message_time > 0.0:
		_message_time -= delta
		if _message_time < 0.4:
			_message_panel.modulate.a = clampf(_message_time / 0.4, 0.0, 1.0)
		if _message_time <= 0.0:
			_next_message()
	if _sirens_on:
		_siren_time -= delta
		var pulse := 0.75 + 0.25 * sin(_time * 7.0)
		_siren_panel.modulate = Color(1.0, pulse, pulse, 1.0)
		if _siren_time <= 0.0 and _siren_label.text.length() > 12:
			_siren_label.text = "Сирены: ищите укрытие"
			_siren_panel.reset_size()
			_layout()


func _focus_position() -> Vector3:
	if is_instance_valid(GameState.focus_node) and GameState.focus_node.is_inside_tree():
		return GameState.focus_node.global_position
	if is_instance_valid(GameState.player) and GameState.player.is_inside_tree():
		return GameState.player.global_position
	var cam := get_viewport().get_camera_3d()
	return cam.global_position if cam != null else Vector3.ZERO


func _update_info() -> void:
	var pos := _focus_position()
	var wind := Wind.get_wind(pos + Vector3(0.0, 1.2, 0.0)).length()
	_wind_shown = lerpf(_wind_shown, wind, 0.5)
	_eff_wind = _wind_shown * (1.0 - _protection)
	_wind_value.text = "%d км/ч" % roundi(Aero.ms_to_kmh(_wind_shown))
	var ef := Aero.ef_rating(_wind_shown)
	if ef >= 0:
		_ef_badge.text = "EF%d" % ef
		_ef_badge.add_theme_stylebox_override(&"normal", UITheme.box(UITheme.ef_color(ef), 10, Color(0, 0, 0, 0), 0, 12.0, 2.0))
		_ef_badge.visible = true
		_wind_value.add_theme_color_override(&"font_color", UITheme.C_TEXT.lerp(UITheme.ef_color(ef), 0.6))
	else:
		_ef_badge.visible = false
		_wind_value.add_theme_color_override(&"font_color", UITheme.C_TEXT)
	_update_tornado(pos)
	_update_phase()


func _update_tornado(pos: Vector3) -> void:
	var src := Wind.get_nearest_source(pos)
	if src == null:
		_compass.set_target(false, 0.0, 0.0, 0.0)
		_distance_label.text = "не видно"
		_distance_label.add_theme_color_override(&"font_color", UITheme.C_TEXT_DIM)
		return
	var to := Vector2(src.global_position.x - pos.x, src.global_position.z - pos.z)
	var dist := to.length()
	var fwd := Vector2(0.0, -1.0)
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		var f3 := -cam.global_basis.z
		var f2 := Vector2(f3.x, f3.z)
		if f2.length_squared() > 0.0001:
			fwd = f2.normalized()
	var rel := fwd.angle_to(to.normalized()) if dist > 0.5 else 0.0
	var core := float(src.call(&"get_core_radius")) if src.has_method(&"get_core_radius") else 100.0
	var influence := float(src.call(&"get_influence_radius")) if src.has_method(&"get_influence_radius") else 600.0
	var danger := clampf(1.0 - (dist - core) / maxf(influence, 1.0), 0.0, 1.0)
	_compass.set_target(true, rel, dist, danger)
	_distance_label.text = ("%.1f км" % (dist / 1000.0)) if dist >= 1000.0 else ("%d м" % roundi(dist))
	_distance_label.add_theme_color_override(&"font_color", UITheme.C_TEXT.lerp(UITheme.C_DANGER, danger))


func _update_phase() -> void:
	var phase := Disaster.phase
	_phase_title.text = GameConst.PHASE_NAMES[clampi(phase, 0, GameConst.PHASE_NAMES.size() - 1)]
	_phase_timer.text = UITheme.format_time(Disaster.elapsed)
	var col := UITheme.C_COOL
	var sub := ""
	match phase:
		GameConst.DisasterPhase.CALM:
			sub = "До шторма: %s" % UITheme.format_time(Disaster.time_until_phase(GameConst.DisasterPhase.STORM_WARNING))
		GameConst.DisasterPhase.STORM_WARNING:
			col = UITheme.C_ACCENT
			sub = "Ищите укрытие! Воронка через %s" % UITheme.format_time(Disaster.time_until_phase(GameConst.DisasterPhase.TORNADO_FORMING))
		GameConst.DisasterPhase.TORNADO_FORMING:
			col = UITheme.C_DANGER
			sub = "Касание земли через %s" % UITheme.format_time(Disaster.time_until_phase(GameConst.DisasterPhase.TORNADO_ACTIVE))
		GameConst.DisasterPhase.TORNADO_ACTIVE:
			col = UITheme.C_DANGER
			sub = "Продержитесь: %s" % UITheme.format_time(Disaster.time_until_phase(GameConst.DisasterPhase.DISSIPATING))
		GameConst.DisasterPhase.DISSIPATING:
			col = UITheme.C_ACCENT
			sub = "Торнадо слабеет: %s" % UITheme.format_time(Disaster.time_until_phase(GameConst.DisasterPhase.AFTERMATH))
		_:
			col = UITheme.C_SUCCESS
			sub = "Буря позади"
	_phase_sub.text = sub
	_phase_timer.add_theme_color_override(&"font_color", col)
	_phase_progress.color = col
	_phase_progress.anchor_right = Disaster.get_phase_progress()
	_phase_progress.offset_right = 0.0
	if _last_phase == -1:
		_last_phase = phase
		_update_shelter()

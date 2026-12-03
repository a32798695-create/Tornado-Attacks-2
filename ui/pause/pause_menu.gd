class_name PauseMenu
extends Control
## In-game pause overlay: «Продолжить», «Настройки» (shared SettingsMenu), «В главное меню»
## (asks for a second tap to confirm). Shows itself on `Events.pause_changed(true)`; runs while
## the tree is paused. The gameplay scene forwards Android back via `handle_back()`.

const SETTINGS_SCENE := preload("res://ui/settings/settings_menu.tscn")

var _panel: PanelContainer
var _margin: MarginContainer
var _info: Label
var _buttons: VBoxContainer
var _resume: UIButton
var _settings_button: UIButton
var _menu_button: UIButton
var _settings: Control = null
var _confirm_exit: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = UITheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	add_child(UITheme.dimmer(0.55))
	add_child(UITheme.side_gradient(0.7, 0.0, 0.6))
	_margin = MarginContainer.new()
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_margin)
	add_child(_margin)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override(&"separation", 22)
	_margin.add_child(col)
	var title := UITheme.outlined(UITheme.label("Пауза", UITheme.FONT_SIZE_HUGE, UITheme.C_TEXT, false), 10)
	title.add_theme_font_override(&"font", UITheme.font_title())
	col.add_child(title)
	_info = UITheme.outlined(UITheme.label("", UITheme.FONT_SIZE_SMALL, UITheme.C_TEXT_DIM), 6)
	col.add_child(_info)
	col.add_child(UITheme.spacer(20))
	_buttons = VBoxContainer.new()
	_buttons.add_theme_constant_override(&"separation", 22)
	_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_buttons)
	_resume = UIButton.create("Продолжить", &"play", UIButton.Kind.PRIMARY, 600.0)
	_resume.pressed.connect(resume)
	_buttons.add_child(_resume)
	_settings_button = UIButton.create("Настройки", &"settings", UIButton.Kind.NORMAL, 600.0)
	_settings_button.pressed.connect(_open_settings)
	_buttons.add_child(_settings_button)
	_menu_button = UIButton.create("В главное меню", &"home", UIButton.Kind.DANGER, 600.0)
	_menu_button.is_back = true
	_menu_button.pressed.connect(_on_menu_pressed)
	_buttons.add_child(_menu_button)
	Events.pause_changed.connect(_on_pause_changed)
	get_viewport().size_changed.connect(func() -> void: UITheme.apply_safe_margins(_margin, 96.0))
	UITheme.apply_safe_margins(_margin, 96.0)


func _on_pause_changed(paused: bool) -> void:
	if paused:
		_open()
	else:
		_hide()


func _open() -> void:
	visible = true
	_confirm_exit = false
	_menu_button.text = "В главное меню"
	_margin.modulate.a = 1.0
	var phase_name := GameConst.PHASE_NAMES[clampi(Disaster.phase, 0, GameConst.PHASE_NAMES.size() - 1)]
	_info.text = "%s  ·  %s  ·  графика: %s" % [phase_name, UITheme.format_time(Disaster.elapsed), Settings.get_preset_name(Settings.preset)]
	modulate.a = 0.0
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(self, ^"modulate:a", 1.0, 0.18)
	var i := 0
	for b in _buttons.get_children():
		UITheme.animate_appear(b as Control, 0.04 * i, Vector2(-60, 0), 0.32)
		i += 1
	if not PlayerInput.use_touch_controls():
		_resume.grab_focus.call_deferred()


func _hide() -> void:
	if _settings != null:
		_settings.queue_free()
		_settings = null
	visible = false


## Resume gameplay (also used by the back button / Esc).
func resume() -> void:
	if GameState.mode == GameState.Mode.PAUSED:
		GameState.set_paused(false)


## Android back / Esc: close settings first, otherwise resume.
func handle_back() -> void:
	if not visible:
		return
	if _settings != null:
		if not bool(_settings.call(&"is_closing")):
			_settings.call(&"close")
		return
	UITheme.play_click(true)
	resume()


func is_open() -> bool:
	return visible


func _open_settings() -> void:
	if _settings != null:
		return
	_settings = SETTINGS_SCENE.instantiate() as Control
	add_child(_settings)
	_settings.connect(&"closed", _on_settings_closed)
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_margin, ^"modulate:a", 0.0, 0.15)


func _on_settings_closed() -> void:
	_settings = null
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_margin, ^"modulate:a", 1.0, 0.2)
	if not PlayerInput.use_touch_controls():
		_settings_button.grab_focus()


func _on_menu_pressed() -> void:
	if not _confirm_exit:
		_confirm_exit = true
		_menu_button.text = "Точно выйти? Нажмите ещё раз"
		return
	GameState.go_to_main_menu()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed(&"pause"):
		handle_back()
		get_viewport().set_input_as_handled()

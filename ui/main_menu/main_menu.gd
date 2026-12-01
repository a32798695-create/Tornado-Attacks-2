extends Control
## Main menu — the project's main scene.
##
## Left-aligned composition over the live 3D storm background: wind-shaken title, «Играть»,
## «Настройки» and (desktop only) «Выход». Settings open as an overlay (shared with the pause
## menu). Android back closes the overlay or quits.

const BACKGROUND_SCENE := preload("res://ui/main_menu/menu_background.tscn")
const SETTINGS_SCENE := preload("res://ui/settings/settings_menu.tscn")
const VERSION_TEXT := "v%s"

var _background: Node3D
var _margin: MarginContainer
var _title: WindTitle
var _subtitle_row: HBoxContainer
var _buttons_box: VBoxContainer
var _play_button: UIButton
var _settings_button: UIButton
var _exit_button: UIButton
var _status: Label
var _settings: Control = null
var _fade: ColorRect
var _leaving: bool = false


func _ready() -> void:
	theme = UITheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameState.mode = GameState.Mode.MENU
	get_tree().paused = false
	PlayerInput.context = PlayerInput.Context.MENU
	PlayerInput.set_mouse_captured(false)
	_background = BACKGROUND_SCENE.instantiate() as Node3D
	add_child(_background)
	_build_ui()
	get_viewport().size_changed.connect(_apply_safe_area)
	Events.quality_changed.connect(func(_p: int) -> void: _update_status())
	_title.strong_gust.connect(_on_strong_gust)
	_apply_safe_area()
	_update_status()
	_intro_animation()
	if str(GameState.debug_args.get("menu", "")) == "settings":
		_open_settings.call_deferred()
	elif not PlayerInput.use_touch_controls():
		_play_button.grab_focus.call_deferred()


func _build_ui() -> void:
	add_child(UITheme.side_gradient(0.82, 0.0, 0.66))
	_margin = MarginContainer.new()
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_margin)
	add_child(_margin)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.add_theme_constant_override(&"separation", 0)
	_margin.add_child(col)

	_title = WindTitle.new()
	col.add_child(_title)

	_subtitle_row = HBoxContainer.new()
	_subtitle_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_subtitle_row.add_theme_constant_override(&"separation", 18)
	var bar := ColorRect.new()
	bar.color = UITheme.C_ACCENT
	bar.custom_minimum_size = Vector2(64, 6)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_subtitle_row.add_child(bar)
	var sub := UITheme.outlined(UITheme.label("Выживите в эпицентре торнадо EF5", 34, UITheme.C_TEXT_DIM), 6)
	_subtitle_row.add_child(sub)
	col.add_child(_subtitle_row)
	col.add_child(UITheme.spacer(56))

	_buttons_box = VBoxContainer.new()
	_buttons_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_buttons_box.add_theme_constant_override(&"separation", 22)
	col.add_child(_buttons_box)
	_play_button = UIButton.create("Играть", &"play", UIButton.Kind.PRIMARY, 560.0)
	_play_button.pressed.connect(_on_play)
	_buttons_box.add_child(_play_button)
	_settings_button = UIButton.create("Настройки", &"settings", UIButton.Kind.NORMAL, 560.0)
	_settings_button.pressed.connect(_open_settings)
	_buttons_box.add_child(_settings_button)
	if _is_desktop():
		_exit_button = UIButton.create("Выход", &"exit", UIButton.Kind.GHOST, 560.0)
		_exit_button.is_back = true
		_exit_button.pressed.connect(_on_exit)
		_buttons_box.add_child(_exit_button)

	var filler := Control.new()
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	filler.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(filler)
	_status = UITheme.outlined(UITheme.label("", UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM), 4)
	col.add_child(_status)

	_fade = ColorRect.new()
	_fade.color = Color(0.0, 0.0, 0.0, 1.0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_fade)
	add_child(_fade)


func _intro_animation() -> void:
	var tw := create_tween()
	tw.tween_property(_fade, ^"color:a", 0.0, 0.9).set_trans(Tween.TRANS_SINE)
	UITheme.animate_appear(_subtitle_row, 0.55, Vector2(-40, 0))
	var i := 0
	for b in _buttons_box.get_children():
		UITheme.animate_appear(b as Control, 0.75 + 0.09 * i, Vector2(-80, 0), 0.5)
		i += 1
	UITheme.animate_appear(_status, 1.2, Vector2(0, 20))


func _apply_safe_area() -> void:
	UITheme.apply_safe_margins(_margin, 96.0)


func _update_status() -> void:
	var parts: Array[String] = []
	parts.append("Графика: %s" % Settings.get_preset_name(Settings.preset))
	parts.append(Settings.get_renderer_display_name(Settings.get_running_renderer()))
	parts.append(VERSION_TEXT % str(ProjectSettings.get_setting("application/config/version", "0.1.0")))
	_status.text = "  ·  ".join(parts)


func _is_desktop() -> bool:
	return not OS.has_feature("mobile") and not OS.has_feature("web")


func _on_strong_gust(strength: float) -> void:
	# the whole button column flinches a little with strong gusts
	var tw := _buttons_box.create_tween()
	var push := 10.0 * strength
	tw.tween_property(_buttons_box, ^"position:x", push, 0.12).as_relative().set_trans(Tween.TRANS_SINE)
	tw.tween_property(_buttons_box, ^"position:x", -push, 0.6).as_relative().set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


func _on_play() -> void:
	if _leaving:
		return
	_leaving = true
	_set_buttons_disabled(true)
	var tw := create_tween()
	tw.tween_property(_fade, ^"color:a", 1.0, 0.4).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(GameState.start_new_game)


func _on_exit() -> void:
	if _leaving:
		return
	_leaving = true
	_set_buttons_disabled(true)
	var tw := create_tween()
	tw.tween_property(_fade, ^"color:a", 1.0, 0.3)
	tw.tween_callback(GameState.quit_game)


func _set_buttons_disabled(value: bool) -> void:
	for b in _buttons_box.get_children():
		(b as Button).disabled = value


func _open_settings() -> void:
	if _settings != null:
		return
	_settings = SETTINGS_SCENE.instantiate() as Control
	add_child(_settings)
	_settings.connect(&"closed", _on_settings_closed)
	var tw := create_tween()
	tw.tween_property(_margin, ^"modulate:a", 0.0, 0.2)


func _on_settings_closed() -> void:
	_settings = null
	_update_status()
	var tw := create_tween()
	tw.tween_property(_margin, ^"modulate:a", 1.0, 0.25)
	if not PlayerInput.use_touch_controls():
		_settings_button.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if _settings != null and event.is_action_pressed(&"pause"):
		_settings.call(&"close")
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if _settings != null:
			_settings.call(&"close")
		elif not _leaving:
			_on_exit()

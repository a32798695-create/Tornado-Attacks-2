class_name SettingsMenu
extends Control
## Settings overlay shared by the main menu and the pause menu.
##
## Tabs: «Графика» (4 preset cards with what each changes, «Рекомендуется» badge, immediate apply,
## restart notice when the renderer must change), «Звук» (master / sfx / ambience / ui sliders),
## «Управление» (look sensitivity, invert Y, FPS counter). Everything persists through Settings.
## Works while the tree is paused. Emits `closed` after the close animation.

signal closed

const TAB_NAMES: Array[String] = ["Графика", "Звук", "Управление"]
const VOLUME_ROWS: Array[Array] = [
	[&"master", "Общая громкость"],
	[&"sfx", "Эффекты"],
	[&"ambience", "Окружение и погода"],
	[&"ui", "Интерфейс"],
]

var _margin: MarginContainer
var _panel: PanelContainer
var _tab_buttons: Array[UIButton] = []
var _pages: Array[Control] = []
var _scroll: ScrollContainer
var _cards: Array[PresetCard] = []
var _notice: PanelContainer
var _notice_label: Label
var _restart_button: UIButton
var _renderer_label: Label
var _sens_value: Label
var _volume_labels := {}
var _current_tab: int = 0
var _closing: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = UITheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(UITheme.dimmer(0.66))
	_margin = MarginContainer.new()
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_margin)
	add_child(_margin)
	UITheme.apply_safe_margins(_margin, 56.0)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override(&"panel", UITheme.panel_box(0.94))
	_margin.add_child(_panel)
	var root := VBoxContainer.new()
	root.add_theme_constant_override(&"separation", 20)
	_panel.add_child(root)
	root.add_child(_build_header())
	root.add_child(_build_tabs())
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(_scroll)
	var pages := VBoxContainer.new()
	pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(pages)
	_pages.append(_build_graphics_page())
	_pages.append(_build_audio_page())
	_pages.append(_build_controls_page())
	for p in _pages:
		pages.add_child(p)
	_select_tab(0, false)
	Events.quality_changed.connect(_on_quality_changed)
	get_viewport().size_changed.connect(func() -> void: UITheme.apply_safe_margins(_margin, 56.0))
	_panel.resized.connect(func() -> void: _panel.pivot_offset = _panel.size * 0.5, CONNECT_ONE_SHOT)
	UITheme.animate_pop(_panel)


# ------------------------------------------------------------------ layout
func _build_header() -> Control:
	var head := HBoxContainer.new()
	head.add_theme_constant_override(&"separation", 24)
	var title := UITheme.label("Настройки", UITheme.FONT_SIZE_BIG + 8, UITheme.C_TEXT, true)
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(title)
	head.add_child(UITheme.hspacer())
	var back := UIButton.create("Назад", &"back", UIButton.Kind.GHOST, 300.0)
	back.custom_minimum_size.y = 96.0
	back.is_back = true
	back.pressed.connect(close)
	head.add_child(back)
	return head


func _build_tabs() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	for i in TAB_NAMES.size():
		var b := UIButton.create(TAB_NAMES[i], &"", UIButton.Kind.GHOST, 280.0)
		b.custom_minimum_size.y = 96.0
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.pressed.connect(_select_tab.bind(i, true))
		row.add_child(b)
		_tab_buttons.append(b)
	return row


func _build_graphics_page() -> Control:
	var page := VBoxContainer.new()
	page.add_theme_constant_override(&"separation", 18)
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var info := HBoxContainer.new()
	info.add_child(UITheme.label("Качество графики", UITheme.FONT_SIZE, UITheme.C_TEXT, true))
	info.add_child(UITheme.hspacer())
	_renderer_label = UITheme.label("", UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM)
	_renderer_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.add_child(_renderer_label)
	page.add_child(info)
	var cards := HBoxContainer.new()
	cards.add_theme_constant_override(&"separation", 18)
	cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var rec := Settings.detect_recommended_preset()
	for p in GameConst.QualityPreset.size():
		var card := PresetCard.create(p, p == rec)
		card.selected.connect(_on_preset_selected)
		cards.add_child(card)
		_cards.append(card)
	page.add_child(cards)

	_notice = PanelContainer.new()
	_notice.add_theme_stylebox_override(&"panel", UITheme.box(Color(0.25, 0.14, 0.03, 0.9), 16, UITheme.C_ACCENT, 2, 26.0, 16.0))
	var nrow := HBoxContainer.new()
	nrow.add_theme_constant_override(&"separation", 24)
	_notice.add_child(nrow)
	_notice_label = UITheme.label("", UITheme.FONT_SIZE_SMALL, UITheme.C_TEXT)
	_notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notice_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	nrow.add_child(_notice_label)
	_restart_button = UIButton.create("Перезапустить", &"restart", UIButton.Kind.PRIMARY, 380.0)
	_restart_button.custom_minimum_size.y = 96.0
	_restart_button.pressed.connect(Settings.restart_game)
	nrow.add_child(_restart_button)
	page.add_child(_notice)
	_refresh_graphics()
	return page


func _build_audio_page() -> Control:
	var page := VBoxContainer.new()
	page.add_theme_constant_override(&"separation", 14)
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for row_def in VOLUME_ROWS:
		var channel: StringName = row_def[0]
		var value_label := UITheme.label("", UITheme.FONT_SIZE, UITheme.C_ACCENT, true)
		_volume_labels[channel] = value_label
		page.add_child(_slider_row(row_def[1], 0.0, 1.0, 0.01, Settings.get_volume(channel), value_label,
			func(v: float) -> void:
				Settings.set_volume(channel, v)
				value_label.text = "%d %%" % roundi(v * 100.0)))
		value_label.text = "%d %%" % roundi(Settings.get_volume(channel) * 100.0)
	var hint := UITheme.label("Звук синтезируется в реальном времени: громкость меняется сразу.", UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(hint)
	return page


func _build_controls_page() -> Control:
	var page := VBoxContainer.new()
	page.add_theme_constant_override(&"separation", 14)
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sens_value = UITheme.label("", UITheme.FONT_SIZE, UITheme.C_ACCENT, true)
	page.add_child(_slider_row("Чувствительность обзора", 0.2, 3.0, 0.05, Settings.look_sensitivity, _sens_value,
		func(v: float) -> void:
			Settings.set_look_sensitivity(v)
			_sens_value.text = "%.2f×" % v))
	_sens_value.text = "%.2f×" % Settings.look_sensitivity
	var invert := UIToggle.create("Инверсия оси Y", Settings.invert_y)
	invert.toggled.connect(func(on: bool) -> void: Settings.set_invert_y(on))
	page.add_child(invert)
	var fps := UIToggle.create("Показывать FPS", Settings.show_fps)
	fps.toggled.connect(func(on: bool) -> void: Settings.set_show_fps(on))
	page.add_child(fps)
	var hint_text := "Сенсорное управление: левая половина экрана — движение, правая — обзор камеры."
	if not OS.has_feature("mobile"):
		hint_text += "\nКлавиатура: WASD — движение, Shift — бег, Пробел — прыжок/ручник, E — действие, V — камера, H — сигнал, Esc — пауза."
	var hint := UITheme.label(hint_text, UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(hint)
	return page


func _slider_row(title: String, min_v: float, max_v: float, step: float, value: float, value_label: Label, on_change: Callable) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(&"panel", UITheme.box(Color(UITheme.C_PANEL_LIGHT, 0.55), 14, Color(0, 0, 0, 0), 0, 30.0, 10.0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 28)
	panel.add_child(row)
	var l := UITheme.label(title, UITheme.FONT_SIZE, UITheme.C_TEXT)
	l.custom_minimum_size = Vector2(420, 76)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.custom_minimum_size = Vector2(300, 60)
	s.value_changed.connect(on_change)
	s.drag_ended.connect(func(_changed: bool) -> void: Audio.play_ui(&"ui_click"))
	row.add_child(s)
	value_label.custom_minimum_size = Vector2(130, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(value_label)
	return panel


# ------------------------------------------------------------------ behaviour
func _select_tab(index: int, animate: bool) -> void:
	_current_tab = index
	for i in _pages.size():
		_pages[i].visible = i == index
		_tab_buttons[i].set_kind(UIButton.Kind.PRIMARY if i == index else UIButton.Kind.GHOST)
	_scroll.scroll_vertical = 0
	if animate:
		UITheme.animate_appear(_pages[index], 0.0, Vector2(0, 24), 0.3)


func _on_preset_selected(p: int) -> void:
	if p == Settings.preset:
		return
	Settings.set_preset(p, true)


func _on_quality_changed(_preset: int) -> void:
	_refresh_graphics()


func _refresh_graphics() -> void:
	for c in _cards:
		c.set_selected(c.preset == Settings.preset)
	var running := Settings.get_running_renderer()
	_renderer_label.text = "Рендерер сейчас: %s · рекомендуется: %s" % [
		Settings.get_renderer_display_name(running), Settings.get_preset_name(Settings.detect_recommended_preset())]
	var restart := Settings.needs_restart()
	_notice.visible = restart
	if restart:
		var wanted := Settings.get_renderer_display_name(str(Settings.q(&"renderer")))
		var msg := "Пресет «%s» использует рендерер %s. Объёмный туман, отражения и тени заработают после перезапуска игры; остальное уже применено." % [
			Settings.get_preset_name(Settings.preset), wanted]
		if not Settings.can_restart_automatically():
			msg += " Закройте игру и откройте её снова."
		_notice_label.text = msg
		_restart_button.visible = Settings.can_restart_automatically()


## Saves and closes with an animation, then emits `closed` and frees itself.
func close() -> void:
	if _closing:
		return
	_closing = true
	Settings.save_settings()
	var tw := create_tween().set_parallel(true)
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(self, ^"modulate:a", 0.0, 0.18)
	tw.tween_property(_panel, ^"scale", Vector2(0.96, 0.96), 0.18)
	tw.chain().tween_callback(func() -> void:
		closed.emit()
		queue_free())


func is_closing() -> bool:
	return _closing

class_name ResultScreen
extends Control
## End-of-session screen driven by `Events.game_session_ended`: «Вы выжили!» / «Вы погибли»,
## animated statistics from GameState.stats and «Ещё раз» / «В меню».

const DEATH_CAUSES := {
	&"debris": "Вас сразил летящий обломок",
	&"wind": "Вас подхватил ураганный ветер",
	&"tornado": "Вас затянуло в воронку торнадо",
	&"fall": "Смертельное падение",
	&"impact": "Смертельный удар",
	&"crush": "Вас придавило обломками",
	&"collapse": "Здание обрушилось",
	&"vehicle": "Авария",
	&"drown": "Вы утонули",
	&"electric": "Удар током от оборванных проводов",
}

var _victory: bool = false
var _stats: Dictionary = {}
var _margin: MarginContainer
var _content: VBoxContainer
var _buttons: HBoxContainer
var _value_labels: Array[Label] = []
var _value_targets: Array[float] = []
var _value_formats: Array[Callable] = []
var _count_t: float = 0.0
var _counting: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = UITheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


## Builds and shows the screen for a finished session.
func show_result(victory: bool, stats: Dictionary) -> void:
	_victory = victory
	_stats = stats
	for c in get_children():
		c.queue_free()
	_value_labels.clear()
	_value_targets.clear()
	_value_formats.clear()
	_build()
	visible = true
	modulate.a = 0.0
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(self, ^"modulate:a", 1.0, 0.5)
	var i := 0
	for c in _content.get_children():
		UITheme.animate_appear(c as Control, 0.15 + 0.08 * i, Vector2(-50, 0), 0.45)
		i += 1
	_count_t = -0.6
	_counting = true
	Audio.play_ui(&"ui_toggle")


func _build() -> void:
	var tint := Color(0.0, 0.08, 0.03, 0.55) if _victory else Color(0.12, 0.0, 0.0, 0.6)
	var dim := UITheme.dimmer(0.0)
	dim.color = tint
	add_child(dim)
	add_child(UITheme.side_gradient(0.85, 0.15, 0.75))
	_margin = MarginContainer.new()
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.full_rect(_margin)
	add_child(_margin)
	UITheme.apply_safe_margins(_margin, 96.0)
	_content = VBoxContainer.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_content.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_content.add_theme_constant_override(&"separation", 18)
	_margin.add_child(_content)

	var title := UITheme.outlined(UITheme.label("Вы выжили!" if _victory else "Вы погибли", 110,
		UITheme.C_SUCCESS if _victory else UITheme.C_DANGER), 12)
	title.add_theme_font_override(&"font", UITheme.font_title())
	_content.add_child(title)
	var subtitle := "Торнадо рассеялось. Город в руинах, но вы живы." if _victory else _death_text()
	_content.add_child(UITheme.outlined(UITheme.label(subtitle, UITheme.FONT_SIZE, UITheme.C_TEXT_DIM), 6))
	_content.add_child(UITheme.spacer(10))

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override(&"h_separation", 18)
	grid.add_theme_constant_override(&"v_separation", 18)
	_content.add_child(grid)
	var max_wind := float(_stats.get("max_wind_survived", 0.0))
	var closest := float(_stats.get("closest_approach", INF))
	_add_stat(grid, "Время выживания", float(_stats.get("survival_time", 0.0)), func(v: float) -> String: return UITheme.format_time(v))
	_add_stat(grid, "Разрушено зданий", float(_stats.get("buildings_destroyed", 0)), func(v: float) -> String: return str(roundi(v)))
	_add_stat(grid, "Жертвы", float(_stats.get("casualties", 0)), func(v: float) -> String: return str(roundi(v)))
	_add_stat(grid, "Макс. ветер рядом с вами", max_wind, func(v: float) -> String:
		var ef := Aero.ef_rating(v)
		return "%d км/ч%s" % [roundi(Aero.ms_to_kmh(v)), ("  · EF%d" % ef) if ef >= 0 else ""])
	if is_inf(closest):
		_add_stat(grid, "Ближе всего к воронке", 0.0, func(_v: float) -> String: return "—")
	else:
		_add_stat(grid, "Ближе всего к воронке", closest, func(v: float) -> String: return "%d м" % roundi(v))
	_add_stat(grid, "Пройдено", float(_stats.get("distance_travelled", 0.0)), func(v: float) -> String:
		return ("%.1f км" % (v / 1000.0)) if v >= 1000.0 else ("%d м" % roundi(v)))

	_content.add_child(UITheme.spacer(16))
	_buttons = HBoxContainer.new()
	_buttons.add_theme_constant_override(&"separation", 22)
	_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(_buttons)
	var again := UIButton.create("Ещё раз", &"restart", UIButton.Kind.PRIMARY, 460.0)
	again.pressed.connect(GameState.restart_game)
	_buttons.add_child(again)
	var menu := UIButton.create("В меню", &"home", UIButton.Kind.NORMAL, 400.0)
	menu.is_back = true
	menu.pressed.connect(GameState.go_to_main_menu)
	_buttons.add_child(menu)
	if not PlayerInput.use_touch_controls():
		again.grab_focus.call_deferred()


func _add_stat(grid: GridContainer, title: String, value: float, fmt: Callable) -> void:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.custom_minimum_size = Vector2(400, 0)
	p.add_theme_stylebox_override(&"panel", UITheme.box(Color(UITheme.C_PANEL, 0.82), 16, Color(1, 1, 1, 0.07), 2, 26.0, 16.0))
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	v.add_child(UITheme.label(title, UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM))
	var val := UITheme.label(fmt.call(0.0), UITheme.FONT_SIZE_BIG, UITheme.C_ACCENT if _victory else UITheme.C_TEXT, true)
	v.add_child(val)
	grid.add_child(p)
	_value_labels.append(val)
	_value_targets.append(value)
	_value_formats.append(fmt)


func _death_text() -> String:
	var cause: StringName = StringName(str(_stats.get("death_cause", "")))
	return DEATH_CAUSES.get(cause, "Смертельные травмы во время бури")


func _process(delta: float) -> void:
	if not _counting:
		return
	_count_t += delta
	var k := ease(clampf(_count_t / 1.4, 0.0, 1.0), 0.35)
	for i in _value_labels.size():
		_value_labels[i].text = str(_value_formats[i].call(_value_targets[i] * k))
	if _count_t >= 1.4:
		_counting = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and visible:
		GameState.go_to_main_menu()

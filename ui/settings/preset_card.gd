class_name PresetCard
extends PanelContainer
## One graphics preset card: name, tagline, «Рекомендуется» badge, list of what it changes.
## Tap selects it (ignored if the finger dragged, so the parent ScrollContainer can scroll).

signal selected(preset: int)

var preset: int = 0
var recommended: bool = false
var _is_selected: bool = false
var _press_pos: Vector2 = Vector2.INF
var _title: Label
var _state_pill: Label
var _style_normal: StyleBoxFlat
var _style_selected: StyleBoxFlat
const DRAG_TOLERANCE := 24.0


static func create(p: int, is_recommended: bool) -> PresetCard:
	var c := PresetCard.new()
	c.preset = p
	c.recommended = is_recommended
	return c


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(300, 0)
	_style_normal = UITheme.box(Color(UITheme.C_PANEL_LIGHT, 0.7), 18, Color(1, 1, 1, 0.08), 2, 26.0, 22.0)
	_style_selected = UITheme.box(Color(0.17, 0.13, 0.08, 0.95), 18, UITheme.C_ACCENT, 4, 26.0, 22.0)
	_style_selected.shadow_color = Color(UITheme.C_ACCENT, 0.25)
	_style_selected.shadow_size = 16
	add_theme_stylebox_override(&"panel", _style_normal)

	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override(&"separation", 6)
	add_child(v)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(head)
	_title = UITheme.label(Settings.get_preset_name(preset), 42, UITheme.C_TEXT, true)
	head.add_child(_title)
	head.add_child(UITheme.hspacer())
	if recommended:
		var badge := _pill("Рекомендуется", UITheme.C_COOL)
		badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(badge)
	var tag := UITheme.label(Settings.get_preset_tagline(preset), UITheme.FONT_SIZE_TINY, UITheme.C_TEXT_DIM)
	tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(tag)
	var sep := ColorRect.new()
	sep.color = Color(1, 1, 1, 0.1)
	sep.custom_minimum_size = Vector2(0, 2)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(UITheme.spacer(4))
	v.add_child(sep)
	v.add_child(UITheme.spacer(4))
	for line in Settings.get_preset_summary(preset):
		var l := UITheme.label("•  " + line, UITheme.FONT_SIZE_TINY, UITheme.C_TEXT)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(l)
	v.add_child(UITheme.spacer(8))
	_state_pill = _pill("Выбрано", UITheme.C_ACCENT)
	_state_pill.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(_state_pill)
	_refresh()


func _pill(text: String, col: Color) -> Label:
	var l := UITheme.label(text, UITheme.FONT_SIZE_TINY, Color(0.05, 0.05, 0.06), true)
	var sb := UITheme.box(col, 20, Color(0, 0, 0, 0), 0, 16.0, 4.0)
	l.add_theme_stylebox_override(&"normal", sb)
	l.add_theme_constant_override(&"shadow_offset_y", 0)
	l.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0))
	return l


func set_selected(value: bool) -> void:
	_is_selected = value
	if is_inside_tree():
		_refresh()


func _refresh() -> void:
	add_theme_stylebox_override(&"panel", _style_selected if _is_selected else _style_normal)
	_state_pill.modulate.a = 1.0 if _is_selected else 0.0
	_title.add_theme_color_override(&"font_color", UITheme.C_ACCENT if _is_selected else UITheme.C_TEXT)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			_press_pos = mb.global_position
			scale = Vector2(0.98, 0.98)
			pivot_offset = size * 0.5
		else:
			scale = Vector2.ONE
			if _press_pos != Vector2.INF and mb.global_position.distance_to(_press_pos) < DRAG_TOLERANCE \
					and Rect2(Vector2.ZERO, size).has_point(mb.position):
				Audio.play_ui(&"ui_click")
				selected.emit(preset)
			_press_pos = Vector2.INF
	elif event is InputEventMouseMotion and _press_pos != Vector2.INF:
		if (event as InputEventMouseMotion).global_position.distance_to(_press_pos) >= DRAG_TOLERANCE:
			_press_pos = Vector2.INF
			scale = Vector2.ONE

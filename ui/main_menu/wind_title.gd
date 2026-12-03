class_name WindTitle
extends Control
## The big main-menu title whose letters are shaken by the wind.
##
## Each glyph is a damped spring (offset + rotation around its baseline) driven by
## `Wind.get_ambient_wind()` at the menu camera, with per-letter turbulence. Gust waves sweep
## across the title from left to right; occasional strong gusts shake the letters hard.
## Lightning flashes briefly light the letters up.

signal strong_gust(strength: float)

var lines: PackedStringArray = PackedStringArray(["Tornado", "Attacks"])
var line_colors: Array[Color] = [UITheme.C_TEXT, UITheme.C_ACCENT]
var font_size: int = 150
var letter_spacing: float = 5.0
var line_height_factor: float = 0.9
var outline_size: int = 12

const SPRING_K := 95.0
const SPRING_D := 9.5
const ROT_K := 70.0
const ROT_D := 8.0
const GUST_SPEED := 2300.0
const GUST_WIDTH := 90.0


class Glyph:
	var ch: String = ""
	var base: Vector2 = Vector2.ZERO
	var width: float = 0.0
	var line: int = 0
	var offset: Vector2 = Vector2.ZERO
	var vel: Vector2 = Vector2.ZERO
	var rot: float = 0.0
	var rot_vel: float = 0.0
	var phase: float = 0.0
	var appear: float = 0.0
	var gust_id: int = -1


var _glyphs: Array[Glyph] = []
var _font: Font
var _noise := FastNoiseLite.new()
var _time: float = 0.0
var _wind_level: float = 0.3
var _wind_avg: float = 8.0
var _gust_timer: float = 2.5
var _gust_active: bool = false
var _gust_front: float = 0.0
var _gust_strength: float = 0.0
var _gust_id: int = 0
var _gust_streaks: PackedFloat32Array = PackedFloat32Array()
var _gust_cooldown: float = 0.0
var _flash: float = 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = UITheme.font_title()
	_noise.seed = 9137
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.35
	_rng.randomize()
	_layout()
	Events.lightning_flash.connect(func(intensity: float) -> void: _flash = maxf(_flash, clampf(intensity, 0.0, 1.0)))
	Events.lightning_strike.connect(func(_pos: Vector3, intensity: float) -> void:
		_flash = maxf(_flash, clampf(intensity, 0.0, 1.0))
		_start_gust(0.55 + 0.4 * clampf(intensity, 0.0, 1.0)))


func _layout() -> void:
	_glyphs.clear()
	var ascent := _font.get_ascent(font_size)
	var line_h := _font.get_height(font_size) * line_height_factor
	var max_w := 0.0
	var order := 0
	for li in lines.size():
		var text: String = lines[li]
		var x := 0.0
		for i in text.length():
			var ch := text[i]
			var w := _font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			if ch != " ":
				var g := Glyph.new()
				g.ch = ch
				g.base = Vector2(x, ascent + li * line_h)
				g.width = w
				g.line = li
				g.phase = float(order) * 1.37 + float(li) * 5.1
				g.appear = -float(order) * 0.055
				_glyphs.append(g)
				order += 1
			x += w + letter_spacing
		max_w = maxf(max_w, x)
	custom_minimum_size = Vector2(max_w + 60.0, line_h * float(lines.size()) + _font.get_descent(font_size) + 10.0)


func _process(delta: float) -> void:
	var dt := minf(delta, 1.0 / 30.0)
	_time += dt
	var speed := _sample_wind_speed()
	_wind_avg = lerpf(_wind_avg, speed, 1.0 - exp(-dt * 0.4))
	_wind_level = lerpf(_wind_level, clampf(speed / 22.0, 0.05, 1.3), 1.0 - exp(-dt * 2.5))
	_flash = maxf(_flash - dt * 2.2, 0.0)
	_update_gusts(dt, speed)
	for g in _glyphs:
		_step_glyph(g, dt)
	queue_redraw()


func _sample_wind_speed() -> float:
	var cam := GameState.active_camera
	var pos := cam.global_position if is_instance_valid(cam) and cam.is_inside_tree() else Vector3.ZERO
	return Wind.get_ambient_wind(pos).length()


func _update_gusts(dt: float, speed: float) -> void:
	_gust_cooldown = maxf(_gust_cooldown - dt, 0.0)
	_gust_timer -= dt
	if _gust_timer <= 0.0:
		_gust_timer = _rng.randf_range(4.0, 9.5)
		var strong := _rng.randf() < 0.35
		_start_gust((_rng.randf_range(0.8, 1.15) if strong else _rng.randf_range(0.3, 0.55)) * (0.6 + _wind_level * 0.6))
	elif speed - _wind_avg > 5.0 and _gust_cooldown <= 0.0:
		_start_gust(clampf((speed - _wind_avg) / 12.0, 0.35, 1.1))
	if _gust_active:
		_gust_front += GUST_SPEED * dt * (0.8 + _gust_strength * 0.4)
		if _gust_front > size.x + GUST_WIDTH * 4.0:
			_gust_active = false


func _start_gust(strength: float) -> void:
	if _gust_active and strength < _gust_strength:
		return
	_gust_active = true
	_gust_strength = strength
	_gust_front = -GUST_WIDTH * 2.0
	_gust_id += 1
	_gust_cooldown = 2.0
	_gust_streaks.resize(10)
	for i in 5:
		_gust_streaks[i * 2] = _rng.randf_range(0.05, 0.95)
		_gust_streaks[i * 2 + 1] = _rng.randf_range(120.0, 340.0)
	if strength > 0.75:
		strong_gust.emit(strength)


func _step_glyph(g: Glyph, dt: float) -> void:
	g.appear = minf(g.appear + dt * 2.6, 1.0)
	var n1 := _noise.get_noise_2d(_time * 1.6 + g.phase, float(g.line) * 11.0)
	var n2 := _noise.get_noise_2d(g.phase * 3.1, _time * 2.2 + 40.0)
	var amp := 2.0 + 9.0 * _wind_level
	var target := Vector2(n1 * amp + 5.0 * _wind_level, n2 * amp * 0.45 - 1.5 * _wind_level)
	var target_rot := deg_to_rad(n1 * (0.8 + 4.5 * _wind_level) + 2.2 * _wind_level)
	if _gust_active and g.gust_id != _gust_id:
		var cx := g.base.x + g.width * 0.5
		if absf(cx - _gust_front) < GUST_WIDTH:
			g.gust_id = _gust_id
			var s := _gust_strength * _rng.randf_range(0.7, 1.25)
			g.vel += Vector2(1.0, _rng.randf_range(-0.6, -0.1)) * 820.0 * s
			g.rot_vel += 10.0 * s * _rng.randf_range(0.5, 1.2)
	g.vel += ((target - g.offset) * SPRING_K - g.vel * SPRING_D) * dt
	g.offset += g.vel * dt
	g.rot_vel += ((target_rot - g.rot) * ROT_K - g.rot_vel * ROT_D) * dt
	g.rot += g.rot_vel * dt


func _draw() -> void:
	# gust streaks behind the letters
	if _gust_active:
		for i in _gust_streaks.size() / 2:
			var y := _gust_streaks[i * 2] * size.y
			var length := _gust_streaks[i * 2 + 1] * (0.6 + _gust_strength)
			var x1 := _gust_front + 40.0 - float(i) * 30.0
			draw_line(Vector2(x1 - length, y), Vector2(x1, y), Color(0.85, 0.9, 1.0, 0.1 * _gust_strength), 3.0, true)
	var flash_col := Color(0.82, 0.9, 1.0)
	for g in _glyphs:
		if g.appear <= 0.0:
			continue
		var a := ease(g.appear, 0.4)
		var pivot := g.base + Vector2(g.width * 0.5, 0.0)
		var drop := (1.0 - a) * -70.0
		draw_set_transform(pivot + g.offset + Vector2(0.0, drop), g.rot, Vector2.ONE * lerpf(1.25, 1.0, a))
		var p := Vector2(-g.width * 0.5, 0.0)
		var col: Color = line_colors[mini(g.line, line_colors.size() - 1)]
		col = col.lerp(flash_col, _flash * 0.6)
		draw_char(_font, p + Vector2(6.0, 9.0), g.ch, font_size, Color(0, 0, 0, 0.45 * a))
		draw_char_outline(_font, p, g.ch, font_size, outline_size, Color(0.02, 0.02, 0.035, 0.92 * a))
		draw_char(_font, p, g.ch, font_size, Color(col, a))
	draw_set_transform(Vector2.ZERO)


## Current wind level 0..~1.3 used by the menu for secondary motion.
func get_wind_level() -> float:
	return _wind_level

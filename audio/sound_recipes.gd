class_name SoundRecipes
extends RefCounted
## Synthesis recipes for every sound id of docs/ARCHITECTURE.md §7 (Agent 8).
## Each recipe returns a finished, normalised mono float buffer; SoundBank packs it into an
## AudioStreamWAV. Everything is deterministic (seeded by the id) and thread-safe.


static func render(id: StringName, fs: int) -> PackedFloat32Array:
	var sd := SynthDSP.seed_of(id)
	match id:
		&"ui_click": return ui_click(fs, sd)
		&"ui_back": return ui_back(fs, sd)
		&"ui_toggle": return ui_toggle(fs, sd)
		&"wind_loop": return wind_loop(fs, sd)
		&"wind_gust": return wind_gust(fs, sd)
		&"rain_loop": return rain_loop(fs, sd)
		&"rain_roof_loop": return rain_roof_loop(fs, sd)
		&"tornado_roar_loop": return tornado_roar_loop(fs, sd)
		&"tornado_debris_loop": return tornado_debris_loop(fs, sd)
		&"siren_loop": return siren_loop(fs, sd)
		&"thunder_near": return thunder_near(fs, sd)
		&"thunder_far": return thunder_far(fs, sd)
		&"glass_shatter": return glass_shatter(fs, sd)
		&"metal_impact": return metal_impact(fs, sd)
		&"wood_impact": return wood_impact(fs, sd)
		&"wood_crack": return wood_crack(fs, sd)
		&"concrete_impact": return concrete_impact(fs, sd)
		&"plastic_impact": return plastic_impact(fs, sd)
		&"debris_small": return debris_small(fs, sd)
		&"building_collapse": return building_collapse(fs, sd)
		&"tree_crack": return tree_crack(fs, sd)
		&"power_spark": return power_spark(fs, sd)
		&"transformer_explode": return transformer_explode(fs, sd)
		&"car_horn": return car_horn(fs, sd)
		&"car_horn_loop": return car_horn_loop(fs, sd)
		&"car_engine_loop": return car_engine_loop(fs, sd)
		&"car_door": return car_door(fs, sd)
		&"car_crash": return car_crash(fs, sd)
		&"car_alarm_loop": return car_alarm_loop(fs, sd)
		&"footstep_concrete": return footstep_concrete(fs, sd)
		&"footstep_grass": return footstep_grass(fs, sd)
		&"footstep_wood": return footstep_wood(fs, sd)
		&"player_hurt": return player_hurt(fs, sd)
		&"npc_scream": return npc_scream(fs, sd)
		&"npc_shout": return npc_shout(fs, sd)
		&"body_impact": return body_impact(fs, sd)
		&"wiper": return wiper(fs, sd)
		&"heartbeat_loop": return heartbeat_loop(fs, sd)
		&"emergency_alert": return emergency_alert(fs, sd)
		&"birds_loop": return birds_loop(fs, sd)
		&"city_ambience_loop": return city_ambience_loop(fs, sd)
	push_error("SoundRecipes: no recipe for '%s'" % id)
	return SynthDSP.zeros(64)


static func _rng(seed: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = seed
	return r


static func _s(fs: int, seconds: float) -> int:
	return SynthDSP.samples(fs, seconds)


## Rolling "bumps" envelope (thunder / collapse): random gaussian swells × exponential decay.
static func _bumps(n: int, fs: int, sd: int, count: int, t0: float, t1: float, attack: float, tau: float) -> PackedFloat32Array:
	var rng := _rng(sd)
	var cnt := SynthDSP.ctrl_count(n)
	var c := PackedFloat32Array()
	c.resize(cnt)
	c.fill(0.0)
	for k in count:
		var tc := lerpf(t0, t1, (k + rng.randf() * 0.7) / count)
		var w := rng.randf_range(0.18, 0.55)
		var a := rng.randf_range(0.5, 1.0)
		var j0 := maxi(int((tc - w * 3.0) * fs / SynthDSP.BLOCK), 0)
		var j1 := mini(int((tc + w * 3.0) * fs / SynthDSP.BLOCK), cnt)
		for j in range(j0, j1):
			var d := (float(j * SynthDSP.BLOCK) / fs - tc) / w
			c[j] += a * exp(-d * d)
	for j in cnt:
		var t := float(j * SynthDSP.BLOCK) / fs
		var att := minf(t / maxf(attack, 0.001), 1.0)
		c[j] = (c[j] + 0.25) * att * exp(-t / tau)
	return c


# =====================================================================================
# UI
# =====================================================================================
static func ui_click(fs: int, sd: int) -> PackedFloat32Array:
	var b := SynthDSP.zeros(_s(fs, 0.05))
	SynthDSP.add_ping(b, fs, 0, 1900.0, 0.009, 0.8)
	SynthDSP.add_ping(b, fs, 0, 3800.0, 0.004, 0.3)
	SynthDSP.add_noise_burst(b, fs, 0, 0.003, 0.0008, 0.5, sd, 1.0, true)
	SynthDSP.fade_out(b, fs, 0.008)
	SynthDSP.normalize(b, 0.6)
	return b


static func ui_back(fs: int, _sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.12)
	var b := SynthDSP.osc(n, fs, SynthDSP.harmonic_table(PackedFloat32Array([1.0, 0.25])), SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 950.0), Vector2(0.12, 500.0)]))
	SynthDSP.env_exp(b, fs, 0, 0.003, 0.035)
	SynthDSP.fade_out(b, fs, 0.01)
	SynthDSP.normalize(b, 0.6)
	return b


static func ui_toggle(fs: int, sd: int) -> PackedFloat32Array:
	var b := SynthDSP.zeros(_s(fs, 0.1))
	SynthDSP.add_ping(b, fs, 0, 1250.0, 0.016, 0.7, false, true)
	SynthDSP.add_ping(b, fs, _s(fs, 0.045), 1650.0, 0.016, 0.7, false, true)
	SynthDSP.add_noise_burst(b, fs, 0, 0.002, 0.0006, 0.2, sd, 1.0, true)
	SynthDSP.fade_out(b, fs, 0.01)
	SynthDSP.normalize(b, 0.6)
	return b


# =====================================================================================
# Weather ambiences (22050 Hz loops)
# =====================================================================================
static func wind_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 4.0)
	var xf := _s(fs, 0.5)
	var m := n + xf
	var body := SynthDSP.pink(m, sd)
	SynthDSP.svf(body, fs, SynthDSP.ctrl_periodic(m, 9, sd + 1, 260.0, 760.0, n), 0.8, SynthDSP.BP)
	SynthDSP.normalize_rms(body, 0.2)
	var low := SynthDSP.brown(m, sd + 2)
	SynthDSP.lowpass(low, fs, 140.0)
	SynthDSP.normalize_rms(low, 0.12)
	var whistle := SynthDSP.white(m, sd + 3)
	SynthDSP.svf(whistle, fs, SynthDSP.ctrl_periodic(m, 7, sd + 4, 820.0, 1500.0, n), 14.0, SynthDSP.BP)
	SynthDSP.normalize_rms(whistle, 0.08)
	var wamp := SynthDSP.ctrl_periodic(m, 6, sd + 5, -0.6, 1.0, n)
	for j in wamp.size():
		wamp[j] = maxf(wamp[j], 0.0)
	SynthDSP.apply_ctrl(whistle, wamp)
	SynthDSP.mix(body, low, 1.0)
	SynthDSP.mix(body, whistle, 1.0)
	SynthDSP.apply_ctrl(body, SynthDSP.ctrl_periodic(m, 8, sd + 6, 0.55, 1.0, n))
	var out := SynthDSP.make_loop(body, xf)
	SynthDSP.normalize(out, 0.85)
	return out


static func wind_gust(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 2.8)
	var body := SynthDSP.pink(n, sd)
	SynthDSP.svf(body, fs, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 300.0), Vector2(0.9, 1150.0), Vector2(1.6, 800.0), Vector2(2.8, 340.0)], true), 1.0, SynthDSP.BP)
	SynthDSP.normalize_rms(body, 0.25)
	var whistle := SynthDSP.white(n, sd + 1)
	SynthDSP.svf(whistle, fs, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 900.0), Vector2(1.0, 1750.0), Vector2(2.8, 1100.0)], true), 10.0, SynthDSP.BP)
	SynthDSP.normalize_rms(whistle, 0.07)
	var low := SynthDSP.brown(n, sd + 2)
	SynthDSP.lowpass(low, fs, 160.0)
	SynthDSP.normalize_rms(low, 0.12)
	SynthDSP.mix(body, whistle, 1.0)
	SynthDSP.mix(body, low, 1.0)
	SynthDSP.apply_ctrl(body, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.9, 1.0), Vector2(1.3, 0.85), Vector2(2.8, 0.0)], true))
	SynthDSP.normalize(body, 0.9)
	return body


static func rain_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 3.0)
	var xf := _s(fs, 0.3)
	var m := n + xf
	var hiss := SynthDSP.white(m, sd)
	SynthDSP.highpass(hiss, fs, 1200.0)
	SynthDSP.lowpass(hiss, fs, 7000.0)
	SynthDSP.normalize_rms(hiss, 0.1)
	var bed := SynthDSP.pink(m, sd + 1)
	SynthDSP.lowpass(bed, fs, 900.0)
	SynthDSP.normalize_rms(bed, 0.05)
	SynthDSP.mix(hiss, bed, 1.0)
	SynthDSP.apply_ctrl(hiss, SynthDSP.ctrl_periodic(m, 12, sd + 2, 0.8, 1.0, n))
	var out := SynthDSP.make_loop(hiss, xf)
	var rng := _rng(sd + 3)
	for i in 1500:
		var t := rng.randi_range(0, n - 1)
		if rng.randf() < 0.72:
			SynthDSP.add_noise_burst(out, fs, t, 0.004, 0.0012, rng.randf_range(0.04, 0.3), sd + i, 0.6, true, true)
		else:
			SynthDSP.add_ping(out, fs, t, rng.randf_range(1800.0, 5500.0), rng.randf_range(0.003, 0.008), rng.randf_range(0.03, 0.12), true)
	SynthDSP.normalize(out, 0.8)
	return out


static func rain_roof_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 3.0)
	var xf := _s(fs, 0.3)
	var m := n + xf
	var bed := SynthDSP.brown(m, sd)
	SynthDSP.lowpass(bed, fs, 450.0)
	SynthDSP.normalize_rms(bed, 0.1)
	var hiss := SynthDSP.pink(m, sd + 1)
	SynthDSP.lowpass(hiss, fs, 2500.0)
	SynthDSP.normalize_rms(hiss, 0.05)
	SynthDSP.mix(bed, hiss, 1.0)
	var out := SynthDSP.make_loop(bed, xf)
	var rng := _rng(sd + 2)
	for i in 800:
		var t := rng.randi_range(0, n - 1)
		if rng.randf() < 0.55:
			SynthDSP.add_ping(out, fs, t, rng.randf_range(280.0, 1100.0), rng.randf_range(0.004, 0.012), rng.randf_range(0.04, 0.22), true)
		else:
			SynthDSP.add_noise_burst(out, fs, t, 0.01, 0.003, rng.randf_range(0.05, 0.25), sd + i, 0.3, false, true)
	for i in 7:
		SynthDSP.add_ping(out, fs, rng.randi_range(0, n - 1), rng.randf_range(1300.0, 2100.0), 0.035, 0.25, true)
	SynthDSP.lowpass(out, fs, 3200.0, 0.7071, true)
	SynthDSP.normalize(out, 0.8)
	return out


static func tornado_roar_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 4.0)
	var xf := _s(fs, 0.5)
	var m := n + xf
	var sub := SynthDSP.brown(m, sd)
	SynthDSP.lowpass(sub, fs, 75.0)
	SynthDSP.normalize_rms(sub, 0.3)
	# 36 Hz + 51 Hz sub tones from one 3 Hz wavetable (harmonics 12 and 17)
	var sub_amps := PackedFloat32Array()
	sub_amps.resize(17)
	sub_amps.fill(0.0)
	sub_amps[11] = 1.0
	sub_amps[16] = 0.6
	var tone := SynthDSP.osc(m, fs, SynthDSP.harmonic_table(sub_amps), SynthDSP.ctrl_const(m, 3.0))
	SynthDSP.apply_ctrl(tone, SynthDSP.ctrl_periodic(m, 5, sd + 1, 0.3, 1.0, n))
	SynthDSP.normalize_rms(tone, 0.1)
	var roar := SynthDSP.pink(m, sd + 2)
	SynthDSP.svf(roar, fs, SynthDSP.ctrl_periodic(m, 8, sd + 3, 170.0, 330.0, n), 0.6, SynthDSP.BP)
	SynthDSP.normalize_rms(roar, 0.3)
	var roar2 := SynthDSP.white(m, sd + 4)
	SynthDSP.svf(roar2, fs, SynthDSP.ctrl_periodic(m, 8, sd + 5, 480.0, 760.0, n), 0.9, SynthDSP.BP)
	SynthDSP.normalize_rms(roar2, 0.14)
	var hiss := SynthDSP.white(m, sd + 6)
	SynthDSP.bandpass(hiss, fs, 1800.0, 0.5)
	SynthDSP.normalize_rms(hiss, 0.05)
	SynthDSP.mix(roar, roar2, 1.0)
	SynthDSP.mix(roar, hiss, 1.0)
	# "freight train": 5 Hz chug (20 whole cycles per loop) with a slowly varying depth
	var depth := SynthDSP.ctrl_periodic(m, 6, sd + 7, 0.4, 1.0, n)
	for j in depth.size():
		var t := float(j * SynthDSP.BLOCK) / fs
		depth[j] = 1.0 + 0.25 * depth[j] * sin(TAU * 5.0 * t)
	SynthDSP.apply_ctrl(roar, depth)
	SynthDSP.mix(roar, sub, 1.0)
	SynthDSP.mix(roar, tone, 1.0)
	SynthDSP.apply_ctrl(roar, SynthDSP.ctrl_periodic(m, 6, sd + 8, 0.75, 1.0, n))
	SynthDSP.normalize(roar, 0.9)
	SynthDSP.saturate(roar, 1.6)
	var out := SynthDSP.make_loop(roar, xf)
	var rng := _rng(sd + 9)
	for i in 170:
		SynthDSP.add_noise_burst(out, fs, rng.randi_range(0, n - 1), rng.randf_range(0.002, 0.008), rng.randf_range(0.001, 0.003), rng.randf_range(0.05, 0.3), sd + 100 + i, 0.9, true, true)
	for i in 40:
		SynthDSP.add_ping(out, fs, rng.randi_range(0, n - 1), rng.randf_range(180.0, 520.0), rng.randf_range(0.01, 0.025), rng.randf_range(0.05, 0.15), true)
	SynthDSP.normalize(out, 0.9)
	return out


static func tornado_debris_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 3.0)
	var xf := _s(fs, 0.3)
	var m := n + xf
	var bed := SynthDSP.white(m, sd)
	SynthDSP.bandpass(bed, fs, 2500.0, 0.7)
	SynthDSP.apply_ctrl(bed, SynthDSP.ctrl_periodic(m, 70, sd + 1, 0.1, 1.0, n))
	SynthDSP.normalize_rms(bed, 0.06)
	var low := SynthDSP.brown(m, sd + 2)
	SynthDSP.lowpass(low, fs, 300.0)
	SynthDSP.normalize_rms(low, 0.1)
	SynthDSP.mix(bed, low, 1.0)
	var out := SynthDSP.make_loop(bed, xf)
	var rng := _rng(sd + 3)
	for i in 240:
		var t := rng.randi_range(0, n - 1)
		var r := rng.randf()
		var a := rng.randf_range(0.1, 0.4)
		if r < 0.45:
			SynthDSP.add_ping(out, fs, t, rng.randf_range(250.0, 700.0), rng.randf_range(0.012, 0.028), a, true)
			SynthDSP.add_noise_burst(out, fs, t, 0.003, 0.001, a * 0.8, sd + i, 0.5, false, true)
		elif r < 0.6:
			var f := rng.randf_range(900.0, 3200.0)
			SynthDSP.add_ping(out, fs, t, f, rng.randf_range(0.03, 0.07), a * 0.5, true)
			SynthDSP.add_ping(out, fs, t, f * 2.71, 0.03, a * 0.3, true)
		elif r < 0.9:
			SynthDSP.add_noise_burst(out, fs, t, rng.randf_range(0.01, 0.03), 0.008, a, sd + i, 0.3, false, true)
		else:
			SynthDSP.add_ping(out, fs, t, rng.randf_range(4000.0, 7000.0), 0.02, a * 0.4, true)
	SynthDSP.normalize(out, 0.85)
	return out


## Classic mechanical civil-defence siren: dual rotor (6:5), wind-up / hold / wind-down cycle.
static func siren_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 4.0)
	var lo := 420.0
	var hi := 1040.0
	var cnt := SynthDSP.ctrl_count(n)
	var shape := PackedFloat32Array()
	shape.resize(cnt)
	var tr := 1.8
	var th := 2.2
	var tf := 4.0
	var er := 1.0 - exp(-tr / 0.55)
	var ef := exp(-(tf - th) / 0.75)
	for j in cnt:
		var t := fmod(float(j * SynthDSP.BLOCK) / fs, tf)
		var v: float
		if t < tr:
			v = (1.0 - exp(-t / 0.55)) / er
		elif t < th:
			v = 1.0 - 0.012 * sin((t - tr) / (th - tr) * PI)
		else:
			v = (exp(-(t - th) / 0.75) - ef) / (1.0 - ef)
		shape[j] = v
	var f := PackedFloat32Array()
	f.resize(cnt)
	for j in cnt:
		f[j] = lo + (hi - lo) * shape[j]
	var cyc := SynthDSP.ctrl_cycles(f, n, fs)
	var target := maxf(roundf(cyc / 5.0) * 5.0, 5.0)
	f = SynthDSP.ctrl_scale(f, target / cyc)
	var table := SynthDSP.harmonic_table(PackedFloat32Array([1.0, 0.45, 0.3, 0.18, 0.12, 0.07, 0.04]))
	var tone := SynthDSP.osc(n, fs, table, f)
	SynthDSP.mix(tone, SynthDSP.osc(n, fs, table, SynthDSP.ctrl_scale(f, 1.2)), 0.5)
	var g := PackedFloat32Array()
	g.resize(cnt)
	for j in cnt:
		g[j] = 0.45 + 0.55 * shape[j]
	SynthDSP.apply_ctrl(tone, g)
	SynthDSP.normalize_rms(tone, 0.3)
	var xf := _s(fs, 0.3)
	var air := SynthDSP.white(n + xf, sd)
	SynthDSP.svf(air, fs, SynthDSP.ctrl_scale(f, 2.2), 3.0, SynthDSP.BP)
	SynthDSP.apply_ctrl(air, g)
	var airl := SynthDSP.make_loop(air, xf)
	SynthDSP.normalize_rms(airl, 0.05)
	SynthDSP.mix(tone, airl, 1.0)
	SynthDSP.normalize(tone, 0.9)
	SynthDSP.saturate(tone, 1.2)
	SynthDSP.normalize(tone, 0.9)
	return tone


static func thunder_near(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 6.5)
	var out := SynthDSP.zeros(n)
	var crack := SynthDSP.white(_s(fs, 0.5), sd)
	SynthDSP.highpass(crack, fs, 700.0)
	SynthDSP.env_exp(crack, fs, 0, 0.002, 0.07)
	SynthDSP.normalize(crack, 1.0)
	SynthDSP.mix(out, crack, 0.9)
	var rng := _rng(sd + 1)
	for i in 28:
		var t := 0.45 * pow(rng.randf(), 1.6)
		SynthDSP.add_noise_burst(out, fs, _s(fs, t), rng.randf_range(0.01, 0.04), rng.randf_range(0.006, 0.015), (1.0 - t / 0.5) * rng.randf_range(0.3, 0.8), sd + 10 + i, 0.8, true)
	var ra := SynthDSP.brown(n, sd + 2)
	SynthDSP.lowpass(ra, fs, 160.0)
	SynthDSP.normalize_rms(ra, 0.35)
	var rb := SynthDSP.white(n, sd + 3)
	SynthDSP.bandpass(rb, fs, 260.0, 0.8)
	SynthDSP.normalize_rms(rb, 0.15)
	SynthDSP.mix(ra, rb, 1.0)
	SynthDSP.apply_ctrl(ra, _bumps(n, fs, sd + 4, 6, 0.1, 4.0, 0.03, 2.4))
	SynthDSP.mix(out, ra, 1.0)
	SynthDSP.echo(out, fs, 0.42, 0.25)
	SynthDSP.echo(out, fs, 1.05, 0.15)
	SynthDSP.normalize(out, 0.9)
	SynthDSP.saturate(out, 1.3)
	SynthDSP.fade_out(out, fs, 0.4)
	SynthDSP.normalize(out, 0.95)
	return out


static func thunder_far(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 5.0)
	var ra := SynthDSP.brown(n, sd)
	SynthDSP.lowpass(ra, fs, 110.0)
	SynthDSP.normalize_rms(ra, 0.35)
	var rb := SynthDSP.pink(n, sd + 1)
	SynthDSP.bandpass(rb, fs, 170.0, 0.7)
	SynthDSP.normalize_rms(rb, 0.12)
	SynthDSP.mix(ra, rb, 1.0)
	SynthDSP.apply_ctrl(ra, _bumps(n, fs, sd + 2, 4, 0.3, 3.0, 0.5, 1.7))
	SynthDSP.echo(ra, fs, 0.6, 0.2)
	SynthDSP.fade_out(ra, fs, 0.5)
	SynthDSP.normalize(ra, 0.9)
	return ra


# =====================================================================================
# Impacts & destruction
# =====================================================================================
static func glass_shatter(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 1.3)
	var out := SynthDSP.zeros(n)
	SynthDSP.add_noise_burst(out, fs, 0, 0.03, 0.006, 1.0, sd, 1.0, true)
	var bed := SynthDSP.white(n, sd + 1)
	SynthDSP.highpass(bed, fs, 4500.0)
	SynthDSP.env_exp(bed, fs, 0, 0.001, 0.22)
	SynthDSP.normalize(bed, 0.25)
	SynthDSP.mix(out, bed, 1.0)
	var rng := _rng(sd + 2)
	for i in 64:
		var t := minf(-log(1.0 - rng.randf() * 0.999) * 0.17, 1.1)
		var a := rng.randf_range(0.12, 0.5) * exp(-t / 0.55)
		var f := rng.randf_range(2200.0, 9000.0)
		var st := _s(fs, t)
		var dcy := rng.randf_range(0.01, 0.045)
		SynthDSP.add_ping(out, fs, st, f, dcy, a)
		SynthDSP.add_ping(out, fs, st, f * 2.31, dcy * 0.6, a * 0.45)
		SynthDSP.add_noise_burst(out, fs, st, 0.0015, 0.0005, a * 0.6, sd + 50 + i, 1.0, true)
	SynthDSP.fade_out(out, fs, 0.1)
	SynthDSP.normalize(out, 0.9)
	return out


static func metal_impact(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 1.4)
	var out := SynthDSP.zeros(n)
	var rng := _rng(sd)
	var ratios: Array[float] = [1.0, 2.756, 5.404, 8.933, 1.52, 3.91, 6.8, 11.2]
	var decays: Array[float] = [0.4, 0.3, 0.2, 0.12, 0.32, 0.22, 0.14, 0.07]
	var amps: Array[float] = [1.0, 0.7, 0.5, 0.3, 0.6, 0.4, 0.25, 0.15]
	for k in ratios.size():
		SynthDSP.add_ping(out, fs, 0, 260.0 * ratios[k] * rng.randf_range(0.99, 1.01), decays[k], amps[k] * 0.3)
	SynthDSP.add_noise_burst(out, fs, 0, 0.005, 0.0015, 0.7, sd, 1.0, true)
	SynthDSP.add_ping(out, fs, 0, 85.0, 0.05, 0.5, false, true)
	SynthDSP.fade_out(out, fs, 0.25)
	SynthDSP.normalize(out, 0.9)
	return out


static func wood_impact(fs: int, sd: int) -> PackedFloat32Array:
	var out := SynthDSP.zeros(_s(fs, 0.45))
	var rng := _rng(sd)
	SynthDSP.add_noise_burst(out, fs, 0, 0.03, 0.01, 0.8, sd, 0.15)
	var freqs: Array[float] = [170.0, 380.0, 690.0, 1120.0]
	var decays: Array[float] = [0.06, 0.045, 0.03, 0.02]
	var amps: Array[float] = [0.6, 0.45, 0.3, 0.2]
	for k in freqs.size():
		SynthDSP.add_ping(out, fs, 0, freqs[k] * rng.randf_range(0.95, 1.05), decays[k], amps[k])
	SynthDSP.add_noise_burst(out, fs, 0, 0.002, 0.0008, 0.3, sd + 1, 1.0, true)
	SynthDSP.fade_out(out, fs, 0.05)
	SynthDSP.normalize(out, 0.9)
	return out


static func wood_crack(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.9)
	var out := SynthDSP.zeros(n)
	var rng := _rng(sd)
	var snap := 0.3
	for i in 18:
		var t := snap * (1.0 - pow(1.0 - rng.randf(), 2.0))
		var st := _s(fs, t)
		SynthDSP.add_noise_burst(out, fs, st, rng.randf_range(0.001, 0.003), 0.0008, rng.randf_range(0.1, 0.4) * (0.4 + t / snap), sd + i, 1.0, true)
		SynthDSP.add_ping(out, fs, st, rng.randf_range(1200.0, 3000.0), 0.004, 0.08)
	var s0 := _s(fs, snap)
	SynthDSP.add_noise_burst(out, fs, s0, 0.04, 0.012, 1.0, sd + 40, 0.7)
	SynthDSP.add_ping(out, fs, s0, 220.0, 0.08, 0.5)
	SynthDSP.add_ping(out, fs, s0, 510.0, 0.05, 0.35)
	SynthDSP.add_ping(out, fs, s0, 980.0, 0.03, 0.25)
	for i in 30:
		var t := snap + 0.5 * pow(rng.randf(), 1.5)
		SynthDSP.add_noise_burst(out, fs, _s(fs, t), rng.randf_range(0.001, 0.004), 0.001, rng.randf_range(0.05, 0.35) * (1.0 - (t - snap) / 0.55), sd + 60 + i, 1.0, true)
	var groan := SynthDSP.osc(s0, fs, SynthDSP.saw_table(12), SynthDSP.ctrl_points(s0, fs, [Vector2(0.0, 55.0), Vector2(snap, 80.0)]))
	SynthDSP.svf_const(groan, fs, 400.0, 2.0, SynthDSP.BP)
	SynthDSP.apply_ctrl(groan, SynthDSP.ctrl_points(s0, fs, [Vector2(0.0, 0.0), Vector2(snap, 1.0)]))
	SynthDSP.normalize(groan, 0.2)
	SynthDSP.mix(out, groan, 1.0)
	SynthDSP.fade_out(out, fs, 0.08)
	SynthDSP.normalize(out, 0.9)
	return out


static func concrete_impact(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.7)
	var out := SynthDSP.zeros(n)
	var thud := SynthDSP.brown(_s(fs, 0.45), sd)
	SynthDSP.lowpass(thud, fs, 220.0)
	SynthDSP.env_exp(thud, fs, 0, 0.002, 0.09)
	SynthDSP.normalize(thud, 0.9)
	SynthDSP.mix(out, thud, 1.0)
	SynthDSP.add_ping(out, fs, 0, 55.0, 0.09, 0.6, false, true)
	var rng := _rng(sd + 1)
	for i in 45:
		var t := 0.02 + 0.53 * pow(rng.randf(), 1.8)
		SynthDSP.add_noise_burst(out, fs, _s(fs, t), rng.randf_range(0.004, 0.02), 0.004, rng.randf_range(0.05, 0.3) * exp(-t / 0.25), sd + 10 + i, rng.randf_range(0.35, 0.8))
	var grit := SynthDSP.white(_s(fs, 0.3), sd + 2)
	SynthDSP.bandpass(grit, fs, 3000.0, 0.8)
	SynthDSP.env_exp(grit, fs, 0, 0.001, 0.06)
	SynthDSP.normalize(grit, 0.15)
	SynthDSP.mix(out, grit, 1.0)
	SynthDSP.fade_out(out, fs, 0.06)
	SynthDSP.normalize(out, 0.9)
	return out


static func plastic_impact(fs: int, sd: int) -> PackedFloat32Array:
	var out := SynthDSP.zeros(_s(fs, 0.3))
	var rng := _rng(sd)
	var freqs: Array[float] = [480.0, 1130.0, 1870.0, 2950.0]
	var decays: Array[float] = [0.04, 0.03, 0.02, 0.012]
	var amps: Array[float] = [0.6, 0.5, 0.35, 0.2]
	for k in freqs.size():
		SynthDSP.add_ping(out, fs, 0, freqs[k] * rng.randf_range(0.96, 1.04), decays[k], amps[k])
	SynthDSP.add_noise_burst(out, fs, 0, 0.004, 0.0012, 0.4, sd, 0.5)
	SynthDSP.fade_out(out, fs, 0.04)
	SynthDSP.normalize(out, 0.85)
	return out


static func debris_small(fs: int, sd: int) -> PackedFloat32Array:
	var out := SynthDSP.zeros(_s(fs, 0.4))
	var rng := _rng(sd)
	var t := 0.0
	for i in 7:
		var st := _s(fs, t)
		var a := 0.6 * exp(-t / 0.15)
		SynthDSP.add_ping(out, fs, st, rng.randf_range(600.0, 2600.0), rng.randf_range(0.008, 0.025), a)
		SynthDSP.add_noise_burst(out, fs, st, 0.003, 0.001, a * 0.7, sd + i, 0.5)
		t += rng.randf_range(0.02, 0.06)
	SynthDSP.fade_out(out, fs, 0.04)
	SynthDSP.normalize(out, 0.85)
	return out


static func building_collapse(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 5.5)
	var rum := SynthDSP.brown(n, sd)
	SynthDSP.lowpass(rum, fs, 150.0, 0.9)
	SynthDSP.normalize_rms(rum, 0.33)
	SynthDSP.apply_ctrl(rum, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.15, 0.8), Vector2(0.6, 1.0), Vector2(2.2, 0.9), Vector2(3.6, 0.5), Vector2(5.5, 0.0)], true))
	var crumble := SynthDSP.pink(n, sd + 2)
	SynthDSP.svf_const(crumble, fs, 700.0, 0.7, SynthDSP.BP)
	SynthDSP.normalize_rms(crumble, 0.1)
	SynthDSP.apply_ctrl(crumble, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.2, 1.0), Vector2(2.5, 0.7), Vector2(4.5, 0.1), Vector2(5.5, 0.0)], true))
	SynthDSP.mix(rum, crumble, 1.0)
	var rng := _rng(sd + 3)
	var metal := 0
	for i in 34:
		var t := 3.8 * pow(rng.randf(), 1.4)
		var st := _s(fs, t)
		var a := rng.randf_range(0.4, 1.0) * (1.0 - t / 4.5)
		var r := rng.randf()
		if r < 0.5:
			SynthDSP.add_noise_burst(rum, fs, st, rng.randf_range(0.05, 0.15), rng.randf_range(0.03, 0.08), a * 0.8, sd + 10 + i, rng.randf_range(0.1, 0.35))
		elif r < 0.75:
			SynthDSP.add_noise_burst(rum, fs, st, 0.02, 0.006, a * 0.5, sd + 10 + i, 1.0, true)
			SynthDSP.add_ping(rum, fs, st, rng.randf_range(300.0, 900.0), 0.04, a * 0.3)
		elif r < 0.88 and metal < 4:
			metal += 1
			var f := rng.randf_range(110.0, 260.0)
			var d := rng.randf_range(0.25, 0.4)
			SynthDSP.add_ping(rum, fs, st, f, d, a * 0.25)
			SynthDSP.add_ping(rum, fs, st, f * 2.76, d * 0.6, a * 0.15)
		else:
			for k in 6:
				SynthDSP.add_ping(rum, fs, st + rng.randi_range(0, _s(fs, 0.15)), rng.randf_range(3000.0, 7000.0), 0.03, a * 0.1)
	SynthDSP.echo(rum, fs, 0.18, 0.3)
	SynthDSP.echo(rum, fs, 0.47, 0.2)
	SynthDSP.normalize(rum, 0.9)
	SynthDSP.saturate(rum, 1.4)
	SynthDSP.fade_out(rum, fs, 0.3)
	SynthDSP.normalize(rum, 0.95)
	return rum


static func tree_crack(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 2.4)
	var out := SynthDSP.zeros(n)
	var rng := _rng(sd)
	var snap := 0.75
	for i in 22:
		var t := snap * (1.0 - pow(1.0 - rng.randf(), 2.2))
		var st := _s(fs, t)
		SynthDSP.add_noise_burst(out, fs, st, rng.randf_range(0.002, 0.006), 0.0015, rng.randf_range(0.15, 0.5) * (0.3 + t / snap), sd + i, 1.0, true)
		SynthDSP.add_ping(out, fs, st, rng.randf_range(900.0, 2400.0), 0.005, 0.1)
	var s0 := _s(fs, snap)
	var creak := SynthDSP.osc(s0, fs, SynthDSP.saw_table(14), SynthDSP.ctrl_points(s0, fs, [Vector2(0.0, 55.0), Vector2(snap, 75.0)]))
	SynthDSP.svf_const(creak, fs, 350.0, 3.0, SynthDSP.BP)
	SynthDSP.apply_ctrl(creak, SynthDSP.ctrl_points(s0, fs, [Vector2(0.0, 0.0), Vector2(snap, 1.0)]))
	SynthDSP.normalize(creak, 0.25)
	SynthDSP.mix(out, creak, 1.0)
	SynthDSP.add_noise_burst(out, fs, s0, 0.05, 0.015, 1.0, sd + 40, 0.6)
	SynthDSP.add_ping(out, fs, s0, 160.0, 0.1, 0.5)
	SynthDSP.add_ping(out, fs, s0, 420.0, 0.06, 0.35)
	var rustle := SynthDSP.pink(n, sd + 41)
	SynthDSP.svf(rustle, fs, SynthDSP.ctrl_periodic(n, 12, sd + 42, 2200.0, 3000.0, n), 0.7, SynthDSP.BP)
	SynthDSP.normalize_rms(rustle, 0.12)
	SynthDSP.apply_ctrl(rustle, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.8, 0.0), Vector2(1.2, 0.6), Vector2(1.8, 0.45), Vector2(2.2, 0.0)], true))
	SynthDSP.mix(out, rustle, 1.0)
	var s1 := _s(fs, 1.95)
	SynthDSP.add_noise_burst(out, fs, s1, 0.2, 0.08, 0.9, sd + 43, 0.05)
	SynthDSP.add_ping(out, fs, s1, 60.0, 0.12, 0.6, false, true)
	for i in 14:
		SynthDSP.add_noise_burst(out, fs, s1 + rng.randi_range(0, _s(fs, 0.3)), rng.randf_range(0.003, 0.01), 0.003, rng.randf_range(0.05, 0.25), sd + 60 + i, 0.6)
	SynthDSP.fade_out(out, fs, 0.1)
	SynthDSP.normalize(out, 0.9)
	return out


static func power_spark(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.9)
	var out := SynthDSP.osc(n, fs, SynthDSP.saw_table(30), SynthDSP.ctrl_const(n, 120.0))
	var cnt := SynthDSP.ctrl_count(n)
	var gate := PackedFloat32Array()
	gate.resize(cnt)
	var rng := _rng(sd)
	var j := 0
	while j < cnt:
		var seg := rng.randi_range(20, 120)
		var lvl := 0.0 if rng.randf() < 0.35 else rng.randf_range(0.3, 1.0)
		for k in seg:
			if j < cnt:
				gate[j] = lvl
				j += 1
	var prev := 0.0
	for k in cnt:
		prev = lerpf(prev, gate[k], 0.5)
		gate[k] = prev * exp(-float(k * SynthDSP.BLOCK) / fs / 0.45)
	SynthDSP.apply_ctrl(out, gate)
	SynthDSP.highpass(out, fs, 200.0)
	SynthDSP.normalize_rms(out, 0.15)
	for i in 70:
		var t := minf(-log(1.0 - rng.randf() * 0.999) * 0.18, 0.85)
		SynthDSP.add_noise_burst(out, fs, _s(fs, t), rng.randf_range(0.0005, 0.002), 0.0004, rng.randf_range(0.2, 1.0) * exp(-t / 0.4), sd + i, 1.0, true)
	SynthDSP.add_noise_burst(out, fs, 0, 0.05, 0.02, 0.8, sd + 99, 1.0, true)
	SynthDSP.fade_out(out, fs, 0.05)
	SynthDSP.normalize(out, 0.9)
	return out


static func transformer_explode(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 3.2)
	var out := SynthDSP.osc(n, fs, SynthDSP.sine_table(), SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 95.0), Vector2(0.25, 42.0), Vector2(1.2, 28.0)]))
	SynthDSP.env_exp(out, fs, 0, 0.003, 0.45)
	SynthDSP.normalize(out, 0.9)
	var blast := SynthDSP.brown(n, sd)
	SynthDSP.lowpass(blast, fs, 300.0)
	SynthDSP.env_exp(blast, fs, 0, 0.002, 0.35)
	SynthDSP.normalize(blast, 0.9)
	SynthDSP.mix(out, blast, 0.9)
	SynthDSP.add_noise_burst(out, fs, 0, 0.06, 0.02, 0.9, sd + 1, 1.0, true)
	var rng := _rng(sd + 2)
	for i in 90:
		var t := 0.05 + minf(-log(1.0 - rng.randf() * 0.999) * 0.6, 2.55)
		SynthDSP.add_noise_burst(out, fs, _s(fs, t), rng.randf_range(0.001, 0.004), 0.001, rng.randf_range(0.1, 0.5) * exp(-t / 1.2), sd + 10 + i, 1.0, true)
	var hum := SynthDSP.osc(n, fs, SynthDSP.saw_table(12), SynthDSP.ctrl_const(n, 120.0))
	SynthDSP.apply_ctrl(hum, SynthDSP.ctrl_mul(SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.15, 0.0), Vector2(0.35, 0.22), Vector2(2.6, 0.08), Vector2(3.2, 0.0)]), SynthDSP.ctrl_periodic(n, 40, sd + 3, 0.4, 1.0, n)))
	SynthDSP.mix(out, hum, 1.0)
	SynthDSP.echo(out, fs, 0.35, 0.3)
	SynthDSP.echo(out, fs, 0.9, 0.18)
	SynthDSP.normalize(out, 0.9)
	SynthDSP.saturate(out, 1.5)
	SynthDSP.fade_out(out, fs, 0.2)
	SynthDSP.normalize(out, 0.95)
	return out


# =====================================================================================
# Vehicles
# =====================================================================================
static func _horn(n: int, fs: int) -> PackedFloat32Array:
	var table := SynthDSP.harmonic_table(PackedFloat32Array([1.0, 0.7, 0.55, 0.42, 0.3, 0.22, 0.15, 0.1, 0.07]))
	var a := SynthDSP.osc(n, fs, table, SynthDSP.ctrl_const(n, 420.0))
	SynthDSP.mix(a, SynthDSP.osc(n, fs, table, SynthDSP.ctrl_const(n, 500.0), 0.37), 0.9)
	SynthDSP.lowpass(a, fs, 3500.0, 0.9, true)
	SynthDSP.normalize(a, 0.7)
	SynthDSP.saturate(a, 1.3)
	return a


static func car_horn(fs: int, _sd: int) -> PackedFloat32Array:
	var a := _horn(_s(fs, 0.9), fs)
	SynthDSP.fade_in(a, fs, 0.012)
	SynthDSP.fade_out(a, fs, 0.07)
	SynthDSP.normalize(a, 0.85)
	return a


## Sustained two-tone horn (exactly 1 s = whole cycles of 420 and 500 Hz → seamless).
static func car_horn_loop(fs: int, _sd: int) -> PackedFloat32Array:
	var a := _horn(fs, fs)
	SynthDSP.normalize(a, 0.85)
	return a


static func car_engine_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 1.0)
	var table := SynthDSP.harmonic_table(PackedFloat32Array([1.0, 0.75, 0.55, 0.5, 0.35, 0.3, 0.2, 0.16, 0.12, 0.1, 0.08, 0.06, 0.05, 0.04, 0.03]))
	var out := SynthDSP.osc(n, fs, table, SynthDSP.ctrl_const(n, 40.0))
	SynthDSP.mix(out, SynthDSP.osc(n, fs, SynthDSP.sine_table(), SynthDSP.ctrl_const(n, 20.0)), 0.3)
	SynthDSP.normalize_rms(out, 0.25)
	var rng := _rng(sd)
	for i in 40:
		var t := int((i + rng.randf_range(-0.03, 0.03)) * n / 40.0)
		SynthDSP.add_noise_burst(out, fs, posmod(t, n), 0.012, 0.004, rng.randf_range(0.35, 0.65), sd + i, 0.25, false, true)
	var xf := _s(fs, 0.1)
	var hiss := SynthDSP.pink(n + xf, sd + 1)
	SynthDSP.lowpass(hiss, fs, 1200.0)
	var hl := SynthDSP.make_loop(hiss, xf)
	SynthDSP.normalize_rms(hl, 0.04)
	SynthDSP.mix(out, hl, 1.0)
	SynthDSP.normalize(out, 0.9)
	SynthDSP.saturate(out, 1.3)
	SynthDSP.normalize(out, 0.85)
	return out


static func car_door(fs: int, sd: int) -> PackedFloat32Array:
	var out := SynthDSP.zeros(_s(fs, 0.6))
	var rng := _rng(sd)
	SynthDSP.add_noise_burst(out, fs, 0, 0.003, 0.001, 0.6, sd, 1.0, true)
	SynthDSP.add_ping(out, fs, 0, 2600.0, 0.008, 0.25)
	var th := _s(fs, 0.018)
	SynthDSP.add_ping(out, fs, th, 85.0, 0.07, 0.9, false, true)
	SynthDSP.add_noise_burst(out, fs, th, 0.06, 0.02, 0.7, sd + 1, 0.06)
	for f: float in [310.0, 720.0, 1250.0]:
		SynthDSP.add_ping(out, fs, th, f * rng.randf_range(0.95, 1.05), 0.09, 0.12)
	SynthDSP.add_noise_burst(out, fs, _s(fs, 0.07), 0.003, 0.001, 0.35, sd + 2, 1.0, true)
	SynthDSP.fade_out(out, fs, 0.05)
	SynthDSP.normalize(out, 0.9)
	return out


static func car_crash(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 1.8)
	var out := SynthDSP.zeros(n)
	var rng := _rng(sd)
	SynthDSP.add_noise_burst(out, fs, 0, 0.12, 0.05, 1.0, sd, 0.35)
	SynthDSP.add_ping(out, fs, 0, 60.0, 0.12, 1.0, false, true)
	for i in 70:
		var t := 0.5 * pow(rng.randf(), 1.5)
		SynthDSP.add_noise_burst(out, fs, _s(fs, t), rng.randf_range(0.004, 0.02), 0.004, rng.randf_range(0.15, 0.6) * (1.0 - t), sd + 10 + i, rng.randf_range(0.2, 0.9))
	var ratios: Array[float] = [1.0, 2.31, 3.87, 5.6]
	var decays: Array[float] = [0.25, 0.18, 0.12, 0.08]
	for p in 2:
		var base := rng.randf_range(160.0, 420.0)
		var st := _s(fs, rng.randf_range(0.0, 0.25))
		for k in ratios.size():
			SynthDSP.add_ping(out, fs, st, base * ratios[k], decays[k], 0.18 / (k + 1))
	for i in 30:
		var t := 0.05 + 0.5 * pow(rng.randf(), 2.0)
		SynthDSP.add_ping(out, fs, _s(fs, t), rng.randf_range(2500.0, 8000.0), rng.randf_range(0.01, 0.035), rng.randf_range(0.05, 0.2))
	var sc := SynthDSP.white(n, sd + 3)
	SynthDSP.svf_const(sc, fs, 2000.0, 2.0, SynthDSP.BP)
	SynthDSP.apply_ctrl(sc, SynthDSP.ctrl_mul(SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.15, 0.0), Vector2(0.3, 0.5), Vector2(1.0, 0.35), Vector2(1.75, 0.0)], true), SynthDSP.ctrl_periodic(n, 30, sd + 4, 0.3, 1.0, n)))
	SynthDSP.normalize_rms(sc, 0.08)
	SynthDSP.mix(out, sc, 1.0)
	SynthDSP.fade_out(out, fs, 0.1)
	SynthDSP.normalize(out, 0.95)
	return out


static func car_alarm_loop(fs: int, _sd: int) -> PackedFloat32Array:
	var n := _s(fs, 2.0)
	var cnt := SynthDSP.ctrl_count(n)
	var f := PackedFloat32Array()
	f.resize(cnt)
	for j in cnt:
		var t := fmod(float(j * SynthDSP.BLOCK) / fs, 2.0)
		if t < 1.0:
			var u := fmod(t, 0.25) / 0.25
			f[j] = 700.0 + 900.0 * pow(u, 0.7)
		else:
			f[j] = 1050.0 if int((t - 1.0) * 12.0) % 2 == 0 else 1400.0
	var cyc := SynthDSP.ctrl_cycles(f, n, fs)
	f = SynthDSP.ctrl_scale(f, maxf(roundf(cyc), 1.0) / cyc)
	var out := SynthDSP.osc(n, fs, SynthDSP.harmonic_table(PackedFloat32Array([1.0, 0.0, 0.3, 0.0, 0.15])), f)
	SynthDSP.lowpass(out, fs, 5000.0, 0.7071, true)
	SynthDSP.normalize(out, 0.8)
	return out


# =====================================================================================
# People
# =====================================================================================
static func footstep_concrete(fs: int, sd: int) -> PackedFloat32Array:
	var out := SynthDSP.zeros(_s(fs, 0.2))
	SynthDSP.add_noise_burst(out, fs, 0, 0.03, 0.01, 0.8, sd, 0.12)
	SynthDSP.add_noise_burst(out, fs, 0, 0.002, 0.0007, 0.4, sd + 1, 1.0, true)
	var scuff := SynthDSP.white(_s(fs, 0.12), sd + 2)
	SynthDSP.bandpass(scuff, fs, 3500.0, 0.9)
	SynthDSP.env_exp(scuff, fs, 0, 0.01, 0.03)
	SynthDSP.normalize(scuff, 0.12)
	SynthDSP.mix(out, scuff, 1.0, _s(fs, 0.01))
	SynthDSP.add_ping(out, fs, 0, 900.0, 0.006, 0.15)
	SynthDSP.fade_out(out, fs, 0.03)
	SynthDSP.normalize(out, 0.8)
	return out


static func footstep_grass(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.28)
	var out := SynthDSP.white(n, sd)
	SynthDSP.svf_const(out, fs, 3200.0, 0.6, SynthDSP.BP)
	SynthDSP.env_exp(out, fs, 0, 0.015, 0.07)
	SynthDSP.normalize(out, 0.5)
	var rng := _rng(sd + 1)
	for i in 25:
		SynthDSP.add_noise_burst(out, fs, _s(fs, 0.12 * rng.randf()), 0.001, 0.0004, rng.randf_range(0.05, 0.2), sd + 10 + i, 1.0, true)
	SynthDSP.add_noise_burst(out, fs, 0, 0.04, 0.015, 0.3, sd + 2, 0.05)
	SynthDSP.fade_out(out, fs, 0.04)
	SynthDSP.normalize(out, 0.75)
	return out


static func footstep_wood(fs: int, sd: int) -> PackedFloat32Array:
	var out := SynthDSP.zeros(_s(fs, 0.25))
	var freqs: Array[float] = [120.0, 290.0, 560.0, 900.0]
	var decays: Array[float] = [0.05, 0.035, 0.025, 0.015]
	var amps: Array[float] = [0.6, 0.4, 0.25, 0.12]
	for k in freqs.size():
		SynthDSP.add_ping(out, fs, 0, freqs[k], decays[k], amps[k], false, k == 0)
	SynthDSP.add_noise_burst(out, fs, 0, 0.002, 0.0007, 0.35, sd, 1.0, true)
	SynthDSP.add_noise_burst(out, fs, 0, 0.03, 0.01, 0.3, sd + 1, 0.15)
	SynthDSP.fade_out(out, fs, 0.03)
	SynthDSP.normalize(out, 0.8)
	return out


static func player_hurt(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.6)
	var f0 := SynthDSP.ctrl_mul(SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 165.0), Vector2(0.08, 150.0), Vector2(0.35, 118.0), Vector2(0.6, 95.0)]), SynthDSP.ctrl_periodic(n, 30, sd, 0.97, 1.03, n))
	var formants := [
		[SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 640.0), Vector2(0.6, 560.0)]), 5.0, 1.0],
		[SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 1150.0), Vector2(0.6, 1000.0)]), 7.0, 0.6],
		[SynthDSP.ctrl_const(n, 2450.0), 9.0, 0.25],
	]
	var out := SynthDSP.voice(n, fs, f0, formants, 0.25, sd, 170.0)
	SynthDSP.apply_ctrl(out, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.03, 1.0), Vector2(0.18, 0.85), Vector2(0.45, 0.25), Vector2(0.6, 0.0)], true))
	SynthDSP.normalize(out, 0.9)
	SynthDSP.saturate(out, 1.2)
	SynthDSP.normalize(out, 0.85)
	return out


static func npc_scream(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 1.5)
	var cnt := SynthDSP.ctrl_count(n)
	var f0 := SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 330.0), Vector2(0.22, 560.0), Vector2(0.9, 600.0), Vector2(1.2, 540.0), Vector2(1.5, 420.0)], true)
	var jit := SynthDSP.ctrl_periodic(n, 60, sd, 0.985, 1.015, n)
	for j in cnt:
		var t := float(j * SynthDSP.BLOCK) / fs
		f0[j] *= (1.0 + 0.025 * sin(TAU * 5.5 * t) * minf(t / 0.3, 1.0)) * jit[j]
	var formants := [
		[SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 800.0), Vector2(1.5, 700.0)]), 4.0, 1.0],
		[SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 1250.0), Vector2(0.7, 1450.0), Vector2(1.5, 1200.0)], true), 6.0, 0.7],
		[SynthDSP.ctrl_const(n, 2900.0), 8.0, 0.3],
		[SynthDSP.ctrl_const(n, 3600.0), 10.0, 0.12],
	]
	var out := SynthDSP.voice(n, fs, f0, formants, 0.35, sd + 1, 620.0)
	SynthDSP.apply_ctrl(out, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.08, 0.9), Vector2(0.3, 1.0), Vector2(1.1, 0.85), Vector2(1.5, 0.0)], true))
	SynthDSP.normalize(out, 0.9)
	SynthDSP.saturate(out, 1.4)
	SynthDSP.normalize(out, 0.8)
	return out


static func npc_shout(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.75)
	var h := SynthDSP.white(n, sd)
	SynthDSP.bandpass(h, fs, 1600.0, 1.0)
	SynthDSP.apply_ctrl(h, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.02, 0.5), Vector2(0.08, 0.0)]))
	var f0 := SynthDSP.ctrl_points(n, fs, [Vector2(0.05, 200.0), Vector2(0.18, 255.0), Vector2(0.5, 230.0), Vector2(0.75, 185.0)], true)
	var formants := [
		[SynthDSP.ctrl_points(n, fs, [Vector2(0.05, 650.0), Vector2(0.4, 520.0), Vector2(0.75, 420.0)]), 5.0, 1.0],
		[SynthDSP.ctrl_points(n, fs, [Vector2(0.05, 1750.0), Vector2(0.75, 2150.0)]), 7.0, 0.55],
		[SynthDSP.ctrl_const(n, 2700.0), 9.0, 0.25],
	]
	var out := SynthDSP.voice(n, fs, f0, formants, 0.15, sd + 1, 260.0)
	SynthDSP.apply_ctrl(out, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.05, 0.0), Vector2(0.1, 1.0), Vector2(0.45, 0.8), Vector2(0.75, 0.0)], true))
	SynthDSP.normalize(out, 0.8)
	SynthDSP.normalize(h, 0.35)
	SynthDSP.mix(out, h, 1.0)
	SynthDSP.normalize(out, 0.8)
	return out


static func body_impact(fs: int, sd: int) -> PackedFloat32Array:
	var out := SynthDSP.zeros(_s(fs, 0.35))
	SynthDSP.add_noise_burst(out, fs, 0, 0.06, 0.025, 1.0, sd, 0.08)
	SynthDSP.add_ping(out, fs, 0, 72.0, 0.07, 0.6, false, true)
	var slap := SynthDSP.white(_s(fs, 0.06), sd + 1)
	SynthDSP.bandpass(slap, fs, 1300.0, 0.9)
	SynthDSP.env_exp(slap, fs, 0, 0.001, 0.012)
	SynthDSP.normalize(slap, 0.25)
	SynthDSP.mix(out, slap, 1.0)
	SynthDSP.fade_out(out, fs, 0.04)
	SynthDSP.normalize(out, 0.85)
	return out


static func wiper(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 0.9)
	var out := SynthDSP.white(n, sd)
	SynthDSP.svf(out, fs, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 1300.0), Vector2(0.4, 2300.0), Vector2(0.8, 1400.0)], true), 2.2, SynthDSP.BP)
	SynthDSP.apply_ctrl(out, SynthDSP.ctrl_points(n, fs, [Vector2(0.0, 0.0), Vector2(0.08, 0.7), Vector2(0.4, 1.0), Vector2(0.75, 0.6), Vector2(0.82, 0.0)], true))
	SynthDSP.normalize(out, 0.6)
	var cnt := SynthDSP.ctrl_count(n)
	var sf := PackedFloat32Array()
	sf.resize(cnt)
	for j in cnt:
		sf[j] = 880.0 * (1.0 + 0.03 * sin(TAU * 13.0 * float(j * SynthDSP.BLOCK) / fs))
	var squeak := SynthDSP.osc(n, fs, SynthDSP.sine_table(), sf)
	SynthDSP.apply_ctrl(squeak, SynthDSP.ctrl_points(n, fs, [Vector2(0.3, 0.0), Vector2(0.45, 0.25), Vector2(0.6, 0.0)], true))
	SynthDSP.mix(out, squeak, 1.0)
	var motor := SynthDSP.osc(n, fs, SynthDSP.saw_table(8), SynthDSP.ctrl_const(n, 160.0))
	SynthDSP.mix(out, motor, 0.05)
	var th := _s(fs, 0.83)
	SynthDSP.add_ping(out, fs, th, 140.0, 0.03, 0.5, false, true)
	SynthDSP.add_noise_burst(out, fs, th, 0.02, 0.006, 0.3, sd + 1, 0.2)
	SynthDSP.fade_out(out, fs, 0.03)
	SynthDSP.normalize(out, 0.75)
	return out


static func heartbeat_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 1.2)
	var out := SynthDSP.zeros(n)
	for beat in 2:
		var st := _s(fs, 0.6 * beat)
		SynthDSP.add_ping(out, fs, st, 48.0, 0.07, 0.9, true, true)
		SynthDSP.add_ping(out, fs, st, 96.0, 0.04, 0.3, true, true)
		SynthDSP.add_noise_burst(out, fs, st, 0.05, 0.02, 0.3, sd + beat, 0.02, false, true)
		var d := st + _s(fs, 0.24)
		SynthDSP.add_ping(out, fs, d, 64.0, 0.05, 0.65, true, true)
		SynthDSP.add_noise_burst(out, fs, d, 0.04, 0.015, 0.2, sd + 10 + beat, 0.02, false, true)
	SynthDSP.lowpass(out, fs, 180.0, 0.7071, true)
	SynthDSP.normalize(out, 0.9)
	return out


## Two-tone attention signal (853 + 960 Hz) in three pulses, band-limited like a broadcast.
static func emergency_alert(fs: int, _sd: int) -> PackedFloat32Array:
	var n := _s(fs, 3.0)
	var out := SynthDSP.osc(n, fs, SynthDSP.sine_table(), SynthDSP.ctrl_const(n, 853.0))
	SynthDSP.mix(out, SynthDSP.osc(n, fs, SynthDSP.sine_table(), SynthDSP.ctrl_const(n, 960.0)), 1.0)
	var cnt := SynthDSP.ctrl_count(n)
	var g := PackedFloat32Array()
	g.resize(cnt)
	for j in cnt:
		var t := float(j * SynthDSP.BLOCK) / fs
		var u := fmod(t, 1.0)
		g[j] = clampf(minf(u / 0.008, (0.9 - u) / 0.008), 0.0, 1.0) if t < 2.95 else 0.0
	SynthDSP.apply_ctrl(out, g)
	SynthDSP.highpass(out, fs, 300.0)
	SynthDSP.lowpass(out, fs, 3400.0)
	SynthDSP.normalize(out, 0.8)
	return out


static func birds_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 4.0)
	var xf := _s(fs, 0.3)
	var bed := SynthDSP.pink(n + xf, sd)
	SynthDSP.highpass(bed, fs, 1500.0)
	var out := SynthDSP.make_loop(bed, xf)
	SynthDSP.normalize_rms(out, 0.012)
	var rng := _rng(sd + 1)
	for i in 16:
		var st := rng.randi_range(0, n - 1)
		var a := rng.randf_range(0.15, 0.6)
		var kind := rng.randi_range(0, 2)
		if kind == 0:
			var up := rng.randf() < 0.6
			var fa := rng.randf_range(2400.0, 3200.0)
			var fb := rng.randf_range(4000.0, 5200.0)
			SynthDSP.add_tone(out, fs, st, rng.randf_range(0.05, 0.09), fa if up else fb, fb if up else fa, a, true)
		elif kind == 1:
			var base := rng.randf_range(3000.0, 3800.0)
			var notes := rng.randi_range(5, 8)
			for k in notes:
				SynthDSP.add_tone(out, fs, st + _s(fs, 0.05 * k), 0.035, base + 400.0, base - 300.0, a * 0.8, true)
		else:
			var f1 := rng.randf_range(2900.0, 3300.0)
			SynthDSP.add_tone(out, fs, st, 0.18, f1, f1 * 0.98, a, true)
			SynthDSP.add_tone(out, fs, st + _s(fs, 0.22), 0.18, f1 * 0.84, f1 * 0.82, a * 0.9, true)
	SynthDSP.normalize(out, 0.7)
	return out


static func city_ambience_loop(fs: int, sd: int) -> PackedFloat32Array:
	var n := _s(fs, 4.0)
	var xf := _s(fs, 0.4)
	var m := n + xf
	var hum := SynthDSP.brown(m, sd)
	SynthDSP.lowpass(hum, fs, 220.0)
	SynthDSP.normalize_rms(hum, 0.2)
	var tires := SynthDSP.pink(m, sd + 1)
	SynthDSP.bandpass(tires, fs, 700.0, 0.7)
	SynthDSP.normalize_rms(tires, 0.1)
	var cnt := SynthDSP.ctrl_count(m)
	var swell := PackedFloat32Array()
	swell.resize(cnt)
	var period := float(n) / fs
	for j in cnt:
		var t := fmod(float(j * SynthDSP.BLOCK) / fs, period)
		var d1 := (t - 1.0) / 0.5
		var d2 := (t - 2.9) / 0.6
		swell[j] = 0.3 + exp(-d1 * d1) + 0.7 * exp(-d2 * d2)
	SynthDSP.apply_ctrl(tires, swell)
	var murmur := SynthDSP.white(m, sd + 2)
	SynthDSP.svf_const(murmur, fs, 600.0, 1.5, SynthDSP.BP)
	SynthDSP.apply_ctrl(murmur, SynthDSP.ctrl_periodic(m, 64, sd + 3, 0.0, 1.0, n))
	SynthDSP.normalize_rms(murmur, 0.04)
	SynthDSP.mix(hum, tires, 1.0)
	SynthDSP.mix(hum, murmur, 1.0)
	var out := SynthDSP.make_loop(hum, xf)
	SynthDSP.normalize(out, 0.8)
	return out

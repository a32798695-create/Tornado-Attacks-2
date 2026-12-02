class_name SynthDSP
extends RefCounted
## Offline DSP toolkit for the procedural sound bank (Agent 8).
##
## Pure static functions on PackedFloat32Array buffers: no shared state, therefore safe to call
## from WorkerThreadPool tasks. Loops are written flat (no per-sample function calls) because
## GDScript per-sample cost dominates generation time on phones.
##
## Conventions: `fs` = sample rate (Hz); control curves ("ctrl") hold one value per BLOCK samples
## and are linearly interpolated; `wrap = true` writes events modulo the buffer length so that
## event-based loops (rain drops, crackle, chirps) are seamless without cross-fades.

const BLOCK := 32
const TABLE := 2048

enum { LP, BP, HP }


# =====================================================================================
# Buffers
# =====================================================================================
static func zeros(n: int) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(n)
	b.fill(0.0)
	return b


static func samples(fs: int, seconds: float) -> int:
	return maxi(int(round(seconds * fs)), 1)


static func ctrl_count(n: int) -> int:
	return n / BLOCK + 2


## Deterministic seed from an id string.
static func seed_of(id: StringName, salt: int = 0) -> int:
	return (hash(String(id)) ^ (salt * 2654435761)) & 0x7fffffff


# =====================================================================================
# Noise sources
# =====================================================================================
static func white(n: int, seed: int, amp: float = 1.0) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(n)
	var s: int = (seed * 1664525 + 1013904223) & 0x7fffffff
	var k := 2.0 * amp / 2147483648.0
	for i in n:
		s = (s * 1103515245 + 12345) & 0x7fffffff
		b[i] = float(s) * k - amp
	return b


## Pink-ish noise (Paul Kellet "economy" filter), roughly unit peak.
static func pink(n: int, seed: int) -> PackedFloat32Array:
	var b := white(n, seed)
	var b0 := 0.0
	var b1 := 0.0
	var b2 := 0.0
	for i in n:
		var w: float = b[i]
		b0 = 0.99765 * b0 + w * 0.099046
		b1 = 0.963 * b1 + w * 0.2965164
		b2 = 0.57 * b2 + w * 1.0526913
		b[i] = (b0 + b1 + b2 + w * 0.1848) * 0.25
	return b


## Brown (red) noise: leaky integrated white noise.
static func brown(n: int, seed: int) -> PackedFloat32Array:
	var b := white(n, seed)
	var y := 0.0
	for i in n:
		y = (y + b[i] * 0.04) * 0.996
		b[i] = y * 2.5
	return b


# =====================================================================================
# Filters (in place)
# =====================================================================================
static func lp1(b: PackedFloat32Array, fs: int, fc: float) -> void:
	var a := 1.0 - exp(-TAU * fc / fs)
	var y := 0.0
	for i in b.size():
		y += a * (b[i] - y)
		b[i] = y


static func hp1(b: PackedFloat32Array, fs: int, fc: float) -> void:
	var a := 1.0 - exp(-TAU * fc / fs)
	var y := 0.0
	for i in b.size():
		var x: float = b[i]
		y += a * (x - y)
		b[i] = x - y


## RBJ biquad, transposed direct form II. `periodic` primes the state with the buffer tail so
## a seamless loop stays seamless after filtering.
static func _biquad(b: PackedFloat32Array, b0: float, b1: float, b2: float, a1: float, a2: float, periodic: bool) -> void:
	var n := b.size()
	var z1 := 0.0
	var z2 := 0.0
	if periodic:
		for i in range(maxi(n - 4096, 0), n):
			var xp: float = b[i]
			var yp := b0 * xp + z1
			z1 = b1 * xp - a1 * yp + z2
			z2 = b2 * xp - a2 * yp
	for i in n:
		var x: float = b[i]
		var y := b0 * x + z1
		z1 = b1 * x - a1 * y + z2
		z2 = b2 * x - a2 * y
		b[i] = y


static func lowpass(b: PackedFloat32Array, fs: int, fc: float, q: float = 0.7071, periodic: bool = false) -> void:
	var w := TAU * clampf(fc, 5.0, fs * 0.45) / fs
	var cw := cos(w)
	var al := sin(w) / (2.0 * q)
	var a0 := 1.0 + al
	_biquad(b, (1.0 - cw) * 0.5 / a0, (1.0 - cw) / a0, (1.0 - cw) * 0.5 / a0, -2.0 * cw / a0, (1.0 - al) / a0, periodic)


static func highpass(b: PackedFloat32Array, fs: int, fc: float, q: float = 0.7071, periodic: bool = false) -> void:
	var w := TAU * clampf(fc, 5.0, fs * 0.45) / fs
	var cw := cos(w)
	var al := sin(w) / (2.0 * q)
	var a0 := 1.0 + al
	_biquad(b, (1.0 + cw) * 0.5 / a0, -(1.0 + cw) / a0, (1.0 + cw) * 0.5 / a0, -2.0 * cw / a0, (1.0 - al) / a0, periodic)


## Band-pass with 0 dB peak gain.
static func bandpass(b: PackedFloat32Array, fs: int, fc: float, q: float = 1.0, periodic: bool = false) -> void:
	var w := TAU * clampf(fc, 5.0, fs * 0.45) / fs
	var al := sin(w) / (2.0 * q)
	var a0 := 1.0 + al
	_biquad(b, al / a0, 0.0, -al / a0, -2.0 * cos(w) / a0, (1.0 - al) / a0, periodic)


## Zavalishin TPT state-variable filter with a modulated cutoff (one Hz value per BLOCK).
## mode: LP, BP (unity peak) or HP. Stable under fast modulation.
static func svf(b: PackedFloat32Array, fs: int, cut: PackedFloat32Array, q: float, mode: int) -> void:
	var n := b.size()
	var k := 1.0 / maxf(q, 0.05)
	var ic1 := 0.0
	var ic2 := 0.0
	var nyq := fs * 0.45
	var last := cut.size() - 1
	var i := 0
	var blk := 0
	while i < n:
		var fc: float = cut[mini(blk, last)]
		var g := tan(PI * clampf(fc, 10.0, nyq) / fs)
		var a1 := 1.0 / (1.0 + g * (g + k))
		var a2 := g * a1
		var a3 := g * a2
		var end := mini(i + BLOCK, n)
		if mode == LP:
			for j in range(i, end):
				var v3: float = b[j] - ic2
				var v1 := a1 * ic1 + a2 * v3
				var v2 := ic2 + a2 * ic1 + a3 * v3
				ic1 = 2.0 * v1 - ic1
				ic2 = 2.0 * v2 - ic2
				b[j] = v2
		elif mode == BP:
			for j in range(i, end):
				var v3: float = b[j] - ic2
				var v1 := a1 * ic1 + a2 * v3
				var v2 := ic2 + a2 * ic1 + a3 * v3
				ic1 = 2.0 * v1 - ic1
				ic2 = 2.0 * v2 - ic2
				b[j] = v1 * k
		else:
			for j in range(i, end):
				var x: float = b[j]
				var v3 := x - ic2
				var v1 := a1 * ic1 + a2 * v3
				var v2 := ic2 + a2 * ic1 + a3 * v3
				ic1 = 2.0 * v1 - ic1
				ic2 = 2.0 * v2 - ic2
				b[j] = x - k * v1 - v2
		i = end
		blk += 1


static func svf_const(b: PackedFloat32Array, fs: int, fc: float, q: float, mode: int) -> void:
	svf(b, fs, PackedFloat32Array([fc]), q, mode)


# =====================================================================================
# Control curves (one value per BLOCK samples)
# =====================================================================================
static func ctrl_const(n: int, v: float) -> PackedFloat32Array:
	var c := PackedFloat32Array()
	c.resize(ctrl_count(n))
	c.fill(v)
	return c


## Smooth random curve in [lo, hi], periodic over `period_samples` (use the loop length).
static func ctrl_periodic(n: int, knots: int, seed: int, lo: float, hi: float, period_samples: int) -> PackedFloat32Array:
	var cnt := ctrl_count(n)
	var kv := white(knots, seed, 0.5)
	var c := PackedFloat32Array()
	c.resize(cnt)
	var period_blocks := maxf(float(period_samples) / BLOCK, 1.0)
	for j in cnt:
		var pos := fmod(float(j), period_blocks) / period_blocks * knots
		var k0 := int(pos)
		var f := pos - k0
		f = f * f * (3.0 - 2.0 * f)
		var v := lerpf(kv[k0 % knots], kv[(k0 + 1) % knots], f) + 0.5
		c[j] = lo + (hi - lo) * v
	return c


## Piecewise-linear curve through (time_s, value) points (sorted by time).
static func ctrl_points(n: int, fs: int, pts: Array, smooth: bool = false) -> PackedFloat32Array:
	var cnt := ctrl_count(n)
	var c := PackedFloat32Array()
	c.resize(cnt)
	var seg := 0
	var last := pts.size() - 1
	for j in cnt:
		var t := float(j * BLOCK) / fs
		while seg < last - 1 and t > (pts[seg + 1] as Vector2).x:
			seg += 1
		var a: Vector2 = pts[seg]
		var bb: Vector2 = pts[mini(seg + 1, last)]
		var v: float
		if t <= a.x:
			v = a.y
		elif t >= bb.x:
			v = bb.y
		else:
			var f := (t - a.x) / maxf(bb.x - a.x, 0.00001)
			if smooth:
				f = f * f * (3.0 - 2.0 * f)
			v = lerpf(a.y, bb.y, f)
		c[j] = v
	return c


static func ctrl_scale(c: PackedFloat32Array, k: float) -> PackedFloat32Array:
	var o := c.duplicate()
	for j in o.size():
		o[j] *= k
	return o


static func ctrl_mul(a: PackedFloat32Array, b: PackedFloat32Array) -> PackedFloat32Array:
	var o := a.duplicate()
	var lb := b.size() - 1
	for j in o.size():
		o[j] *= b[mini(j, lb)]
	return o


## Multiplies a buffer by a control curve (linearly interpolated inside each block).
static func apply_ctrl(b: PackedFloat32Array, c: PackedFloat32Array) -> void:
	var n := b.size()
	var last := c.size() - 1
	var inv := 1.0 / BLOCK
	var i := 0
	var blk := 0
	while i < n:
		var g: float = c[mini(blk, last)]
		var dg: float = (c[mini(blk + 1, last)] - g) * inv
		var end := mini(i + BLOCK, n)
		for j in range(i, end):
			b[j] *= g
			g += dg
		i = end
		blk += 1


## Exact number of oscillator cycles a frequency curve produces over n samples.
static func ctrl_cycles(c: PackedFloat32Array, n: int, fs: int) -> float:
	var total := 0.0
	var last := c.size() - 1
	var blocks := n / BLOCK
	for j in blocks:
		total += (c[mini(j, last)] + c[mini(j + 1, last)]) * 0.5 * BLOCK
	var rest := n - blocks * BLOCK
	if rest > 0:
		total += c[mini(blocks, last)] * rest
	return total / fs


# =====================================================================================
# Envelopes & gain
# =====================================================================================
## Linear attack, then exponential decay with time constant `decay` (s). Silence before `start`.
static func env_exp(b: PackedFloat32Array, fs: int, start: int, attack: float, decay: float) -> void:
	var n := b.size()
	for i in mini(start, n):
		b[i] = 0.0
	var att := maxi(int(attack * fs), 1)
	var d := exp(-1.0 / maxf(decay * fs, 1.0))
	var g := 1.0
	for i in range(start, n):
		var k := i - start
		if k < att:
			b[i] *= float(k) / att
		else:
			b[i] *= g
			g *= d


static func fade_in(b: PackedFloat32Array, fs: int, seconds: float) -> void:
	var m := mini(samples(fs, seconds), b.size())
	for i in m:
		b[i] *= float(i) / m


static func fade_out(b: PackedFloat32Array, fs: int, seconds: float) -> void:
	var n := b.size()
	var m := mini(samples(fs, seconds), n)
	for i in m:
		b[n - 1 - i] *= float(i) / m


static func scale(b: PackedFloat32Array, g: float) -> void:
	for i in b.size():
		b[i] *= g


static func peak(b: PackedFloat32Array) -> float:
	var hi := 0.0
	var lo := 0.0
	for i in b.size():
		var v: float = b[i]
		if v > hi:
			hi = v
		elif v < lo:
			lo = v
	return maxf(hi, -lo)


static func rms(b: PackedFloat32Array) -> float:
	var s := 0.0
	var n := b.size()
	var step := 1 if n < 20000 else 3
	var cnt := 0
	var i := 0
	while i < n:
		var v: float = b[i]
		s += v * v
		cnt += 1
		i += step
	return sqrt(s / maxf(cnt, 1.0))


static func normalize(b: PackedFloat32Array, target_peak: float = 0.9) -> void:
	var p := peak(b)
	if p > 0.000001:
		scale(b, target_peak / p)


static func normalize_rms(b: PackedFloat32Array, target: float) -> void:
	var r := rms(b)
	if r > 0.0000001:
		scale(b, target / r)


## Rational tanh-like soft clipper; `drive` > 1 adds density / saturation.
static func saturate(b: PackedFloat32Array, drive: float) -> void:
	for i in b.size():
		var x: float = b[i] * drive
		if x > 3.0:
			x = 1.0
		elif x < -3.0:
			x = -1.0
		else:
			var x2 := x * x
			x = x * (27.0 + x2) / (27.0 + 9.0 * x2)
		b[i] = x


# =====================================================================================
# Mixing
# =====================================================================================
static func mix(dst: PackedFloat32Array, src: PackedFloat32Array, gain: float, offset: int = 0) -> void:
	var n := mini(src.size(), dst.size() - offset)
	for i in n:
		dst[i + offset] += src[i] * gain


## Feed-forward echo tap, in place (processed backwards so taps read the dry signal).
static func echo(b: PackedFloat32Array, fs: int, delay_s: float, gain: float) -> void:
	var d := samples(fs, delay_s)
	for i in range(b.size() - 1, d - 1, -1):
		b[i] += b[i - d] * gain


## Tiny feedback-comb "room" for large impacts / thunder (damped, mono).
static func diffuse(b: PackedFloat32Array, fs: int, wet: float, decay: float = 0.55) -> void:
	var n := b.size()
	var d1 := samples(fs, 0.0297)
	var d2 := samples(fs, 0.0371)
	var d3 := samples(fs, 0.0411)
	var c1 := zeros(n)
	var c2 := zeros(n)
	var c3 := zeros(n)
	var s1 := 0.0
	var s2 := 0.0
	var s3 := 0.0
	for i in n:
		var x: float = b[i]
		var y1 := x
		var y2 := x
		var y3 := x
		if i >= d1:
			s1 += 0.4 * (c1[i - d1] - s1)
			y1 += s1 * decay
		if i >= d2:
			s2 += 0.4 * (c2[i - d2] - s2)
			y2 += s2 * decay
		if i >= d3:
			s3 += 0.4 * (c3[i - d3] - s3)
			y3 += s3 * decay
		c1[i] = y1
		c2[i] = y2
		c3[i] = y3
		b[i] = x * (1.0 - wet) + (y1 + y2 + y3 - 3.0 * x) * wet * 0.5


## Turns a buffer of n + xf samples into a seamless loop of n samples (equal-power cross-fade
## of the tail into the head).
static func make_loop(b: PackedFloat32Array, xf: int) -> PackedFloat32Array:
	var n := b.size() - xf
	var out := b.slice(0, n)
	for i in xf:
		var t := float(i) / xf * PI * 0.5
		out[i] = b[i] * sin(t) + b[n + i] * cos(t)
	return out


# =====================================================================================
# Event generators (additive, optional wrap for loops)
# =====================================================================================
## Exponentially decaying sinusoid (one modal partial) starting at sample `start`.
## soft = true starts at zero phase (no click; use for low thumps).
static func add_ping(b: PackedFloat32Array, fs: int, start: int, freq: float, decay: float, amp: float, wrap: bool = false, soft: bool = false) -> void:
	var n := b.size()
	var w := TAU * freq / fs
	if w >= PI * 0.98 or w <= 0.0 or n == 0:
		return
	var r := exp(-1.0 / maxf(decay * fs, 1.0))
	var c := 2.0 * r * cos(w)
	var r2 := r * r
	var length := mini(int(decay * fs * 5.3) + 1, n)   # -46 dB tail
	if not wrap:
		length = mini(length, n - start)
	var ya := 0.0 if soft else amp
	var yb := amp * r * sin(w) if soft else amp * r * cos(w)
	var idx := start % n if wrap else start
	for k in length:
		b[idx] += ya
		var yn := c * yb - r2 * ya
		ya = yb
		yb = yn
		idx += 1
		if idx >= n:
			idx = 0
			if not wrap:
				return


## Noise grain with exponential decay. `lp` = one-pole coefficient (1 = bright, 0.05 = dull);
## hp = true returns the high-passed residue instead (crisp clicks).
static func add_noise_burst(b: PackedFloat32Array, fs: int, start: int, dur: float, decay: float, amp: float, seed: int, lp: float = 1.0, hp: bool = false, wrap: bool = false) -> void:
	var n := b.size()
	if n == 0:
		return
	var length := mini(samples(fs, dur), n)
	if not wrap:
		length = mini(length, n - start)
	var d := exp(-1.0 / maxf(decay * fs, 1.0))
	var g := amp
	var s: int = (seed * 747796405 + 2891336453) & 0x7fffffff
	var y := 0.0
	var k := 2.0 / 2147483648.0
	var idx := start % n if wrap else start
	for i in length:
		s = (s * 1103515245 + 12345) & 0x7fffffff
		var x := float(s) * k - 1.0
		y += lp * (x - y)
		b[idx] += (x - y if hp else y) * g
		g *= d
		idx += 1
		if idx >= n:
			idx = 0
			if not wrap:
				return


## Sine tone with a linear frequency glide and a sin-shaped (soft) envelope.
static func add_tone(b: PackedFloat32Array, fs: int, start: int, dur: float, f0: float, f1: float, amp: float, wrap: bool = false) -> void:
	var n := b.size()
	var length := mini(samples(fs, dur), n)
	if not wrap:
		length = mini(length, n - start)
	var ph := 0.0
	var idx := start % n if wrap else start
	var inv := 1.0 / maxf(length, 1.0)
	for i in length:
		var u := float(i) * inv
		ph += TAU * lerpf(f0, f1, u) / fs
		b[idx] += sin(ph) * sin(u * PI) * amp
		idx += 1
		if idx >= n:
			idx = 0
			if not wrap:
				return


# =====================================================================================
# Oscillators
# =====================================================================================
## Single-cycle wavetable (TABLE + 1 samples, guard point) from harmonic amplitudes.
static func harmonic_table(amps: PackedFloat32Array) -> PackedFloat32Array:
	var t := zeros(TABLE + 1)
	for h in amps.size():
		var a: float = amps[h]
		if absf(a) < 0.000001:
			continue
		var hw := TAU * (h + 1) / TABLE
		for i in TABLE:
			t[i] += a * sin(hw * i)
	t[TABLE] = t[0]
	normalize(t, 1.0)
	return t


## Band-limited sawtooth table with `harmonics` partials (1/h roll-off).
static func saw_table(harmonics: int) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(maxi(harmonics, 1))
	for h in a.size():
		a[h] = 1.0 / (h + 1)
	return harmonic_table(a)


static func sine_table() -> PackedFloat32Array:
	return harmonic_table(PackedFloat32Array([1.0]))


## Wavetable oscillator; `freq` = Hz control curve; phase0 in cycles.
static func osc(n: int, fs: int, table: PackedFloat32Array, freq: PackedFloat32Array, phase0: float = 0.0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var tsize := float(TABLE)
	var ph := fposmod(phase0, 1.0) * tsize
	var last := freq.size() - 1
	var kf := tsize / fs
	var inv := 1.0 / BLOCK
	var i := 0
	var blk := 0
	while i < n:
		var f0: float = freq[mini(blk, last)]
		var f1: float = freq[mini(blk + 1, last)]
		var inc := f0 * kf
		var dinc := (f1 - f0) * kf * inv
		var end := mini(i + BLOCK, n)
		for j in range(i, end):
			var ip := int(ph)
			var fr := ph - ip
			var a: float = table[ip]
			out[j] = a + (table[ip + 1] - a) * fr
			ph += inc
			inc += dinc
			if ph >= tsize:
				ph -= tsize
		i = end
		blk += 1
	return out


## Formant voice: band-limited glottal source + aspiration through parallel band-pass formants.
## formants: Array of [freq_ctrl: PackedFloat32Array, q: float, gain: float].
static func voice(n: int, fs: int, f0: PackedFloat32Array, formants: Array, breath: float, seed: int, max_f0: float) -> PackedFloat32Array:
	var harmonics := clampi(int(fs * 0.42 / maxf(max_f0, 50.0)), 4, 48)
	var src := osc(n, fs, saw_table(harmonics), f0)
	lp1(src, fs, 3200.0)
	var asp := white(n, seed + 11)
	highpass(asp, fs, 900.0)
	mix(src, asp, breath)
	var out := zeros(n)
	for f: Array in formants:
		var band := src.duplicate()
		svf(band, fs, f[0], float(f[1]), BP)
		mix(out, band, float(f[2]))
	return out


# =====================================================================================
# Export
# =====================================================================================
## Packs a float buffer into a 16-bit mono AudioStreamWAV (two samples per int32 word).
static func to_wav(b: PackedFloat32Array, fs: int, loop: bool) -> AudioStreamWAV:
	var n := b.size()
	var half := (n + 1) / 2
	var words := PackedInt32Array()
	words.resize(half)
	for k in half:
		var i0 := k * 2
		var v0: float = b[i0]
		if v0 > 1.0:
			v0 = 1.0
		elif v0 < -1.0:
			v0 = -1.0
		var v1 := 0.0
		if i0 + 1 < n:
			v1 = b[i0 + 1]
			if v1 > 1.0:
				v1 = 1.0
			elif v1 < -1.0:
				v1 = -1.0
		words[k] = (int(v0 * 32767.0) & 0xFFFF) | (int(v1 * 32767.0) << 16)
	var bytes := words.to_byte_array()
	bytes.resize(n * 2)
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = fs
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = n
	return w

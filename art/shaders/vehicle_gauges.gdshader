shader_type spatial;
// Backlit instrument cluster of the player's car (first-person cockpit, VehicleDressing):
// speedometer (left) and tachometer (right) with major / minor ticks, the tachometer red zone and
// needles, plus a small amber trip display between them. Fully procedural, no textures.
// The quad is GAUGE aspect wide and 1 tall in shader units; UV (0,0) is its top-left corner.
// Instance uniforms (VehicleDressing.update_gauges, every physics tick while the player drives):
//   speed_frac / rpm_frac  needle positions as a fraction of the 240° sweep
//   redline_frac           start of the tachometer red zone
//   backlight              0 = unlit (engine off / wrecked), 1 = lit
render_mode cull_back;

instance uniform float speed_frac = 0.0;
instance uniform float rpm_frac = 0.0;
instance uniform float redline_frac = 0.8;
instance uniform float backlight = 1.0;

uniform float aspect = 3.53;
uniform float dial_offset = 1.15;
uniform vec3 housing_color : source_color = vec3(0.035, 0.035, 0.038);
uniform vec3 face_color : source_color = vec3(0.008, 0.009, 0.012);
uniform vec3 bezel_color : source_color = vec3(0.42, 0.43, 0.45);
uniform vec3 mark_color : source_color = vec3(0.8, 0.9, 1.0);
uniform vec3 needle_color : source_color = vec3(1.0, 0.32, 0.06);
uniform vec3 red_color : source_color = vec3(1.0, 0.06, 0.03);
uniform vec3 display_color : source_color = vec3(1.0, 0.52, 0.1);
uniform float glow = 1.8;

const float SWEEP = 4.18879;   // 240° of dial travel, symmetric around 12 o'clock
const float R = 0.46;          // dial radius (quad height = 1)

// Antialiased coverage of a signed distance (inside < 0).
float fill(float d, float w) {
	return 1.0 - smoothstep(-w, w, d);
}

// Signed distance to a capsule a→b of half width hw.
float capsule(vec2 p, vec2 a, vec2 b, float hw) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h) - hw;
}

// One dial centred on p = 0. Returns the emitted colour; `face` = dial coverage, `bezel` = chrome ring.
vec3 dial(vec2 p, float value, float majors, float red_from, float px, out float face, out float bezel) {
	float r = length(p);
	face = fill(r - R, px);
	bezel = fill(abs(r - R - 0.012) - 0.016, px);
	float ang = atan(p.x, p.y);                 // 0 at 12 o'clock, clockwise positive
	float t = ang / SWEEP + 0.5;                // 0 at the start of the sweep, 1 at its end
	float in_sweep = step(0.0, t) * step(t, 1.0);
	float fm = t * majors;
	float d_major = abs(fm - floor(fm + 0.5)) / majors * SWEEP * r;          // arc distance to a major tick
	float fn = t * majors * 2.0;
	float d_minor = abs(fn - floor(fn + 0.5)) / (majors * 2.0) * SWEEP * r;
	float major = fill(d_major - 0.012, px) * fill(abs(r - (R - 0.085)) - 0.05, px);
	float minor = fill(d_minor - 0.006, px) * fill(abs(r - (R - 0.06)) - 0.025, px);
	float arc = fill(abs(r - (R - 0.035)) - 0.005, px);
	float red = step(red_from, t) * fill(abs(r - (R - 0.06)) - 0.03, px);
	float marks = max(max(major, minor), arc * 0.55) * in_sweep;
	vec3 col = mark_color * marks * (1.0 - red * in_sweep) + red_color * red * in_sweep;
	// needle (with a short tail through the hub) and the hub cap
	float na = (clamp(value, -0.01, 1.04) - 0.5) * SWEEP;
	vec2 nd = vec2(sin(na), cos(na));
	float needle = fill(capsule(p, -nd * 0.08, nd * (R - 0.05), 0.013), px);
	col = mix(col, needle_color * 1.5, needle);
	col *= 1.0 - fill(r - 0.05, px);
	// faint radial glow of the backlit face
	col += mark_color * 0.035 * (1.0 - smoothstep(0.0, R, r));
	return col * face;
}

void fragment() {
	vec2 q = vec2((UV.x - 0.5) * aspect, 0.5 - UV.y);
	float px = max(fwidth(q.y) * 0.8, 0.002);
	float face_l;
	float bezel_l;
	float face_r;
	float bezel_r;
	vec3 em = dial(q + vec2(dial_offset, 0.0), speed_frac, 12.0, 2.0, px, face_l, bezel_l);
	em += dial(q - vec2(dial_offset, 0.0), rpm_frac, 8.0, redline_frac, px, face_r, bezel_r);
	float face = max(face_l, face_r);
	float bezel = max(bezel_l, bezel_r) * (1.0 - face);
	// trip display: dim amber panel, fuel and temperature bar graphs
	vec2 dq = q - vec2(0.0, -0.04);
	float panel = fill(max(abs(dq.x) - 0.42, abs(dq.y) - 0.2), px);
	float seg_x = fract((dq.x + 0.36) / 0.08);
	float segs = fill(abs(seg_x - 0.5) * 0.08 - 0.03, px) * step(-0.36, dq.x) * step(dq.x, 0.36);
	float fuel = segs * fill(abs(dq.y - 0.07) - 0.035, px) * step(dq.x, 0.16);
	float temp = segs * fill(abs(dq.y + 0.07) - 0.035, px) * step(dq.x, -0.04);
	em += display_color * (panel * 0.07 + (fuel + temp) * 0.85);
	vec3 base = mix(housing_color, face_color, max(face, panel));
	ALBEDO = mix(base, bezel_color, bezel);
	METALLIC = bezel * 0.85;
	ROUGHNESS = mix(0.45, 0.28, bezel);
	SPECULAR = 0.5;
	EMISSION = em * glow * clamp(backlight, 0.0, 1.0);
}

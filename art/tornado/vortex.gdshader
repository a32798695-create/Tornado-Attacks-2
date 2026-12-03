shader_type spatial;
// One layer of the EF5 tornado (condensation funnel, inner shell, debris sheath, ground dust
// cloud, sub-vortex). The mesh is a unit tube (VERTEX on the unit circle, UV.x = angle 0..1,
// UV.y = 0 bottom .. 1 top); this vertex shader shapes it from the uniforms, so radius /
// formation / rope-out changes are free (no mesh rebuild).
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

global uniform float lightning_flash;
global uniform float storm_intensity;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float height = 1000.0;        // full funnel height (ground -> cloud base), m
uniform float h_bottom = 0.0;         // visible part of the layer: fractions of `height`
uniform float h_top = 1.0;
uniform float r_bottom = 60.0;        // radius at the bottom / top of the layer, m
uniform float r_top = 300.0;
uniform float profile_exp = 2.2;      // radius profile curvature (high = stays thin, flares late)
uniform float bulge = 0.0;            // mid-height bulge (dust cloud), fraction of r_bottom
uniform float tip_taper = 0.0;        // 1 = pointed tip at the bottom (descending funnel)
uniform float tip_len = 0.3;
uniform vec2 lean_offset = vec2(0.0); // horizontal offset of the top, m
uniform float snake_amp = 0.0;        // rope contortion, m
uniform float snake_freq = 1.0;
uniform float orbit_radius = 0.0;     // sub-vortices orbit the main axis
uniform float orbit_speed = 0.0;
uniform float orbit_phase = 0.0;
uniform float wobble = 0.06;
uniform float spin = 0.4;             // texture units per second around the axis
uniform float rise = 0.05;            // upward scroll
uniform float twist = 0.25;           // spiral slant
uniform float noise_scale = 3.0;      // integer: noise repeats around the circumference
uniform float cell_height = 140.0;    // m per vertical noise repeat
uniform vec4 col_bottom : source_color = vec4(0.33, 0.31, 0.29, 1.0);
uniform vec4 col_top : source_color = vec4(0.42, 0.43, 0.45, 1.0);
uniform float opacity = 0.9;
uniform float ragged = 0.35;
uniform float fade_bottom = 0.04;
uniform float fade_top = 0.12;
uniform float rim = 0.35;
uniform float ground_fade = 6.0;
uniform float light_level = 1.0;

varying float v_t;
varying float v_y;
varying float v_u;

void vertex() {
	float t = UV.y;
	float hf = mix(h_bottom, h_top, t);
	float y = hf * height;
	float r = mix(r_bottom, r_top, pow(t, profile_exp)) + bulge * r_bottom * sin(3.14159 * t);
	r *= mix(1.0, smoothstep(0.0, tip_len, t), tip_taper);
	float ang = UV.x * 6.28318;
	r *= 1.0 + wobble * (sin(ang * 3.0 + TIME * 1.7 + hf * 11.0) * 0.6 + sin(ang * 5.0 - TIME * 2.3 + hf * 23.0) * 0.4);
	r = max(r, 0.05);
	vec2 c = lean_offset * pow(hf, 1.6);
	c += snake_amp * vec2(sin(hf * snake_freq * 6.28318 + TIME * 0.35), cos(hf * snake_freq * 4.7 + TIME * 0.27)) * sin(3.14159 * clamp(hf, 0.0, 1.0));
	float oa = orbit_phase + TIME * orbit_speed;
	c += orbit_radius * vec2(cos(oa), sin(oa));
	vec2 dir = normalize(vec2(VERTEX.x, VERTEX.z) + vec2(1e-5));
	VERTEX = vec3(c.x + dir.x * r, y, c.y + dir.y * r);
	NORMAL = vec3(dir.x, 0.0, dir.y);
	v_t = t;
	v_y = y;
	v_u = UV.x;
}

void fragment() {
	float vy = v_y / cell_height - TIME * rise;
	float sp = TIME * spin;
	vec2 uv1 = vec2(v_u * noise_scale - sp + vy * twist, vy);
	float n1 = texture(noise_tex, uv1).r;
	float n2 = texture(noise_tex, uv1 * vec2(2.0, 2.3) + vec2(-sp * 0.6, TIME * rise * 0.5)).r;
	float n = n1 * 0.62 + n2 * 0.38;
	float ndv = abs(dot(normalize(NORMAL), VIEW));
	float body = smoothstep(0.02, 0.55, ndv);
	float dens = smoothstep(ragged - 0.22, ragged + 0.22, n + (ndv - 0.45) * 0.55);
	float a = opacity * dens * mix(0.3, 1.0, body);
	a *= smoothstep(0.0, fade_bottom + 1e-4, v_t) * (1.0 - smoothstep(1.0 - fade_top - 1e-4, 1.0, v_t));
	a *= smoothstep(0.0, ground_fade, v_y + ground_fade * 0.2);
	vec3 col = mix(col_bottom.rgb, col_top.rgb, v_t);
	col *= 0.55 + 0.8 * n;
	col += rim * pow(1.0 - ndv, 3.0) * col_top.rgb;
	col *= light_level * mix(1.0, 0.72, storm_intensity) * (1.0 + lightning_flash * 2.5);
	ALBEDO = col;
	ALPHA = clamp(a, 0.0, 1.0);
}

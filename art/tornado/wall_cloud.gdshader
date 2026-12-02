shader_type spatial;
// Rotating mesocyclone base + lowered wall cloud above the tornado. Mesh: polar disc,
// UV.x = angle 0..1, UV.y = radius 0..1 (unit). Shaped in the vertex shader.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

global uniform float lightning_flash;
global uniform float storm_intensity;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float base_height = 1050.0;
uniform float radius = 2600.0;
uniform float wall_radius = 650.0;
uniform float wall_lower = 150.0;
uniform float spin = 0.03;
uniform float opacity = 0.96;
uniform vec4 col_dark : source_color = vec4(0.15, 0.16, 0.18, 1.0);
uniform vec4 col_light : source_color = vec4(0.33, 0.34, 0.36, 1.0);
uniform float light_level = 1.0;

varying float v_r;
varying float v_a;

void vertex() {
	float rf = UV.y;
	float r = rf * radius;
	float a = UV.x * 6.28318;
	float wall = 1.0 - smoothstep(wall_radius * 0.7, wall_radius * 1.3, r);
	float bumps = sin(a * 7.0 + r * 0.004 + TIME * 0.05) * sin(a * 3.0 - r * 0.007) * 28.0 * (1.0 - wall * 0.6);
	float scud = sin(a * 13.0 - TIME * 0.11 + r * 0.01) * 12.0 * wall;
	float y = base_height - wall_lower * wall + bumps + scud - 50.0 * (1.0 - rf);
	VERTEX = vec3(cos(a) * r, y, sin(a) * r);
	NORMAL = vec3(0.0, -1.0, 0.0);
	v_r = r;
	v_a = a;
}

void fragment() {
	float w = spin * wall_radius / max(v_r, wall_radius * 0.35);
	float ang = v_a / 6.28318 + TIME * w * 0.159;
	vec2 uv = vec2(ang * 8.0 + v_r / 900.0, v_r / 420.0);
	float n = texture(noise_tex, uv).r * 0.6 + texture(noise_tex, uv * vec2(2.0, 2.7) + vec2(TIME * 0.003, 0.0)).r * 0.4;
	float edge = 1.0 - smoothstep(radius * 0.5, radius, v_r);
	float wall = 1.0 - smoothstep(wall_radius * 0.8, wall_radius * 1.4, v_r);
	vec3 col = mix(col_dark.rgb, col_light.rgb, n * 0.9 + (1.0 - edge) * 0.3);
	col *= mix(1.0, 0.82, wall);
	col *= light_level * mix(1.0, 0.75, storm_intensity) * (1.0 + lightning_flash * 3.0);
	ALBEDO = col;
	ALPHA = clamp(opacity * edge * smoothstep(0.12, 0.55, n + edge * 0.45 + wall * 0.3), 0.0, 1.0);
}

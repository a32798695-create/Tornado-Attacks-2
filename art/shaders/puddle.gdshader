shader_type spatial;
// Puddle decal (mesh UV 0..1 over its rectangle, lying flat 1 cm above the ground). Fills up with
// `wetness` (noisy shoreline), mirror-like water with rain ripples; a faint damp stain when dry.
render_mode blend_mix, depth_draw_never;
#include "res://art/shaders/inc/common.gdshaderinc"

uniform vec4 water_color : source_color = vec4(0.05, 0.055, 0.06, 1.0);
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float min_fill = 0.12;

varying vec3 v_wpos;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	TANGENT = vec3(1.0, 0.0, 0.0);
	BINORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	float en = texture(detail_tex, v_wpos.xz * 0.6).r - 0.5;
	float fill = clamp(wetness * 1.1, 0.0, 1.0);
	float edge = 0.25 + 0.65 * fill;
	float water = 1.0 - smoothstep(edge - 0.12, edge + 0.04, r + en * 0.4);
	float damp = 1.0 - smoothstep(0.55, 1.0, r + en * 0.3);
	vec2 rip = rain_ripple(v_wpos.xz * 2.5, TIME * 1.3) + rain_ripple(v_wpos.xz * 3.1 + vec2(17.3, 3.7), TIME * 1.1 + 0.5);
	ALBEDO = water_color.rgb;
	ROUGHNESS = mix(0.45, 0.02, water);
	SPECULAR = 0.9;
	NORMAL_MAP = normalize(vec3(rip * rain_intensity * 0.5 * water, 1.0)) * 0.5 + 0.5;
	ALPHA = clamp(max(water * 0.9 * step(0.02, fill), damp * 0.3 * max(fill, min_fill)), 0.0, 1.0);
}

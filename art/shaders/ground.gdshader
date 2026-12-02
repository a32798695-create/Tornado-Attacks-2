shader_type spatial;
// Ground: grass (mode 0) or dirt (mode 1) in world-space XZ (any mesh / PlaneMesh works).
// Large-scale colour variation, dirt patches, wind waves rolling over the grass, rain darkening.
#include "res://art/shaders/inc/common.gdshaderinc"

uniform vec4 color_a : source_color = vec4(0.22, 0.38, 0.13, 1.0);
uniform vec4 color_b : source_color = vec4(0.34, 0.45, 0.17, 1.0);
uniform vec4 dirt_color : source_color = vec4(0.36, 0.28, 0.19, 1.0);
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float mode = 0.0;
uniform float uv_scale = 0.5;
uniform float normal_strength = 0.8;

varying vec3 v_wpos;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 t;
	vec3 b;
	make_tangent_frame(NORMAL, t, b);
	TANGENT = t;
	BINORMAL = b;
}

void fragment() {
	vec2 p = v_wpos.xz;
	float d = texture(detail_tex, p * uv_scale).r;
	float macro = texture(detail_tex, p * 0.013 + vec2(0.5, 0.2)).r;
	float pmask = texture(detail_tex, p * 0.041 + vec2(0.13, 0.77)).r;
	vec3 grass = mix(color_a.rgb, color_b.rgb, smoothstep(0.3, 0.7, macro)) * (0.75 + 0.5 * d);
	vec3 dirt = dirt_color.rgb * (0.75 + 0.5 * d);
	float dirt_mix = mode > 0.5 ? 1.0 : smoothstep(0.68, 0.8, pmask) * 0.85;
	vec3 col = mix(grass, dirt, dirt_mix) * COLOR.rgb;
	vec2 wd = normalize(wind_direction.xz + vec2(0.0001));
	float wave = sin(dot(p, wd) * 0.22 - TIME * (1.2 + wind_speed * 0.12) + d * 2.0);
	col *= 1.0 + 0.1 * wave * wind_strength * (1.0 - dirt_mix);
	float wet = clamp(wetness, 0.0, 1.0);
	col *= mix(1.0, mix(0.72, 0.55, dirt_mix), wet);
	ALBEDO = col;
	ROUGHNESS = mix(mix(0.92, 0.97, dirt_mix), mix(0.55, 0.3, dirt_mix), wet);
	SPECULAR = mix(0.3, 0.55, wet);
#ifndef LOW_QUALITY
	NORMAL_MAP = texture(normal_tex, p * uv_scale * 1.7).rgb;
	NORMAL_MAP_DEPTH = normal_strength * (1.0 - wet * 0.4);
#endif
}

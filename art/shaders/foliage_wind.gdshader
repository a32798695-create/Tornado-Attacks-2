shader_type spatial;
// Trees / bushes: vertex sway from the global wind — trunk bend (UV2.x weight, 0 at the base →
// 1 at the top), branch flutter + leaf jitter (UV2.y weight) — per-instance phase from the
// instance world position + INSTANCE_ID (works with MultiMesh), much stronger near the tornado
// (tangential swirl). COLOR.rgb tints, COLOR.a = crown ambient occlusion. Bark uses is_leaf = 0.
#include "res://art/shaders/inc/common.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float uv_scale = 1.0;
uniform vec2 uv_stretch = vec2(1.0, 1.0);
uniform float normal_strength = 0.8;
uniform float roughness : hint_range(0.0, 1.0) = 0.75;
uniform float bend_amount = 0.7;
uniform float flutter_amount = 0.1;
uniform float translucency = 0.3;
uniform float is_leaf = 1.0;

varying vec3 v_wnrm;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 w = wind_at(origin);
	float mag = length(w);
	float phase = dot(origin.xz, vec2(0.123, 0.217)) + float(INSTANCE_ID) * 0.61;
	float bend_w = UV2.x;
	float flut_w = UV2.y;
	float gust = 0.65 + 0.35 * sin(TIME * (0.6 + mag * 0.5) + phase);
	float sway = sin(TIME * (1.1 + mag * 0.9) + phase) * 0.3 * (0.3 + mag);
	vec3 bend = w * bend_amount * bend_w * (gust * (0.5 + 0.5 * mag) + sway);
	vec3 flut = vec3(sin(TIME * 7.3 + wp.x * 2.1 + phase), sin(TIME * 6.1 + wp.y * 2.7 + phase), sin(TIME * 8.2 + wp.z * 1.9)) * flutter_amount * flut_w * (0.15 + mag * 1.2);
	vec3 disp = bend + flut;
	disp.y -= length(bend.xz) * 0.35 * bend_w;
	float sc = max(length(MODEL_MATRIX[0].xyz), 0.001);
	VERTEX += (vec4(disp, 0.0) * MODEL_MATRIX).xyz / (sc * sc);
	v_wnrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
	vec3 t;
	vec3 b;
	make_tangent_frame(NORMAL, t, b);
	TANGENT = t;
	BINORMAL = b;
}

void fragment() {
	vec2 uv = UV * uv_scale * uv_stretch;
	float d = texture(detail_tex, uv).r;
	vec3 base = albedo.rgb * COLOR.rgb * (0.6 + 0.8 * d);
	float up = clamp(v_wnrm.y, 0.0, 1.0);
	float wet = clamp(wetness, 0.0, 1.0) * mix(0.6, 1.0, up);
	base *= mix(1.0, 0.72, wet);
	ALBEDO = base;
	ROUGHNESS = mix(roughness, 0.3, wet);
	SPECULAR = 0.4;
	AO = COLOR.a;
	AO_LIGHT_AFFECT = 0.25;
#ifndef LOW_QUALITY
	NORMAL_MAP = texture(normal_tex, uv).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	BACKLIGHT = base * translucency * is_leaf;
#endif
}

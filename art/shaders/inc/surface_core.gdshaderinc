// Generic vertex-colour tinted PBR surface used by most Agent 3 materials.
// Optional defines (injected by MaterialLibrary for variants):
//   LOW_QUALITY    no normal map / macro variation / clearcoat (Low preset)
//   SWAY           wind wobble of tall props (prop_sway.gdshader)
//   VEHICLE_LIGHT  instance uniforms lights_on / brake_on / siren_on drive the emission
//   CLEARCOAT_PAINT car paint clear coat
// Vertex colour: rgb tints the albedo, alpha masks the rain wetness (0 = indoor, stays dry).
#include "res://art/shaders/inc/common.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float uv_scale = 1.0;
uniform vec2 uv_stretch = vec2(1.0, 1.0);
uniform float detail_strength = 0.35;
uniform float macro_strength = 0.15;
uniform float normal_strength = 0.6;
uniform float roughness : hint_range(0.0, 1.0) = 0.8;
uniform float roughness_var = 0.15;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular : hint_range(0.0, 1.0) = 0.5;
uniform float wet_response = 1.0;
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 0.0;
uniform float vertex_emission = 0.0;
uniform float world_uv = 0.0;
#ifdef SWAY
uniform float sway_height = 6.0;
uniform float sway_amount = 0.25;
uniform float sway_freq = 1.6;
#endif
#ifdef VEHICLE_LIGHT
instance uniform float lights_on = 0.0;
instance uniform float brake_on = 0.0;
instance uniform float siren_on = 0.0;
uniform float light_kind = 0.0;
#endif

varying vec3 v_wpos;
varying vec3 v_wnrm;

void vertex() {
#ifdef SWAY
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 w = wind_at(origin);
	float mag = length(w);
	float hfac = clamp(VERTEX.y / sway_height, 0.0, 1.5);
	hfac *= hfac;
	float ph = dot(origin.xz, vec2(0.37, 0.71));
	float osc = sin(TIME * sway_freq * (1.0 + mag) + ph) * 0.6 + sin(TIME * sway_freq * 3.1 + ph * 1.7) * 0.3 * mag;
	vec3 push = w * (0.4 + 0.6 * osc) * sway_amount * hfac;
	float sc = max(length(MODEL_MATRIX[0].xyz), 0.001);
	VERTEX += (vec4(push, 0.0) * MODEL_MATRIX).xyz / (sc * sc);
#endif
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
	vec3 t;
	vec3 b;
	make_tangent_frame(NORMAL, t, b);
	TANGENT = t;
	BINORMAL = b;
}

void fragment() {
	vec2 uv = world_uv > 0.5 ? world_planar_uv(v_wpos, v_wnrm) : UV;
	uv *= uv_scale * uv_stretch;
	float d = texture(detail_tex, uv).r;
	vec3 base = albedo.rgb * COLOR.rgb;
	base *= mix(1.0, 0.55 + 0.9 * d, detail_strength);
	float rough = roughness + (d - 0.5) * roughness_var;
#ifndef LOW_QUALITY
	float m = texture(detail_tex, uv * 0.11 + vec2(0.37, 0.61)).r;
	base *= mix(1.0, 0.7 + 0.6 * m, macro_strength);
#endif
	float up = clamp(v_wnrm.y, 0.0, 1.0);
	float wet = clamp(wetness * wet_response * COLOR.a, 0.0, 1.0) * mix(0.55, 1.0, up);
	base *= mix(1.0, 0.62, wet * (1.0 - metallic * 0.7));
	rough = mix(rough, 0.12, wet * mix(0.5, 1.0, up));
	ALBEDO = base;
	ROUGHNESS = clamp(rough, 0.03, 1.0);
	METALLIC = metallic;
	SPECULAR = specular;
#ifndef LOW_QUALITY
	NORMAL_MAP = texture(normal_tex, uv).rgb;
	NORMAL_MAP_DEPTH = normal_strength * (1.0 - wet * 0.6);
#endif
	vec3 em = emission_color.rgb * emission_energy + COLOR.rgb * vertex_emission;
#ifdef VEHICLE_LIGHT
	if (light_kind < 0.5) {
		em += COLOR.rgb * lights_on * 6.0;
	} else if (light_kind < 1.5) {
		em += COLOR.rgb * (lights_on * 1.5 + brake_on * 5.0);
	} else {
		float red = step(COLOR.b, COLOR.r);
		float flash = step(0.5, fract(TIME * 2.2 + red * 0.5)) * step(0.3, fract(TIME * 6.6));
		em += COLOR.rgb * siren_on * flash * 9.0;
	}
#endif
	EMISSION = em;
#ifdef CLEARCOAT_PAINT
#ifndef LOW_QUALITY
	CLEARCOAT = 1.0;
	CLEARCOAT_ROUGHNESS = 0.06;
#endif
#endif
}

shader_type spatial;
// Storm asphalt: darkens and turns glossy with the global `wetness`, noise-masked puddles fill up
// as wetness rises, animated rain-ripple normals scale with `rain_intensity`. Low roughness +
// high specular when wet → SSR on Ultra / sky radiance elsewhere give the wet-street look.
// Lane markings: either the road_marking material (marking = 1) on separate geometry, or paint
// them in the road mesh vertex colours: COLOR.rgb = paint colour, COLOR.a = 0 → marking.
// UV: world XZ (metres), so any road mesh works without UVs.
#include "res://art/shaders/inc/common.gdshaderinc"

uniform vec4 albedo : source_color = vec4(0.11, 0.11, 0.12, 1.0);
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D puddle_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float uv_scale = 0.35;
uniform float puddle_scale = 0.045;
uniform float puddle_amount = 1.0;
uniform float base_wetness = 0.0;
uniform float marking = 0.0;
uniform float ripple_scale = 1.6;
uniform float normal_strength = 0.7;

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
	vec2 wuv = v_wpos.xz;
	float d = texture(detail_tex, wuv * uv_scale).r;
	float grain = texture(detail_tex, wuv * uv_scale * 7.3 + vec2(0.31, 0.17)).r;
	vec3 col = albedo.rgb * (0.72 + 0.45 * d) * (0.85 + 0.3 * grain);
	float paint = clamp(marking + (1.0 - COLOR.a), 0.0, 1.0);
	vec3 paint_col = marking > 0.5 ? albedo.rgb * COLOR.rgb : COLOR.rgb;
	paint_col *= 0.82 + 0.18 * grain;
	col = mix(col, paint_col, paint);
	float w = clamp(wetness + base_wetness, 0.0, 1.0);
	float pn = texture(puddle_tex, wuv * puddle_scale).r;
	float level = 1.0 - w * 0.6;
	float puddle = smoothstep(level, level + 0.06, pn) * puddle_amount * (1.0 - paint * 0.7) * step(0.02, w);
	col *= mix(1.0, mix(0.42, 0.75, paint), w);
	col = mix(col, col * 0.45, puddle);
	float rough = mix(mix(0.82, 0.45, paint) - d * 0.1, mix(0.22, 0.3, paint), w);
	rough = mix(rough, 0.02, puddle);
	vec3 n = texture(normal_tex, wuv * uv_scale * 2.0).rgb * 2.0 - 1.0;
	n.xy *= normal_strength * (1.0 - puddle * 0.9) * (1.0 - w * 0.4);
	float rain = rain_intensity * w;
#ifndef LOW_QUALITY
	vec2 rip = rain_ripple(wuv * ripple_scale, TIME * 1.3) + rain_ripple(wuv * ripple_scale * 1.37 + vec2(17.3, 5.1), TIME * 1.05 + 0.5);
	n.xy += rip * rain * (0.25 + puddle * 0.9);
#else
	n.xy += rain_ripple(wuv * ripple_scale, TIME * 1.3) * rain * puddle * 0.8;
#endif
	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.02, 1.0);
	SPECULAR = mix(0.4, 0.75, w);
	METALLIC = 0.0;
	NORMAL_MAP = normalize(vec3(n.xy, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;
}

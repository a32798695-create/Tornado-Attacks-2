shader_type spatial;
// Procedural architectural surfaces: brick, lap siding, concrete panels, corrugated metal,
// shingles, paving slabs, wood planks, stucco. Pattern chosen at compile time
// (MaterialLibrary injects `#define PATTERN_SET` + one PATTERN_* define; default = brick).
// UV in metres (u along the surface, v downwards). Vertex colour tints, its alpha masks rain.
// Wet darkening + running rain streaks on walls; distant patterns fade to their mean (no moire).
#include "res://art/shaders/inc/common.gdshaderinc"
#ifndef PATTERN_SET
#define PATTERN_BRICK
#endif

uniform vec4 albedo : source_color = vec4(0.55, 0.25, 0.18, 1.0);
uniform vec4 joint_color : source_color = vec4(0.62, 0.6, 0.56, 1.0);
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float uv_scale = 1.0;
uniform float detail_scale = 0.5;
uniform float detail_strength = 0.3;
uniform float tone_var = 0.25;
uniform float roughness : hint_range(0.0, 1.0) = 0.85;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular : hint_range(0.0, 1.0) = 0.5;
uniform float normal_strength = 1.0;
// strength of the noise normal (plaster / grain relief); low for smooth painted boards
uniform float detail_normal = 0.5;
uniform float wet_response = 1.0;
uniform float world_uv = 0.0;
uniform float rust = 0.0;

varying vec3 v_wpos;
varying vec3 v_wnrm;

// returns height (0 joint .. 1 face) and per-element tone in .y
vec2 pattern(vec2 p) {
#ifdef PATTERN_BRICK
	vec2 bs = vec2(0.24, 0.075);
	float row = floor(p.y / bs.y);
	vec2 q = vec2(p.x / bs.x + mod(row, 2.0) * 0.5, p.y / bs.y);
	vec2 f = fract(q);
	vec2 mo = vec2(0.011 / bs.x, 0.011 / bs.y);
	float face = smoothstep(0.0, mo.x, f.x) * smoothstep(0.0, mo.x, 1.0 - f.x) * smoothstep(0.0, mo.y, f.y) * smoothstep(0.0, mo.y, 1.0 - f.y);
	return vec2(face, hash12(floor(q)));
#endif
#ifdef PATTERN_SIDING
	float bh = 0.2;
	float f = fract(p.y / bh);
	float board = floor(p.y / bh);
	return vec2(smoothstep(0.0, 0.08, f) * (0.55 + 0.45 * f), hash12(vec2(board, floor(p.x / 4.8 + hash12(vec2(board, 3.0))))));
#endif
#ifdef PATTERN_PANEL
	vec2 ps = vec2(1.5, 1.0);
	vec2 q = p / ps;
	vec2 f = fract(q);
	float j = 0.012 / ps.x;
	float face = smoothstep(0.0, j, f.x) * smoothstep(0.0, j, 1.0 - f.x) * smoothstep(0.0, j * 1.5, f.y) * smoothstep(0.0, j * 1.5, 1.0 - f.y);
	return vec2(face, hash12(floor(q)));
#endif
#ifdef PATTERN_CORRUGATED
	float rib = 0.5 + 0.5 * sin(p.x * 6.28318 / 0.076);
	return vec2(rib, hash12(vec2(floor(p.x / 0.9), 1.0)));
#endif
#ifdef PATTERN_SHINGLE
	float rh = 0.14;
	float row = floor(p.y / rh);
	float fy = fract(p.y / rh);
	float tab = p.x / 0.33 + hash12(vec2(row, 7.0));
	float fx = fract(tab);
	float face = smoothstep(0.0, 0.05, fx) * smoothstep(0.0, 0.05, 1.0 - fx) * (0.35 + 0.65 * fy) * smoothstep(0.0, 0.1, fy);
	return vec2(face, hash12(vec2(floor(tab), row)));
#endif
#ifdef PATTERN_SLAB
	vec2 q = p / 1.25;
	vec2 f = fract(q);
	float j = 0.008;
	float face = smoothstep(0.0, j, f.x) * smoothstep(0.0, j, 1.0 - f.x) * smoothstep(0.0, j, f.y) * smoothstep(0.0, j, 1.0 - f.y);
	return vec2(face, hash12(floor(q)));
#endif
#ifdef PATTERN_PLANK
	float w = 0.14;
	float rowi = floor(p.y / w);
	float fy = fract(p.y / w);
	float seg = p.x / 1.8 + hash12(vec2(rowi, 5.0));
	float fx = fract(seg);
	float face = smoothstep(0.0, 0.04, fy) * smoothstep(0.0, 0.04, 1.0 - fy) * smoothstep(0.0, 0.006, fx) * smoothstep(0.0, 0.006, 1.0 - fx);
	return vec2(face, hash12(vec2(floor(seg), rowi)));
#endif
#ifdef PATTERN_STUCCO
	return vec2(1.0, 0.5);
#endif
}

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
	vec3 t;
	vec3 b;
	make_tangent_frame(NORMAL, t, b);
	TANGENT = t;
	BINORMAL = b;
}

void fragment() {
	vec2 p = (world_uv > 0.5 ? world_planar_uv(v_wpos, v_wnrm) : UV) * uv_scale;
	vec2 fw = fwidth(p);
	float fade = 1.0 - smoothstep(0.012, 0.05, max(fw.x, fw.y));
	vec2 pt = pattern(p);
	float face = mix(0.85, pt.x, fade);
	float tone = mix(0.5, pt.y, fade);
	float d = texture(detail_tex, p * detail_scale).r;
	vec3 face_col = albedo.rgb * COLOR.rgb * (1.0 + (tone - 0.5) * tone_var * 2.0);
	vec3 col = mix(joint_color.rgb * mix(vec3(1.0), COLOR.rgb, 0.25), face_col, smoothstep(0.15, 0.6, face));
	col *= mix(1.0, 0.6 + 0.8 * d, detail_strength);
	float rough = roughness + (d - 0.5) * 0.2;
	float rustm = 0.0;
#ifdef PATTERN_CORRUGATED
	rustm = rust * smoothstep(0.55, 0.85, texture(detail_tex, p * vec2(0.4, 0.08)).r);
	col = mix(col, vec3(0.32, 0.17, 0.08), rustm);
	rough = mix(rough, 0.9, rustm);
#endif
	float up = clamp(v_wnrm.y, 0.0, 1.0);
	float wet = clamp(wetness * wet_response * COLOR.a, 0.0, 1.0);
	float wetm = wet * mix(0.5, 1.0, up);
	float streak = 0.0;
#ifndef LOW_QUALITY
	if (wet > 0.01 && up < 0.5) {
		float s = texture(detail_tex, vec2(p.x * 2.3, p.y * 0.12 - TIME * 0.12 * (0.3 + rain_intensity))).r;
		streak = smoothstep(0.55, 0.8, s) * wet;
	}
#endif
	col *= mix(1.0, 0.6, clamp(wetm + streak * 0.4, 0.0, 1.0) * (1.0 - metallic * 0.6));
	rough = mix(rough, 0.15, clamp(wetm * mix(0.4, 1.0, up) + streak, 0.0, 1.0));
	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.04, 1.0);
	METALLIC = metallic * (1.0 - rustm);
	SPECULAR = specular;
#ifndef LOW_QUALITY
	float e = 0.004;
	float hx = pattern(p + vec2(e, 0.0)).x;
	float hy = pattern(p + vec2(0.0, e)).x;
	vec2 g = vec2(hx - pt.x, hy - pt.x) / e * 0.01 * fade;
	vec3 nm = texture(normal_tex, p * detail_scale).rgb * 2.0 - 1.0;
	nm.xy = nm.xy * detail_normal - vec2(g.x, -g.y) * normal_strength;
	NORMAL_MAP = normalize(vec3(nm.xy, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;
#endif
}

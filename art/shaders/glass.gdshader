shader_type spatial;
// Window glass: fresnel reflectance, tint from the material × vertex colour, rain streaks and
// running droplets when `wetness` > 0. Double sided (seen from inside buildings / cars).
render_mode blend_mix, depth_draw_opaque, cull_disabled;
#include "res://art/shaders/inc/common.gdshaderinc"

uniform vec4 tint : source_color = vec4(0.35, 0.45, 0.5, 1.0);
uniform float opacity = 0.3;
uniform float metallic_amount = 0.15;
uniform float roughness_base = 0.04;
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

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
	float ndv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 3.0);
	float h = dot(v_wpos.xz, vec2(0.7071, 0.7071));
	float drops = texture(detail_tex, vec2(h * 5.0, v_wpos.y * 0.25 + TIME * 0.22 * (0.4 + rain_intensity))).r;
	float beads = texture(detail_tex, vec2(h * 11.0, v_wpos.y * 9.0)).r;
	float streak = (smoothstep(0.6, 0.78, drops) + smoothstep(0.72, 0.8, beads) * 0.6) * clamp(wetness, 0.0, 1.0);
	ALBEDO = tint.rgb * COLOR.rgb * (1.0 - streak * 0.15);
	METALLIC = metallic_amount;
	ROUGHNESS = clamp(roughness_base + streak * 0.2, 0.02, 1.0);
	SPECULAR = 0.8;
	NORMAL_MAP = normalize(vec3((drops - 0.5) * streak * 0.8, (beads - 0.5) * streak * 0.5, 1.0)) * 0.5 + 0.5;
	ALPHA = clamp(mix(opacity, 0.96, fres) + streak * 0.12, 0.0, 1.0);
}

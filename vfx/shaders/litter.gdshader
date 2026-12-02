shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

// Draw material of wind-borne litter / leaf bursts (Agent 8): 2x2 procedural atlas
// (leaf, paper, twig, plastic) selected by the particle's CUSTOM.z, tinted by the particle colour.

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	float cell = clamp(floor(INSTANCE_CUSTOM.z + 0.5), 0.0, 3.0);
	UV = UV * 0.5 + vec2(mod(cell, 2.0), floor(cell / 2.0)) * 0.5;
}

void fragment() {
	vec4 t = texture(atlas, UV);
	ALBEDO = COLOR.rgb * t.rgb;
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 0.85;
}

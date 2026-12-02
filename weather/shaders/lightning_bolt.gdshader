shader_type spatial;
// Lightning channel ribbons built by weather/lightning.gd (camera-facing strips in world space).
// Vertex COLOR: r = brightness along the channel, g = branch level (0 main), b = 1 on the wide
// glow ribbon, a = taper. UV.x runs across the ribbon, UV.y from the cloud (0) to the ground (1).
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec3 bolt_color : source_color = vec3(0.86, 0.86, 1.0);
uniform vec3 glow_color : source_color = vec3(0.55, 0.5, 1.0);
uniform float intensity = 0.0;          // current stroke brightness
uniform float branch_visibility = 1.0;  // branches fade after the first return stroke
uniform float reveal = 1.0;             // stepped-leader progress along the channel

void fragment() {
	if (UV.y > reveal) {
		discard;
	}
	float across = abs(UV.x * 2.0 - 1.0);
	float core = 1.0 - across * across;
	float halo = (1.0 - across) * (1.0 - across);
	float profile = mix(core, halo, COLOR.b);
	float br = mix(1.0, branch_visibility, step(0.25, COLOR.g));
	float e = intensity * COLOR.r * br * profile * COLOR.a;
	ALBEDO = mix(bolt_color * 6.0, glow_color * 1.5, COLOR.b) * e;
	ALPHA = 1.0;
}

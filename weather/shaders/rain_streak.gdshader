shader_type spatial;
// Rain / hail streak drawn by the WeatherRain GPUParticles3D (transform_align: Z billboard with
// Y along the particle velocity). Unshaded, alpha-blended, brightened by lightning flashes.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

global uniform float lightning_flash;

uniform vec3 tint : source_color = vec3(0.72, 0.76, 0.82);
uniform float opacity = 0.3;
uniform float brightness = 1.0;
uniform float roundness : hint_range(0.0, 1.0) = 0.0;   // 0 thin streak, 1 round hailstone

void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float y = UV.y;
	float streak = (1.0 - x) * smoothstep(0.0, 0.3, y) * (1.0 - smoothstep(0.55, 1.0, y));
	float r = length(vec2(UV.x * 2.0 - 1.0, (UV.y * 2.0 - 1.0) * 0.6));
	float ball = 1.0 - smoothstep(0.55, 1.0, r);
	float a = mix(streak, ball, roundness);
	ALBEDO = tint * brightness * (1.0 + lightning_flash * 3.0);
	ALPHA = clamp(a * opacity * COLOR.a, 0.0, 1.0);
}

shader_type spatial;
// Rain / hail streak drawn by the WeatherRain GPUParticles3D (transform_align: Z billboard with
// Y along the particle velocity). Unshaded, alpha-blended, brightened by lightning flashes.
// Thin-line AA: a streak is never drawn narrower than `min_pixels` on screen and the extra width
// is paid back in alpha, so distant rain reads as a faint sheet of lines instead of aliasing away.
// Streaks right in front of the lens fade out (no screen-sized smears in the third-person view).
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

global uniform float lightning_flash;

uniform vec3 tint : source_color = vec3(0.72, 0.76, 0.82);
uniform float opacity = 0.3;
uniform float brightness = 1.0;
uniform float roundness : hint_range(0.0, 1.0) = 0.0;   // 0 thin streak, 1 round hailstone
uniform float min_pixels = 1.5;                         // minimum on-screen width
uniform float max_widen = 4.0;                          // cap on the AA widening (and alpha loss)
uniform float near_fade = 2.2;                          // metres: closer streaks fade out

varying float coverage;

void vertex() {
	float dist = length((MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz);
	float half_width = max(abs(VERTEX.x) * length(MODEL_MATRIX[0].xyz), 0.0001);
	// abs(): RD renderers may flip Y in the projection (render-target correction)
	float pixel = 2.0 * dist / max(abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y, 1.0);
	float widen = clamp(0.5 * min_pixels * pixel / half_width, 1.0, max_widen);
	VERTEX.x *= widen;
	coverage = smoothstep(near_fade * 0.35, near_fade, dist) / widen;
}

void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float y = UV.y;
	float streak = (1.0 - x) * smoothstep(0.0, 0.3, y) * (1.0 - smoothstep(0.55, 1.0, y));
	float r = length(vec2(UV.x * 2.0 - 1.0, (UV.y * 2.0 - 1.0) * 0.6));
	float ball = 1.0 - smoothstep(0.55, 1.0, r);
	float a = mix(streak, ball, roundness) * coverage;
	ALBEDO = tint * brightness * (1.0 + lightning_flash * 3.0);
	ALPHA = clamp(a * opacity * COLOR.a, 0.0, 1.0);
}

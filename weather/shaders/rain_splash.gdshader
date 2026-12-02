shader_type spatial;
// Raindrop splash crown on the ground (WeatherRain splash particles, camera-facing quads whose
// bottom edge sits on the ground). Grows and fades over the particle life (INSTANCE_CUSTOM.y).
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

global uniform float lightning_flash;

uniform vec3 tint : source_color = vec3(0.76, 0.8, 0.86);
uniform float opacity = 0.45;
uniform float brightness = 1.0;

varying float life;

void vertex() {
	life = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	VERTEX *= mix(0.35, 1.15, sqrt(life));
}

void fragment() {
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y);   // x -1..1, y 0 (ground) .. 1 (top)
	float r = length(vec2(p.x, p.y * 1.4));
	float ring = 1.0 - smoothstep(0.0, 0.22, abs(r - mix(0.35, 0.85, life)));
	float sides = smoothstep(0.1, 0.6, abs(p.x)) * (1.0 - smoothstep(0.75, 1.0, abs(p.x)));
	float a = ring * mix(0.5, 1.0, sides) * (1.0 - smoothstep(0.5, 1.0, p.y)) * (1.0 - life);
	ALBEDO = tint * brightness * (1.0 + lightning_flash * 3.0);
	ALPHA = clamp(a * opacity * COLOR.a, 0.0, 1.0);
}

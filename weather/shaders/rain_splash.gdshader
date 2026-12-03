shader_type spatial;
// Rain ripple on wet ground (WeatherRain "Ripples" particles: small flat quads lying on the
// ground, max diameter = quad size). A thin full ring spreads from the impact point and fades over
// the particle life (INSTANCE_CUSTOM.y); a fainter second ring trails it. Rings keep at least
// ~1 px of width (the extra is paid back in alpha) and only show once the ground is actually wet.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

global uniform float lightning_flash;
global uniform float wetness;

uniform vec3 tint : source_color = vec3(0.8, 0.84, 0.9);
uniform float opacity = 0.24;
uniform float brightness = 1.0;

varying float life;

void vertex() {
	life = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
}

float ring(float r, float radius, float width, float aa) {
	return (1.0 - smoothstep(0.0, width + aa, abs(r - radius))) * width / (width + aa);
}

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float aa = fwidth(r);
	float grow = sqrt(life);
	float w = mix(0.05, 0.12, life);
	float outer = ring(r, mix(0.12, 0.9, grow), w, aa);
	float inner = ring(r, mix(0.0, 0.5, grow), w, aa) * smoothstep(0.15, 0.35, life) * 0.6;
	float fade = (1.0 - life) * (1.0 - life);
	float a = max(outer, inner) * fade * (1.0 - smoothstep(0.9, 1.0, r)) * smoothstep(0.05, 0.35, wetness);
	ALBEDO = tint * brightness * (1.0 + lightning_flash * 3.0);
	ALPHA = clamp(a * opacity * COLOR.a, 0.0, 1.0);
}

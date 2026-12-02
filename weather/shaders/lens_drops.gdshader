shader_type canvas_item;
// Raindrops on the camera lens (Agent 5). Cheap on purpose: no screen-texture read, two layers
// of hashed cells, each holding at most one drop that appears, slides a little and evaporates.

uniform float amount : hint_range(0.0, 1.0) = 0.0;
uniform float brightness = 1.0;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(123.34, 456.21));
	q += dot(q, q + 45.32);
	return fract(q.x * q.y);
}

void fragment() {
	vec2 res = 1.0 / SCREEN_PIXEL_SIZE;
	vec2 uv = SCREEN_UV * vec2(res.x / res.y, 1.0);
	float a = 0.0;
	float hl = 0.0;
	for (int layer = 0; layer < 2; layer++) {
		float cells = layer == 0 ? 7.0 : 13.0;
		vec2 g = uv * cells + vec2(float(layer) * 17.3, 0.0);
		vec2 id = floor(g);
		vec2 f = fract(g) - 0.5;
		float h = hash21(id + float(layer) * 31.7);
		if (h < amount * 0.22) {
			float life = fract(TIME * (0.08 + h * 0.15) + h * 7.31);
			float r = mix(0.09, 0.18, hash21(id + 5.3)) * (1.0 - life * 0.3);
			vec2 c = vec2(hash21(id + 1.7) - 0.5, hash21(id + 3.1) - 0.5) * 0.4;
			c.y = min(c.y + life * life * 0.35 * step(0.5, hash21(id + 9.2)), 0.5 - r);
			vec2 q = (f - c) * vec2(1.0, 0.85);
			float dist = length(q);
			float drop = 1.0 - smoothstep(r * 0.75, r, dist);
			float fade = (1.0 - smoothstep(0.7, 1.0, life)) * smoothstep(0.0, 0.08, life);
			float rim = smoothstep(r * 0.45, r * 0.95, dist) * drop;
			float spec = 1.0 - smoothstep(0.0, r * 0.35, length(q + vec2(r, r) * 0.35));
			a = max(a, drop * fade * (0.25 + rim * 0.75));
			hl = max(hl, spec * drop * fade);
		}
	}
	// lit water body with a slightly darker rim and a bright specular dot
	vec3 col = mix(vec3(0.55, 0.6, 0.65), vec3(0.95, 0.97, 1.0), clamp(hl, 0.0, 1.0));
	COLOR = vec4(col * brightness, clamp(a * 0.14 + hl * 0.35, 0.0, 1.0) * amount);
}

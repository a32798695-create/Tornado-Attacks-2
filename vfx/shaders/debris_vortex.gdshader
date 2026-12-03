shader_type particles;
render_mode disable_velocity, disable_force;

// Tornado base debris swirl (Agent 8). Particles orbit the funnel axis with a Rankine-vortex
// angular speed, are sucked inward near the ground, spiral up inside the core and get flung
// outward at the top. Centre / core radius / intensity come from the global tornado_* uniforms
// (published by Wind for the tornado nearest to the focus). An emitter attached to another
// tornado sets use_global_source = false: centre = emitter origin, size/intensity = source_*.

global uniform vec3 tornado_position;
global uniform float tornado_radius;
global uniform float tornado_intensity;
global uniform vec3 wind_direction;
global uniform float wind_speed;

uniform bool use_global_source = true;
uniform float source_radius = 60.0;
uniform float source_intensity = 1.0;
uniform vec2 radius_range = vec2(0.5, 1.7);     // x core radius
uniform float height_max = 90.0;                 // metres before a particle respawns at the ground
uniform float ground_layer = 0.0;                // share of particles that stay low (dust skirt)
uniform float rise_speed = 14.0;                 // m/s at full intensity
uniform float orbit_scale = 0.6;                 // visual scale of the tangential speed
uniform vec2 size_range = vec2(0.3, 2.2);
uniform float density = 1.0;
uniform vec4 color_a : source_color = vec4(0.22, 0.18, 0.14, 1.0);
uniform vec4 color_b : source_color = vec4(0.46, 0.43, 0.38, 1.0);
uniform float alpha = 1.0;
uniform bool fade_by_alpha = false;
uniform float spin_speed = 3.0;

float hash11(uint n) {
	n = (n << 13u) ^ n;
	n = n * (n * n * 15731u + 789221u) + 1376312589u;
	return float(n & 2147483647u) / 2147483647.0;
}

mat3 axis_angle(vec3 a, float t) {
	float s = sin(t);
	float c = cos(t);
	float oc = 1.0 - c;
	return mat3(
		vec3(oc * a.x * a.x + c, oc * a.x * a.y + a.z * s, oc * a.z * a.x - a.y * s),
		vec3(oc * a.x * a.y - a.z * s, oc * a.y * a.y + c, oc * a.y * a.z + a.x * s),
		vec3(oc * a.z * a.x + a.y * s, oc * a.y * a.z - a.x * s, oc * a.z * a.z + c));
}

bool is_skirt(uint index) {
	return hash11(index * 31u + 5u) < ground_layer;
}

void spawn(inout vec4 st, inout vec4 ax, uint seed, bool initial, bool skirt) {
	float hmax = skirt ? height_max * 0.2 : height_max;
	st.x = hash11(seed + 2u) * 6.2831853;
	st.y = initial ? mix(radius_range.x, radius_range.y, hash11(seed + 1u)) : mix(radius_range.y * 0.8, radius_range.y, hash11(seed + 1u));
	st.z = initial ? hmax * pow(hash11(seed + 3u), 1.5) : hash11(seed + 3u) * 3.0;
	st.w = hash11(seed + 4u) * 6.2831853;
	ax.xyz = normalize(vec3(hash11(seed + 5u), hash11(seed + 6u), hash11(seed + 7u)) - vec3(0.5) + vec3(0.001));
	float h8 = hash11(seed + 8u);
	ax.w = mix(size_range.x, size_range.y, h8 * h8);
}

mat4 place(vec4 st, vec4 ax, vec3 c, float R, float I, float vis, bool skirt) {
	float hmax = skirt ? height_max * 0.2 : height_max;
	float r = st.y * R;
	vec3 lean = vec3(wind_direction.x, 0.0, wind_direction.z) * st.z * 0.12 * clamp(wind_speed / 30.0, 0.0, 1.0);
	vec3 p = c + vec3(cos(st.x) * r, st.z, sin(st.x) * r) + lean;
	float hf = st.z / hmax;
	float fade = fade_by_alpha ? 1.0 : smoothstep(0.0, 0.08, hf) * (1.0 - smoothstep(0.8, 1.0, hf));
	float s = ax.w * vis * fade * step(0.02, I);
	mat3 rot = axis_angle(ax.xyz, st.w) * s;
	return mat4(vec4(rot[0], 0.0), vec4(rot[1], 0.0), vec4(rot[2], 0.0), vec4(p, 1.0));
}

void start() {
	uint seed = RANDOM_SEED + INDEX * 7919u;
	bool skirt = is_skirt(INDEX);
	vec4 st = vec4(0.0);
	vec4 ax = vec4(0.0);
	spawn(st, ax, seed, true, skirt);
	USERDATA1 = st;
	USERDATA2 = ax;
	CUSTOM = vec4(st.w, 0.0, 0.0, step(hash11(seed + 17u), density));
	COLOR = mix(color_a, color_b, hash11(seed + 23u));
	COLOR.a = fade_by_alpha ? 0.0 : 1.0;
	VELOCITY = vec3(0.0);
	vec3 c = use_global_source ? tornado_position : EMISSION_TRANSFORM[3].xyz;
	float R = max(use_global_source ? tornado_radius : source_radius, 5.0);
	float I = clamp(use_global_source ? tornado_intensity : source_intensity, 0.0, 1.0);
	TRANSFORM = place(st, ax, c, R, I, CUSTOM.w, skirt);
}

void process() {
	vec3 c = use_global_source ? tornado_position : EMISSION_TRANSFORM[3].xyz;
	float R = max(use_global_source ? tornado_radius : source_radius, 5.0);
	float I = clamp(use_global_source ? tornado_intensity : source_intensity, 0.0, 1.0);
	bool skirt = is_skirt(INDEX);
	vec4 st = USERDATA1;
	vec4 ax = USERDATA2;
	float hmax = skirt ? height_max * 0.2 : height_max;
	// Rankine vortex: solid-body rotation inside the core, 1/r outside
	float vmax = (25.0 + 70.0 * I) * orbit_scale;
	float vt = st.y < 1.0 ? vmax * st.y : vmax / st.y;
	st.x += vt / max(st.y * R, 1.0) * DELTA;
	// inflow near the ground, lift inside the core, fling outward at the top
	if (st.z < hmax * 0.25 && st.y > 0.6) {
		st.y -= 0.12 * I * DELTA;
	}
	if (st.z > hmax * 0.7) {
		st.y += 0.25 * I * DELTA;
	}
	float up = rise_speed * I * mix(0.25, 1.0, smoothstep(1.6, 0.6, st.y)) * (skirt ? 0.25 : 1.0);
	st.z += up * DELTA;
	st.w += spin_speed * DELTA * (0.5 + I);
	if (st.z > hmax || st.y > radius_range.y * 1.6) {
		spawn(st, ax, INDEX * 747796405u + uint(TIME * 7.0) * 2891336453u, false, skirt);
		USERDATA2 = ax;
	}
	USERDATA1 = st;
	float hf = st.z / hmax;
	COLOR.a = fade_by_alpha ? alpha * smoothstep(0.0, 0.1, hf) * (1.0 - smoothstep(0.75, 1.0, hf)) * smoothstep(0.02, 0.2, I) : 1.0;
	CUSTOM.x = st.w;
	TRANSFORM = place(st, ax, c, R, I, CUSTOM.w, skirt);
}

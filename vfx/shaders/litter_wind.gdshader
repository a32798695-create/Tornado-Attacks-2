shader_type particles;
render_mode disable_velocity, disable_force;

// Wind-borne litter around the camera (Agent 8): leaves, paper, twigs and plastic carried by the
// ambient wind (uniform `wind`, set every frame from Wind at the camera) plus an analytic
// Rankine vortex of the nearest tornado (global tornado_* uniforms). Particles live in a box
// around the camera and wrap around it, so the stream never runs dry. Calm: litter rests on the
// ground and only a few leaves drift; storm: a dense horizontal stream.

global uniform vec3 tornado_position;
global uniform float tornado_radius;
global uniform float tornado_intensity;

uniform vec3 center = vec3(0.0);
uniform vec3 half_extents = vec3(32.0, 12.0, 32.0);
uniform vec3 wind = vec3(2.0, 0.0, 0.0);
uniform float density = 0.1;
uniform float ground_y = 0.0;
uniform float tornado_gain = 1.0;
uniform float size_scale = 1.0;

// per type: x leaf, y paper, z twig, w plastic
const vec4 DRAG = vec4(2.2, 1.4, 0.7, 1.8);          // relaxation towards the wind, 1/s
const vec4 FLOAT_K = vec4(0.82, 0.7, 0.25, 0.88);    // share of gravity carried by the air
const vec4 START_WIND = vec4(4.0, 5.0, 11.0, 3.5);   // wind that lifts it off the ground, m/s
const vec4 BASE_SIZE = vec4(0.13, 0.26, 0.34, 0.3);  // metres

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

vec3 vortex(vec3 p) {
	if (tornado_intensity < 0.01) {
		return vec3(0.0);
	}
	vec2 d = p.xz - tornado_position.xz;
	float r = length(d) + 0.01;
	float R = max(tornado_radius, 5.0);
	if (r > R * 15.0) {
		return vec3(0.0);
	}
	float vmax = 110.0 * tornado_intensity;
	float vt = r < R ? vmax * r / R : vmax * R / r;
	vec2 tang = vec2(-d.y, d.x) / r;
	vec2 inward = -d / r;
	float inflow = vt * 0.45 * smoothstep(R * 0.5, R * 1.2, r);
	float up = r < R * 1.4 ? vmax * 0.3 * (1.0 - r / (R * 1.4)) : 0.0;
	vec2 h = tang * vt + inward * inflow;
	return vec3(h.x, up, h.y) * smoothstep(R * 15.0, R * 8.0, r);
}

mat4 build(vec3 p, vec4 u, vec3 axis, float vis, int ti) {
	float s = BASE_SIZE[ti] * u.w * size_scale * vis;
	mat3 r = axis_angle(axis, u.y) * s;
	return mat4(vec4(r[0], 0.0), vec4(r[1], 0.0), vec4(r[2], 0.0), vec4(p, 1.0));
}

void start() {
	uint seed = RANDOM_SEED + INDEX * 9781u;
	float t = min(floor(hash11(seed) * 4.0), 3.0);
	int ti = int(t);
	vec3 p = center + (vec3(hash11(seed + 1u), 0.0, hash11(seed + 3u)) * 2.0 - 1.0) * half_extents;
	float hr = hash11(seed + 2u);
	p.y = ground_y + hr * hr * max(center.y + half_extents.y - ground_y, 1.0);
	VELOCITY = wind * 0.5;
	USERDATA1 = vec4(t, hash11(seed + 4u) * 6.2831853, 0.0, mix(0.6, 1.4, hash11(seed + 5u)));
	USERDATA2 = vec4(normalize(vec3(hash11(seed + 6u), hash11(seed + 7u), hash11(seed + 8u)) - vec3(0.5) + vec3(0.001)), hash11(seed + 9u));
	float rc = hash11(seed + 10u);
	vec3 col = mix(vec3(0.25, 0.4, 0.1), vec3(0.62, 0.46, 0.16), rc);
	if (ti == 1) {
		col = mix(vec3(0.8, 0.8, 0.78), vec3(0.96, 0.94, 0.86), rc);
	} else if (ti == 2) {
		col = mix(vec3(0.26, 0.19, 0.12), vec3(0.4, 0.3, 0.2), rc);
	} else if (ti == 3) {
		col = rc < 0.33 ? vec3(0.2, 0.35, 0.8) : (rc < 0.66 ? vec3(0.9, 0.9, 0.92) : vec3(0.8, 0.18, 0.15));
	}
	COLOR = vec4(col, 1.0);
	CUSTOM = vec4(0.0, 0.0, t, 0.0);
	TRANSFORM = build(p, USERDATA1, USERDATA2.xyz, step(USERDATA2.w, density), ti);
}

void process() {
	vec4 u = USERDATA1;
	int ti = int(u.x + 0.5);
	vec3 p = TRANSFORM[3].xyz;
	vec3 v = VELOCITY;
	vec3 w = wind + vortex(p) * tornado_gain;
	float ws = length(w);
	bool grounded = p.y <= ground_y + 0.02;
	if (grounded && ws < START_WIND[ti]) {
		v = vec3(0.0);
	} else {
		float lift = clamp((ws - START_WIND[ti]) / 12.0, 0.0, 1.0);
		float g = 9.8 * (1.0 - max(FLOAT_K[ti] * 0.85, lift * 0.97));
		v += (w - v) * min(DRAG[ti] * DELTA, 1.0);
		v.y -= g * DELTA;
		v.y += sin(TIME * 4.0 + float(INDEX) * 1.7) * lift * 8.0 * DELTA;
		if (grounded) {
			v.y = max(v.y, lift * 2.5);
		}
	}
	p += v * DELTA;
	if (p.y < ground_y) {
		p.y = ground_y;
		v.y = max(v.y, 0.0);
		v.xz *= 0.8;
	}
	vec3 rel = p - center;
	if (rel.x > half_extents.x) {
		p.x -= 2.0 * half_extents.x;
	} else if (rel.x < -half_extents.x) {
		p.x += 2.0 * half_extents.x;
	}
	if (rel.z > half_extents.z) {
		p.z -= 2.0 * half_extents.z;
	} else if (rel.z < -half_extents.z) {
		p.z += 2.0 * half_extents.z;
	}
	if (rel.y > half_extents.y) {
		p.y = ground_y + 0.5;
	}
	rel = p - center;
	u.y += (length(v) * 0.8 + 0.3) * DELTA * (ti == 2 ? 0.4 : 1.0);
	USERDATA1 = u;
	VELOCITY = v;
	float edge = max(abs(rel.x) / half_extents.x, abs(rel.z) / half_extents.z);
	float vis = step(USERDATA2.w, density) * (1.0 - smoothstep(0.85, 1.0, edge));
	TRANSFORM = build(p, u, USERDATA2.xyz, vis, ti);
}

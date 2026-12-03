// Shared helpers + every global uniform used by Agent 3 surface shaders.
// (Top-level shaders that include this file must not redeclare these globals.)
global uniform vec3 wind_direction;
global uniform float wind_strength;
global uniform float wind_speed;
global uniform vec3 tornado_position;
global uniform float tornado_radius;
global uniform float tornado_intensity;
global uniform float storm_intensity;
global uniform float rain_intensity;
global uniform float wetness;
global uniform float lightning_flash;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// Expanding rain-drop ring in a grid of cells: returns a tangent-space XY normal perturbation.
vec2 rain_ripple(vec2 p, float t) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	vec2 rnd = hash22(cell);
	float phase = fract(t + rnd.x);
	vec2 d = f - (vec2(0.2) + rnd * 0.6);
	float dist = length(d);
	float x = (dist - phase * 0.45) * 28.0;
	float ring = sin(clamp(x, -3.14159, 3.14159)) * (1.0 - phase) * (1.0 - smoothstep(0.0, 3.14159, abs(x)));
	return d / max(dist, 0.001) * ring;
}

// World-space wind push at p: ambient wind (0..1 strength) plus the tornado's tangential
// swirl + inflow, ramping up strongly near the vortex (values up to ~2.5).
vec3 wind_at(vec3 p) {
	vec3 dir = normalize(vec3(wind_direction.x, 0.0, wind_direction.z) + vec3(0.0001, 0.0, 0.0));
	vec2 to_c = p.xz - tornado_position.xz;
	float d = length(to_c);
	float near = tornado_intensity * (1.0 - smoothstep(tornado_radius * 1.2, tornado_radius * 7.0, d));
	vec2 tang = vec2(-to_c.y, to_c.x) / max(d, 1.0);
	vec2 inflow = -to_c / max(d, 1.0);
	vec3 tdir = vec3(tang.x + inflow.x * 0.5, 0.0, tang.y + inflow.y * 0.5);
	return dir * wind_strength + tdir * near * 2.2;
}

// Builds a tangent frame from the (model-space) normal: lets every material use normal maps on
// meshes without a tangent array.
void make_tangent_frame(vec3 n, out vec3 t, out vec3 b) {
	vec3 r = abs(n.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	t = normalize(cross(r, n));
	b = normalize(cross(n, t));
}

// Planar projection of a world position by the dominant world normal axis (metres).
vec2 world_planar_uv(vec3 wp, vec3 wn) {
	vec3 an = abs(wn);
	if (an.y > 0.7) {
		return wp.xz;
	}
	return an.x > an.z ? vec2(wp.z, -wp.y) : vec2(wp.x, -wp.y);
}

shader_type spatial;
// Debris chunks orbiting and rising in the tornado (MultiMesh, identity instance transforms).
// Every instance derives its orbit from INSTANCE_ID, so the CPU never updates the buffer.
render_mode cull_disabled;

global uniform float lightning_flash;

uniform float core_radius = 60.0;
uniform float cloud_height = 250.0;
uniform float spin_speed = 0.6;
uniform float chunk_size = 1.0;
uniform vec4 color : source_color = vec4(0.27, 0.23, 0.19, 1.0);

float h11(float n) {
	return fract(sin(n * 127.1 + 311.7) * 43758.5453);
}

mat3 axis_rot(vec3 axis, float ang) {
	float s = sin(ang);
	float c = cos(ang);
	float oc = 1.0 - c;
	return mat3(
		vec3(oc * axis.x * axis.x + c, oc * axis.x * axis.y + axis.z * s, oc * axis.z * axis.x - axis.y * s),
		vec3(oc * axis.x * axis.y - axis.z * s, oc * axis.y * axis.y + c, oc * axis.y * axis.z + axis.x * s),
		vec3(oc * axis.z * axis.x + axis.y * s, oc * axis.y * axis.z - axis.x * s, oc * axis.z * axis.z + c));
}

void vertex() {
	float id = float(INSTANCE_ID);
	float a1 = h11(id * 1.37);
	float a2 = h11(id * 2.11 + 4.0);
	float a3 = h11(id * 0.73 + 9.0);
	float a4 = h11(id * 3.17 + 1.5);
	float a5 = h11(id * 5.31 + 7.7);
	float life = fract(TIME * (0.025 + 0.05 * a2) + a3);
	float rad = core_radius * mix(0.55, 2.0, a1) * (0.8 + life * 0.7);
	float hgt = pow(life, 1.4) * cloud_height * mix(0.35, 1.0, a4);
	float ang = a5 * 6.28318 + TIME * spin_speed * (core_radius / max(rad, 1.0)) * (0.7 + 0.6 * a2);
	vec3 centre = vec3(cos(ang) * rad, hgt + 1.0, sin(ang) * rad);
	vec3 axis = normalize(vec3(a1 - 0.5, a2 - 0.5, a3 - 0.5) + vec3(0.01));
	mat3 rot = axis_rot(axis, TIME * (1.5 + 4.0 * a4) + a5 * 6.28);
	float size = chunk_size * mix(0.25, 2.2, a4 * a4) * smoothstep(0.0, 0.08, life) * (1.0 - smoothstep(0.85, 1.0, life));
	VERTEX = centre + rot * (VERTEX * size);
	NORMAL = rot * NORMAL;
	COLOR = vec4(mix(0.6, 1.3, a3) * color.rgb, 1.0);
}

void fragment() {
	ALBEDO = COLOR.rgb * (1.0 + lightning_flash * 1.5);
	ROUGHNESS = 0.95;
}

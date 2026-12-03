shader_type sky;
// Storm sky — Tornado Attacks, Agent 5 (weather). Fully procedural calm -> supercell sky.
// The two noise textures are generated at runtime (NoiseTexture2D) by the WeatherSystem.
//
// Passes
//  * cloud sub-pass (Mobile renderer): quarter res by default, half res when WeatherSystem patches
//    SKY_HALF_RES to 1 (Medium+): layered cloud slab, `layers` steps (sky_quality tier).
//  * Forward+ (SKY_FULL_RES 1): clouds are evaluated directly in the full-res pass (fewer layers),
//    no sub-pass dependency.
//  * full-res pass: background gradient, sun, storm structure (wall cloud, rain shafts, bright
//    horizon gap), composites the clouds, horizon haze toward the fog colour.
//  * radiance cubemap: analytic, texture-free approximation so reflection updates stay cheap.

#define SKY_HALF_RES 0
#define SKY_FULL_RES 0

#if SKY_FULL_RES
// clouds rendered in the main pass
#elif SKY_HALF_RES
render_mode use_half_res_pass;
#define CLOUD_PASS AT_HALF_RES_PASS
#define CLOUD_BUFFER HALF_RES_COLOR
#else
render_mode use_quarter_res_pass;
#define CLOUD_PASS AT_QUARTER_RES_PASS
#define CLOUD_BUFFER QUARTER_RES_COLOR
#endif

global uniform float lightning_flash;

uniform sampler2D noise_fbm : filter_linear_mipmap, repeat_enable;
uniform sampler2D noise_cell : filter_linear_mipmap, repeat_enable;

uniform float storm : hint_range(0.0, 1.0) = 0.0;          // calm (0) -> supercell (1) look
uniform float coverage : hint_range(0.0, 1.0) = 0.32;
uniform float green : hint_range(0.0, 1.0) = 0.0;          // supercell green tint
uniform float mammatus : hint_range(0.0, 1.0) = 0.0;
uniform float sun_visibility : hint_range(0.0, 1.0) = 1.0;
uniform float sky_light = 1.0;                             // overall sky/cloud brightness
uniform vec3 wall_dir = vec3(-0.7, 0.35, 0.6);             // unit vector toward the wall-cloud centre
uniform float wall_size = 0.3;                             // angular radius of the wall cloud (rad)
uniform float wall_strength : hint_range(0.0, 1.0) = 0.0;
uniform float wall_spin = 0.0;                             // accumulated mesocyclone rotation (rad)
uniform vec3 flash_dir = vec3(0.0, 1.0, 0.0);              // direction of the current lightning flash
uniform vec2 cloud_offset = vec2(0.0);                     // wind advection of the deck
uniform float cloud_time = 0.0;
uniform int layers : hint_range(1, 8) = 2;
uniform vec3 fog_color : source_color = vec3(0.72, 0.8, 0.9);
uniform float haze = 0.35;
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.86);

vec2 rot2(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

// Flat cloud deck projected along the view direction (1 unit = cloud base height);
// the +0.06 bends the far deck down onto the horizon instead of running to infinity.
vec2 deck_uv(vec3 d) {
	return d.xz / (max(d.y, 0.0) + 0.06);
}

// x = density 0..1, y = raw noise field (drives the lumpy relief of a saturated storm base)
vec2 cloud_field(vec2 p, float hf) {
	vec2 q = p + cloud_offset;
	float base = texture(noise_fbm, q * 0.21).r;
	float detail = texture(noise_fbm, q * 0.83 + vec2(0.31 + cloud_time * 0.004, 0.57 + hf * 0.11)).r;
	// fair-weather cumulus: large round cells clustered by a broad field, thinner toward the top
	float calm_n = 0.0;
	if (storm < 0.99) {
		float cluster = texture(noise_fbm, q * 0.12 + vec2(0.43, 0.19)).r;
		float puff = 1.0 - texture(noise_cell, q * 0.16 + vec2(hf * 0.03, 0.0)).r;
		calm_n = puff * 0.55 + cluster * 0.5 + detail * 0.2 - 0.12 - hf * hf * 0.25;
	}
	// storm deck: continuous, turbulent
	float storm_n = base * 0.7 + detail * 0.45 - 0.08;
	float n = mix(calm_n, storm_n, storm);
	float soft = mix(0.16, 0.32, storm);
	float lo = 1.0 - coverage - soft * 0.5;
	return vec2(smoothstep(lo, lo + soft * 1.5, n), n);
}

float cloud_density(vec2 p, float hf) {
	return cloud_field(p, hf).x;
}

vec3 cloud_color(float den, float lit_sun, float lit_sky, float relief, float wall, vec3 d, vec3 L) {
	vec3 calm_shade = vec3(0.52, 0.57, 0.66);
	vec3 calm = mix(calm_shade, mix(sun_color, vec3(1.0), 0.6) * 1.2, lit_sun);
	calm += sun_color * (1.0 - den) * pow(max(dot(d, L), 0.0), 6.0) * 0.8 * sun_visibility;
	vec3 dark = mix(vec3(0.042, 0.046, 0.052), vec3(0.034, 0.058, 0.044), green);
	vec3 light = mix(vec3(0.15, 0.162, 0.172), vec3(0.122, 0.17, 0.138), green);
	// storm base: lumpy relief from the noise field keeps a saturated deck textured
	vec3 st = (mix(dark, light, lit_sky) + sun_color * lit_sun * 0.12) * mix(0.5, 1.5, relief);
	vec3 c = mix(calm, st, storm);
	c *= 1.0 - wall * 0.55;
	return c * sky_light;
}

vec3 sky_background(vec3 d, float gapf, float flash) {
	float h = max(d.y, 0.0);
	vec3 calm = mix(vec3(0.55, 0.70, 0.92), vec3(0.12, 0.30, 0.72), pow(h, 0.5));
	vec3 st = mix(vec3(0.14, 0.155, 0.15), vec3(0.045, 0.05, 0.056), pow(h, 0.35));
	st *= mix(vec3(1.0), vec3(0.85, 1.12, 0.92), green);
	vec3 c = mix(calm, st, storm);
	// light breaking through far behind the storm, opposite the mesocyclone
	c += vec3(0.34, 0.28, 0.17) * gapf;
	c += vec3(0.55, 0.55, 0.75) * flash * 0.3;
	return c * sky_light;
}

vec3 sun_light(vec3 d, vec3 L) {
	float c = max(dot(d, L), 0.0);
	float disk = smoothstep(0.99990, 0.99996, c);
	float halo = pow(c, 400.0) * 0.8 + pow(c, 24.0) * 0.18 + pow(c, 4.0) * 0.05;
	return sun_color * (disk * 30.0 + halo) * sun_visibility;
}

vec4 render_clouds(vec3 d, vec3 L, float wall, float gapf, float flash) {
	float fade = smoothstep(-0.01, 0.07, d.y);
	if (fade <= 0.0) {
		return vec4(0.0);
	}
	vec2 p0 = deck_uv(d);
	// rotating mesocyclone: spin the deck coordinates around the wall-cloud centre
	vec2 pw = deck_uv(wall_dir);
	float core = wall_strength * smoothstep(cos(wall_size * 1.4), cos(wall_size * 0.5), dot(d, wall_dir));
	vec2 p = mix(p0, pw + rot2(p0 - pw, wall_spin), core);
	float thick = mix(0.35, 0.8, storm);
	vec2 sun_off = normalize(L.xz + vec2(0.0001, 0.0)) * 0.12;
	float sun_up = clamp(L.y * 4.0 + 0.2, 0.0, 1.0) * sun_visibility;
	float sigma = mix(3.5, 6.0, storm);
	int n = clamp(layers, 1, 8);
	float inv_n = 1.0 / float(n);
	float trans = 1.0;
	vec3 acc = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		if (i >= n) {
			break;
		}
		float hf = (float(i) + 0.5) * inv_n;
		vec2 pl = p * (1.0 + hf * thick) + vec2(float(i) * 0.137, float(i) * 0.071);
		vec2 cf = cloud_field(pl, hf);
		float den = cf.x;
		float relief = smoothstep(0.22, 0.78, cf.y);
		den = max(den, wall * (1.0 - hf * 0.5));
		den *= 1.0 - gapf;
		if (den > 0.003) {
			float dl = cloud_density(pl + sun_off, min(hf + 0.3, 1.0));
			float lit_sun = clamp(1.0 - dl * 0.85 + hf * 0.35, 0.0, 1.0) * sun_up;
			float lit_sky = clamp(hf * 0.7 + (1.0 - den) * 0.5, 0.0, 1.0);
			vec3 col = cloud_color(den, lit_sun, lit_sky, relief, wall, d, L);
			col += vec3(0.8, 0.8, 1.0) * flash * (0.35 + 0.65 * den);
			float a = 1.0 - exp(-den * sigma * inv_n);
			acc += trans * a * col;
			trans *= 1.0 - a;
		}
	}
	if (mammatus > 0.01) {
		// pouches hanging under the deck, lit from the side by the late sun
		float m = 1.0 - texture(noise_cell, p * 1.3 + cloud_offset * 2.0).r;
		float mm = m * m;
		acc *= mix(1.0, 0.65 + 0.9 * mm, mammatus);
		acc += vec3(0.07, 0.045, 0.02) * mm * mammatus * (1.0 - trans) * sky_light;
	}
	return vec4(acc * fade, (1.0 - trans) * fade);
}

// Background + sun + clouds (premultiplied rgb, coverage alpha) + rain shafts + horizon haze.
vec3 compose_sky(vec3 d, vec3 L, vec4 c, float gapf, float flash, float toward, vec2 dh, float hz) {
	vec3 col = sky_background(d, gapf, flash) + sun_light(d, L) * (1.0 - c.a);
	col = col * (1.0 - c.a) + c.rgb;
	// rain shafts hanging under the core
	float shaft_zone = smoothstep(0.25, 0.9, toward) * (1.0 - smoothstep(0.0, 0.25, d.y)) * storm;
	if (shaft_zone > 0.001) {
		float streak = texture(noise_fbm, dh * 2.7 + vec2(cloud_time * 0.003, 0.0)).r;
		col = mix(col, fog_color * 0.9, shaft_zone * (0.35 + 0.65 * streak) * 0.75);
	}
	// horizon haze converging on the fog colour (matches the depth fog on the ground)
	col = mix(col, fog_color, hz);
	return mix(col, fog_color, smoothstep(0.0, 0.08, -d.y));
}

void sky() {
	vec3 d = normalize(EYEDIR);
	vec3 L = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : normalize(vec3(-0.5, 0.7, 0.5));
	float h = max(d.y, 0.0);
	vec2 dh = normalize(d.xz + vec2(0.00001, 0.0));
	vec2 wh = normalize(wall_dir.xz + vec2(0.00001, 0.0));
	float toward = dot(dh, wh);
	float gapf = smoothstep(0.15, 0.9, -toward) * exp(-h * 12.0) * storm * 0.85;
	float wall = wall_strength * smoothstep(cos(wall_size * 1.9), cos(wall_size * 0.6), dot(d, wall_dir));
	float flash = lightning_flash * (0.25 + 1.75 * pow(max(dot(d, flash_dir), 0.0), 6.0));
	float hz = clamp(exp(-h * mix(9.0, 4.0, storm)) * haze, 0.0, 1.0);

	if (AT_CUBEMAP_PASS) {
		// radiance / ambient: analytic approximation, no texture fetches
		vec3 bg = sky_background(d, gapf, flash);
		vec3 avg = mix(vec3(0.55, 0.6, 0.68) * mix(1.0, 1.5, sun_visibility), vec3(0.05, 0.056, 0.06), storm) * sky_light;
		float cov = coverage * 0.85 * (1.0 - gapf) * smoothstep(-0.05, 0.12, d.y);
		vec3 col = mix(bg, avg, cov) + sun_light(d, L) * (1.0 - cov) * 0.1;
		col = mix(col, fog_color, hz);
		COLOR = col;
	} else {
#if SKY_FULL_RES
		COLOR = compose_sky(d, L, render_clouds(d, L, wall, gapf, flash), gapf, flash, toward, dh, hz);
#else
		if (CLOUD_PASS) {
			vec4 cc = render_clouds(d, L, wall, gapf, flash);
			COLOR = cc.rgb;
			ALPHA = cc.a;
		} else {
			COLOR = compose_sky(d, L, CLOUD_BUFFER, gapf, flash, toward, dh, hz);
		}
#endif
	}
}

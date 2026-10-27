// The weather on a material's surface: snow lying on what faces up, and the wet darkening and
// smoothing everything. For spatial shaders of the scene's own materials (terrain, buildings,
// vehicles), which the weather does not touch by itself:
//
//   #include "res://addons/gnd_weather/weather_surface.gdshaderinc"
//   ...
//   void fragment() {
//       vec3 albedo = ...;
//       float roughness = ...;
//       vec3 world_normal = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
//       vec3 world_position = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
//       gnd_weather_surface(albedo, roughness, world_normal, world_position);
//       ALBEDO = albedo;
//       ROUGHNESS = roughness;
//   }
//
// The globals are WeatherServer's, set by the WeatherNode (the plugin registers them).

global uniform float gnd_snow_cover;
global uniform float gnd_wetness;
// how full the hollows are of standing water: 1 to the brim, up to 3 flooding over
global uniform float gnd_puddles;
global uniform float gnd_air_temperature;
// how deep the snow lies on the average, in metres; how far the wind has drifted it (0 - 1) and the
// way it blew it (an angle on the ground plane, x towards z, in radians)
global uniform float gnd_snow_depth;
global uniform float gnd_snow_drift;
global uniform float gnd_snow_drift_angle;

// the depth at which the snow covers the ground (WeatherServer.SNOW_COVER_DEPTH)
const float GND_SNOW_COVER_DEPTH = 0.03;

const vec3 GND_SNOW_ALBEDO = vec3(0.86, 0.88, 0.92);

// the rain falling (0 - 1), for its rings on the standing water
global uniform float gnd_rain;
// the shelters (WeatherServer.set_ground_shelters()): how many, each world-to-its-box scaled to
// -1 - 1, and the way the precipitation came down (sideways for a metre fallen, x and z)
global uniform float gnd_shelter_count;
global uniform mat4 gnd_shelter_0;
global uniform mat4 gnd_shelter_1;
global uniform mat4 gnd_shelter_2;
global uniform mat4 gnd_shelter_3;
global uniform vec2 gnd_precipitation_slant;

// How far a shelter's roof keeps the precipitation off a point (0 - 1): back the way it came, up to
// the roof's height, through the roof or past its edge; back - against its fall
float gnd_weather_shelter_box(mat4 to_box, vec3 world_position, vec3 back) {
	vec3 local = (to_box * vec4(world_position, 1.0)).xyz;
	if (local.y > 1.0) {
		return 0.0;
	}
	vec3 local_back = (to_box * vec4(back, 0.0)).xyz;
	if (local_back.y <= 0.0001) {
		return 0.0;
	}
	vec3 at_roof = local + local_back * ((1.0 - local.y) / local_back.y);
	// a soft edge, the last tenth of the roof's half
	return (1.0 - smoothstep(0.9, 1.0, abs(at_roof.x))) * (1.0 - smoothstep(0.9, 1.0, abs(at_roof.z)));
}

// How sheltered a point is from what falls (0 - 1): dry and clear of snow under a roof, but for the
// windward side a slanting rain or a blowing snow gets in at
float gnd_weather_sheltered(vec3 world_position) {
	int count = int(gnd_shelter_count + 0.5);
	if (count <= 0) {
		return 0.0;
	}
	vec3 back = vec3(-gnd_precipitation_slant.x, 1.0, -gnd_precipitation_slant.y);
	float sheltered = gnd_weather_shelter_box(gnd_shelter_0, world_position, back);
	if (count > 1) {
		sheltered = max(sheltered, gnd_weather_shelter_box(gnd_shelter_1, world_position, back));
	}
	if (count > 2) {
		sheltered = max(sheltered, gnd_weather_shelter_box(gnd_shelter_2, world_position, back));
	}
	if (count > 3) {
		sheltered = max(sheltered, gnd_weather_shelter_box(gnd_shelter_3, world_position, back));
	}
	return sheltered;
}

float gnd_weather_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// value noise, 0 - 1
float gnd_weather_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(gnd_weather_hash(i), gnd_weather_hash(i + vec2(1.0, 0.0)), u.x),
		mix(gnd_weather_hash(i + vec2(0.0, 1.0)), gnd_weather_hash(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

// How much deeper than the average the snow lies at a point of the ground (0 - 2 or so): in heaps a
// metre or two across, and once the wind has blown it about, in drifts across its way some 8 m
// apart, a long gentle slope up from the windward side and a steep face on the lee, scoured down
// to the ground between them where the snow is thin
float gnd_weather_snow_heaping(vec2 p) {
	float heaps = gnd_weather_noise(p * 0.8) * 0.6 + gnd_weather_noise(p * 2.1 + 5.3) * 0.4;
	float lying = mix(0.65, 1.35, heaps) * mix(0.75, 1.25, gnd_weather_noise(p * 0.11 + 11.7));
	float drift = clamp(gnd_snow_drift, 0.0, 1.0);
	if (drift <= 0.001) {
		return lying;
	}
	vec2 along = vec2(cos(gnd_snow_drift_angle), sin(gnd_snow_drift_angle));
	vec2 across = vec2(-along.y, along.x);
	float down_wind = dot(p, along);
	float across_wind = dot(p, across);
	// the drifts wander and peter out across the wind
	float x = down_wind / 8.0 + (gnd_weather_noise(vec2(across_wind * 0.07, down_wind * 0.02) + 3.1) - 0.5) * 1.6;
	float f = fract(x);
	float ridge = smoothstep(0.0, 0.8, f) * (1.0 - smoothstep(0.8, 1.0, f));
	float ridged = mix(0.08, 1.9, ridge) * mix(0.85, 1.15, heaps);
	float strength = mix(0.35, 1.0, gnd_weather_noise(vec2(across_wind * 0.05, down_wind * 0.04) + 9.2));
	return mix(lying, mix(lying, ridged, strength), drift);
}

// The wind's ripples on drifted snow (sastrugi), in metres: ridges a metre or so apart down the wind
// and a few centimetres high, long across it - too fine for a mesh, for the shading
float gnd_weather_snow_ripples(vec2 p) {
	float drift = clamp(gnd_snow_drift, 0.0, 1.0);
	if (drift <= 0.001) {
		return 0.0;
	}
	vec2 along = vec2(cos(gnd_snow_drift_angle), sin(gnd_snow_drift_angle));
	vec2 across = vec2(-along.y, along.x);
	float down_wind = dot(p, along);
	float across_wind = dot(p, across);
	float x = down_wind / 0.9 + gnd_weather_noise(vec2(across_wind * 0.35, down_wind * 0.3)) * 2.2;
	float f = fract(x);
	float ripple = smoothstep(0.0, 0.75, f) * (1.0 - smoothstep(0.75, 1.0, f));
	float patches = smoothstep(0.35, 0.75, gnd_weather_noise(vec2(across_wind * 0.12, down_wind * 0.2) + 21.4));
	return ripple * patches * drift * 0.04 * clamp(gnd_snow_depth / 0.1, 0.0, 1.0);
}

// How much snow lies on a surface (0 - 1): on what faces up, in patches while the cover is thin
float gnd_weather_snow(vec3 world_normal, vec3 world_position) {
	// thin here where the wind has scoured it, deeper where it has heaped it up
	float cover = clamp(gnd_snow_depth * gnd_weather_snow_heaping(world_position.xz) / GND_SNOW_COVER_DEPTH, 0.0, 1.0);
	if (cover <= 0.001) {
		return 0.0;
	}
	float facing_up = smoothstep(0.25, 0.75, normalize(world_normal).y);
	// three octaves, turned against each other so the value noise's grid does not show
	vec2 p = world_position.xz * 0.45;
	float patches = gnd_weather_noise(p) * 0.55;
	p = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * 2.03 + 17.1;
	patches += gnd_weather_noise(p) * 0.3;
	p = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * 2.01 + 3.7;
	patches += gnd_weather_noise(p) * 0.15;
	// the first snow dusts everything evenly, the ground showing through, and lies thicker in
	// patches that grow and run together into a full cover: thin, it was a few white blots on bare
	// ground
	float dusting = smoothstep(0.0, 0.35, cover) * mix(0.45, 0.65, patches);
	float lying = smoothstep(1.0 - cover * 1.4, 1.0 - cover * 1.4 + 0.35, patches);
	return facing_up * max(dusting, lying) * (1.0 - gnd_weather_sheltered(world_position));
}

// The deepest a surface is raised by the snow, in metres, however deep it lies (#define it before
// including this to change it): a deeper snow would bury what the game does not bury - rails,
// a platform's edge
#ifndef GND_SNOW_MAX_DEPTH
#define GND_SNOW_MAX_DEPTH 1.0
#endif

// How deep the snow lies at a point of a surface facing up, in metres: as deep as it lies on the
// average, heaped up here and drifted there. For vertex(), to raise the surface by:
//   vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
//   vec3 world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
//   float depth = gnd_weather_snow_depth(world_normal, world_position);
//   VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(0.0, depth, 0.0);
// It moves vertices, so it shows on a dense mesh (a terrain) and not on a box of eight corners.
float gnd_weather_snow_depth(vec3 world_normal, vec3 world_position) {
	if (gnd_snow_depth <= 0.0001) {
		return 0.0;
	}
	float facing_up = smoothstep(0.5, 0.9, normalize(world_normal).y);
	float depth = gnd_snow_depth * gnd_weather_snow_heaping(world_position.xz);
	return facing_up * min(depth, GND_SNOW_MAX_DEPTH) * (1.0 - gnd_weather_sheltered(world_position));
}

// The surface's normal turned by the heaps the snow lies in (world space), where there is snow
vec3 gnd_weather_snow_normal(vec3 world_normal, vec3 world_position) {
	float e = 0.15;
	float here = gnd_weather_snow_depth(world_normal, world_position);
	if (here <= 0.0001) {
		return world_normal;
	}
	float dx = gnd_weather_snow_depth(world_normal, world_position + vec3(e, 0.0, 0.0)) - here;
	float dz = gnd_weather_snow_depth(world_normal, world_position + vec3(0.0, 0.0, e)) - here;
	// and the ripples on it, finer
	float r = 0.06;
	float ripples = gnd_weather_snow_ripples(world_position.xz);
	dx += (gnd_weather_snow_ripples(world_position.xz + vec2(r, 0.0)) - ripples) * e / r;
	dz += (gnd_weather_snow_ripples(world_position.xz + vec2(0.0, r)) - ripples) * e / r;
	return normalize(world_normal - vec3(dx, 0.0, dz) / e);
}

// How deep a point lies in the ground's hollows (0 - 1, 1 the deepest): a lumpy surface a few
// metres across with dips a span across in it, where the water gathers. A ground's material can
// sink its surface by it (the demo's does) so the puddles lie in its dips
float gnd_weather_hollows(vec2 world_xz) {
	vec2 p = world_xz * 0.32;
	float hollows = gnd_weather_noise(p) * 0.55;
	p = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * 2.07 + 7.3;
	hollows += gnd_weather_noise(p) * 0.3;
	p = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * 2.3 + 1.9;
	hollows += gnd_weather_noise(p) * 0.15;
	return hollows;
}

// How much water stands on a surface facing up (0 - 1): first in its deepest hollows, spreading as
// they fill and over them as it floods (gnd_puddles past 1), with a sharp shore; puddling - how much
// of it the surface holds (a paving or a platform 1, a soil that soaks it up 0.3 or so, a track's
// ballast that lets it through 0)
float gnd_weather_standing_water(vec3 world_normal, vec3 world_position, float puddling) {
	float level = clamp(gnd_puddles, 0.0, 3.0) * clamp(puddling, 0.0, 1.0);
	if (level <= 0.001) {
		return 0.0;
	}
	float flat_up = smoothstep(0.85, 0.97, normalize(world_normal).y);
	float shore = 1.0 - level * 0.6;
	return flat_up * smoothstep(shore, shore + 0.04, gnd_weather_hollows(world_position.xz)) * (1.0 - gnd_weather_sheltered(world_position));
}

// The rain's rings on the standing water: the slope (x, z) they give its face. Drops land in cells
// a span or so across, as many of them as hard as it rains, each spreading a ring that fades
vec2 gnd_weather_rain_ripples(vec2 world_xz) {
	float rain = clamp(gnd_rain, 0.0, 1.0);
	// gone where a pixel is wider than the rings, which sparkled in the distance (fragment() only)
	float faded = 1.0 - smoothstep(0.015, 0.06, length(fwidth(world_xz)));
	if (rain <= 0.01 || faded <= 0.0) {
		return vec2(0.0);
	}
	vec2 slope = vec2(0.0);
	for (int layer = 0; layer < 2; layer++) {
		float size = layer == 0 ? 0.33 : 0.21;
		vec2 p = world_xz / size + float(layer) * 17.3;
		vec2 cell = floor(p);
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				vec2 c = cell + vec2(float(i), float(j));
				if (gnd_weather_hash(c * 1.7 + 4.1) > rain) {
					continue;
				}
				float h = gnd_weather_hash(c + 0.37);
				vec2 centre = c + vec2(gnd_weather_hash(c), gnd_weather_hash(c + 9.1));
				float age = fract(TIME * mix(0.9, 1.4, h) + h * 7.0);
				vec2 d = p - centre;
				float distance_to = length(d);
				float band = distance_to - age * 0.9;
				float envelope = (1.0 - age) * (1.0 - age) * exp(-band * band * 60.0);
				slope += d / max(distance_to, 0.001) * cos(band * 40.0) * envelope;
			}
		}
	}
	return slope * 0.25 * faded;
}

// The normal where water stands, world space: the water's level face, not the ground's under it,
// ringed by the rain unless it is ice
vec3 gnd_weather_water_normal(vec3 world_normal, vec3 world_position, float puddling) {
	float water = gnd_weather_standing_water(world_normal, world_position, puddling);
	if (water <= 0.001) {
		return world_normal;
	}
	float ice = smoothstep(0.5, -1.0, gnd_air_temperature);
	vec2 ripples = gnd_weather_rain_ripples(world_position.xz) * (1.0 - ice);
	return normalize(mix(world_normal, normalize(vec3(-ripples.x, 1.0, -ripples.y)), water));
}

// The weather on a surface: the snow, the wet and the water standing on it (puddling, as for
// gnd_weather_standing_water())
void gnd_weather_surface_puddled(inout vec3 albedo, inout float roughness, vec3 world_normal, vec3 world_position, float puddling) {
	// wet: darker (the water fills the pores) and glossier
	float wet = clamp(gnd_wetness, 0.0, 1.0) * (1.0 - gnd_weather_sheltered(world_position));
	albedo *= mix(1.0, 0.62, wet);
	roughness = mix(roughness, min(roughness, 0.18), wet * 0.85);
	// standing water: a mirror over a darker ground, ice in a frost
	float water = gnd_weather_standing_water(world_normal, world_position, puddling);
	float ice = smoothstep(0.5, -1.0, gnd_air_temperature);
	albedo *= mix(1.0, mix(0.45, 0.8, ice), water);
	roughness = mix(roughness, mix(0.02, 0.1, ice), water);

	float snow = gnd_weather_snow(world_normal, world_position);
	albedo = mix(albedo, GND_SNOW_ALBEDO, snow);
	roughness = mix(roughness, 0.75, snow);
}

void gnd_weather_surface(inout vec3 albedo, inout float roughness, vec3 world_normal, vec3 world_position) {
	gnd_weather_surface_puddled(albedo, roughness, world_normal, world_position, 0.5);
}

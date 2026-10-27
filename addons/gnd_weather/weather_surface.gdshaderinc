// The weather on a material's surface: snow lying on what faces up, and the wet darkening and
// smoothing everything. For spatial shaders of the scene's own materials (terrain, buildings,
// vehicles), which the weather does not touch by itself:
//
//   #include "res://addons/gnd_weather/weather_surface.gdshaderinc"
//   varying vec3 world_position;
//   void vertex() {
//       // not INV_VIEW_MATRIX * VERTEX in fragment(): a double precision build keeps the view's
//       // origin there its own way, kilometres off far from the world's origin
//       world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
//   }
//   void fragment() {
//       vec3 albedo = ...;
//       float roughness = ...;
//       vec3 world_normal = mat3(INV_VIEW_MATRIX) * NORMAL;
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
// how wet the lying snow is (0 - 1): soaked by a rain or a thaw, grey slush
global uniform float gnd_snow_wetness;

// the depth at which the snow covers the ground (WeatherServer.SNOW_COVER_DEPTH)
const float GND_SNOW_COVER_DEPTH = 0.03;

const vec3 GND_SNOW_ALBEDO = vec3(0.86, 0.88, 0.92);
const vec3 GND_SLUSH_ALBEDO = vec3(0.5, 0.53, 0.55);

// the rain falling (0 - 1), for its rings on the standing water
global uniform float gnd_rain;
// the shelters (WeatherServer.set_ground_shelters()): how many, each world-to-its-box scaled to
// -1 - 1, and the ground under them remembered (GroundShelterMap): the share of the open ground's wet,
// snow and standing water (red, green, blue), a shelter's map beside the next
global uniform float gnd_shelter_count;
global uniform mat4 gnd_shelter_0;
global uniform mat4 gnd_shelter_1;
global uniform mat4 gnd_shelter_2;
global uniform mat4 gnd_shelter_3;
global uniform sampler2D gnd_shelter_map : filter_linear, repeat_disable;
// GroundShelterMap.REACH, .SIZE and WeatherServer.MAX_GROUND_SHELTERS
const float GND_SHELTER_REACH = 3.0;
const float GND_SHELTER_SIZE = 48.0;
const float GND_SHELTER_TILES = 4.0;

vec3 gnd_weather_shelter_tile(mat4 to_box, float tile, vec3 world_position) {
	vec3 local = (to_box * vec4(world_position, 1.0)).xyz;
	if (local.y > 1.0 || abs(local.x) > GND_SHELTER_REACH || abs(local.z) > GND_SHELTER_REACH) {
		return vec3(1.0);
	}
	vec2 cell = clamp(local.xz / GND_SHELTER_REACH * 0.5 + 0.5, vec2(0.5 / GND_SHELTER_SIZE), vec2(1.0 - 0.5 / GND_SHELTER_SIZE));
	return textureLod(gnd_shelter_map, vec2((tile + cell.x) / GND_SHELTER_TILES, cell.y), 0.0).rgb;
}

// How much of the open ground's wet, snow and standing water a point has (1 out in the open): under a
// roof as much as has come in under it, a slanting rain's on the windward side, kept as the wind turns
vec3 gnd_weather_shelter_exposure(vec3 world_position) {
	int count = int(gnd_shelter_count + 0.5);
	if (count <= 0) {
		return vec3(1.0);
	}
	vec3 exposure = gnd_weather_shelter_tile(gnd_shelter_0, 0.0, world_position);
	if (count > 1) {
		exposure = min(exposure, gnd_weather_shelter_tile(gnd_shelter_1, 1.0, world_position));
	}
	if (count > 2) {
		exposure = min(exposure, gnd_weather_shelter_tile(gnd_shelter_2, 2.0, world_position));
	}
	if (count > 3) {
		exposure = min(exposure, gnd_weather_shelter_tile(gnd_shelter_3, 3.0, world_position));
	}
	return exposure;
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

// How hard a rain wears a soaked snow (0 - 1)
float gnd_weather_rain_wear() {
	return clamp(gnd_snow_wetness, 0.0, 1.0) * clamp(gnd_rain * 1.5, 0.0, 1.0);
}

// The holes a rain bores in a soaked snow: cups a few centimetres across with steep sides, as many
// as hard as it rains, wider the wetter the snow. x - how deep a point lies in one (0 - 1, the
// deepest at its middle), yz - the slope of the cup's side (x, z), per metre of its depth. Gone where
// a pixel is wider than they are (fragment() only), for gnd_weather_rain_wear() to grey the snow
// as they would. On the slush thrown up about a hole x is below 0
vec3 gnd_weather_rain_pits_at(vec2 world_xz, float footprint) {
	float wear = gnd_weather_rain_wear();
	float faded = 1.0 - smoothstep(0.01, 0.04, footprint);
	if (wear <= 0.01 || faded <= 0.0) {
		return vec3(0.0);
	}
	const float CELL = 0.06;
	vec2 p = world_xz / CELL;
	vec2 cell = floor(p);
	vec3 pit = vec3(0.0);
	float nearest = 1.4;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 c = cell + vec2(float(i), float(j));
			if (gnd_weather_hash(c * 2.3 + 1.7) > 0.15 + wear * 0.3) {
				continue;
			}
			vec2 centre = c + vec2(gnd_weather_hash(c + 3.3), gnd_weather_hash(c + 7.9));
			float radius = mix(0.2, 0.45, wear) * mix(0.5, 1.2, gnd_weather_hash(c + 11.1));
			vec2 d = p - centre;
			float r = length(d) / radius;
			// the nearest hole's, rim and all
			if (r >= nearest) {
				continue;
			}
			nearest = r;
			float strength = mix(0.6, 1.0, gnd_weather_hash(c + 5.5));
			vec2 outward = d / max(length(d), 0.0001) / radius / CELL;
			if (r < 1.0) {
				// a cup, its sides the steeper the nearer its rim
				pit = vec3(1.0 - r * r, -2.0 * r * outward) * strength;
			} else {
				// and the slush it threw up about it, a low rim: what tells a hole from a bump
				float rim = 1.0 - pow((r - 1.2) / 0.2, 2.0);
				// (x below 0: on the rim, lighter)
				pit = vec3(-0.5 * max(rim, 0.0), 0.35 * 2.0 * (r - 1.2) / 0.04 * outward) * strength * step(0.0, rim);
			}
		}
	}
	return pit * faded;
}

vec3 gnd_weather_rain_pits(vec2 world_xz) {
	return gnd_weather_rain_pits_at(world_xz, length(fwidth(world_xz)));
}

// How much snow lies on a surface (0 - 1): on what faces up, in patches while the cover is thin
float gnd_weather_snow(vec3 world_normal, vec3 world_position) {
	if (gnd_snow_depth <= 0.0001) {
		return 0.0;
	}
	// thin here where the wind has scoured it, deeper where it has heaped it up
	// and under a roof as much as has blown in under it
	float depth = gnd_snow_depth * gnd_weather_shelter_exposure(world_position).g;
	float cover = clamp(depth * gnd_weather_snow_heaping(world_position.xz) / GND_SNOW_COVER_DEPTH, 0.0, 1.0);
	// the rain's holes go through to the ground in a snow thinner than they are deep
	cover *= 1.0 - smoothstep(0.55, 0.85, gnd_weather_rain_pits(world_position.xz).x) * (1.0 - smoothstep(0.005, 0.02, depth));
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
	return facing_up * max(dusting, lying);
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
	return facing_up * min(depth * gnd_weather_shelter_exposure(world_position).g, GND_SNOW_MAX_DEPTH);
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
	return flat_up * smoothstep(shore, shore + 0.04, gnd_weather_hollows(world_position.xz)) * gnd_weather_shelter_exposure(world_position).b;
}

// The rain's rings on the standing water: the slope (x, z) they give its face. Drops land in cells
// a span or so across, as many of them as hard as it rains, each spreading a ring that fades
// footprint - how wide a pixel is there (length(fwidth(world_xz)))
vec2 gnd_weather_rain_ripples_at(vec2 world_xz, float footprint) {
	float rain = clamp(gnd_rain, 0.0, 1.0);
	// gone where a pixel is wider than the rings, which sparkled in the distance
	float faded = 1.0 - smoothstep(0.015, 0.06, footprint);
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

// (fragment() only)
vec2 gnd_weather_rain_ripples(vec2 world_xz) {
	return gnd_weather_rain_ripples_at(world_xz, length(fwidth(world_xz)));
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

// The normal of a surface under the weather, world space: the water's level face where it stands,
// ringed by the rain, and the rain's holes in a soaked snow. For fragment(), as NORMAL
vec3 gnd_weather_surface_normal(vec3 world_normal, vec3 world_position, float puddling) {
	vec3 normal = gnd_weather_water_normal(world_normal, world_position, puddling);
	float snow = gnd_weather_snow(world_normal, world_position);
	if (snow <= 0.001) {
		return normal;
	}
	// a hole a centimetre deep
	vec2 slope = gnd_weather_rain_pits(world_position.xz).yz * 0.01;
	return normalize(mix(normal, normalize(normal + vec3(slope.x, 0.0, slope.y)), snow));
}

// The weather on a surface: the snow, the wet and the water standing on it (puddling, as for
// gnd_weather_standing_water())
void gnd_weather_surface_puddled(inout vec3 surface_albedo, inout float surface_roughness, vec3 world_normal, vec3 world_position, float puddling) {
	// wet: darker (the water fills the pores) and glossier
	float wet = clamp(gnd_wetness, 0.0, 1.0) * gnd_weather_shelter_exposure(world_position).r;
	surface_albedo *= mix(1.0, 0.62, wet);
	surface_roughness = mix(surface_roughness, min(surface_roughness, 0.18), wet * 0.85);
	// standing water: a mirror over a darker ground, ice in a frost
	float water = gnd_weather_standing_water(world_normal, world_position, puddling);
	float ice = smoothstep(0.5, -1.0, gnd_air_temperature);
	surface_albedo *= mix(1.0, mix(0.45, 0.8, ice), water);
	surface_roughness = mix(surface_roughness, mix(0.02, 0.1, ice), water);

	// soaked, it greys to a glistening slush, holed by the rain
	float snow = gnd_weather_snow(world_normal, world_position);
	float pit_depth = gnd_weather_rain_pits(world_position.xz).x;
	float pits = max(pit_depth, 0.0);
	float rim = max(-pit_depth, 0.0);
	float slush = clamp(gnd_snow_wetness * 0.8 + pits * 0.2 - rim * 0.3, 0.0, 1.0);
	// a hole's inside in the shadow of its sides, the sky hidden from it, and the rim of slush about
	// it lighter: so it reads as a hole whichever way the light comes; far off, where they are not
	// drawn, the snow greyed as much on the whole
	vec3 snow_albedo = mix(GND_SNOW_ALBEDO, GND_SLUSH_ALBEDO, slush) * mix(1.0, 0.6, sqrt(pits)) * (1.0 + rim * 0.15)
		* (1.0 - gnd_weather_rain_wear() * 0.08);
	surface_albedo = mix(surface_albedo, snow_albedo, snow);
	surface_roughness = mix(surface_roughness, mix(0.75, 0.3, slush), snow);
}

// Everything the weather does to a surface, each part worked out once and only where it is - for a
// material taking its colour, roughness and normal from it (fragment() only): the wet, the water
// standing in the hollows with its level face ringed by the rain, the snow lying with its heaps,
// drifts and holes in the light as near as a pixel is small enough to show them. world_normal - the
// surface's own (world space) in, the weather's out; returns how far the snow or the water covers the
// surface, for its own bumps (its normal map) to go under them
float gnd_weather_apply(inout vec3 surface_albedo, inout float surface_roughness, inout vec3 world_normal,
		vec3 world_position, float puddling) {
	vec3 normal = normalize(world_normal);
	// before any branch: the derivatives are good only in uniform control flow
	float footprint = length(fwidth(world_position.xz));
	vec3 exposure = gnd_weather_shelter_exposure(world_position);
	float ice = smoothstep(0.5, -1.0, gnd_air_temperature);
	vec3 weather_normal = normal;

	float wet = clamp(gnd_wetness, 0.0, 1.0) * exposure.r;
	surface_albedo *= mix(1.0, 0.62, wet);
	surface_roughness = mix(surface_roughness, min(surface_roughness, 0.18), wet * 0.85);

	float water = 0.0;
	float level = clamp(gnd_puddles, 0.0, 3.0) * clamp(puddling, 0.0, 1.0);
	float flat_up = smoothstep(0.85, 0.97, normal.y);
	if (level > 0.001 && flat_up > 0.0 && exposure.b > 0.0) {
		float shore = 1.0 - level * 0.6;
		water = flat_up * smoothstep(shore, shore + 0.04, gnd_weather_hollows(world_position.xz)) * exposure.b;
		if (water > 0.001) {
			surface_albedo *= mix(1.0, mix(0.45, 0.8, ice), water);
			surface_roughness = mix(surface_roughness, mix(0.02, 0.1, ice), water);
			vec2 ripples = gnd_weather_rain_ripples_at(world_position.xz, footprint) * (1.0 - ice);
			weather_normal = normalize(mix(normal, normalize(vec3(-ripples.x, 1.0, -ripples.y)), water));
		}
	}

	float snow = 0.0;
	float facing_up = smoothstep(0.25, 0.75, normal.y);
	if (gnd_snow_depth > 0.0001 && exposure.g > 0.0 && facing_up > 0.0) {
		float depth = gnd_snow_depth * exposure.g;
		float heaping = gnd_weather_snow_heaping(world_position.xz);
		float cover = clamp(depth * heaping / GND_SNOW_COVER_DEPTH, 0.0, 1.0);
		vec3 pit = gnd_weather_rain_pits_at(world_position.xz, footprint);
		// the rain's holes go through to the ground in a snow thinner than they are deep
		cover *= 1.0 - smoothstep(0.55, 0.85, pit.x) * (1.0 - smoothstep(0.005, 0.02, depth));
		if (cover > 0.001) {
			vec2 p = world_position.xz * 0.45;
			float patches = gnd_weather_noise(p) * 0.55;
			p = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * 2.03 + 17.1;
			patches += gnd_weather_noise(p) * 0.3;
			p = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * 2.01 + 3.7;
			patches += gnd_weather_noise(p) * 0.15;
			float dusting = smoothstep(0.0, 0.35, cover) * mix(0.45, 0.65, patches);
			float lying = smoothstep(1.0 - cover * 1.4, 1.0 - cover * 1.4 + 0.35, patches);
			snow = facing_up * max(dusting, lying);
		}
		if (snow > 0.001) {
			float pits = max(pit.x, 0.0);
			float rim = max(-pit.x, 0.0);
			float slush = clamp(gnd_snow_wetness * 0.8 + pits * 0.2 - rim * 0.3, 0.0, 1.0);
			vec3 snow_albedo = mix(GND_SNOW_ALBEDO, GND_SLUSH_ALBEDO, slush) * mix(1.0, 0.6, sqrt(pits)) * (1.0 + rim * 0.15)
				* (1.0 - gnd_weather_rain_wear() * 0.08);
			surface_albedo = mix(surface_albedo, snow_albedo, snow);
			surface_roughness = mix(surface_roughness, mix(0.75, 0.3, slush), snow);
			// the heaps, the drifts and the wind's ripples in the light, near enough to show
			vec3 snow_normal = normal;
			float near = 1.0 - smoothstep(0.1, 0.4, footprint);
			if (near > 0.0) {
				float e = 0.15;
				float heap_depth = smoothstep(0.5, 0.9, normal.y) * min(depth, GND_SNOW_MAX_DEPTH);
				float dx = (gnd_weather_snow_heaping(world_position.xz + vec2(e, 0.0)) - heaping) * heap_depth;
				float dz = (gnd_weather_snow_heaping(world_position.xz + vec2(0.0, e)) - heaping) * heap_depth;
				if (gnd_snow_drift > 0.001) {
					float r = 0.06;
					float ripples = gnd_weather_snow_ripples(world_position.xz);
					dx += (gnd_weather_snow_ripples(world_position.xz + vec2(r, 0.0)) - ripples) * e / r;
					dz += (gnd_weather_snow_ripples(world_position.xz + vec2(0.0, r)) - ripples) * e / r;
				}
				snow_normal = normalize(normal - vec3(dx, 0.0, dz) * (near / e));
			}
			// a rain's hole a centimetre deep
			snow_normal = normalize(snow_normal + vec3(pit.y, 0.0, pit.z) * 0.01);
			weather_normal = normalize(mix(weather_normal, snow_normal, snow));
		}
	}
	world_normal = weather_normal;
	return max(snow, water);
}

void gnd_weather_surface(inout vec3 surface_albedo, inout float surface_roughness, vec3 world_normal, vec3 world_position) {
	gnd_weather_surface_puddled(surface_albedo, surface_roughness, world_normal, world_position, 0.5);
}

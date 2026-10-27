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
global uniform float gnd_air_temperature;

const vec3 GND_SNOW_ALBEDO = vec3(0.86, 0.88, 0.92);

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

// How much snow lies on a surface (0 - 1): on what faces up, in patches while the cover is thin
float gnd_weather_snow(vec3 world_normal, vec3 world_position) {
	float cover = clamp(gnd_snow_cover, 0.0, 1.0);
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

void gnd_weather_surface(inout vec3 albedo, inout float roughness, vec3 world_normal, vec3 world_position) {
	// wet: darker (the water fills the pores) and glossier
	float wet = clamp(gnd_wetness, 0.0, 1.0);
	albedo *= mix(1.0, 0.62, wet);
	roughness = mix(roughness, min(roughness, 0.18), wet * 0.85);

	float snow = gnd_weather_snow(world_normal, world_position);
	albedo = mix(albedo, GND_SNOW_ALBEDO, snow);
	roughness = mix(roughness, 0.75, snow);
}

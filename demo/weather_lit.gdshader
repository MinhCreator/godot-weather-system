shader_type spatial;

// The demo's surfaces under the weather: a colour with a little variation, and
// weather_surface.gdshaderinc's snow and wet on top

#include "res://addons/gnd_weather/weather_surface.gdshaderinc"

uniform vec3 base_color : source_color = vec3(0.4, 0.38, 0.34);
uniform float variation : hint_range(0.0, 1.0) = 0.2;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.85;
// the snow heaped up on it: for a dense mesh only (the ground); a box's top face, raised alone, would
// part from its sides
uniform bool snow_heaps = false;

// the snow heaped up on what faces up (on a dense mesh: the ground)
void vertex() {
	vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
	if (snow_heaps) {
		VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(0.0, gnd_weather_snow_depth(world_normal, world_position), 0.0);
	}
}

void fragment() {
	vec3 world_position = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 world_normal = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	if (snow_heaps) {
		// lit by the heaps' slopes
		vec3 snow_normal = gnd_weather_snow_normal(world_normal, world_position - vec3(0.0, gnd_weather_snow_depth(world_normal, world_position), 0.0));
		NORMAL = normalize((VIEW_MATRIX * vec4(snow_normal, 0.0)).xyz);
	}
	vec3 albedo = base_color * (1.0 - variation * 0.5 + variation * gnd_weather_noise(world_position.xz * 1.7));
	float roughness = roughness_value;
	gnd_weather_surface(albedo, roughness, world_normal, world_position);
	ALBEDO = albedo;
	ROUGHNESS = roughness;
}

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
// how much of the rain stands on it (a paving 1, the ballast none: gnd_weather_standing_water())
uniform float puddling : hint_range(0.0, 1.0) = 0.5;
// how far the surface sinks in its hollows, in metres, for the water to gather in (the ground)
uniform float relief : hint_range(0.0, 1.0) = 0.0;

// where it is in the world, for the weather (not INV_VIEW_MATRIX * VERTEX in fragment(), which a
// double precision build gets kilometres wrong far from the world's origin)
varying vec3 weather_position;

// the snow heaped up on what faces up (on a dense mesh: the ground)
void vertex() {
	vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (relief > 0.0) {
		// sunk in its hollows, and the normal sloping with them
		float e = 0.2;
		float here = gnd_weather_hollows(world_position.xz);
		float dx = gnd_weather_hollows(world_position.xz + vec2(e, 0.0)) - here;
		float dz = gnd_weather_hollows(world_position.xz + vec2(0.0, e)) - here;
		// about the mesh's own level, so what stands on it is not left over a dip
		VERTEX.y -= (here - 0.5) * relief;
		NORMAL = normalize(inverse(mat3(MODEL_MATRIX)) * vec3(dx * relief / e, 1.0, dz * relief / e));
		world_position.y -= (here - 0.5) * relief;
	}
	vec3 world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
	if (snow_heaps) {
		VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(0.0, gnd_weather_snow_depth(world_normal, world_position), 0.0);
	}
	weather_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 world_position = weather_position;
	vec3 world_normal = mat3(INV_VIEW_MATRIX) * NORMAL;
	if (snow_heaps) {
		// lit by the heaps' slopes
		vec3 snow_normal = gnd_weather_snow_normal(world_normal, world_position - vec3(0.0, gnd_weather_snow_depth(world_normal, world_position), 0.0));
		NORMAL = normalize((VIEW_MATRIX * vec4(snow_normal, 0.0)).xyz);
	}
	// the water's level face where it stands, the rain's holes in a soaked snow
	NORMAL = normalize((VIEW_MATRIX * vec4(gnd_weather_surface_normal((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz, world_position, puddling), 0.0)).xyz);
	vec3 albedo = base_color * (1.0 - variation * 0.5 + variation * gnd_weather_noise(world_position.xz * 1.7));
	float roughness = roughness_value;
	gnd_weather_surface_puddled(albedo, roughness, world_normal, world_position, puddling);
	ALBEDO = albedo;
	ROUGHNESS = roughness;
}

// The wind's gusts, for whatever it blows about (the rain, the snow, the vegetation): gusts some
// gust_size metres across carried along by the wind, the same for things near each other, so a gust
// sweeps across the scene instead of everything swaying at once.
//
// wind - the wind on the ground plane (x, z) in metres a second; strength - how far a full gust
// shoves, in metres (WeatherNode: the wind's turbulence times its speed); returns the shove

float gnd_wind_hash(vec2 gw_p) {
	vec3 gw_p3 = fract(vec3(gw_p.xyx) * 0.1031);
	gw_p3 += dot(gw_p3, gw_p3.yzx + 33.33);
	return fract((gw_p3.x + gw_p3.y) * gw_p3.z);
}

// smooth value noise, -1 - 1
float gnd_wind_noise(vec2 gw_p) {
	vec2 gw_i = floor(gw_p);
	vec2 gw_f = fract(gw_p);
	vec2 gw_u = gw_f * gw_f * (3.0 - 2.0 * gw_f);
	float gw_n = mix(
		mix(gnd_wind_hash(gw_i), gnd_wind_hash(gw_i + vec2(1.0, 0.0)), gw_u.x),
		mix(gnd_wind_hash(gw_i + vec2(0.0, 1.0)), gnd_wind_hash(gw_i + vec2(1.0, 1.0)), gw_u.x),
		gw_u.y
	);
	return gw_n * 2.0 - 1.0;
}

vec3 gnd_wind_gust(vec2 gw_ground_position, vec2 gw_wind, float gw_strength, float gw_gust_size, float gw_time) {
	if (gw_strength <= 0.0) {
		return vec3(0.0);
	}
	float gw_wind_speed = length(gw_wind);
	vec2 gw_along = gw_wind_speed > 0.01 ? gw_wind / gw_wind_speed : vec2(1.0, 0.0);
	vec2 gw_across = vec2(-gw_along.y, gw_along.x);
	// a noise of gusts the wind carries along and that changes as it goes, so they come irregularly,
	// stronger and weaker, not as the even beat waves made
	vec2 gw_carried = (gw_ground_position - gw_along * gw_time * max(gw_wind_speed, 1.0)) / max(gw_gust_size, 0.1);
	vec2 gw_coordinates = vec2(dot(gw_carried, gw_along), dot(gw_carried, gw_across) * 1.6);
	float gw_drift = gw_time * 0.07;
	float gw_gust = gnd_wind_noise(gw_coordinates + vec2(gw_drift, 0.0)) * 0.7
		+ gnd_wind_noise(gw_coordinates * 2.3 + vec2(17.3, -gw_drift * 1.7)) * 0.3;
	float gw_side = gnd_wind_noise(gw_coordinates * 0.8 + vec2(-5.1, 9.7 + gw_drift));
	vec2 gw_shove = (gw_along * gw_gust + gw_across * gw_side * 0.3) * gw_strength;
	return vec3(gw_shove.x, gw_side * gw_strength * 0.03, gw_shove.y);
}

// The eddies: a thing drawn round a slow, wide loop of its own (seed and detail 0 - 1 its own), by
// up to amplitude metres, each loop taking some 10 - 25 s
vec3 gnd_wind_eddy(float gw_seed, float gw_detail, float gw_amplitude, float gw_time) {
	float gw_eddy = gw_time * mix(0.25, 0.6, fract(gw_seed * 7.31)) + gw_seed * 6.2832;
	return gw_amplitude * mix(0.4, 1.0, gw_detail) * vec3(sin(gw_eddy), 0.45 * sin(gw_eddy * 1.37 + 1.7), cos(gw_eddy * 0.91 + 0.6));
}

// The local turbulence: swirls some gw_size metres across the wind carries along and that change
// as they go, the same for things near each other but turning one way here and another there -
// a flow without sources or sinks (the curl of a noise), so it whirls things round instead of
// bunching them up. Returns how far it has carried a thing at gw_position, up to gw_amplitude metres.
vec3 gnd_wind_swirl(vec3 gw_position, vec2 gw_wind, float gw_amplitude, float gw_size, float gw_time) {
	if (gw_amplitude <= 0.0) {
		return vec3(0.0);
	}
	vec2 gw_p = (gw_position.xz - gw_wind * gw_time * 0.8) / max(gw_size, 0.1) + vec2(0.0, gw_time * 0.05);
	float gw_e = 0.35;
	float gw_dx = gnd_wind_noise(gw_p + vec2(gw_e, 0.0)) - gnd_wind_noise(gw_p - vec2(gw_e, 0.0));
	float gw_dz = gnd_wind_noise(gw_p + vec2(0.0, gw_e)) - gnd_wind_noise(gw_p - vec2(0.0, gw_e));
	float gw_up = gnd_wind_noise(gw_p * 1.3 + vec2(7.7, 3.1 + gw_time * 0.04));
	return vec3(gw_dz, gw_up * 0.35, -gw_dx) * gw_amplitude;
}

#ifdef GND_WIND_GLOBALS
// The weather's wind for any shader (the vegetation's): #define GND_WIND_GLOBALS before including
// this. The globals are WeatherServer's, set by the WeatherNode (the plugin registers them).
global uniform vec2 gnd_wind_direction;
// metres a second, its gusts over time included
global uniform float gnd_wind_speed;
// how hard the vegetation sways in it (a factor for its shaders)
global uniform float gnd_wind_strength;
global uniform float gnd_wind_turbulence;
// how far its gusts shove, in metres, and how long their waves are
global uniform float gnd_wind_gust_strength;
global uniform float gnd_wind_gust_size;

// The wind where world_position is, in metres a second: the wind itself, stronger and weaker as its
// gusts sweep past, and turned about a little by the eddies
vec3 gnd_wind_at(vec3 gw_world_position) {
	vec2 gw_wind = gnd_wind_direction * gnd_wind_speed;
	float gw_wind_speed = length(gw_wind);
	if (gw_wind_speed < 0.0001) {
		return vec3(0.0);
	}
	// a gust's shove changes as its wave passes at the wind's speed: its rate is the gust's extra speed
	vec3 gw_shove = gnd_wind_gust(gw_world_position.xz, gw_wind, gnd_wind_gust_strength, gnd_wind_gust_size, TIME);
	vec2 gw_along = gw_wind / gw_wind_speed;
	float gw_gusting = dot(gw_shove.xz, gw_along) * 6.2832 * max(gw_wind_speed, 1.0) / max(gnd_wind_gust_size, 0.1) * 0.7;
	// the eddies turn it by up to some 15 degrees, over ten metres or so, slowly
	float gw_turn = gnd_wind_turbulence * 0.25 * sin(gw_world_position.x * 0.21 + TIME * 0.23) * cos(gw_world_position.z * 0.17 - TIME * 0.19);
	vec2 gw_turned = vec2(gw_along.x * cos(gw_turn) - gw_along.y * sin(gw_turn), gw_along.x * sin(gw_turn) + gw_along.y * cos(gw_turn));
	vec2 gw_velocity = gw_turned * max(gw_wind_speed + gw_gusting, 0.0);
	return vec3(gw_velocity.x, 0.0, gw_velocity.y);
}
#endif

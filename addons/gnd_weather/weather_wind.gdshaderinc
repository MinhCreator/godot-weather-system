// The wind's gusts, for whatever it blows about (the rain, the snow, the vegetation): gusts some
// gust_size metres across carried along by the wind, the same for things near each other, so a gust
// sweeps across the scene instead of everything swaying at once.
//
// wind - the wind on the ground plane (x, z) in metres a second; strength - how far a full gust
// shoves, in metres (WeatherNode: the wind's turbulence times its speed); returns the shove

float gnd_wind_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// smooth value noise, -1 - 1
float gnd_wind_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float n = mix(
		mix(gnd_wind_hash(i), gnd_wind_hash(i + vec2(1.0, 0.0)), u.x),
		mix(gnd_wind_hash(i + vec2(0.0, 1.0)), gnd_wind_hash(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
	return n * 2.0 - 1.0;
}

vec3 gnd_wind_gust(vec2 ground_position, vec2 wind, float strength, float gust_size, float time) {
	if (strength <= 0.0) {
		return vec3(0.0);
	}
	float wind_speed = length(wind);
	vec2 along = wind_speed > 0.01 ? wind / wind_speed : vec2(1.0, 0.0);
	vec2 across = vec2(-along.y, along.x);
	// a noise of gusts the wind carries along and that changes as it goes, so they come irregularly,
	// stronger and weaker, not as the even beat waves made
	vec2 carried = (ground_position - along * time * max(wind_speed, 1.0)) / max(gust_size, 0.1);
	vec2 coordinates = vec2(dot(carried, along), dot(carried, across) * 1.6);
	float drift = time * 0.07;
	float gust = gnd_wind_noise(coordinates + vec2(drift, 0.0)) * 0.7
		+ gnd_wind_noise(coordinates * 2.3 + vec2(17.3, -drift * 1.7)) * 0.3;
	float side = gnd_wind_noise(coordinates * 0.8 + vec2(-5.1, 9.7 + drift));
	vec2 shove = (along * gust + across * side * 0.3) * strength;
	return vec3(shove.x, side * strength * 0.03, shove.y);
}

// The eddies: a thing drawn round a slow, wide loop of its own (seed and detail 0 - 1 its own), by
// up to amplitude metres, each loop taking some 10 - 25 s
vec3 gnd_wind_eddy(float seed, float detail, float amplitude, float time) {
	float eddy = time * mix(0.25, 0.6, fract(seed * 7.31)) + seed * 6.2832;
	return amplitude * mix(0.4, 1.0, detail) * vec3(sin(eddy), 0.45 * sin(eddy * 1.37 + 1.7), cos(eddy * 0.91 + 0.6));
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
vec3 gnd_wind_at(vec3 world_position) {
	vec2 wind = gnd_wind_direction * gnd_wind_speed;
	float wind_speed = length(wind);
	if (wind_speed < 0.0001) {
		return vec3(0.0);
	}
	// a gust's shove changes as its wave passes at the wind's speed: its rate is the gust's extra speed
	vec3 shove = gnd_wind_gust(world_position.xz, wind, gnd_wind_gust_strength, gnd_wind_gust_size, TIME);
	vec2 along = wind / wind_speed;
	float gusting = dot(shove.xz, along) * 6.2832 * max(wind_speed, 1.0) / max(gnd_wind_gust_size, 0.1) * 0.7;
	// the eddies turn it by up to some 15 degrees, over ten metres or so, slowly
	float turn = gnd_wind_turbulence * 0.25 * sin(world_position.x * 0.21 + TIME * 0.23) * cos(world_position.z * 0.17 - TIME * 0.19);
	vec2 turned = vec2(along.x * cos(turn) - along.y * sin(turn), along.x * sin(turn) + along.y * cos(turn));
	vec2 velocity = turned * max(wind_speed + gusting, 0.0);
	return vec3(velocity.x, 0.0, velocity.y);
}
#endif

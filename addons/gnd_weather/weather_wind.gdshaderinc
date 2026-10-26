// The wind's gusts, for whatever it blows about (the rain, the snow, the vegetation): waves some
// gust_size metres long carried along by the wind, the same for things near each other, so a gust
// sweeps across the scene instead of everything swaying at once.
//
// wind - the wind on the ground plane (x, z) in metres a second; strength - how far a full gust
// shoves, in metres (WeatherNode: the wind's turbulence times its speed); returns the shove

vec3 gnd_wind_gust(vec2 ground_position, vec2 wind, float strength, float gust_size, float time) {
	if (strength <= 0.0) {
		return vec3(0.0);
	}
	float wind_speed = length(wind);
	vec2 along = wind_speed > 0.01 ? wind / wind_speed : vec2(1.0, 0.0);
	vec2 across = vec2(-along.y, along.x);
	vec2 ground = ground_position / max(gust_size, 0.1);
	float carried = time * max(wind_speed, 1.0) / max(gust_size, 0.1);
	float wave = sin(dot(ground, along) * 6.2832 - carried * 6.2832)
		+ 0.6 * sin(dot(ground, along * 0.53 + across * 0.81) * 6.2832 - carried * 4.1 + 1.3)
		+ 0.35 * sin(dot(ground, across) * 6.2832 * 1.7 + time * 0.31);
	float side_wave = sin(dot(ground, across) * 6.2832 * 0.7 - carried * 3.3 + 2.1);
	vec2 shove = (along * wave + across * side_wave * 0.4) * strength * 0.5;
	return vec3(shove.x, side_wave * strength * 0.12, shove.y);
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
	// a gust shoves things along by shove metres over the time its wave takes to pass, gust_size /
	// wind_speed: that much faster a wind while it does
	vec3 shove = gnd_wind_gust(world_position.xz, wind, gnd_wind_gust_strength, gnd_wind_gust_size, TIME);
	vec2 along = wind / wind_speed;
	float gusting = dot(shove.xz, along) * max(wind_speed, 1.0) / max(gnd_wind_gust_size, 0.1);
	// the eddies turn it by up to some 15 degrees, over ten metres or so, slowly
	float turn = gnd_wind_turbulence * 0.25 * sin(world_position.x * 0.21 + TIME * 0.23) * cos(world_position.z * 0.17 - TIME * 0.19);
	vec2 turned = vec2(along.x * cos(turn) - along.y * sin(turn), along.x * sin(turn) + along.y * cos(turn));
	vec2 velocity = turned * max(wind_speed + gusting, 0.0);
	return vec3(velocity.x, 0.0, velocity.y);
}
#endif

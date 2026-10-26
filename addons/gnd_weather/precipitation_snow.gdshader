shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform;

// Snowflakes: each instance a cell of the precipitation field (PrecipitationMesh), drawing up to
// flake_count of its mesh's quads (their index in UV2.x) as small soft flakes facing the camera,
// scattered over the cell, falling, swaying and carried along by the wind.
// INSTANCE_CUSTOM: r - phase, g - how much of the snow reaches the cell (volumes), b - variation,
// a - detail

uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 0.8);
// the flake's size, in metres
uniform float flake_size : hint_range(0.001, 0.1) = 0.012;
// how many of an instance's flakes show, and over how much of its cell they are scattered (metres)
uniform int flake_count = 16;
uniform float cell_spread = 0.8;
// how fast it falls, in metres a second
uniform float fall_speed : hint_range(0.05, 10.0) = 1.0;
// The flakes wrap around in a box about the camera (box_center above it, box_extents its half
// size), fading out towards its sides, so they fill it whichever way the wind blows them
uniform float box_center_height = 0.0;
uniform vec3 box_extents = vec3(4.6, 6.0, 4.6);
// how far to the sides it sways, in metres
uniform float sway : hint_range(0.0, 2.0) = 0.25;
// how far the wind has carried the snow, in metres (WeatherNode sums it up, so a gust does not
// throw every flake elsewhere)
uniform vec3 drift = vec3(0.0);
uniform float layer_alpha : hint_range(0.0, 1.0) = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.9;

// Boxes (world-to-box transforms and half sizes) where the snow is discarded; set by PrecipitationMesh.
const int MAX_EXCLUSIONS = 4;
uniform int exclusion_count = 0;
uniform mat4 exclusion_inverse_transforms[MAX_EXCLUSIONS];
uniform vec3 exclusion_half_sizes[MAX_EXCLUSIONS];

varying vec3 world_position;
varying float flake_alpha;

float hash11(float p) {
	return fract(sin(p * 12.9898) * 43758.5453);
}

void vertex() {
	float flake = UV2.x;
	vec4 custom = INSTANCE_CUSTOM;
	// the flakes past flake_count are folded away to nothing
	flake_alpha = 0.0;
	world_position = vec3(0.0);
	if (flake >= float(flake_count)) {
		VERTEX = vec3(0.0);
	} else {
		float seed = custom.a * 31.7 + flake * 0.618034;
		float variation = hash11(seed + custom.b);
		float detail = hash11(seed * 1.7 + 3.1);
		vec3 scatter = vec3(hash11(seed * 2.3 + 0.7) - 0.5, hash11(seed * 3.1 + 1.9), hash11(seed * 4.7 + 2.3) - 0.5);
		float speed = fall_speed * mix(0.7, 1.3, variation);
		vec3 cell = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
		vec3 camera = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
		vec3 box_center = camera + vec3(0.0, box_center_height, 0.0);
		vec3 half_size = max(box_extents, vec3(0.1));

		vec3 position = cell + drift + vec3(scatter.x * cell_spread, 0.0, scatter.z * cell_spread);
		position.y += fract(custom.r + scatter.y) * half_size.y * 2.0 - TIME * speed;
		float sway_phase = TIME * mix(0.6, 1.4, detail) + detail * 6.2832;
		position.x += sin(sway_phase) * sway * mix(0.5, 1.0, variation);
		position.z += cos(sway_phase * 0.83 + variation * 3.1) * sway * mix(0.5, 1.0, detail);
		vec3 relative = mod(position - box_center + half_size, half_size * 2.0) - half_size;
		vec3 center = box_center + relative;
		world_position = center;

		// faced to the camera, the size its own
		vec3 view_center = (VIEW_MATRIX * vec4(center, 1.0)).xyz;
		float size = flake_size * mix(0.6, 1.4, detail);
		VERTEX = view_center + vec3(VERTEX.xy * size, 0.0);
		NORMAL = vec3(0.0, 0.0, 1.0);

		// faded out towards the sides of the box, where they wrap around, and right in front of the eye,
		// where a flake would be a blur the size of the screen
		vec3 edge = abs(relative) / half_size;
		flake_alpha = (1.0 - smoothstep(0.7, 1.0, max(edge.x, max(edge.y, edge.z))))
			* smoothstep(0.25, 0.9, length(view_center)) * clamp(custom.g, 0.0, 1.0);
	}
}

void fragment() {
	for (int i = 0; i < MAX_EXCLUSIONS; i++) {
		if (i >= exclusion_count) {
			break;
		}
		vec3 local_position = (exclusion_inverse_transforms[i] * vec4(world_position, 1.0)).xyz;
		if (all(lessThanEqual(abs(local_position), exclusion_half_sizes[i]))) {
			discard;
		}
	}
	float radius = length(UV - 0.5) * 2.0;
	float disc = 1.0 - smoothstep(0.35, 1.0, radius);
	float alpha = disc * tint.a * layer_alpha * flake_alpha;
	if (alpha < 0.003) {
		discard;
	}
	ALBEDO = tint.rgb;
	ALPHA = alpha;
	ROUGHNESS = roughness;
	SPECULAR = 0.2;
	// lit as a soft speck, from the front whichever way it faces
	NORMAL = vec3(0.0, 0.0, 1.0);
	BACKLIGHT = vec3(0.4);
}

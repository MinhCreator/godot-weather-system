// The PrecipitationVolumes that keep the precipitation out (precipitation delta -1), for the
// precipitation shaders: boxes (world-to-box transforms and half sizes), set by PrecipitationMesh.
// A box is a roof with what is under it: a point inside is kept dry only if the way the rain or the
// snow came to it, back up against its flight, goes through the box's top. A slanting rain gets in
// under the roof from the windward side, as it does.

const int MAX_EXCLUSIONS = 4;
uniform int exclusion_count = 0;
uniform mat4 exclusion_inverse_transforms[MAX_EXCLUSIONS];
uniform vec3 exclusion_half_sizes[MAX_EXCLUSIONS];

// world_position - the drop's or the flake's; velocity - its flight (world space, any length)
bool precipitation_sheltered(vec3 world_position, vec3 velocity) {
	for (int i = 0; i < MAX_EXCLUSIONS; i++) {
		if (i >= exclusion_count) {
			break;
		}
		vec3 half_size = exclusion_half_sizes[i];
		vec3 local_position = (exclusion_inverse_transforms[i] * vec4(world_position, 1.0)).xyz;
		if (any(greaterThan(abs(local_position), half_size))) {
			continue;
		}
		// back the way it came, up to the roof
		vec3 back = (exclusion_inverse_transforms[i] * vec4(-velocity, 0.0)).xyz;
		if (back.y <= 0.0001) {
			// flying flat or upwards: nothing above shelters it
			continue;
		}
		vec3 at_roof = local_position + back * ((half_size.y - local_position.y) / back.y);
		if (abs(at_roof.x) <= half_size.x && abs(at_roof.z) <= half_size.z) {
			return true;
		}
	}
	return false;
}

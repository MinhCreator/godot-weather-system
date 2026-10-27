# Godot Weather System

Weather for Godot 4: rain, snow and sleet falling about the camera, the snow lying and melting and
the ground wetting and drying over time, puddles, shelters that keep the precipitation out, a gusty
wind for everything that sways in it, lightning, and the season of the date and the place. It drives
[godot-skydome](https://github.com/GamesNotDeveloped/godot-skydome)'s clouds, fog and lightning when
there is one, and works without it.

## Features

* rain, snow and sleet (`precipitation_intensity`, `precipitation_snow`), or the snow worked out of
  the air temperature (`snow_from_temperature`, °C or °F): snow below `snow_temperature_max`
  (-0.5 °C), rain above `rain_temperature_min` (+3.5 °C), sleet between them, the one turning to
  the other over `snow_change_seconds` (60) of the world's time
* a heavy snow that hides the world (`fog_snow_affect`), and a blizzard in a gusty wind
* the wind: direction, speed in m/s, gusts sweeping across the scene and swirls of local turbulence,
  for the rain, the snow and the vegetation alike
* snow lying deeper and deeper over the world's time and melting in a thaw, blown into drifts
  across the wind in a frost, and the ground wetting and drying, for the scene's own materials
* puddles that ripple in the rain, dry up, freeze and go under the snow
* `PrecipitationVolume`s - shelters, vehicle cabs - that keep it out, letting a slanting one in from
  the windward side
* lightning and thunder in a storm, storm clouds ahead of it (`cloud_storminess`)
* the season by the latitude and the date, as the Earth has it

## Usage

1. Enable the plugin (Project Settings → Plugins → gnd_weather). It registers the shader globals
   the weather sets (`shader_globals/gnd_*`) and its project settings (`gnd_weather/*`).
2. Add a `WeatherNode` to the scene. It follows the current camera (in the editor, the editor's).
3. Optionally point its `skydome_path` at a Skydome; without one it finds a node named `Skydome`, and
   with none it fogs the `Environment` itself for a heavy snow.
4. Set the weather: the **Weather** group (`precipitation_intensity`, `precipitation_snow` or
   `snow_from_temperature` with `air_temperature`, clouds, storm), the **Wind** group, the
   **Season** group (`latitude`, `set_date()`) and the **Ground** group (`weather_time_scale` - the
   game's time scale - and a scenario's starting `snow_depth`, `snow_drift` and `wetness`).

The `demo/` project shows all of it, with a panel of the inputs.

## The ground in your materials

The weather does not touch the scene's materials. A spatial shader that should take the snow and
the wet includes `weather_surface.gdshaderinc`:

```glsl
shader_type spatial;
#include "res://addons/gnd_weather/weather_surface.gdshaderinc"

void fragment() {
	vec3 albedo = texture(albedo_texture, UV).rgb;
	float roughness = 0.8;
	vec3 world_normal = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	vec3 world_position = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// the snow lying on what faces up (dusting, then patches, then a full cover), the wet darker
	// and glossier
	gnd_weather_surface(albedo, roughness, world_normal, world_position);
	ALBEDO = albedo;
	ROUGHNESS = roughness;
}
```

A dense mesh - a terrain - can heap the snow up as well:

```glsl
void vertex() {
	vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
	VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(0.0, gnd_weather_snow_depth(world_normal, world_position), 0.0);
}
```

and light its heaps, drifts and the wind's ripples on them with `gnd_weather_snow_normal()` in
`fragment()`. It moves vertices, so a box of eight corners would only part its top face from its
sides: keep it to dense meshes. `#define GND_SNOW_MAX_DEPTH` before the include caps how far a
surface is raised however deep the snow lies (1 m), so it does not bury what the game does not.

The snow lies `snowfall_depth_per_hour` (6 cm) deeper for every world hour of a heavy snowfall,
covering the ground from some 3 cm; above freezing it melts `snow_melt_rate` (0.6 mm) a degree an
hour, as a settled snow does by the degree-day measurements, three times as fast in rain. A frost's wind over `snow_drift_wind_speed` (4 m/s) blows it into
drifts some 8 m apart across its way - a long slope up from the windward side, a steep lee face,
scoured thin between them - within `snow_drift_hours` (1) for a wind 6 m/s stronger, faster by the
cube of its speed; a snow falling in still air covers them over.

The ground's state is in the shader globals `gnd_snow_depth` (m), `gnd_snow_cover`, `gnd_snow_drift`,
`gnd_wetness` (0 - 1), `gnd_snow_drift_angle` (the way the wind drifted it, x towards z, radians)
and `gnd_air_temperature` (°C), for shaders of your own, and in `WeatherServer.get_weather_state()`.
`WeatherServer.set_ground_state(world, {"snow_depth": ..., "snow_drift": ..., "wetness": ...})`
sets it, as the node's properties do.

## Puddles

`PuddleSurface3D`: a `mesh` (a plane) and a `mask_texture` whose alpha is the puddle's depth. It
ripples with the rain's share of the precipitation where it lies (a shelter over it keeps the
ripples off), shrinks to its deepest part as the ground dries, freezes to a still sheet below 0 °C
and goes under the snow.

## Shelters

`PrecipitationVolume` with `precipitation_delta` -1 keeps the rain and the snow out of a box -
a platform's shelter, a vehicle's cab, a tunnel's mouth - the way a roof does: what comes down
through its top stays out, a slanting rain or a blowing snow gets in from the open side. Up to four
nearest are exact in the shaders; others between -1 and 1 thin the precipitation out or add to it
locally (`precipitation_multiplier`, `lightning_multiplier`, `edge_feather`).

## The wind for the vegetation

`weather_wind.gdshaderinc` with `GND_WIND_GLOBALS` gives any shader the weather's wind where it
stands - the wind itself, its gusts sweeping through and the swirls of its turbulence - in m/s:

```glsl
shader_type spatial;
#define GND_WIND_GLOBALS
#include "res://addons/gnd_weather/weather_wind.gdshaderinc"

void vertex() {
	vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wind = gnd_wind_at(world_position);
	// lean with it, the more the higher the vertex
	float height = max(VERTEX.y, 0.0);
	VERTEX += inverse(mat3(MODEL_MATRIX)) * wind * 0.003 * height * height * gnd_wind_strength;
}
```

The wind is set in the **Wind** group: `global_wind_direction`, `global_wind_speed` (m/s, at the
ground), `global_wind_turbulence` (gustiness: the gusts and the swirls), `global_wind_gust_size`
(m), `precipitation_wind_strength` (what a full rain adds) and `global_wind_strength` (how hard the
vegetation sways - a factor, not a speed). The shader globals: `gnd_wind_direction`,
`gnd_wind_speed`, `gnd_wind_strength`, `gnd_wind_turbulence`, `gnd_wind_time`,
`gnd_wind_gust_strength`, `gnd_wind_gust_size`.

## Sound

`precipitation_strength_changed(strength, snow)` and `precipitation_local_strength_changed(strength,
snow)` (less under a shelter): the rain's share is `strength * (1.0 - snow)`, the snow is silent.
`thunder(strength)` with every lightning that thunders, `wind_changed(speed, direction)`.

## Season

`latitude` and `set_date(year, month, day)` give `season` (`WeatherServer.Season`: winter, spring,
summer, autumn, in the order of libreloaded's `SimulationServer.Season`) and `season_changed`: by the
sun's ecliptic longitude - spring from the March equinox, summer from the June solstice - half a
year round in the southern hemisphere, summer all the year between the tropics.
`WeatherServer.get_season(latitude, year, month, day)` without a node.

## Migrating from the rain-only versions

| Was | Is |
|---|---|
| `RainVolume` | `PrecipitationVolume` |
| `rain_strength_changed(strength)` | `precipitation_strength_changed(strength, snow)` |
| `rain_local_strength_changed(strength)` | `precipitation_local_strength_changed(strength, snow)` |
| `rain_mesh_density`, `rain_probe_max_count`, `rain_probe_distance` (and their `gnd_weather/*` project settings) | `precipitation_mesh_density`, `precipitation_probe_*` |
| `WeatherServer.*rain*` (volumes, probes, participation, render field) | `WeatherServer.*precipitation*` |
| `WeatherServer.set_rain_volume_active_distance()` | `set_precipitation_volume_active_distance()` |
| `WeatherServer.configure_weather_state(world, 11 values)` | `configure_weather_state(world, settings: Dictionary)` |
| `WeatherServer.get_precipitation_wind_strength(fallback)` | `get_precipitation_wind_strength(world, fallback)` |

The rain's own look keeps its `rain_*` names (`near_rain_color`, `rain_specular`, ...), and so do
the puddles' ripples.

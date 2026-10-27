@tool
class_name WeatherNode
extends Node3D

signal thunder(strength: float)
## The precipitation everywhere (0 - 1) and how much of it is snow (0 rain - 1 snow): the rain's own
## is strength * (1 - snow)
signal precipitation_strength_changed(strength: float, snow: float)
## The same where the camera is, less under a shelter (PrecipitationVolume)
signal precipitation_local_strength_changed(strength: float, snow: float)
signal wind_changed(speed: float, direction: Vector2)
## The date or the latitude reached another season
signal season_changed(season: WeatherServer.Season)

const RAIN_STREAK_SHADER := preload("./precipitation_rain.gdshader")
const SNOW_SHADER := preload("./precipitation_snow.gdshader")
## How fast a rain's drops fall, in metres a second (2 - 3 mm drops, a heavy rain's)
const RAIN_DROP_FALL_SPEED := 7.5
const NEAR_FIELD_NAME := "RainNear"
const MID_FIELD_NAME := "RainMid"
const SNOW_NEAR_FIELD_NAME := "SnowNear"
const SNOW_MID_FIELD_NAME := "SnowMid"
const SNOW_FAR_FIELD_NAME := "SnowFar"
## The far snow's grid: cells this many metres across, this many to a side
const SNOW_FAR_CELL := 6.0
const SNOW_FAR_CELLS := 10
## How far below the camera the near and mid snow reach
const SNOW_BELOW_EYE := 2.5
## How much further out than the rain's mid layer the snow's reaches
const SNOW_MID_REACH := 3.0
const PRECIPITATION_FIELD_COUNT_REDUCTION_SPACING_SCALE := 2.0
const PRECIPITATION_FIELD_WIDTH_SCALE := 1.5
const LIGHTNING_ROLL_INTERVAL_SEC := 0.1
# Must match MAX_EXCLUSIONS in the precipitation shaders.
const MAX_PRECIPITATION_EXCLUSION_VOLUMES := 4

## Takes the WeatherSettings project settings (gnd_weather/*) over this node's own values on ready.
@export var apply_project_settings: bool = false

@export_group("Nodes")
@export_node_path("Node") var skydome_path: NodePath
@export_node_path("WorldEnvironment") var world_environment_path: NodePath:
    set(value):
        world_environment_path = value
        if is_inside_tree():
            _refresh_environment_cache()

@export_group("Weather")
@export_range(0.0, 1.0, 0.001) var precipitation_intensity: float = 0.0:
    set(value):
        precipitation_intensity = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
## How much of the precipitation is snow: 0 rain, 1 snow, between them sleet. Unless
## snow_from_temperature works it out of air_temperature instead.
@export_range(0.0, 1.0, 0.001) var precipitation_snow: float = 0.0:
    set(value):
        precipitation_snow = clampf(value, 0.0, 1.0)
        _weather_input_changed()
enum TemperatureUnit { CELSIUS, FAHRENHEIT }
## The unit air_temperature, snow_temperature_max and rain_temperature_min are in; changing it
## converts them, so the temperature stays what it was. The weather works in degrees Celsius.
@export var temperature_unit: TemperatureUnit = TemperatureUnit.CELSIUS:
    set(value):
        if value == temperature_unit:
            return
        var air := get_air_temperature_celsius()
        var snow_max := _to_celsius(snow_temperature_max)
        var rain_min := _to_celsius(rain_temperature_min)
        temperature_unit = value
        air_temperature = _from_celsius(air)
        snow_temperature_max = _from_celsius(snow_max)
        rain_temperature_min = _from_celsius(rain_min)
        notify_property_list_changed()
## Snow below snow_temperature_max, rain above rain_temperature_min, sleet between them - as wet
## snow does, falling half and half at some +1.5 °C
@export var snow_from_temperature: bool = false:
    set(value):
        snow_from_temperature = value
        _weather_input_changed()
## The air's temperature, in temperature_unit
@export_range(-60.0, 60.0, 0.1, "suffix:°C") var air_temperature: float = 10.0:
    set(value):
        air_temperature = value
        _weather_input_changed()
@export_range(-10.0, 10.0, 0.1, "suffix:°C") var snow_temperature_max: float = -0.5:
    set(value):
        snow_temperature_max = value
        _weather_input_changed()
@export_range(-10.0, 10.0, 0.1, "suffix:°C") var rain_temperature_min: float = 3.5:
    set(value):
        rain_temperature_min = value
        _weather_input_changed()
## World seconds the falling snow's share takes to follow a change (most of the way), so a jump of
## the temperature does not switch the snow to rain in a frame; 0 at once
@export_range(0.0, 600.0, 0.1, "suffix:s") var snow_change_seconds: float = 3.0:
    set(value):
        snow_change_seconds = maxf(value, 0.0)
        _weather_input_changed()
@export_range(0.0, 1.0, 0.001) var cloud_density: float = 0.0:
    set(value):
        cloud_density = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
@export_range(0.0, 1.0, 0.001) var cloud_overcast_intensity: float = 0.0:
    set(value):
        cloud_overcast_intensity = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
## Storm clouds in the sky (Skydome's clouds_storminess) - towering cumulonimbus with dark bases -
## on their own, to build them up ahead of the rain and the storm. The storm (storm_intensity)
## heightens them: see cloud_storminess_storm_boost and cloud_storminess_storm_base.
@export_range(0.0, 1.0, 0.001) var cloud_storminess: float = 0.0:
    set(value):
        cloud_storminess = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _apply_weather_state(true)
            _refresh_editor_preview()
## How much a full storm adds to cloud_storminess, as a share of it: 1 doubles it
@export_range(0.0, 4.0, 0.01) var cloud_storminess_storm_boost: float = 1.0:
    set(value):
        cloud_storminess_storm_boost = maxf(value, 0.0)
        if is_inside_tree():
            _apply_weather_state(true)
## The storm clouds a full storm brings with cloud_storminess at 0
@export_range(0.0, 1.0, 0.001) var cloud_storminess_storm_base: float = 0.2:
    set(value):
        cloud_storminess_storm_base = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _apply_weather_state(true)
@export_range(0.0, 1.0, 0.001) var storm_intensity: float = 0.0:
    set(value):
        storm_intensity = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
@export_range(0.0, 1.0, 0.001) var storm_fog_intensity: float = 0.0:
    set(value):
        storm_fog_intensity = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()

@export_group("Wind")
## Where the wind blows towards, on the ground plane (x, z); shared by everything the weather drives
## (WeatherServer, the wind shader globals, the rain, the snow, the sky's clouds)
@export var global_wind_direction: Vector2 = Vector2(0.8, 0.3):
    set(value):
        global_wind_direction = value
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
## The wind's speed at the ground, in metres a second, before its gusts and the rain's own
@export_range(0.0, 40.0, 0.01, "or_greater", "suffix:m/s") var global_wind_speed: float = 1.0:
    set(value):
        global_wind_speed = maxf(value, 0.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
## How gusty it is: 0 a steady wind, 1 gusts and lulls of up to about a quarter of its speed, and
## gusts sweeping across the scene and eddies whirling the rain and the snow about, the more the
## stronger the wind
@export_range(0.0, 4.0, 0.01, "or_greater") var global_wind_turbulence: float = 1.0:
    set(value):
        global_wind_turbulence = maxf(value, 0.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
## How long the waves of the gusts sweeping across the scene are, in metres
@export_range(2.0, 200.0, 0.1, "suffix:m") var global_wind_gust_size: float = 40.0:
    set(value):
        global_wind_gust_size = maxf(value, 2.0)
        if is_inside_tree():
            _push_weather_server_settings()
## Metres a second a full rain adds to the wind (snow adds none)
@export_range(0.0, 30.0, 0.01, "suffix:m/s") var precipitation_wind_strength: float = 2.0:
    set(value):
        precipitation_wind_strength = maxf(value, 0.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _refresh_editor_preview()
## How hard the vegetation sways in the wind (the gnd_wind_strength shader global): a factor for the
## grass' and the trees' shaders, not a speed
@export_range(0.0, 10.0, 0.01, "or_greater") var global_wind_strength: float = 4.0:
    set(value):
        global_wind_strength = maxf(value, 0.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
## How much of the wind's speed the drops are carried at: falling some 7.5 m/s, they slant as far as
## the wind blows them - 45 degrees in a 7.5 m/s wind, 65 in an 18 m/s gale
@export_range(0.0, 1.0, 0.01) var wind_influence: float = 1.0

@export_group("Precipitation")
## How far above the camera the layers of precipitation are centred
@export var follow_height: float = 7.5
## Half the size of the box about the camera the near layers fill
@export var near_emission_extents: Vector3 = Vector3(4.6, 3.0, 4.6)
## Half the size of the box about the camera the mid layers fill
@export var mid_emission_extents: Vector3 = Vector3(4.2, 2.8, 4.2)
## How many cells of the field the layers have, relative to the default
@export_range(0.1, 8.0, 0.01) var precipitation_mesh_density: float = 1.0:
    set(value):
        precipitation_mesh_density = maxf(value, 0.1)
        _invalidate_precipitation_field_state_cache()
        _refresh_editor_preview()
## How fast the near layers fall, relative to the kind's speed
@export_range(0.1, 4.0, 0.01) var near_layer_speed_multiplier: float = 1.0
## How fast the mid layers fall, relative to the kind's speed
@export_range(0.1, 4.0, 0.01) var mid_layer_speed_multiplier: float = 0.78
## The mid layers, further from the camera
@export var mid_layer_enabled: bool = true
@export_range(0.0, 1.0, 0.01) var sheltered_volumetric_emission_scale: float = 0.0:
    set(value):
        sheltered_volumetric_emission_scale = clampf(value, 0.0, 1.0)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
@export_range(0.1, 4.0, 0.05) var near_field_spacing: float = 0.8
@export_range(0.1, 4.0, 0.05) var mid_field_spacing: float = 1.35
@export_range(0.0, 1.0, 0.01) var near_field_jitter: float = 0.38
@export_range(0.0, 1.0, 0.01) var mid_field_jitter: float = 0.48
@export_range(1, 256, 1) var precipitation_probe_max_count: int = 24:
    set(value):
        precipitation_probe_max_count = maxi(value, 1)
        if is_inside_tree():
            _push_precipitation_probe_config()
            _refresh_editor_preview()
@export_range(0.1, 100.0, 0.1) var precipitation_probe_distance: float = 8.0:
    set(value):
        precipitation_probe_distance = maxf(value, 0.1)
        if is_inside_tree():
            _push_precipitation_probe_config()
            _refresh_editor_preview()
@export_group("Rain")
## How fast the rain falls
@export_range(1.0, 80.0, 0.1) var base_fall_speed: float = 26.0
@export var near_rain_color: Color = Color(0.72, 0.74, 0.76, 0.08):
    set(value):
        near_rain_color = value
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export var mid_rain_color: Color = Color(0.66, 0.68, 0.72, 0.055):
    set(value):
        mid_rain_color = value
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.0, 1.0, 0.01) var near_rain_blur: float = 0.74:
    set(value):
        near_rain_blur = clampf(value, 0.0, 1.0)
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.0, 1.0, 0.01) var near_rain_glow: float = 0.28:
    set(value):
        near_rain_glow = clampf(value, 0.0, 1.0)
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.0, 1.0, 0.01) var mid_rain_blur: float = 0.22:
    set(value):
        mid_rain_blur = clampf(value, 0.0, 1.0)
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.0, 1.0, 0.01) var mid_rain_glow: float = 0.1:
    set(value):
        mid_rain_glow = clampf(value, 0.0, 1.0)
        _sync_precipitation_materials()
        _refresh_editor_preview()
## How bright the rain's streaks are
@export_range(0.0, 1.0, 0.01) var visual_intensity = 0.50:
    set(value):
        visual_intensity = clampf(value, 0.0, 1.0)
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.0, 1.0, 0.01) var rain_specular = 0.50:
    set(value):
        rain_specular = clampf(value, 0.0, 1.0)
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.0, 1.0, 0.01) var rain_roughness = 0.18:
    set(value):
        rain_roughness = clampf(value, 0.0, 1.0)
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.1, 50.0, 0.1) var rain_specular_fade_start = 2.0:
    set(value):
        rain_specular_fade_start = value
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_range(0.1, 100.0, 0.1) var rain_specular_fade_end = 8.0:
    set(value):
        rain_specular_fade_end = value
        _sync_precipitation_materials()
        _refresh_editor_preview()
@export_group("Snow")
@export var near_snow_color: Color = Color(1.0, 1.0, 1.0, 0.85):
    set(value):
        near_snow_color = value
        _refresh_editor_preview()
@export var mid_snow_color: Color = Color(0.94, 0.96, 1.0, 0.6):
    set(value):
        mid_snow_color = value
        _refresh_editor_preview()
## A flake's size, in metres (the mid layer's are smaller)
@export_range(0.002, 0.08, 0.001, "suffix:m") var snow_flake_size: float = 0.022
@export_range(0.1, 5.0, 0.01, "suffix:m/s") var snow_fall_speed: float = 0.9
## How far the flakes sway to the sides
@export_range(0.0, 1.5, 0.01, "suffix:m") var snow_sway: float = 0.1
## How much of the wind's speed the snow drifts at (near the ground, out of the full wind aloft)
@export_range(0.0, 2.0, 0.01) var snow_wind_drift: float = 0.5
## Flakes to a cell of the field, relative to the default
@export_range(0.1, 4.0, 0.01) var snow_density: float = 1.0
## How much a falling snow fogs the view (the Skydome's fog, or the Environment's without one): 0
## not at all, 1 a heavy snowfall all but hides the world
@export_range(0.0, 1.0, 0.01) var fog_snow_affect: float = 0.5
## How much a downpour greys the distance out, as fog_snow_affect; a light rain hardly does
@export_range(0.0, 1.0, 0.01) var fog_rain_affect: float = 0.5
## Seconds the haze of a snowfall takes to gather most of the way, or to lift
@export_range(0.0, 300.0, 0.1, "suffix:s") var fog_snow_seconds: float = 30.0
## The far snow, a box of 60 m about the camera, which makes a heavy snow thicken into the distance
@export var snow_far_layer_enabled: bool = true

@export_group("Season")
## Where the weather is, in degrees (south negative), and the date: they make the season
@export_range(-90.0, 90.0, 0.01, "suffix:°") var latitude: float = 50.0:
    set(value):
        latitude = clampf(value, -90.0, 90.0)
        _update_season()
@export_range(1, 9999) var date_year: int = 2026:
    set(value):
        date_year = value
        _update_season()
@export_range(1, 12) var date_month: int = 6:
    set(value):
        date_month = clampi(value, 1, 12)
        _update_season()
@export_range(1, 31) var date_day: int = 21:
    set(value):
        date_day = clampi(value, 1, 31)
        _update_season()
## The season of the date at the latitude (WeatherServer.get_season()), read only
@export var season: WeatherServer.Season:
    get:
        return _season
    set(value):
        pass

@export_group("Ground")
## World seconds a second of the weather on the ground takes (the game's time scale): how fast the
## snow settles and melts and the ground wets and dries
@export_range(0.0, 1000.0, 0.01, "or_greater") var weather_time_scale: float = 1.0:
    set(value):
        weather_time_scale = maxf(value, 0.0)
        _weather_input_changed()
## How deep the snow lies, on the average: set it to start a scenario under snow; the weather
## changes it
@export_range(0.0, 3.0, 0.001, "or_greater", "suffix:m") var snow_depth: float = 0.0:
    set(value):
        snow_depth = maxf(value, 0.0)
        if not _syncing_ground:
            _push_ground_state({"snow_depth": snow_depth})
## How much of the ground the snow covers (0 - 1): full from some 3 cm of it
## (WeatherServer.SNOW_COVER_DEPTH); setting it sets the depth that covers that much
@export_range(0.0, 1.0, 0.001) var snow_cover: float = 0.0:
    set(value):
        snow_cover = clampf(value, 0.0, 1.0)
        if not _syncing_ground:
            _push_ground_state({"snow_cover": snow_cover})
## How far the wind has blown the snow into drifts (0 - 1), across the way it blew; setting it
## drifts it across the wind blowing now
@export_range(0.0, 1.0, 0.001) var snow_drift: float = 0.0:
    set(value):
        snow_drift = clampf(value, 0.0, 1.0)
        if not _syncing_ground:
            _push_ground_state({"snow_drift": snow_drift})
## How wet the ground is (0 - 1); the weather changes it
@export_range(0.0, 1.0, 0.001) var wetness: float = 0.0:
    set(value):
        wetness = clampf(value, 0.0, 1.0)
        if not _syncing_ground:
            _push_ground_state({"wetness": wetness})
## How deep a heavy snowfall lies in a world hour (a heavy one is some 3 - 8 cm)
@export_range(0.0, 0.5, 0.001, "suffix:m/h") var snowfall_depth_per_hour: float = 0.06:
    set(value):
        snowfall_depth_per_hour = maxf(value, 0.0)
        _weather_input_changed()
## The snow's water a degree above freezing melts in a world hour, in still air (a wind of 4 m/s
## doubles it): a settled snow's measured 3 - 6 mm of water a degree a day; a rain falling on it
## melts more with its own warmth
@export_range(0.0, 2.0, 0.001, "suffix:mm/h") var snow_melt_rate: float = 0.17:
    set(value):
        snow_melt_rate = maxf(value, 0.0)
        _weather_input_changed()
## The wind that starts blowing the dry snow about (some 4 - 5 m/s near the ground for a fresh one)
@export_range(0.0, 20.0, 0.1, "suffix:m/s") var snow_drift_wind_speed: float = 4.0:
    set(value):
        snow_drift_wind_speed = maxf(value, 0.0)
        _weather_input_changed()
## World hours a wind some 6 m/s past snow_drift_wind_speed takes to drift the snow most of the
## way; a stronger one is quicker by the cube of its speed
@export_range(0.05, 48.0, 0.05, "suffix:h") var snow_drift_hours: float = 1.0:
    set(value):
        snow_drift_hours = maxf(value, 0.05)
        _weather_input_changed()
## The water standing in the hollows, in millimetres over the ground: the puddles, full from some
## 5 mm (WeatherServer.PUDDLES_FULL_MM); the weather changes it
@export_range(0.0, 15.0, 0.01, "suffix:mm") var standing_water: float = 0.0:
    set(value):
        standing_water = clampf(value, 0.0, WeatherServer.STANDING_WATER_MAX_MM)
        if not _syncing_ground:
            _push_ground_state({"standing_water": standing_water})
## The rain a full precipitation_intensity brings, in millimetres an hour: a downpour's 50 (heavy
## rain is 8 and more, violent 50); it goes as the square of the intensity, so 0.5 is some 12 and a
## light 0.2 is 2, which the ground soaks up without a puddle
@export_range(0.0, 200.0, 0.1, "suffix:mm/h") var rain_mm_per_hour: float = 50.0:
    set(value):
        rain_mm_per_hour = maxf(value, 0.0)
        _weather_input_changed()
## The water that dries off the surfaces and the puddles in a world hour at some 10 degrees,
## faster the warmer
@export_range(0.0, 5.0, 0.01, "suffix:mm/h") var drying_mm_per_hour: float = 0.3:
    set(value):
        drying_mm_per_hour = maxf(value, 0.0)
        _weather_input_changed()
## The standing water the ground soaks up in a world hour (a tenth of it frozen)
@export_range(0.0, 50.0, 0.1, "suffix:mm/h") var drainage_mm_per_hour: float = 2.0:
    set(value):
        drainage_mm_per_hour = maxf(value, 0.0)
        _weather_input_changed()

@export_group("Storm")
@export var lightning_enabled: bool = true:
    set(value):
        lightning_enabled = value
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
@export_range(0.1, 30.0, 0.1) var lightning_min_interval: float = 3.2:
    set(value):
        lightning_min_interval = maxf(value, 0.1)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
@export_range(0.1, 30.0, 0.1) var lightning_max_interval: float = 9.5:
    set(value):
        lightning_max_interval = maxf(value, 0.1)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
@export_range(0.1, 20.0, 0.01) var lightning_flash_decay: float = 4.8:
    set(value):
        lightning_flash_decay = maxf(value, 0.1)
        if is_inside_tree():
            _push_weather_server_settings()
            _apply_weather_state(true)
            _refresh_editor_preview()
@export_range(0.1, 20.0, 0.1) var thunder_lock_min_duration: float = 2.4:
    set(value):
        thunder_lock_min_duration = maxf(value, 0.1)
        if thunder_lock_max_duration < thunder_lock_min_duration:
            thunder_lock_max_duration = thunder_lock_min_duration
@export_range(0.1, 20.0, 0.1) var thunder_lock_max_duration: float = 4.8:
    set(value):
        thunder_lock_max_duration = maxf(value, thunder_lock_min_duration)
@export_range(0.1, 8.0, 0.01) var storm_intensity_exponent: float = 2.2:
    set(value):
        storm_intensity_exponent = maxf(value, 0.1)
        if is_inside_tree():
            _apply_weather_state(true)
            _refresh_editor_preview()
@export var storm_intensity_curve: Curve:
    set(value):
        storm_intensity_curve = value
        if is_inside_tree():
            _apply_weather_state(true)
            _refresh_editor_preview()

var _rain_near: PrecipitationMesh
var _rain_mid: PrecipitationMesh
var _snow_near: PrecipitationMesh
var _snow_mid: PrecipitationMesh
var _snow_far: PrecipitationMesh
# the Environment's own fog, which the snow thickens when there is no Skydome to do it
var _environment_fog_saved: bool = false
# the haze as it is, gathering towards the snowfall's or lifting
var _snow_haze: float = 0.0
# the ground under the shelters as it has got wet and snowed in, and the way the rain and the snow
# come down (against their fall), refreshed every SHELTER_MAP_INTERVAL seconds
var _shelter_map := GroundShelterMap.new()
var _shelter_map_seconds := INF
var _rain_back := Vector3.UP
var _snow_back := Vector3.UP
const SHELTER_MAP_INTERVAL := 0.1
var _environment_fog_enabled: bool = false
var _environment_fog_density: float = 0.0
## How far the wind has carried the snow, summed up
var _snow_drift: Vector3 = Vector3.ZERO
var _current_snow_fraction: float = 0.0
var _syncing_ground: bool = false
var _season: WeatherServer.Season = WeatherServer.Season.SUMMER
var _setting_date: bool = false
var _last_emitted_snow: float = -1.0
var _last_emitted_local_snow: float = -1.0
var _near_precipitation_debug_material: StandardMaterial3D
var _mid_precipitation_debug_material: StandardMaterial3D
var _precipitation_mesh_debug_preview_enabled: bool = false
var _environment: Environment
var _current_global_precipitation: float = 0.0
var _current_cloud_density: float = 0.0
var _current_cloud_overcast_intensity_input: float = 0.0
var _current_storm_intensity_input: float = 0.0
var _current_storm_fog_intensity_input: float = 0.0
var _current_local_precipitation: float = 0.0
var _current_storm_factor: float = 0.0
var _current_lightning_flash: float = 0.0
var _current_shelter_factor: float = 0.0
var _current_local_emission_scale: float = 1.0
var _lightning_activity: float = 0.0
var _lightning_roll_timer: float = 0.0
var _thunder_locked: bool = false
var _thunder_unlock_timer: SceneTreeTimer
var _lightning_rng := RandomNumberGenerator.new()

var _last_emitted_precipitation_strength: float = -1.0
var _last_emitted_local_precipitation_strength: float = -1.0
var _last_emitted_wind_speed: float = -1.0
var _last_emitted_wind_direction: Vector2 = Vector2(INF, INF)
var _editor_preview_camera_id: int = 0
var _editor_preview_camera_transform: Transform3D = Transform3D.IDENTITY
var _editor_preview_camera_transform_valid: bool = false
var _precipitation_mesh_debug_near_tint: Color = Color.BLACK
var _precipitation_mesh_debug_mid_tint: Color = Color.BLACK


func _notification(what: int) -> void:
    if what == NOTIFICATION_ENTER_WORLD:
        _refresh_environment_cache()
        if Engine.is_editor_hint():
            call_deferred("_refresh_editor_preview")
    elif what == NOTIFICATION_POST_ENTER_TREE:
        if Engine.is_editor_hint():
            call_deferred("_refresh_editor_preview")


func _ready() -> void:
    if apply_project_settings:
        for property in WeatherSettings.PROPERTIES:
            # keep what the property was initialised with where the setting does not exist,
            # which is every exported build (see WeatherSettings.get_value())
            set(property, WeatherSettings.get_value(property, get(property)))
    _refresh_environment_cache()
    _lightning_rng.randomize()
    _push_weather_server_settings()
    var ground := {"snow_depth": snow_depth, "snow_drift": snow_drift, "wetness": wetness, "standing_water": standing_water}
    # a scene saved with the cover alone
    if snow_depth < snow_cover * WeatherServer.SNOW_COVER_DEPTH:
        ground["snow_cover"] = snow_cover
    _push_ground_state(ground)
    _push_precipitation_probe_config()
    _ensure_precipitation_field_nodes()
    _apply_weather_state(true)
    set_process(true)


func _exit_tree() -> void:
    _invalidate_precipitation_field_state_cache()
    # the Environment gets the fog it had before the snow
    var environment := _get_environment()
    if _environment_fog_saved and environment != null:
        environment.fog_enabled = _environment_fog_enabled
        environment.fog_density = _environment_fog_density
        _environment_fog_saved = false
    _clear_thunder_lock()
    WeatherServer.clear_weather_observer_sample(get_world_3d())
    WeatherServer.clear_weather_state(get_world_3d())
    WeatherServer.clear_visible_precipitation_participation_cache(get_world_3d(), get_instance_id())
    WeatherServer.clear_visible_precipitation_probe_field_config(get_world_3d(), get_instance_id())
    WeatherServer.clear_precipitation_render_field_cache(get_world_3d(), get_instance_id())
    var skydome := _get_skydome()
    if skydome:
        skydome.clouds_coverage = 0.0
        #skydome.cloud_overcast_intensity = -1.0
        #skydome.cloud_shadow_intensity = 0.0
        skydome.fog_density = 0.0
        #skydome.local_emission_scale = 1.0
        skydome.lightning_flash = 0.0
        if "clouds_storminess" in skydome:
            skydome.clouds_storminess = 0.0


func _process(delta: float) -> void:
    _advance_snow_drift(delta)
    _advance_snow_haze(delta)
    _update_follow_position()
    _update_weather_observer()
    WeatherServer.update_weather_state(get_world_3d(), delta)
    _sync_weather_state()
    _emit_current_wind_changed()
    _update_lightning(delta)
    _update_precipitation_rendering()
    _push_ground_shelters(delta)
    _push_weather_state()


func set_precipitation_intensity(value: float) -> void:
    precipitation_intensity = value


func set_precipitation_snow(value: float) -> void:
    precipitation_snow = value


func set_date(year: int, month: int, day: int) -> void:
    _setting_date = true
    date_year = year
    date_month = month
    date_day = day
    _setting_date = false
    _update_season()


func get_season() -> WeatherServer.Season:
    return season


func _update_season() -> void:
    if _setting_date:
        return
    var next := WeatherServer.get_season(latitude, date_year, date_month, date_day)
    if next == _season:
        return
    _season = next
    season_changed.emit(_season)


## In temperature_unit
func set_air_temperature(value: float) -> void:
    air_temperature = value


## In degrees Celsius, whatever temperature_unit is
func set_air_temperature_celsius(value: float) -> void:
    air_temperature = _from_celsius(value)


## How much of what falls now is snow (0 - 1): get_snow_fraction(), come round to over
## snow_change_seconds
func get_falling_snow_fraction() -> float:
    return _current_snow_fraction


## How much of the precipitation is snow (0 - 1): precipitation_snow, or out of air_temperature
func get_snow_fraction() -> float:
    if not snow_from_temperature:
        return precipitation_snow
    var snow_max := _to_celsius(snow_temperature_max)
    var rain_min := maxf(_to_celsius(rain_temperature_min), snow_max + 0.01)
    return 1.0 - _smooth_factor(get_air_temperature_celsius(), snow_max, rain_min)


func get_air_temperature_celsius() -> float:
    return _to_celsius(air_temperature)


## A temperature in temperature_unit, in degrees Celsius
func _to_celsius(value: float) -> float:
    return (value - 32.0) * 5.0 / 9.0 if temperature_unit == TemperatureUnit.FAHRENHEIT else value


func _from_celsius(value: float) -> float:
    return value * 9.0 / 5.0 + 32.0 if temperature_unit == TemperatureUnit.FAHRENHEIT else value


func _validate_property(property: Dictionary) -> void:
    if property["name"] == "season":
        property["usage"] |= PROPERTY_USAGE_READ_ONLY
        # worked out, not stored
        property["usage"] &= ~PROPERTY_USAGE_STORAGE
        return
    # the temperatures' ranges and suffix follow temperature_unit
    var ranges := {&"air_temperature": Vector2(-60.0, 60.0), &"snow_temperature_max": Vector2(-10.0, 10.0),
        &"rain_temperature_min": Vector2(-10.0, 10.0)}
    var name := StringName(property["name"])
    if not ranges.has(name):
        return
    var limits: Vector2 = ranges[name]
    if temperature_unit == TemperatureUnit.FAHRENHEIT:
        property["hint_string"] = "%.1f,%.1f,0.1,suffix:°F" % [limits.x * 1.8 + 32.0, limits.y * 1.8 + 32.0]
    else:
        property["hint_string"] = "%.1f,%.1f,0.1,suffix:°C" % [limits.x, limits.y]


func _push_ground_state(ground: Dictionary) -> void:
    if is_inside_tree():
        WeatherServer.set_ground_state(get_world_3d(), ground)


func _weather_input_changed() -> void:
    if is_inside_tree():
        _push_weather_server_settings()
        _apply_weather_state(true)
        _refresh_editor_preview()


func set_cloud_density(value: float) -> void:
    cloud_density = value


func set_cloud_overcast_intensity(value: float) -> void:
    cloud_overcast_intensity = value


func set_cloud_storminess(value: float) -> void:
    cloud_storminess = value


## The storm clouds in the sky: cloud_storminess heightened by the storm, a little even from none
func get_sky_storminess(storm_factor: float = -1.0) -> float:
    var storm := _current_storm_factor if storm_factor < 0.0 else clampf(storm_factor, 0.0, 1.0)
    return clampf(
        cloud_storminess * (1.0 + storm * cloud_storminess_storm_boost) + storm * cloud_storminess_storm_base,
        0.0, 1.0)


func set_storm_intensity(value: float) -> void:
    storm_intensity = value


func set_storm_fog_intensity(value: float) -> void:
    storm_fog_intensity = value


func apply_wind_controls(strength_ratio: float, direction: Vector2) -> void:
    global_wind_direction = direction.normalized()
    global_wind_speed = lerpf(0.15, 3.0, strength_ratio)
    global_wind_strength = lerpf(0.4, 5.0, strength_ratio)
    apply_now()


func apply_now() -> void:
    _sync_weather_state(true)
    _emit_current_wind_changed()
    _apply_weather_state(true)


func _refresh_editor_preview() -> void:
    if not Engine.is_editor_hint() or not is_inside_tree():
        return
    _invalidate_precipitation_field_state_cache()
    _push_weather_server_settings()
    _push_precipitation_probe_config()
    _apply_weather_state(true)


func get_effective_precipitation_intensity() -> float:
    return _current_local_precipitation


func get_precipitation_strength_at_position(world_position: Vector3) -> float:
    return WeatherServer.get_precipitation_participation_strength(
        get_world_3d(),
        world_position,
        _get_global_precipitation_setting()
    )


func get_storm_factor(precipitation_override: float = -1.0) -> float:
    if precipitation_override < 0.0:
        return _current_storm_factor
    return _evaluate_storm_intensity_response(_current_storm_intensity_input)


func _apply_weather_state(force: bool = false) -> void:
    _ensure_precipitation_field_nodes()
    _update_follow_position()
    _update_weather_observer()
    _sync_weather_state(force)
    _update_lightning(0.0, force)
    _update_precipitation_rendering()
    _push_weather_state(force)


func _get_skydome() -> Node:
    if not skydome_path.is_empty():
        return get_node_or_null(skydome_path)

    var root := get_tree().current_scene
    if root != null:
        return root.find_child("Skydome", true, false)
    return null


func _get_world_environment() -> WorldEnvironment:
    if not world_environment_path.is_empty():
        return get_node_or_null(world_environment_path) as WorldEnvironment

    return null


func _get_environment() -> Environment:
    return _environment


func _refresh_environment_cache() -> void:
    var env_node := _get_world_environment()
    if env_node != null:
        _environment = env_node.environment
        return

    var world_3d := get_world_3d()
    _environment = world_3d.environment if world_3d != null else null


func _push_precipitation_probe_config() -> void:
    WeatherServer.configure_visible_precipitation_probe_field(
        get_world_3d(),
        get_instance_id(),
        precipitation_probe_max_count,
        precipitation_probe_distance
    )
    WeatherServer.set_precipitation_volume_active_distance(
        get_world_3d(),
        maxf(precipitation_probe_distance, maxf(near_emission_extents.length(), mid_emission_extents.length()))
    )
    _invalidate_precipitation_field_state_cache()


func _push_weather_server_settings() -> void:
    WeatherServer.configure_global_wind(
        global_wind_direction,
        global_wind_speed,
        global_wind_strength,
        global_wind_turbulence,
        global_wind_gust_size
    )
    WeatherServer.configure_weather_state(get_world_3d(), {
        "precipitation_intensity": precipitation_intensity,
        "snow_fraction": get_snow_fraction(),
        "snow_change_seconds": snow_change_seconds,
        "air_temperature": get_air_temperature_celsius(),
        "time_scale": weather_time_scale,
        "snowfall_depth_per_hour": snowfall_depth_per_hour,
        "snow_melt_rate": snow_melt_rate,
        "snow_drift_wind_speed": snow_drift_wind_speed,
        "snow_drift_hours": snow_drift_hours,
        "rain_mm_per_hour": rain_mm_per_hour,
        "drying_mm_per_hour": drying_mm_per_hour,
        "drainage_mm_per_hour": drainage_mm_per_hour,
        "cloud_density": cloud_density,
        "cloud_overcast_intensity": cloud_overcast_intensity,
        "storm_intensity": storm_intensity,
        "storm_fog_intensity": storm_fog_intensity,
        "precipitation_wind_strength": precipitation_wind_strength,
        "sheltered_volumetric_emission_scale": sheltered_volumetric_emission_scale,
        "lightning_enabled": lightning_enabled,
        "lightning_min_interval": lightning_min_interval,
        "lightning_max_interval": lightning_max_interval,
        "lightning_flash_decay": lightning_flash_decay,
    })


func _update_weather_observer() -> void:
    var follow_target := _get_follow_target()
    if follow_target == null:
        WeatherServer.clear_weather_observer_sample(get_world_3d())
        return

    WeatherServer.set_weather_observer_sample(get_world_3d(), follow_target.global_position)


func _sync_weather_state(force: bool = false) -> void:
    var state := _get_server_weather_state(force)
    if state.is_empty():
        return
    _apply_weather_state_snapshot(state)


func _apply_weather_state_snapshot(state: Dictionary) -> void:
    _current_global_precipitation = clampf(float(state.get("global_precipitation", precipitation_intensity)), 0.0, 1.0)
    _current_cloud_density = clampf(float(state.get("cloud_density", cloud_density)), 0.0, 1.0)
    _current_cloud_overcast_intensity_input = clampf(float(state.get("cloud_overcast_intensity_input", cloud_overcast_intensity)), 0.0, 1.0)
    _current_storm_intensity_input = clampf(float(state.get("storm_intensity_input", storm_intensity)), 0.0, 1.0)
    _current_storm_fog_intensity_input = clampf(float(state.get("storm_fog_intensity_input", storm_fog_intensity)), 0.0, 1.0)
    _current_local_precipitation = clampf(float(state.get("local_precipitation", _current_global_precipitation)), 0.0, 1.0)
    _current_snow_fraction = clampf(float(state.get("snow_fraction", get_snow_fraction())), 0.0, 1.0)
    # the inspector shows the ground as the weather changes it
    _syncing_ground = true
    snow_depth = float(state.get("snow_depth", snow_depth))
    snow_cover = float(state.get("snow_cover", snow_cover))
    snow_drift = float(state.get("snow_drift", snow_drift))
    wetness = float(state.get("wetness", wetness))
    standing_water = float(state.get("standing_water", standing_water))
    _syncing_ground = false
    _current_storm_factor = clampf(float(state.get("storm_factor", 0.0)), 0.0, 1.0)
    _current_shelter_factor = clampf(float(state.get("shelter_factor", 0.0)), 0.0, 1.0)
    _current_local_emission_scale = clampf(float(state.get("local_emission_scale", 1.0)), 0.0, 1.0)


func _get_server_weather_state(force_refresh: bool = false) -> Dictionary:
    var world_3d := get_world_3d()
    if world_3d == null:
        return {}

    if force_refresh:
        _push_weather_server_settings()
        WeatherServer.update_weather_state(world_3d, 0.0)

    return WeatherServer.get_weather_state(world_3d)


func _get_global_precipitation_setting() -> float:
    return clampf(precipitation_intensity, 0.0, 1.0)


func _evaluate_storm_intensity_response(intensity: float) -> float:
    var clamped_intensity := clampf(intensity, 0.0, 1.0)
    if storm_intensity_curve != null:
        return clampf(storm_intensity_curve.sample_baked(clamped_intensity), 0.0, 1.0)
    return clampf(pow(clamped_intensity, storm_intensity_exponent), 0.0, 1.0)


func _update_lightning(delta: float, force: bool = false) -> void:
    var lightning_multiplier := 1.0
    var follow_target := _get_follow_target()
    if follow_target != null:
        lightning_multiplier = WeatherServer.get_precipitation_lightning_multiplier(get_world_3d(), follow_target.global_position)

    var storm_response := _evaluate_storm_intensity_response(_current_storm_intensity_input)
    _lightning_activity = clampf(storm_response * lightning_multiplier, 0.0, 1.0)

    if delta > 0.0:
        _current_lightning_flash = move_toward(_current_lightning_flash, 0.0, delta * lightning_flash_decay)
    elif force and (not lightning_enabled or _lightning_activity <= 0.02):
        _current_lightning_flash = 0.0

    if not lightning_enabled or _lightning_activity <= 0.02:
        _lightning_roll_timer = 0.0
        if force:
            _current_lightning_flash = 0.0
        return

    if delta <= 0.0:
        return

    _lightning_roll_timer += delta
    var flash_interval := lerpf(lightning_max_interval, lightning_min_interval, _lightning_activity)
    flash_interval = clampf(flash_interval, 0.1, 60.0)
    var flash_chance := clampf(LIGHTNING_ROLL_INTERVAL_SEC / flash_interval, 0.0, 1.0)
    while _lightning_roll_timer >= LIGHTNING_ROLL_INTERVAL_SEC:
        _lightning_roll_timer -= LIGHTNING_ROLL_INTERVAL_SEC
        if _lightning_rng.randf() <= flash_chance:
            _trigger_lightning_pulse(_lightning_activity)


func _trigger_lightning_pulse(activity: float) -> void:
    var clamped_activity := clampf(activity, 0.0, 1.0)
    var strength_roll := _lightning_rng.randf()
    var min_strength := lerpf(0.03, 0.22, clamped_activity)
    var max_strength := lerpf(0.35, 1.0, clamped_activity)
    var flash_strength := lerpf(min_strength, max_strength, pow(strength_roll, 1.35))
    _current_lightning_flash = maxf(_current_lightning_flash, flash_strength)
    if not _thunder_locked:
        thunder.emit(clampf(flash_strength, 0.0, 1.0))
        _start_thunder_lock()


func _start_thunder_lock() -> void:
    _thunder_locked = true
    _disconnect_thunder_unlock_timer()
    var lock_duration := _lightning_rng.randf_range(thunder_lock_min_duration, thunder_lock_max_duration)
    _thunder_unlock_timer = get_tree().create_timer(lock_duration)
    _thunder_unlock_timer.timeout.connect(_on_thunder_unlock_timeout, CONNECT_ONE_SHOT)


func _disconnect_thunder_unlock_timer() -> void:
    if _thunder_unlock_timer == null:
        return
    if _thunder_unlock_timer.timeout.is_connected(_on_thunder_unlock_timeout):
        _thunder_unlock_timer.timeout.disconnect(_on_thunder_unlock_timeout)
    _thunder_unlock_timer = null


func _clear_thunder_lock() -> void:
    _thunder_locked = false
    _disconnect_thunder_unlock_timer()


func _on_thunder_unlock_timeout() -> void:
    _thunder_locked = false
    _thunder_unlock_timer = null


func _get_follow_target() -> Node3D:
    if Engine.is_editor_hint() and _editor_preview_camera_id != 0:
        var editor_camera := instance_from_id(_editor_preview_camera_id) as Camera3D
        if editor_camera != null:
            return editor_camera

    var viewport := get_viewport()
    if viewport != null:
        var camera := viewport.get_camera_3d()
        if camera != null:
            return camera
    return null


func _ensure_precipitation_field_nodes() -> void:
    _rain_near = _ensure_precipitation_mesh(NEAR_FIELD_NAME, PrecipitationMesh.Kind.RAIN, PrecipitationMesh.Layer.NEAR, RAIN_STREAK_SHADER)
    _rain_mid = _ensure_precipitation_mesh(MID_FIELD_NAME, PrecipitationMesh.Kind.RAIN, PrecipitationMesh.Layer.MID, RAIN_STREAK_SHADER)
    _snow_near = _ensure_precipitation_mesh(SNOW_NEAR_FIELD_NAME, PrecipitationMesh.Kind.SNOW, PrecipitationMesh.Layer.NEAR, SNOW_SHADER)
    _snow_mid = _ensure_precipitation_mesh(SNOW_MID_FIELD_NAME, PrecipitationMesh.Kind.SNOW, PrecipitationMesh.Layer.MID, SNOW_SHADER)
    _snow_far = _ensure_precipitation_mesh(SNOW_FAR_FIELD_NAME, PrecipitationMesh.Kind.SNOW, PrecipitationMesh.Layer.FAR, SNOW_SHADER)
    _sync_precipitation_materials()


func _ensure_precipitation_mesh(
    node_name: String, kind: PrecipitationMesh.Kind, layer: PrecipitationMesh.Layer, shader: Shader
) -> PrecipitationMesh:
    var existing_node := get_node_or_null(node_name)
    if existing_node != null and not (existing_node is PrecipitationMesh):
        remove_child(existing_node)
        existing_node.queue_free()

    var mesh := get_node_or_null(node_name) as PrecipitationMesh
    if mesh == null:
        mesh = PrecipitationMesh.new()
        mesh.name = node_name
        add_child(mesh)
    return mesh.setup(kind, layer, shader)


## Every precipitation layer there is
func _get_precipitation_meshes() -> Array[PrecipitationMesh]:
    var meshes: Array[PrecipitationMesh] = []
    for mesh in [_rain_near, _rain_mid, _snow_near, _snow_mid, _snow_far]:
        if mesh != null:
            meshes.append(mesh)
    return meshes


func _clear_precipitation_meshes() -> void:
    for mesh in _get_precipitation_meshes():
        mesh.clear()


func _sync_precipitation_materials() -> void:
    for mesh in [_rain_near, _rain_mid]:
        if mesh == null:
            continue
        mesh.set_shader_parameter(&"tint", mid_rain_color if mesh.is_mid() else near_rain_color)
        mesh.set_shader_parameter(&"intensity", visual_intensity)
        mesh.set_shader_parameter(&"roughness", rain_roughness)
        mesh.set_shader_parameter(&"specular", rain_specular)
        mesh.set_shader_parameter(&"specular_fade_start", rain_specular_fade_start)
        mesh.set_shader_parameter(&"specular_fade_end", rain_specular_fade_end)


func set_precipitation_mesh_debug_preview(enabled: bool, near_tint: Color, mid_tint: Color) -> void:
    _ensure_precipitation_field_nodes()
    var changed := (
        _precipitation_mesh_debug_preview_enabled != enabled
        or not _precipitation_mesh_debug_near_tint.is_equal_approx(near_tint)
        or not _precipitation_mesh_debug_mid_tint.is_equal_approx(mid_tint)
    )
    if not changed:
        return

    _precipitation_mesh_debug_preview_enabled = enabled
    _precipitation_mesh_debug_near_tint = near_tint
    _precipitation_mesh_debug_mid_tint = mid_tint
    if enabled:
        _ensure_precipitation_debug_materials(near_tint, mid_tint)
    for mesh in _get_precipitation_meshes():
        var debug_material: Material = null
        if enabled:
            debug_material = _mid_precipitation_debug_material if mesh.is_mid() else _near_precipitation_debug_material
        mesh.set_debug_override(debug_material)

    if Engine.is_editor_hint() and is_inside_tree():
        _refresh_editor_preview()


func set_editor_preview_camera(camera: Camera3D) -> void:
    var next_camera_id := camera.get_instance_id() if camera != null else 0
    var next_transform := camera.global_transform if camera != null else Transform3D.IDENTITY
    var changed := _editor_preview_camera_id != next_camera_id
    if not changed and camera != null:
        changed = (
            not _editor_preview_camera_transform_valid
            or not _editor_preview_camera_transform.is_equal_approx(next_transform)
        )
    elif not changed and camera == null:
        changed = _editor_preview_camera_transform_valid

    if not changed:
        return

    _editor_preview_camera_id = next_camera_id
    _editor_preview_camera_transform = next_transform
    _editor_preview_camera_transform_valid = camera != null
    if Engine.is_editor_hint() and is_inside_tree():
        _refresh_editor_preview()


func _ensure_precipitation_debug_materials(near_tint: Color, mid_tint: Color) -> void:
    if _near_precipitation_debug_material == null:
        _near_precipitation_debug_material = StandardMaterial3D.new()
        _near_precipitation_debug_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
        _near_precipitation_debug_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
        _near_precipitation_debug_material.no_depth_test = false
        _near_precipitation_debug_material.cull_mode = BaseMaterial3D.CULL_DISABLED
    if _mid_precipitation_debug_material == null:
        _mid_precipitation_debug_material = StandardMaterial3D.new()
        _mid_precipitation_debug_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
        _mid_precipitation_debug_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
        _mid_precipitation_debug_material.no_depth_test = false
        _mid_precipitation_debug_material.cull_mode = BaseMaterial3D.CULL_DISABLED

    _near_precipitation_debug_material.albedo_color = near_tint
    _near_precipitation_debug_material.emission_enabled = true
    _near_precipitation_debug_material.emission = near_tint
    _mid_precipitation_debug_material.albedo_color = mid_tint
    _mid_precipitation_debug_material.emission_enabled = true
    _mid_precipitation_debug_material.emission = mid_tint


# The fields are refreshed at most every PrecipitationMesh.FIELD_REFRESH_INTERVAL_MSEC, so fast
# moving shelters (e.g. vehicles) are also culled exactly in the shader every frame.
func _push_precipitation_exclusion_volumes() -> void:
    var volumes: Array = WeatherServer.get_precipitation_exclusion_volumes(get_world_3d(), MAX_PRECIPITATION_EXCLUSION_VOLUMES)
    var inverse_transforms: Array[Projection] = []
    var half_sizes := PackedVector3Array()
    for volume in volumes:
        var precipitation_volume := volume as PrecipitationVolume
        inverse_transforms.append(Projection(precipitation_volume.global_transform.affine_inverse()))
        half_sizes.append(precipitation_volume.get_half_size())
    while inverse_transforms.size() < MAX_PRECIPITATION_EXCLUSION_VOLUMES:
        inverse_transforms.append(Projection.IDENTITY)
        half_sizes.append(Vector3.ZERO)

    for mesh in _get_precipitation_meshes():
        mesh.set_exclusions(volumes.size(), inverse_transforms, half_sizes)


## The shelters over the ground and the ground under them, for the materials: what has come in under
## each roof the way the rain and the snow fell, over the world's time
func _push_ground_shelters(delta: float) -> void:
    var world_3d := get_world_3d()
    var volumes := WeatherServer.get_precipitation_exclusion_volumes(world_3d, WeatherServer.MAX_GROUND_SHELTERS)
    _shelter_map_seconds += delta
    if _shelter_map_seconds < SHELTER_MAP_INTERVAL:
        return
    # the first time: the ground under them as if the weather had always been as it is
    var seconds := 0.0 if is_inf(_shelter_map_seconds) else _shelter_map_seconds
    _shelter_map_seconds = 0.0
    var precipitation := _current_global_precipitation
    var snow := _current_snow_fraction
    if precipitation > 0.01:
        _rain_back = -_get_rain_direction(_get_wind_speed(), precipitation)
        var flight := _get_wind_direction() * _get_steady_wind_speed() * snow_wind_drift
        _snow_back = -Vector3(flight.x, -maxf(snow_fall_speed, 0.1), flight.y)
    var hours := seconds * weather_time_scale / 3600.0
    var rain := precipitation * (1.0 - snow)
    var temperature := get_air_temperature_celsius()
    var settling := 1.0 - clampf((temperature - 1.0) / 2.0, 0.0, 1.0)
    var state := WeatherServer.get_weather_state(world_3d)
    _shelter_map.update(
        volumes,
        hours,
        rain * rain * rain_mm_per_hour,
        precipitation * snow * settling * snowfall_depth_per_hour * hours
            * WeatherServer.REFERENCE_SNOW_DENSITY / WeatherServer.get_fresh_snow_density(temperature),
        _rain_back,
        _snow_back,
        # a flake is carried about by the eddies some metres, the more in a gusty wind
        0.5 + _get_steady_wind_speed() * snow_wind_drift * 0.8 + global_wind_turbulence,
        float(state.get("wetness", wetness)),
        float(state.get("snow_depth", snow_depth)),
        float(state.get("standing_water", standing_water))
    )
    WeatherServer.set_ground_shelters(volumes, _shelter_map.get_texture())


func _update_follow_position() -> void:
    var follow_target := _get_follow_target()
    if follow_target == null:
        return

    global_position = follow_target.global_position + Vector3(0.0, follow_height, 0.0)


func _update_precipitation_rendering() -> void:
    var global_intensity := _current_global_precipitation
    var local_intensity := _current_local_precipitation
    var render_intensity := maxf(global_intensity, local_intensity)
    var snow := _current_snow_fraction
    _emit_precipitation_strength_changed(global_intensity, snow)
    _emit_local_precipitation_strength_changed(local_intensity, snow)

    var camera := _get_follow_target() as Camera3D
    if camera == null or render_intensity <= 0.0:
        _clear_precipitation_meshes()
        return

    _push_precipitation_exclusion_volumes()
    # sleet is both at once, each as heavy as its share
    var rain_intensity := render_intensity * (1.0 - snow)
    var snow_intensity := render_intensity * snow
    if rain_intensity > 0.0001:
        _update_rain_layers(camera, rain_intensity, global_intensity)
    else:
        for mesh in [_rain_near, _rain_mid]:
            if mesh != null:
                mesh.clear()
    if snow_intensity > 0.0001:
        _update_snow_layers(camera, snow_intensity, global_intensity)
    else:
        for mesh in [_snow_near, _snow_mid, _snow_far]:
            if mesh != null:
                mesh.clear()


func _update_rain_layers(camera: Camera3D, render_intensity: float, global_intensity: float) -> void:
    var fall_direction := _get_rain_direction(_get_wind_speed(), render_intensity)
    var card_basis: Basis = _get_precipitation_field_basis(fall_direction, camera.global_transform.basis)
    var wind := _get_wind_direction()
    if wind.length_squared() > 0.0001:
        wind = wind.normalized() * maxf(_get_wind_speed(), 0.0)
    for mesh in [_rain_near, _rain_mid]:
        if mesh != null:
            mesh.set_shader_parameter(&"fall_direction", fall_direction)
            mesh.set_shader_parameter(&"wind", wind)
            mesh.set_shader_parameter(&"gust_strength", get_wind_gust_strength())
            mesh.set_shader_parameter(&"gust_scale", global_wind_gust_size)
            mesh.set_shader_parameter(&"turbulence", get_wind_eddy_strength())
    _update_rain_layer(
        _rain_near, camera, render_intensity, global_intensity, fall_direction, card_basis,
        near_emission_extents, near_field_spacing, near_field_jitter, near_layer_speed_multiplier
    )
    if not mid_layer_enabled:
        if _rain_mid != null:
            _rain_mid.clear()
        return
    _update_rain_layer(
        _rain_mid, camera, render_intensity, global_intensity, fall_direction, card_basis,
        mid_emission_extents, mid_field_spacing, mid_field_jitter, mid_layer_speed_multiplier
    )


func _update_rain_layer(
    mesh: PrecipitationMesh,
    camera: Camera3D,
    rain_intensity: float,
    base_strength: float,
    fall_direction: Vector3,
    card_basis: Basis,
    extents: Vector3,
    base_spacing: float,
    jitter: float,
    speed_multiplier: float
) -> void:
    if mesh == null:
        return
    var is_mid := mesh.is_mid()
    var layer_intensity: float = _get_layer_intensity(rain_intensity, is_mid)
    # a slanting rain's cards are longer, to reach as far down, and start upwind, so the drops come
    # down past the camera rather than a gale's width downwind of it
    var steepness := clampf(-fall_direction.normalized().y, 0.25, 1.0)
    var upright_height: float = _get_precipitation_field_card_height(extents, layer_intensity, is_mid)
    var card_height: float = upright_height / steepness
    var travel_distance: float = _get_precipitation_field_travel_distance(card_height, rain_intensity)
    # a downpour is many more drops, not only brighter ones: some 2.8 times as many at the full
    var spacing: float = _get_precipitation_field_spacing(base_spacing * lerpf(1.0, 0.6, rain_intensity * rain_intensity), camera)
    var view_origin := camera.global_position
    var center_y := _get_precipitation_field_center_y(view_origin.y, upright_height)
    var slant := Vector3(fall_direction.x, 0.0, fall_direction.z) / steepness
    var field_origin := view_origin - slant * (center_y - view_origin.y)
    var field_state: Dictionary = mesh.get_field_state(
        get_world_3d(),
        get_instance_id(),
        camera,
        camera.global_transform,
        field_origin,
        view_origin.y + 1.0,
        center_y,
        base_strength,
        extents,
        spacing,
        jitter,
        fall_direction,
        _get_precipitation_field_motion_half_span(card_height, travel_distance)
    )
    if int(field_state.get("count", 0)) <= 0:
        mesh.clear()
        return
    _update_rain_layer_visuals(mesh, rain_intensity, layer_intensity, speed_multiplier, card_height, extents, spacing)
    # the streaks as long as on an upright card, not stretched with it
    mesh.set_shader_parameter(&"streak_length_scale", lerpf(0.001, 1.0, pow(clampf(rain_intensity, 0.0, 1.0), 2.1)) * steepness)
    mesh.fill(field_state, global_position, card_basis)


func _update_snow_layers(camera: Camera3D, snow_intensity: float, global_intensity: float) -> void:
    for mesh in [_snow_near, _snow_mid, _snow_far]:
        if mesh != null:
            mesh.set_shader_parameter(&"camera_position", camera.global_position)
    _update_snow_layer(_snow_near, camera, snow_intensity, global_intensity, near_emission_extents, near_field_spacing, near_field_jitter, near_layer_speed_multiplier)
    _update_snow_far(camera, snow_intensity)
    if not mid_layer_enabled:
        if _snow_mid != null:
            _snow_mid.clear()
        return
    # the mid snow reaches out further than the rain's mid layer: the heavy snow is made of it beyond
    # the near box, which a shelter over the camera half fills
    var mid_extents := Vector3(mid_emission_extents.x * SNOW_MID_REACH, mid_emission_extents.y, mid_emission_extents.z * SNOW_MID_REACH)
    _update_snow_layer(_snow_mid, camera, snow_intensity, global_intensity, mid_extents, mid_field_spacing * 1.6, mid_field_jitter, mid_layer_speed_multiplier)


func _update_snow_layer(
    mesh: PrecipitationMesh,
    camera: Camera3D,
    snow_intensity: float,
    _base_strength: float,
    extents: Vector3,
    base_spacing: float,
    _jitter: float,
    speed_multiplier: float
) -> void:
    if mesh == null:
        return
    var is_mid := mesh.is_mid()
    var layer_intensity: float = _smooth_factor(snow_intensity, 0.2, 0.8) if is_mid else _smooth_factor(snow_intensity, 0.0, 0.3)
    if layer_intensity <= 0.001:
        mesh.clear()
        return
    var card_height: float = _get_precipitation_field_card_height(extents, layer_intensity, is_mid)
    var spacing: float = _get_precipitation_field_spacing(base_spacing, camera)
    # down to the ground under a standing eye: the rain's streaks reach it from higher up, the flakes
    # have to fall all the way
    var box_center_height := card_height * 0.5 - SNOW_BELOW_EYE
    _update_snow_box(mesh, snow_intensity, layer_intensity, Vector3(extents.x, card_height * 0.5, extents.z),
        box_center_height, maxi(roundi(extents.x * 2.0 / spacing), 2), 0.8 if is_mid else 1.6, 0.6 if is_mid else 1.0,
        speed_multiplier, mid_snow_color if is_mid else near_snow_color, 0.0 if is_mid else 1.0)


## The far snow: thinner and larger flakes in a box of SNOW_FAR_CELL * SNOW_FAR_CELLS metres, which
## a heavy snow fills into the distance
func _update_snow_far(_camera: Camera3D, snow_intensity: float) -> void:
    if _snow_far == null:
        return
    var layer_intensity := _smooth_factor(snow_intensity, 0.05, 0.7)
    if not snow_far_layer_enabled or layer_intensity <= 0.001:
        _snow_far.clear()
        return
    var half := SNOW_FAR_CELL * SNOW_FAR_CELLS * 0.5
    _update_snow_box(_snow_far, snow_intensity, layer_intensity, Vector3(half, half * 0.4, half), half * 0.25,
        SNOW_FAR_CELLS, 2.2, 1.6, 0.9, mid_snow_color, 0.0)


## A snow layer: instances on a lattice fixed in the world, one box (box_extents, its half size) of
## it, cells to a side; the shader wraps the flakes round in the box about the camera, so walking
## only moves the box over the same snow. On the field's cells about the camera, which moved with it,
## the flakes - scattered far over the box by the wind - came and went every refresh as cells did.
func _update_snow_box(
    mesh: PrecipitationMesh, snow_intensity: float, layer_intensity: float, box_extents: Vector3,
    box_center_height: float, cells: int, size_scale: float, count_scale: float, speed_multiplier: float,
    tint: Color, detail: float
) -> void:
    var cell := Vector2(box_extents.x * 2.0 / float(cells), box_extents.z * 2.0 / float(cells))
    var lattice := Vector3(cells, cell.x, cell.y)
    if mesh.get_meta(&"snow_lattice", Vector3.ZERO) != lattice:
        var positions := PackedVector3Array()
        var custom_data := PackedColorArray()
        for i in cells:
            for j in cells:
                positions.append(Vector3((float(i) + 0.5) * cell.x, 0.0, (float(j) + 0.5) * cell.y))
                var h := absi(hash(Vector3i(i, j, mesh.layer)))
                custom_data.append(Color(float(h % 997) / 997.0, 1.0, float(h % 991) / 991.0, float(h % 983) / 983.0))
        mesh.fill({"positions": positions, "custom_data": custom_data, "count": positions.size()}, Vector3.ZERO, Basis.IDENTITY)
        mesh.set_meta(&"snow_lattice", lattice)
    elif mesh.multimesh != null and mesh.multimesh.visible_instance_count == 0:
        mesh.multimesh.visible_instance_count = mesh.multimesh.instance_count
    _set_snow_look(mesh, snow_intensity, layer_intensity, box_extents, box_center_height, size_scale, count_scale,
        maxf(cell.x, cell.y), speed_multiplier, tint, detail)


## The uniforms of a snow layer: its box (half size, centre above the camera), flakes (size and
## count relative to the near layer's, spread over their cell), fall, drift, eddies and streaks
func _set_snow_look(
    mesh: PrecipitationMesh, snow_intensity: float, layer_intensity: float, box_extents: Vector3,
    box_center_height: float, size_scale: float, count_scale: float, spread: float, speed_multiplier: float,
    tint: Color, detail: float
) -> void:
    # the drift wraps around in the box just as the flakes do, which keeps it small
    var wrapped_drift := Vector3(
        fposmod(_snow_drift.x, box_extents.x * 2.0),
        fposmod(_snow_drift.y, box_extents.y * 2.0),
        fposmod(_snow_drift.z, box_extents.z * 2.0)
    )
    var wind_direction := _get_wind_direction()
    if wind_direction.length_squared() > 0.0001:
        wind_direction = wind_direction.normalized()
    var wind_speed := _get_steady_wind_speed()
    mesh.set_shader_parameter(&"tint", tint)
    mesh.set_shader_parameter(&"flake_size", snow_flake_size * size_scale)
    mesh.set_shader_parameter(&"fall_speed", snow_fall_speed * maxf(speed_multiplier, 0.1))
    mesh.set_shader_parameter(&"box_center_height", box_center_height)
    mesh.set_shader_parameter(&"box_extents", box_extents)
    mesh.set_shader_parameter(&"sway", snow_sway)
    mesh.set_shader_parameter(&"drift", wrapped_drift)
    mesh.set_shader_parameter(&"flight", Vector3(wind_direction.x, 0.0, wind_direction.y) * wind_speed * snow_wind_drift)
    # eddies grow with the gustiness and the wind: a still snowfall barely, a blizzard by metres
    mesh.set_shader_parameter(&"turbulence", get_wind_eddy_strength())
    # the snow takes the gusts as it takes the wind
    mesh.set_shader_parameter(&"gust_strength", get_wind_gust_strength() * snow_wind_drift)
    mesh.set_shader_parameter(&"gust_scale", global_wind_gust_size)
    mesh.set_shader_parameter(&"layer_alpha", layer_intensity)
    mesh.set_shader_parameter(&"flake_detail", detail)
    # as many flakes as the snow is heavy: the layer's own intensity is full long before it
    # a quarter of the most at snow_density 1, all of them at 4
    var flakes := lerpf(4.0, float(PrecipitationMesh.SNOW_FLAKES_PER_CARD) * 0.25, sqrt(snow_intensity)) * count_scale * snow_density
    mesh.set_shader_parameter(&"flake_count", clampi(roundi(flakes), 1, PrecipitationMesh.SNOW_FLAKES_PER_CARD))
    mesh.set_shader_parameter(&"cell_spread", spread)


## The snow drifts with the steady wind, its gusts from the gust field, which differs from place to
## place: with the gusting wind's speed, the same everywhere, all the snow sped up and slowed down at
## once, layer by layer
func _advance_snow_drift(delta: float) -> void:
    if delta <= 0.0:
        return
    var direction := _get_wind_direction()
    if direction.length_squared() <= 0.0001:
        return
    direction = direction.normalized()
    _snow_drift += Vector3(direction.x, 0.0, direction.y) * _get_steady_wind_speed() * snow_wind_drift * delta


## The wind's speed without its gusts over time (the rain's own included)
func _get_steady_wind_speed() -> float:
    return maxf(WeatherServer.get_weather_controlled_wind_speed(get_world_3d()), 0.0)


func _invalidate_precipitation_field_state_cache() -> void:
    for mesh in _get_precipitation_meshes():
        mesh.invalidate_field_cache()


func _emit_precipitation_strength_changed(strength: float, snow: float) -> void:
    var clamped_strength := clampf(strength, 0.0, 1.0)
    if absf(_last_emitted_precipitation_strength - clamped_strength) <= 0.0001 and absf(_last_emitted_snow - snow) <= 0.0001:
        return
    _last_emitted_precipitation_strength = clamped_strength
    _last_emitted_snow = snow
    precipitation_strength_changed.emit(clamped_strength, snow)


func _emit_local_precipitation_strength_changed(strength: float, snow: float) -> void:
    var clamped_strength := clampf(strength, 0.0, 1.0)
    if absf(_last_emitted_local_precipitation_strength - clamped_strength) <= 0.0001 and absf(_last_emitted_local_snow - snow) <= 0.0001:
        return
    _last_emitted_local_precipitation_strength = clamped_strength
    _last_emitted_local_snow = snow
    precipitation_local_strength_changed.emit(clamped_strength, snow)


func _emit_current_wind_changed() -> void:
    var world_3d := get_world_3d()
    if world_3d == null:
        return

    var speed := maxf(WeatherServer.get_final_wind_speed(world_3d), 0.0)
    var direction := WeatherServer.get_final_wind_direction(world_3d)
    if direction.length_squared() <= 0.0001:
        direction = Vector2(0.8, 0.3)
    direction = direction.normalized()

    if absf(_last_emitted_wind_speed - speed) <= 0.0001 and _last_emitted_wind_direction.is_equal_approx(direction):
        return

    _last_emitted_wind_speed = speed
    _last_emitted_wind_direction = direction
    wind_changed.emit(speed, direction)


func _smooth_factor(value: float, start: float, end: float) -> float:
    var t := clampf((value - start) / maxf(end - start, 0.0001), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


## The way the drops fall: down at their own speed, sideways at the wind's (they take it up within
## a few metres of falling); it used to stop at some 18 degrees, a drizzle's slant in a gale
func _get_rain_direction(wind_speed_value: float, _rain_intensity: float) -> Vector3:
    var wind_dir := _get_wind_direction()
    var lateral_strength := maxf(wind_speed_value * wind_influence, 0.0) / RAIN_DROP_FALL_SPEED
    return Vector3(wind_dir.x * lateral_strength, -1.0, wind_dir.y * lateral_strength).normalized()


func _get_layer_intensity(intensity: float, is_mid_layer: bool) -> float:
    if is_mid_layer:
        return _smooth_factor(intensity, 0.28, 0.9)
    return _smooth_factor(intensity, 0.0, 0.42)


func _get_precipitation_field_basis(fall_direction: Vector3, camera_basis: Basis) -> Basis:
    var down_axis := fall_direction.normalized()
    var camera_forward := (-camera_basis.z).normalized()
    var right_axis := camera_forward.cross(down_axis).normalized()
    if right_axis.length_squared() <= 0.0001:
        right_axis = camera_basis.x.normalized()
    if right_axis.length_squared() <= 0.0001:
        right_axis = Vector3.RIGHT
    var normal_axis := right_axis.cross(down_axis).normalized()
    if normal_axis.length_squared() <= 0.0001:
        normal_axis = Vector3.FORWARD
    return Basis(right_axis, down_axis, normal_axis).orthonormalized()


func _update_rain_layer_visuals(
    mesh: PrecipitationMesh,
    rain_intensity: float,
    layer_intensity: float,
    speed_multiplier: float,
    card_height: float,
    extents: Vector3,
    field_spacing: float
) -> void:
    var is_mid := mesh.is_mid()
    mesh.set_card(_get_precipitation_field_visual_width(layer_intensity, is_mid, field_spacing), card_height, extents)
    mesh.set_shader_parameter(&"intensity", visual_intensity)
    mesh.set_shader_parameter(&"roughness", rain_roughness)
    mesh.set_shader_parameter(&"specular", rain_specular)
    mesh.set_shader_parameter(&"specular_fade_start", rain_specular_fade_start)
    mesh.set_shader_parameter(&"specular_fade_end", rain_specular_fade_end)
    mesh.set_shader_parameter(&"tint", mid_rain_color if is_mid else near_rain_color)
    mesh.set_shader_parameter(&"blur_amount", mid_rain_blur if is_mid else near_rain_blur)
    mesh.set_shader_parameter(&"glow_amount", mid_rain_glow if is_mid else near_rain_glow)
    mesh.set_shader_parameter(&"width_softness", lerpf(0.14, 0.24, layer_intensity))
    var timing_intensity := clampf(rain_intensity, 0.0, 1.0)
    var flow_intensity := pow(timing_intensity, 0.7)
    mesh.set_shader_parameter(
        &"flow_speed",
        (base_fall_speed / 26.0) * lerpf(18.0, 7.5, flow_intensity) * maxf(speed_multiplier, 0.1)
    )
    mesh.set_shader_parameter(&"travel_distance", _get_precipitation_field_travel_distance(card_height, timing_intensity))
    mesh.set_shader_parameter(&"respawn_spread", _get_precipitation_field_respawn_spread(field_spacing))
    mesh.set_shader_parameter(&"streak_length_scale", lerpf(0.001, 1.0, pow(timing_intensity, 2.1)))


func _get_precipitation_field_visual_width(layer_intensity: float, is_mid_layer: bool, field_spacing: float) -> float:
    var streak_width := (
        lerpf(0.006, 0.0105, layer_intensity)
        if not is_mid_layer
        else lerpf(0.005, 0.009, layer_intensity)
    ) * PRECIPITATION_FIELD_WIDTH_SCALE
    if not _precipitation_mesh_debug_preview_enabled:
        return streak_width

    var debug_width_scale := 0.82 if not is_mid_layer else 0.74
    return maxf(streak_width, field_spacing * debug_width_scale)


func _get_precipitation_field_respawn_spread(field_spacing: float) -> float:
    if _precipitation_mesh_debug_preview_enabled:
        return 0.0
    return minf(field_spacing * 0.14, 0.08)


func _get_precipitation_field_travel_distance(card_height: float, rain_intensity: float) -> float:
    var timing_intensity := clampf(rain_intensity, 0.0, 1.0)
    return lerpf(card_height * 0.14, card_height * 1.05, pow(timing_intensity, 1.3))


func _get_precipitation_field_motion_half_span(card_height: float, travel_distance: float) -> float:
    return maxf(card_height + travel_distance, 0.0) * 0.5


func _get_precipitation_field_card_height(extents: Vector3, layer_intensity: float, is_mid_layer: bool) -> float:
    var vertical_extent := 2.2 if is_mid_layer else 2.0
    return maxf(follow_height + extents.y * vertical_extent, 6.0)


func _get_precipitation_field_center_y(follow_y: float, card_height: float) -> float:
    return follow_y + maxf(card_height * 0.5 - 0.9, 0.0)


func _get_precipitation_field_spacing(base_spacing: float, camera: Camera3D = null) -> float:
    var spacing := maxf(
        base_spacing
        * PRECIPITATION_FIELD_COUNT_REDUCTION_SPACING_SCALE
        / sqrt(maxf(precipitation_mesh_density * 4.0, 0.1)),
        0.1
    )
    var probe_spacing := -1.0
    if camera != null:
        probe_spacing = WeatherServer.get_configured_visible_precipitation_probe_spacing(
            get_world_3d(),
            get_instance_id(),
            camera
        )
    if probe_spacing > 0.0:
        spacing = minf(spacing, probe_spacing * PRECIPITATION_FIELD_COUNT_REDUCTION_SPACING_SCALE)
    return maxf(spacing, 0.1)


func _get_wind_direction() -> Vector2:
    return WeatherServer.get_final_wind_direction(get_world_3d())


func _get_wind_speed() -> float:
    return WeatherServer.get_final_wind_speed(get_world_3d())


## How far a full gust shoves what the wind blows about, in metres (weather_wind.gdshaderinc)
func get_wind_gust_strength() -> float:
    return WeatherServer.get_wind_gust_strength(get_world_3d())


## How far the wind's eddies whirl things about, in metres
func get_wind_eddy_strength() -> float:
    return global_wind_turbulence * clampf(_get_steady_wind_speed() / 6.0, 0.05, 2.0) * 0.35


## How much a heavy snow or a downpour takes the view away (0 - 1), as it is now
func get_precipitation_haze() -> float:
    return _snow_haze


## The haze the snowfall and the rain make once it has gathered: a snow's flakes hide more than
## a rain's drops, which grey out the distance in a downpour only
func _get_snow_haze_target() -> float:
    var snowfall := _current_global_precipitation * _current_snow_fraction
    var rainfall := _current_global_precipitation * (1.0 - _current_snow_fraction)
    var snow_haze := clampf(pow(snowfall, 1.5) * 0.75 * fog_snow_affect, 0.0, 1.0)
    var rain_haze := clampf(pow(rainfall, 2.0) * 0.5 * fog_rain_affect, 0.0, 1.0)
    return 1.0 - (1.0 - snow_haze) * (1.0 - rain_haze)


## The haze gathers and lifts over fog_snow_seconds: it followed the snowfall at once, so a
## temperature dropping past freezing threw a fog over everything in a frame
func _advance_snow_haze(delta: float) -> void:
    var target := _get_snow_haze_target()
    if fog_snow_seconds <= 0.0 or Engine.is_editor_hint():
        _snow_haze = target
        return
    _snow_haze = lerpf(_snow_haze, target, 1.0 - exp(-maxf(delta, 0.0) / fog_snow_seconds))
    if absf(_snow_haze - target) < 0.0005:
        _snow_haze = target


## Without a Skydome the snow thickens the Environment's own fog; it gets its fog back as it clears
func _apply_environment_snow_fog() -> void:
    var environment := _get_environment()
    if environment == null:
        return
    var haze := get_precipitation_haze()
    if not _environment_fog_saved:
        if haze <= 0.0001:
            return
        _environment_fog_saved = true
        _environment_fog_enabled = environment.fog_enabled
        _environment_fog_density = environment.fog_density
    environment.fog_enabled = _environment_fog_enabled or haze > 0.0001
    # 0.1 a metre at a full haze: nothing past some 30 m
    environment.fog_density = _environment_fog_density + haze * 0.1
    if haze <= 0.0001:
        environment.fog_enabled = _environment_fog_enabled
        _environment_fog_saved = false


func _push_weather_state(force: bool = false) -> void:
    var skydome := _get_skydome()
    if skydome == null:
        _apply_environment_snow_fog()
        return

    var state := _get_server_weather_state(force)
    if state.is_empty():
        return

    var current_cloud_density := clampf(float(state.get("cloud_density", _current_cloud_density)), 0.0, 1.0)
    var current_cloud_overcast_intensity := clampf(float(state.get("cloud_overcast_intensity_input", _current_cloud_overcast_intensity_input)), 0.0, 1.0)
    var current_fog_intensity := clampf(float(state.get("storm_fog_intensity_input", _current_storm_fog_intensity_input)), 0.0, 1.0)
    var current_cloud_shadow_intensity := clampf(float(state.get("storm_factor", _current_storm_factor)), 0.0, 1.0)
    var local_emission_scale := clampf(float(state.get("local_emission_scale", _current_local_emission_scale)), 0.0, 1.0)
    var final_wind_speed := maxf(float(state.get("final_wind_speed", _get_wind_speed())), 0.0)
    var final_wind_direction := state.get("final_wind_direction", _get_wind_direction()) as Vector2
    if final_wind_direction.length_squared() <= 0.0001:
        final_wind_direction = Vector2(0.8, 0.3)
    final_wind_direction = final_wind_direction.normalized()

    skydome.clouds_coverage = current_cloud_density
    skydome.clouds_wind_direction = final_wind_direction
    skydome.clouds_wind_strength = final_wind_speed
    skydome.apply_wind_now()
    #skydome.cloud_overcast_intensity = current_cloud_overcast_intensity
    #skydome.cloud_shadow_intensity = current_cloud_shadow_intensity
    # the storm's fog and the snow's haze together
    skydome.fog_density = 1.0 - (1.0 - current_fog_intensity) * (1.0 - get_precipitation_haze())
    #skydome.local_emission_scale = local_emission_scale
    skydome.lightning_flash = _current_lightning_flash
    # storm clouds - only in a Skydome new enough to have them
    if "clouds_storminess" in skydome:
        skydome.clouds_storminess = get_sky_storminess(current_cloud_shadow_intensity)

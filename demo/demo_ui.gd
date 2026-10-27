extends PanelContainer

## The demo's controls: the weather's inputs as sliders, and what it makes of them

@export var weather_path: NodePath

@onready var _weather: WeatherNode = get_node(weather_path)

var _readout: Label
var _temperature_row: Control
var _snow_row: Control


func _ready() -> void:
    var box := VBoxContainer.new()
    box.add_theme_constant_override("separation", 4)
    add_child(box)
    var title := Label.new()
    title.text = "Weather  (right mouse: look, WASD/QE: move)"
    box.add_child(title)

    _add_slider(box, "Precipitation", 0.0, 1.0, 0.01, _weather.precipitation_intensity,
        func(v: float) -> void: _weather.precipitation_intensity = v)
    var from_temperature := CheckBox.new()
    from_temperature.text = "Snow from the temperature"
    from_temperature.button_pressed = _weather.snow_from_temperature
    from_temperature.toggled.connect(_on_snow_from_temperature)
    box.add_child(from_temperature)
    _snow_row = _add_slider(box, "Snow share", 0.0, 1.0, 0.01, _weather.precipitation_snow,
        func(v: float) -> void: _weather.precipitation_snow = v)
    _temperature_row = _add_slider(box, "Temperature °C", -40.0, 40.0, 0.1, _weather.get_air_temperature_celsius(),
        func(v: float) -> void: _weather.set_air_temperature_celsius(v))
    _add_slider(box, "Wind m/s", 0.0, 20.0, 0.1, _weather.global_wind_speed,
        func(v: float) -> void: _weather.global_wind_speed = v)
    _add_slider(box, "Wind towards °", 0.0, 360.0, 1.0, rad_to_deg(_weather.global_wind_direction.angle()),
        func(v: float) -> void: _weather.global_wind_direction = Vector2.from_angle(deg_to_rad(v)))
    _add_slider(box, "Gustiness", 0.0, 3.0, 0.01, _weather.global_wind_turbulence,
        func(v: float) -> void: _weather.global_wind_turbulence = v)
    _add_slider(box, "Snow density", 0.1, 4.0, 0.01, _weather.snow_density,
        func(v: float) -> void: _weather.snow_density = v)
    _add_slider(box, "Time x", 1.0, 3600.0, 1.0, _weather.weather_time_scale,
        func(v: float) -> void: _weather.weather_time_scale = v, true)
    _add_slider(box, "Month", 1.0, 12.0, 1.0, _weather.date_month,
        func(v: float) -> void: _weather.set_date(_weather.date_year, int(v), 15))
    _add_slider(box, "Latitude °", -90.0, 90.0, 0.5, _weather.latitude,
        func(v: float) -> void: _weather.latitude = v)

    var buttons := HBoxContainer.new()
    box.add_child(buttons)
    # the snow's depth, how far the wind has drifted it
    for preset in [["Clear", 0.0, 0.0], ["Snowed in", 0.4, 0.8]]:
        var button := Button.new()
        button.text = preset[0]
        var depth: float = preset[1]
        var drift: float = preset[2]
        button.pressed.connect(func() -> void:
            _weather.snow_depth = depth
            _weather.snow_drift = drift
            _weather.wetness = 0.0)
        buttons.add_child(button)
    var blizzard := Button.new()
    blizzard.text = "Blizzard"
    blizzard.pressed.connect(_on_blizzard)
    buttons.add_child(blizzard)

    _readout = Label.new()
    box.add_child(_readout)
    _on_snow_from_temperature(_weather.snow_from_temperature)


func _process(_delta: float) -> void:
    var seasons := ["winter", "spring", "summer", "autumn"]
    _readout.text = "falling: %d%% snow, wind %.1f m/s\nground: snow %d cm, %d%% drifted, wet %d%%   season: %s" % [
        roundi(_weather.get_falling_snow_fraction() * 100.0),
        WeatherServer.get_final_wind_speed(_weather.get_world_3d()),
        roundi(_weather.snow_depth * 100.0),
        roundi(_weather.snow_drift * 100.0),
        roundi(_weather.wetness * 100.0),
        seasons[_weather.season],
    ]


## A heavy snow in a gusty gale; the sliders do not follow it
func _on_blizzard() -> void:
    _weather.precipitation_intensity = 1.0
    _weather.snow_from_temperature = false
    _weather.precipitation_snow = 1.0
    _weather.set_air_temperature_celsius(-8.0)
    _weather.global_wind_speed = 12.0
    _weather.global_wind_turbulence = 2.0
    _weather.snow_density = 2.5


func _on_snow_from_temperature(pressed: bool) -> void:
    _weather.snow_from_temperature = pressed
    _snow_row.modulate.a = 0.4 if pressed else 1.0


## A labelled slider calling on_change; logarithmic for the time scale
func _add_slider(parent: Control, text: String, min_value: float, max_value: float, step: float,
        value: float, on_change: Callable, exponential: bool = false) -> Control:
    var row := HBoxContainer.new()
    var label := Label.new()
    label.text = text
    label.custom_minimum_size.x = 120
    row.add_child(label)
    var slider := HSlider.new()
    slider.min_value = min_value
    slider.max_value = max_value
    slider.step = step
    slider.exp_edit = exponential
    slider.value = value
    slider.custom_minimum_size.x = 300
    slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    row.add_child(slider)
    var number := Label.new()
    number.custom_minimum_size.x = 48
    number.text = str(snappedf(value, step))
    row.add_child(number)
    slider.value_changed.connect(func(v: float) -> void:
        number.text = str(snappedf(v, step))
        on_change.call(v))
    parent.add_child(row)
    return row

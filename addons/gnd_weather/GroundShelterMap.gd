@tool
extends RefCounted
class_name GroundShelterMap

## The ground under the shelters, remembered: how wet it is, how deep the snow and the standing water
## lie under each roof, out of what has come in under it over time. A slanting rain soaks the windward
## side and it stays wet when the wind turns; it dries and melts only as the open ground does, never
## more wet or snowed in than that. A map of each shelter's footprint and the ground about it, at the
## box's floor, for weather_surface.gdshaderinc (gnd_shelter_map): the share of the open ground's wet,
## snow and standing water each cell has (red, green, blue), the shelters side by side.

## Cells across a shelter's map
const SIZE := 48
## How far the map reaches from the box's centre, in its halves: a gale's rain shadow lies past the roof
const REACH := 3.0

var _image: Image
var _texture: ImageTexture
# a shelter's cells by its instance id, kept while it is out of the nearest few: wetness, snow (m),
# standing water (mm), three to a cell
var _cells := {}


func _init() -> void:
    _image = Image.create(SIZE * WeatherServer.MAX_GROUND_SHELTERS, SIZE, false, Image.FORMAT_RGB8)
    _image.fill(Color.WHITE)
    _texture = ImageTexture.create_from_image(_image)


func get_texture() -> Texture2D:
    return _texture


## hours of the world's time: rain_mm of rain fell into the open an hour, fallen_snow metres of snow
## settled; rain_back and snow_back - against their fall (world space); snow_spread - how far about
## its way the wind's eddies and gusts carry the snow in under a roof, in metres; open_* - the open
## ground's
func update(volumes: Array, hours: float, rain_mm: float, fallen_snow: float, rain_back: Vector3,
        snow_back: Vector3, snow_spread: float, open_wetness: float, open_snow: float, open_water: float) -> void:
    var count := mini(volumes.size(), WeatherServer.MAX_GROUND_SHELTERS)
    # no shelter, nothing to draw: the map stays as it is
    if count == 0:
        return
    for index in count:
        var volume := volumes[index] as PrecipitationVolume
        var half := volume.get_half_size().max(Vector3(0.01, 0.01, 0.01))
        var to_box := Transform3D(Basis.from_scale(Vector3.ONE / half), Vector3.ZERO) * volume.global_transform.affine_inverse()
        var rain_local := to_box.basis * rain_back
        var snow_local := to_box.basis * snow_back
        var rain_x := _get_sheltered_line(rain_local, rain_local.x, 0.0)
        var rain_z := _get_sheltered_line(rain_local, rain_local.z, 0.0)
        var snow_x := _get_sheltered_line(snow_local, snow_local.x, snow_spread / half.x)
        var snow_z := _get_sheltered_line(snow_local, snow_local.z, snow_spread / half.z)
        var id := volume.get_instance_id()
        # one first seen starts as if the weather had always been as it is now
        var fresh := not _cells.has(id)
        var cells: PackedFloat32Array = _cells.get(id, PackedFloat32Array())
        if fresh:
            cells.resize(SIZE * SIZE * 3)
        for j in SIZE:
            for i in SIZE:
                var rain_exposure := 1.0 - rain_x[i] * rain_z[j]
                var snow_exposure := 1.0 - snow_x[i] * snow_z[j]
                var k := (j * SIZE + i) * 3
                if fresh:
                    cells[k] = open_wetness * rain_exposure
                    cells[k + 1] = open_snow * snow_exposure
                    cells[k + 2] = open_water * rain_exposure
                else:
                    cells[k] = minf(cells[k] + rain_mm * hours / WeatherServer.WET_FILM_MM * rain_exposure, open_wetness)
                    cells[k + 1] = minf(cells[k + 1] + fallen_snow * snow_exposure, open_snow)
                    cells[k + 2] = minf(cells[k + 2] + rain_mm * hours * rain_exposure, open_water)
                _image.set_pixel(index * SIZE + i, j, Color(
                    _get_share(cells[k], open_wetness),
                    _get_share(cells[k + 1], open_snow),
                    _get_share(cells[k + 2], open_water)
                ))
        _cells[id] = cells
    _texture.update(_image)


## How far the roof keeps the precipitation off along one of the box's axes, cell by cell (0 - 1):
## back - against its fall in the box's space, sideways - its part along the axis, spread - how far
## the eddies carry it about its way, in the box's halves. Traced from the box's floor up to its
## roof, with a soft edge: the splashes blur it, the gusts swing a slanting rain's way by a fifth or
## so, and the snow whirls in under it, the most at the edge and less and less farther in
func _get_sheltered_line(back: Vector3, sideways: float, spread: float) -> PackedFloat32Array:
    var line := PackedFloat32Array()
    line.resize(SIZE)
    if back.y <= 0.0001:
        # flying flat or upwards: nothing above shelters it
        return line
    var shift := sideways / back.y * 2.0
    var soft := 0.12 + absf(shift) * 0.25 + spread
    for i in SIZE:
        var x := ((float(i) + 0.5) / float(SIZE) * 2.0 - 1.0) * REACH
        line[i] = 1.0 - smoothstep(1.0 - soft, 1.0 + soft, absf(x + shift))
    return line


func _get_share(value: float, open: float) -> float:
    if open <= 0.0001:
        return 1.0
    return clampf(value / open, 0.0, 1.0)

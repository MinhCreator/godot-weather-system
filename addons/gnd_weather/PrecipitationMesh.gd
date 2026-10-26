@tool
class_name PrecipitationMesh
extends MultiMeshInstance3D

## One layer of falling precipitation - the rain's streaks or the snow's flakes, near the camera or
## further off - drawn as tall cards on WeatherServer's precipitation field around the camera.
## WeatherNode makes them as its children and drives them; the field (its cells, the culling by the
## PrecipitationVolumes and the probes) is the same for every kind, the shader and its parameters
## are the kind's own.

enum Kind { RAIN, SNOW }
enum Layer { NEAR, MID }

## How often (at most) a layer takes a new field from WeatherServer outside the editor; fast moving
## shelters are culled exactly in the shader every frame in between (set_exclusions())
const FIELD_REFRESH_INTERVAL_MSEC := 250

var kind: Kind = Kind.RAIN
var layer: Layer = Layer.NEAR

var _field_cache: Dictionary = {}
var _pushed_exclusion_count: int = 0


## Builds the layer's MultiMesh, card and material once; returns the node for chaining
func setup(p_kind: Kind, p_layer: Layer, shader: Shader) -> PrecipitationMesh:
    kind = p_kind
    layer = p_layer
    cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    if multimesh != null and get_card() != null and get_material() != null:
        return self

    var new_multimesh := MultiMesh.new()
    new_multimesh.transform_format = MultiMesh.TRANSFORM_3D
    new_multimesh.use_custom_data = true
    new_multimesh.instance_count = 0
    new_multimesh.visible_instance_count = 0

    var card := QuadMesh.new()
    card.size = Vector2(0.01, 3.5)
    var material := ShaderMaterial.new()
    material.shader = shader
    card.material = material

    new_multimesh.mesh = card
    multimesh = new_multimesh
    return self


## The layer's key in WeatherServer's field cache, unique per kind and distance
func get_layer_key() -> StringName:
    var kind_name := "rain" if kind == Kind.RAIN else "snow"
    var layer_name := "near" if layer == Layer.NEAR else "mid"
    return StringName("%s_%s" % [kind_name, layer_name])


func is_mid() -> bool:
    return layer == Layer.MID


func get_card() -> QuadMesh:
    if multimesh == null:
        return null
    return multimesh.mesh as QuadMesh


func get_material() -> ShaderMaterial:
    var card := get_card()
    if card == null:
        return null
    return card.material as ShaderMaterial


func set_shader_parameter(parameter: StringName, value: Variant) -> void:
    var material := get_material()
    if material != null:
        material.set_shader_parameter(parameter, value)


func clear() -> void:
    if multimesh != null:
        multimesh.visible_instance_count = 0


func invalidate_field_cache() -> void:
    _field_cache = {}


## The field of instance positions for this layer, from WeatherServer: every call in the editor, and
## at most every FIELD_REFRESH_INTERVAL_MSEC elsewhere, unless what it depends on changed
func get_field_state(
    world_3d: World3D,
    owner_id: int,
    camera: Camera3D,
    view_transform: Transform3D,
    view_origin: Vector3,
    sample_y: float,
    layer_center_y: float,
    base_strength: float,
    half_extents: Vector3,
    cell_spacing: float,
    jitter_ratio: float,
    fall_direction: Vector3,
    fall_motion_half_span: float
) -> Dictionary:
    if Engine.is_editor_hint():
        return WeatherServer.get_precipitation_render_field_state(
            world_3d, owner_id, get_layer_key(), view_transform, camera, view_origin, sample_y,
            layer_center_y, base_strength, half_extents, cell_spacing, jitter_ratio, fall_direction,
            fall_motion_half_span
        )

    var volume_revision: int = WeatherServer.get_precipitation_volume_revision(world_3d)
    var needs_refresh := not bool(_field_cache.get("ready", false))
    if not needs_refresh:
        var last_view_transform: Transform3D = _field_cache.get("view_transform", Transform3D.IDENTITY)
        var last_fall_direction: Vector3 = _field_cache.get("fall_direction", Vector3.ZERO)
        var last_half_extents: Vector3 = _field_cache.get("half_extents", Vector3.ZERO)
        needs_refresh = (
            int(_field_cache.get("volume_revision", -1)) != volume_revision
            or not last_view_transform.is_equal_approx(view_transform)
            or absf(float(_field_cache.get("base_strength", -1.0)) - base_strength) > 0.0001
            or absf(float(_field_cache.get("sample_y", INF)) - sample_y) > 0.0001
            or absf(float(_field_cache.get("layer_center_y", INF)) - layer_center_y) > 0.0001
            or absf(float(_field_cache.get("cell_spacing", -1.0)) - cell_spacing) > 0.0001
            or not last_fall_direction.is_equal_approx(fall_direction)
            or absf(float(_field_cache.get("fall_motion_half_span", -1.0)) - fall_motion_half_span) > 0.0001
            or not last_half_extents.is_equal_approx(half_extents)
        )
    if not needs_refresh:
        return _field_cache.get("state", {})

    var current_time_msec: int = Time.get_ticks_msec()
    var last_refresh_time_msec: int = int(_field_cache.get("last_refresh_time_msec", 0))
    if last_refresh_time_msec > 0 and current_time_msec - last_refresh_time_msec < FIELD_REFRESH_INTERVAL_MSEC:
        return _field_cache.get("state", {})

    var field_state: Dictionary = WeatherServer.get_precipitation_render_field_state(
        world_3d, owner_id, get_layer_key(), view_transform, camera, view_origin, sample_y,
        layer_center_y, base_strength, half_extents, cell_spacing, jitter_ratio, fall_direction,
        fall_motion_half_span
    )
    _field_cache = {
        "ready": true,
        "state": field_state,
        "last_refresh_time_msec": current_time_msec,
        "view_transform": view_transform,
        "volume_revision": volume_revision,
        "base_strength": base_strength,
        "sample_y": sample_y,
        "layer_center_y": layer_center_y,
        "cell_spacing": cell_spacing,
        "fall_direction": fall_direction,
        "fall_motion_half_span": fall_motion_half_span,
        "half_extents": half_extents,
    }
    return field_state


## Puts instances on the cells of field_state, relative to origin (the owner's position), turned by
## card_basis and scaled by 0.85 - 1.15 by their variation. per_cell instances to a cell (the snow's
## flakes) are spread over cell_spread metres of it, each a phase of the fall and a detail of its own.
func fill(field_state: Dictionary, origin: Vector3, card_basis: Basis, per_cell: int = 1, cell_spread: float = 0.0) -> void:
    if multimesh == null:
        return
    var positions: PackedVector3Array = field_state.get("positions", PackedVector3Array())
    var custom_data: PackedColorArray = field_state.get("custom_data", PackedColorArray())
    var visible_count: int = int(field_state.get("count", 0))
    per_cell = maxi(per_cell, 1)
    if visible_count <= 0:
        multimesh.visible_instance_count = 0
        return
    if multimesh.instance_count != positions.size() * per_cell:
        multimesh.instance_count = positions.size() * per_cell

    var write_index := 0
    for index in range(visible_count):
        var cell_custom: Color = custom_data[index]
        var instance_basis: Basis = card_basis.scaled(Vector3.ONE * lerpf(0.85, 1.15, cell_custom.b))
        for k in range(per_cell):
            var instance_custom := cell_custom
            var instance_position := positions[index] - origin
            if per_cell > 1:
                var seed := cell_custom.a * 31.7 + float(k) * 0.618034
                instance_custom.r = fposmod(cell_custom.r + float(k) / float(per_cell), 1.0)
                instance_custom.b = fposmod(cell_custom.b + seed * 0.37, 1.0)
                instance_custom.a = fposmod(seed, 1.0)
                instance_position += Vector3(
                    fposmod(seed * 1.31, 1.0) - 0.5, 0.0, fposmod(seed * 2.17, 1.0) - 0.5
                ) * cell_spread
            multimesh.set_instance_transform(write_index, Transform3D(instance_basis, instance_position))
            multimesh.set_instance_custom_data(write_index, instance_custom)
            write_index += 1
    multimesh.visible_instance_count = write_index


## The card's size and the box it is drawn in: the extents, and the card's height or, for a card
## that moves itself (the snow's flakes), the height it moves over
func set_card(width: float, height: float, extents: Vector3, drawn_height: float = -1.0) -> void:
    var card := get_card()
    if card != null:
        card.size = Vector2(width, height)
    var local_height: float = maxf((height if drawn_height < 0.0 else drawn_height) + 6.0, 8.0)
    custom_aabb = AABB(
        Vector3(-extents.x - 4.0, -local_height * 0.5, -extents.z - 4.0),
        Vector3((extents.x + 4.0) * 2.0, local_height, (extents.z + 4.0) * 2.0)
    )


## The boxes the shader discards the precipitation in (WeatherServer.get_precipitation_exclusion_volumes())
func set_exclusions(count: int, inverse_transforms: Array[Projection], half_sizes: PackedVector3Array) -> void:
    if count == 0 and _pushed_exclusion_count == 0:
        return
    set_shader_parameter(&"exclusion_count", count)
    set_shader_parameter(&"exclusion_inverse_transforms", inverse_transforms)
    set_shader_parameter(&"exclusion_half_sizes", half_sizes)
    _pushed_exclusion_count = count


## Draws the cards flat in a tint instead (the editor's "Precipitation Meshes"), or normally again
func set_debug_override(material: Material) -> void:
    material_override = material

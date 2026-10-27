@tool
class_name PrecipitationMesh
extends MultiMeshInstance3D

## One layer of falling precipitation - the rain's streaks or the snow's flakes, near the camera or
## further off - drawn as tall cards on WeatherServer's precipitation field around the camera.
## WeatherNode makes them as its children and drives them; the field (its cells, the culling by the
## PrecipitationVolumes and the probes) is the same for every kind, the shader and its parameters
## are the kind's own.

enum Kind { RAIN, SNOW }
enum Layer { NEAR, MID, FAR }

## Flakes one snow instance draws (the shader shows as many of them as its flake_count)
const SNOW_FLAKES_PER_CARD := 320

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
    if kind == Kind.SNOW:
        # its instances stand fixed in the world, the shader wraps the flakes round the camera:
        # always drawn about it
        top_level = true
        global_transform = Transform3D.IDENTITY
        custom_aabb = AABB(Vector3(-1.0e6, -1.0e6, -1.0e6), Vector3(2.0e6, 2.0e6, 2.0e6))
    if multimesh != null and get_card() != null and get_material() != null:
        return self

    var new_multimesh := MultiMesh.new()
    new_multimesh.transform_format = MultiMesh.TRANSFORM_3D
    new_multimesh.use_custom_data = true
    new_multimesh.instance_count = 0
    new_multimesh.visible_instance_count = 0

    var material := ShaderMaterial.new()
    material.shader = shader
    var card: Mesh
    if kind == Kind.SNOW:
        card = _make_flakes_mesh(SNOW_FLAKES_PER_CARD)
        card.surface_set_material(0, material)
    else:
        var quad := QuadMesh.new()
        quad.size = Vector2(0.01, 3.5)
        quad.material = material
        card = quad

    new_multimesh.mesh = card
    multimesh = new_multimesh
    return self


## The layer's key in WeatherServer's field cache, unique per kind and distance
func get_layer_key() -> StringName:
    var kind_name := "rain" if kind == Kind.RAIN else "snow"
    var layer_name: String = ["near", "mid", "far"][layer]
    return StringName("%s_%s" % [kind_name, layer_name])


func is_mid() -> bool:
    return layer == Layer.MID


func get_card() -> Mesh:
    if multimesh == null:
        return null
    return multimesh.mesh


func get_material() -> ShaderMaterial:
    var card := get_card()
    if card is PrimitiveMesh:
        return (card as PrimitiveMesh).material as ShaderMaterial
    if card != null and card.get_surface_count() > 0:
        return card.surface_get_material(0) as ShaderMaterial
    return null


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
    # the snow's flakes wander out of their cells, so none is cut out for a shelter
    var cull_sheltered := kind == Kind.RAIN
    if Engine.is_editor_hint():
        return WeatherServer.get_precipitation_render_field_state(
            world_3d, owner_id, get_layer_key(), view_transform, camera, view_origin, sample_y,
            layer_center_y, base_strength, half_extents, cell_spacing, jitter_ratio, fall_direction,
            fall_motion_half_span, cull_sheltered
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
        fall_motion_half_span, cull_sheltered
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


## Puts an instance on every cell of field_state, relative to origin (the owner's position), turned
## by card_basis and scaled by 0.85 - 1.15 by its variation
func fill(field_state: Dictionary, origin: Vector3, card_basis: Basis) -> void:
    if multimesh == null:
        return
    var positions: PackedVector3Array = field_state.get("positions", PackedVector3Array())
    var custom_data: PackedColorArray = field_state.get("custom_data", PackedColorArray())
    var visible_count: int = int(field_state.get("count", 0))
    if visible_count <= 0:
        multimesh.visible_instance_count = 0
        return
    if multimesh.instance_count != positions.size():
        multimesh.instance_count = positions.size()

    for index in range(visible_count):
        var instance_custom: Color = custom_data[index]
        var instance_basis: Basis = card_basis.scaled(Vector3.ONE * lerpf(0.85, 1.15, instance_custom.b))
        multimesh.set_instance_transform(index, Transform3D(instance_basis, positions[index] - origin))
        multimesh.set_instance_custom_data(index, instance_custom)
    multimesh.visible_instance_count = visible_count


## The card's size and the box it is drawn in: the extents, and the card's height or, for a card
## that moves itself (the snow's flakes), the height it moves over
func set_card(width: float, height: float, extents: Vector3, drawn_height: float = -1.0) -> void:
    var card := get_card() as QuadMesh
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


## count unit quads in one mesh, each with its index in UV2.x: one instance of it draws that many
## snowflakes, which the shader scatters about the instance's cell
static func _make_flakes_mesh(count: int) -> ArrayMesh:
    var vertices := PackedVector3Array()
    var uvs := PackedVector2Array()
    var uv2s := PackedVector2Array()
    var indices := PackedInt32Array()
    var corners := [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]
    for flake in count:
        var base := vertices.size()
        for corner: Vector2 in corners:
            vertices.append(Vector3(corner.x, corner.y, 0.0))
            uvs.append(corner + Vector2(0.5, 0.5))
            uv2s.append(Vector2(float(flake), 0.0))
        indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
    var arrays := []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = vertices
    arrays[Mesh.ARRAY_TEX_UV] = uvs
    arrays[Mesh.ARRAY_TEX_UV2] = uv2s
    arrays[Mesh.ARRAY_INDEX] = indices
    var mesh := ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
    return mesh


## Draws the cards flat in a tint instead (the editor's "Precipitation Meshes"), or normally again
func set_debug_override(material: Material) -> void:
    material_override = material

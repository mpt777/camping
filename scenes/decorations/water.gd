@tool
extends Area3D
class_name Water

## Unified water/ocean surface with distance-based LOD.
##
## Builds nested square rings (a clipmap): level 0 is a dense grid around the
## camera, and each further level is twice as wide with half the vertex
## density. The rings follow the active camera, snapped to the coarsest grid
## step so vertices never slide across the waves. Wave displacement fades out
## (in the shader) before the first ring boundary, so the coarser rings are
## flat and the density changes can't open cracks.
##
## The Area3D collision covers the whole ocean and stays put; get_height() is
## what buoyant objects use.

@export var material: ShaderMaterial = preload("res://assets/my_water_backup.tres"):
	set(v):
		material = v
		_rebuild()
## Width (m) of the dense level-0 grid.
@export var lod0_size: float = 256.0:
	set(v):
		lod0_size = maxf(v, 8.0)
		_rebuild()
## Vertex spacing (m) of level 0. Each level doubles it.
@export var lod0_spacing: float = 2.0:
	set(v):
		lod0_spacing = maxf(v, 0.25)
		_rebuild()
## Number of LOD levels. Total ocean width = lod0_size * 2^(levels - 1).
@export_range(1, 10) var lod_levels: int = 5:
	set(v):
		lod_levels = v
		_rebuild()
## Re-center the rings on the active camera (game only; the editor keeps them at the origin).
@export var follow_camera: bool = true

var time: float = 0.0
# Gerstner wave params, mirrored from the material so buoyancy matches the shader.
var _waves: Array[Vector4] = []
var _wave_height: float
var _wave_time_scale: float

var _lod_root: Node3D
var _snap_step: float

@onready var _collision: CollisionShape3D = $CollisionShape3D


func _ready() -> void:
	_rebuild()
	if Engine.is_editor_hint() or material == null:
		return
	refresh_wave_params()


## Re-read wave settings from the material (call after changing them at runtime).
func refresh_wave_params() -> void:
	_waves.clear()
	for n in ["wave_a", "wave_b", "wave_c", "wave_d"]:
		_waves.append(_param(n))
	_wave_height = _param("wave_height")
	_wave_time_scale = _param("wave_time_scale")


# Fallbacks matching the shader defaults, for when the material doesn't store a value.
const _WAVE_DEFAULTS := {
	"wave_a": Vector4(1.0, 0.35, 0.22, 38.0),
	"wave_b": Vector4(0.55, 1.0, 0.18, 23.0),
	"wave_c": Vector4(-0.45, 0.9, 0.16, 13.0),
	"wave_d": Vector4(0.85, -0.55, 0.12, 7.0),
	"wave_height": 0.45,
	"wave_time_scale": 0.8,
}


func _param(n: String) -> Variant:
	var v = material.get_shader_parameter(n)
	if v == null and material.shader:
		v = RenderingServer.shader_get_parameter_default(material.shader.get_rid(), n)
	if v == null:
		v = _WAVE_DEFAULTS[n]
	return v


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	time += delta
	material.set_shader_parameter("displacement_time", time)
	if follow_camera and _lod_root:
		var cam := get_viewport().get_camera_3d()
		if cam:
			var p := cam.global_position
			_lod_root.global_position = Vector3(
				snappedf(p.x, _snap_step), global_position.y, snappedf(p.z, _snap_step))


func get_height(world_position: Vector3) -> float:
	# Gerstner waves also move the surface sideways, so find the rest point that
	# ends up above world_position (a few fixed-point steps converge quickly).
	var t := time * _wave_time_scale
	var target := Vector2(world_position.x, world_position.z)
	var p := target
	var d := Vector3.ZERO
	for i in 3:
		d = _wave_offset(p, t)
		p = target - Vector2(d.x, d.z)
	return global_position.y + _wave_offset(p, t).y


func _wave_offset(p: Vector2, t: float) -> Vector3:
	var out := Vector3.ZERO
	for w in _waves:
		var k := TAU / w.w
		var c := sqrt(9.8 / k)
		var d := Vector2(w.x, w.y).normalized()
		var f := k * (d.dot(p) - c * t)
		var a := w.z * _wave_height / k
		out += Vector3(d.x * a * cos(f), a * sin(f), d.y * a * cos(f))
	return out


func _rebuild() -> void:
	if not is_inside_tree():
		return
	if _lod_root:
		_lod_root.queue_free()
	_lod_root = Node3D.new()
	_lod_root.name = "LOD"
	# Following the camera means ignoring our own transform (game only).
	_lod_root.top_level = follow_camera and not Engine.is_editor_hint()
	# No owner: generated at load, never saved into the scene.
	add_child(_lod_root, false, Node.INTERNAL_MODE_FRONT)
	_lod_root.global_position = global_position

	var half := lod0_size * 0.5
	var spacing := lod0_spacing
	for level in lod_levels:
		var mi := MeshInstance3D.new()
		mi.name = "Level%d" % level
		mi.mesh = _build_ring(spacing, half, 0.0 if level == 0 else half * 0.5)
		mi.material_override = material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 2.0  # vertex waves move it above its flat AABB
		_lod_root.add_child(mi)
		_snap_step = spacing
		half *= 2.0
		spacing *= 2.0

	# Buoyancy volume spans the whole ocean. Game only, so the editor doesn't
	# mark the scene's shape resource as modified.
	if Engine.is_editor_hint():
		return
	var outer := lod0_size * pow(2.0, lod_levels - 1)
	var box := _collision.shape as BoxShape3D
	if box:
		box.size = Vector3(outer, box.size.y, outer)


## Square grid of `spacing`-sized cells covering [-outer, outer]^2, minus the
## [-inner, inner]^2 hole that the previous level fills.
func _build_ring(spacing: float, outer: float, inner: float) -> ArrayMesh:
	var n := int(round(outer * 2.0 / spacing))
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()  # the normal map needs these
	var indices := PackedInt32Array()
	for z in n + 1:
		for x in n + 1:
			verts.append(Vector3(-outer + x * spacing, 0.0, -outer + z * spacing))
			normals.append(Vector3.UP)
			tangents.append_array([1.0, 0.0, 0.0, 1.0])
	var eps := spacing * 0.01
	for z in n:
		for x in n:
			var cx := -outer + (x + 0.5) * spacing
			var cz := -outer + (z + 0.5) * spacing
			if absf(cx) < inner - eps and absf(cz) < inner - eps:
				continue
			var i := z * (n + 1) + x
			indices.append_array([i, i + 1, i + n + 1, i + 1, i + n + 2, i + n + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

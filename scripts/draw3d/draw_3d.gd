@tool
extends Node3D
class_name Draw3D

@export var points : Array[Vector3] = []
@export var rerender : bool :
	set(value):
		rerender = value
		self.clear_mesh()
		self.draw_line()

var color = Color.WHITE_SMOKE

# Created once and reused; draw_line() only rebuilds the vertex data.
var mesh_instance : MeshInstance3D
var immediate_mesh : ImmediateMesh
var material : ORMMaterial3D

func _ready():
	self.name="Draw3D"
	self.draw_line()

func _ensure_mesh() -> void:
	if mesh_instance:
		return
	immediate_mesh = ImmediateMesh.new()
	material = ORMMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	mesh_instance = MeshInstance3D.new()
	mesh_instance.mesh = immediate_mesh
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_instance)

func add_point(pos : Vector3) -> void:
	points.append(pos)

func reset() -> void:
	points = []
	self.clear_mesh()

func clear_mesh() -> void:
	if immediate_mesh:
		immediate_mesh.clear_surfaces()

func draw_line() -> MeshInstance3D:
	self._ensure_mesh()
	immediate_mesh.clear_surfaces()

	# The last point is intentionally not drawn (callers add the end point twice).
	var vertex_count := points.size() - 1
	if vertex_count < 2:
		return mesh_instance

	material.albedo_color = color
	immediate_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, material)
	for i in range(vertex_count):
		immediate_mesh.surface_add_vertex(points[i])
	immediate_mesh.surface_end()

	return mesh_instance

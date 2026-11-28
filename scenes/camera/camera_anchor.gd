extends Node3D
class_name CameraAnchor

@export var body : Player

@export var mouse_sensitivity := 0.001
@export var camera_easing := 6.0
@export var min_distance := 0
@export var max_distance := 6.0

var look_dir:= Vector2()

@onready var n_spring : SpringArm3D = $SpringArm3D
@onready var n_camera : Camera3D = %Camera
@onready var n_position : Node3D = %SpringPosition


func _ready():
	n_spring.spring_length = 4
	
func _input(event: InputEvent) -> void:
	if !is_multiplayer_authority():
		return
		
	if !body.inputs.get_children().filter(func(x): return x.active and x.code() == "camera"):
		return
		
	if event.is_action_pressed("right_mouse"):
		if Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
			#Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		#else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if event.is_action_released("right_mouse"):
		if body.mouse_mode == Input.MOUSE_MODE_VISIBLE:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		look_dir = event.relative * 0.003
		self._rotate_camera()
		
	if event.is_action_pressed("wheel_up"):
		n_spring.spring_length = max(n_spring.spring_length - 1, self.min_distance)
	if event.is_action_pressed("wheel_down"):
		n_spring.spring_length = min(n_spring.spring_length + 1, self.max_distance)
	#if Input.is_action_just_pressed("exit"):
		#self.set_mouse_capture(!self.mouse_captured)
		
func _rotate_camera(sens_mod: float = 1.0) -> void:
	#camera_anchor.rotation.y -= look_dir.x * 1 * sens_mod
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED && look_dir != Vector2():
		rotation.x = clamp(rotation.x - look_dir.y * 1 * 1, -1.5, 1.5)
		rotation.y -= look_dir.x * 1 * sens_mod

func _physics_process(delta: float) -> void:
	var target : Vector3 = self.n_position.position
	# When something blocks the spring arm, snap in right away so the camera never
	# sits inside geometry; only ease when moving outward or zooming freely.
	var blocked := self.n_spring.get_hit_length() < self.n_spring.spring_length - 0.01
	if blocked and target.length() < self.n_camera.position.length():
		self.n_camera.position = target
	else:
		self.n_camera.position = lerp(self.n_camera.position, target, delta * self.camera_easing)

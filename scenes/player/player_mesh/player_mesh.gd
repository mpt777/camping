extends Node3D
class_name PlayerMesh
### A class for tying in actions to a mesh animationssd

var avatar : Node3D
var avatar_data : AvatarData
@onready var tree : AnimationTree = $AnimationTree
@export var hotbar : Hotbar3D
var current_animation : Enums.ANIMATION
var tween : Tween
var active_slot_is_root := true

# Animation state replicated by the Player's ServerSynchronizer ("on change", so
# reliable and included in the spawn state). The authority writes these; remote
# peers blend toward them in _physics_process.
@export var synced_animation : Enums.ANIMATION = Enums.ANIMATION.IDLE
@export var synced_strength : float = 1.0


#class AnimationDirection

func constructor(p_avatar_data: AvatarData) -> PlayerMesh:
	self.avatar_data = p_avatar_data
	self.avatar = self.avatar_data.mesh.instantiate()
	self.avatar.rotate_y(deg_to_rad(180))
	add_child(self.avatar, true)
	self.initialize_tree()
	self.initialize_hotbar()
	return self
	
func initialize_tree():
	var anim_player : AnimationPlayer = self.avatar.get_node("AnimationPlayer")
	self.tree.anim_player = anim_player.get_path()
	#anim_player.play(self.avatar_data.animation_lookup[Enums.ANIMATION.WALK])
	self.current_animation = Enums.ANIMATION.IDLE
	self.animate_to(self.current_animation)
	self.tree.active = true
	

func initialize_hotbar():
	await get_tree().process_frame
	var remote : RemoteTransform3D = self.avatar.get_node("Armature/Skeleton3D/RightHandBone/RemoteTransform3D")
	remote.remote_path = self.hotbar.n_container.get_path()
	
	
func _physics_process(_delta: float) -> void:
	if is_multiplayer_authority() or not self.avatar_data:
		return
	if self.synced_animation != self.current_animation:
		self._blend_animation(self.synced_animation, self.synced_strength)


func _blend_animation(animation: Enums.ANIMATION, strength: float = 1.0):
	if animation == self.current_animation:
		return
	
	var root = self.tree.tree_root.get_node("Root")
	var blend = self.tree.tree_root.get_node("Blend")
	var final_val = strength
	
	# If root isn't the active slot, swap them
	if not active_slot_is_root:
		var temp = root
		root = blend
		blend = temp
		final_val = 1.0 - strength
	
	root.animation = self.avatar_data.animation_lookup[self.current_animation]
	blend.animation = self.avatar_data.animation_lookup[animation]
	
	if root.animation == blend.animation:
		return
	
	if tween and tween.is_valid():
		tween.kill()
	self.current_animation = animation
	active_slot_is_root = not active_slot_is_root  # flip for next time
	
	tween = create_tween()
	tween.tween_property(
		self.tree,
		"parameters/BlendAmount/blend_amount",
		final_val,
		0.8
	).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_EXPO)


func animate_to(animation: Enums.ANIMATION, strength : float = 1.0):
	if !is_multiplayer_authority():
		return
	if animation == self.current_animation:
		return
	self.synced_animation = animation
	self.synced_strength = strength
	_blend_animation(animation, strength)


func walk():
	pass
	
func run(): 
	pass
	
func emote():
	pass
	
func idle():
	pass

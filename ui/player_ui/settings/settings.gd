extends Control
class_name Settings


func _on_main_menu_pressed() -> void:
	Multiplayer.leave_game()


func _on_quit_pressed() -> void:
	get_tree().quit()

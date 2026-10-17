extends Node

func _ready() -> void:
	var attrs := {"strength": 10, "agility": 10, "speed": 10}
	var appearance := {
		"hairstyle": 0, "head": 0, "eyebrows": 0, "eyes": 0, "nose": 0, "mouth": 0,
		"upper_body": 0, "lower_body": 0, "shoes": 0,
		"hair_color": "#261a0d", "skin_color": "#f2bfa6",
		"eye_color": "#334d80", "upper_color": "#4d6699",
		"lower_color": "#33334d", "shoe_color": "#1a1a1a",
	}
	GameManager.create_new_character(appearance, "测试角色", attrs, [])
	var world_config := {
		"world_name": "测试世界", "seed": 12345, "world_size": Vector2(120, 120),
		"difficulty": 1, "death_rule": "all",
		"cycle_duration_seconds": 900.0,
		"sunrise_time": "06:00", "sunset_time": "18:00", "transition_duration": 3600.0,
	}
	GameManager.create_new_world(world_config)
	GameManager.enter_game(GameManager.current_character, GameManager.current_world_meta)
	get_tree().change_scene_to_file("res://Scenes/Main.tscn")
extends Node
## 临时复现脚本（用后删除）：模拟主菜单新游戏流程进入 Main3D，截图 + 输出诊断

func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	var appearance := {
		"hairstyle": 0, "head": 0, "eyebrows": 0, "eyes": 0, "nose": 0, "mouth": 0,
		"upper_body": 0, "lower_body": 0, "shoes": 0,
		"hair_color": "#261a0d", "skin_color": "#f2bfa6",
		"eye_color": "#334d80", "upper_color": "#4d6699",
		"lower_color": "#33334d", "shoe_color": "#1a1a1a",
	}
	GameManager.create_new_character(appearance, "测试角色", {"strength": 10, "agility": 10, "speed": 10}, [])
	var world_config := {
		"world_name": "测试世界", "seed": 12345, "world_size": Vector2(120, 120),
		"difficulty": 1, "death_rule": "all",
		"cycle_duration_seconds": 900.0,
		"sunrise_time": "06:00", "sunset_time": "18:00", "transition_duration": 3600.0,
	}
	GameManager.create_new_world(world_config)
	GameManager.enter_game(GameManager.current_character, GameManager.current_world_meta)
	var scene: PackedScene = load("res://Scenes/Main3D.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	for i in 180:
		await get_tree().process_frame
	var cam: Camera3D = get_viewport().get_camera_3d()
	print("DIAG tree_paused=", get_tree().paused)
	print("DIAG cam=", cam, " pos=", (cam.global_position if cam else Vector3.ZERO), " current=", (cam.current if cam else false))
	print("DIAG hud_visible=", main._hud_canvas.visible, " hud_layer=", main._hud_canvas.layer)
	print("DIAG inv_visible=", main.inventory_ui.visible, " inv_layer=", main.inventory_ui.layer)
	print("DIAG map_visible=", main.large_map.visible, " pause_visible=", main.pause_menu.visible)
	print("DIAG hour=", main.time_system.get_game_hour(), " ambient=", main.world_environment.environment.ambient_light_energy,
		" sun=", main.sun_light.light_energy)
	print("DIAG player=", main.player.global_position, " chunks=", main.terrain_world.get_loaded_chunk_count() if main.terrain_world.has_method("get_loaded_chunk_count") else -1)
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("C:/Users/BigPig/AppData/Local/Temp/opencode/enter_shot.png")
	print("SHOT SAVED ", img.get_size())
	# 再测试打开背包面板
	main.inventory_ui.open()
	for i in 8:
		await get_tree().process_frame
	img = get_viewport().get_texture().get_image()
	img.save_png("C:/Users/BigPig/AppData/Local/Temp/opencode/enter_inv.png")
	print("SHOT2 SAVED")
	get_tree().quit()

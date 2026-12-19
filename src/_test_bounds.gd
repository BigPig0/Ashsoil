extends Node
## 临时校验脚本（用后删除）：世界边界 / 战争迷雾 / 实体持久化 / 地图 UI

var _fails: int = 0
var _world_id: String = ""
var _char_data: Dictionary = {}


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("bounds")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _spawn_main(char_data: Dictionary) -> Main3D:
	GameManager.current_character = char_data
	GameManager.enter_game(char_data, GameManager.current_world_meta)
	var main3d: Main3D = (load("res://Scenes/Main3D.tscn") as PackedScene).instantiate()
	add_child(main3d)
	for i in 15:
		await get_tree().process_frame
	return main3d


func _on_mods_loaded(_data = null) -> void:
	var meta: Dictionary = GameManager.create_new_world({
		"world_name": "边界迷雾测试", "seed_str": "bounds_fog", "difficulty": 1,
		"death_rule": "all", "world_size": Vector2(200, 200),
	})
	GameManager.current_world_meta = meta
	_world_id = str(meta.get("world_id"))
	_char_data = GameManager.create_new_character(
		{"skin_color": "#888888"}, "边界旅人", {"strength": 10, "agility": 10, "speed": 10}, [])
	var main: Main3D = await _spawn_main(_char_data)
	var world: TerrainWorld = main.terrain_world
	var player: Player3D = main.player

	# ① 世界边界生效
	_check("world bounds applied", world.world_bounds == Vector2i(200, 200), str(world.world_bounds))
	var water: MeshInstance3D = main.get_node("WaterPlane") as MeshInstance3D
	var water_plane: PlaneMesh = water.mesh as PlaneMesh
	_check("water plane matches bounds", water_plane.size == Vector2(200, 200), str(water_plane.size))
	var max_chunk: Vector2i = world.get_max_chunk_coords()
	_check("max chunk from bounds", max_chunk == Vector2i(6, 6), str(max_chunk))
	var out_of_bounds_chunks: int = 0
	for coords in world._chunks.keys():
		if coords.x < 0 or coords.y < 0 or coords.x > max_chunk.x or coords.y > max_chunk.y:
			out_of_bounds_chunks += 1
	_check("no chunks outside bounds", out_of_bounds_chunks == 0, "bad=%d" % out_of_bounds_chunks)
	_check("create_chunk rejects outside", world.create_chunk(Vector2i(7, 0)) == null, "")
	# 区域内容流式生成：新流程世界在玩家周围已加载区块标记生成
	var region_flags: int = 0
	for key in main._world_flags.keys():
		if str(key).begins_with("region_done:"):
			region_flags += 1
	_check("region content streamed around player", region_flags >= 1, "chunks=%d" % region_flags)

	# ② 生成点全部在界内
	var spawn_outside: int = 0
	for i in 60:
		var p: Vector3 = main.spawn_system._pick_spawn_position()
		if not world.is_inside_bounds(p.x, p.z):
			spawn_outside += 1
	_check("spawn positions inside bounds", spawn_outside == 0, "bad=%d" % spawn_outside)

	# ③ 敌人越界被拉回
	var npc: NPC3D = NPC3D.new()
	npc._terrain_world = world
	main.add_child(npc)
	npc.global_position = Vector3(-20, 12, -20)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check("npc clamped inside bounds", world.is_inside_bounds(npc.global_position.x, npc.global_position.z), str(npc.global_position))
	npc.queue_free()

	# ④ 战争迷雾：出生点已探索、远处未探索（取远离降临点的角落，避免随机降临点落在角落附近）
	var spawn_pos: Vector3 = player.global_position
	_check("spawn area explored", world.is_explored(spawn_pos.x, spawn_pos.z), "")
	var far_x: float = 185.0 if spawn_pos.x < 100.0 else 15.0
	var far_z: float = 185.0 if spawn_pos.z < 100.0 else 15.0
	_check("far area unexplored", not world.is_explored(far_x, far_z), "far=(%.0f,%.0f) spawn=%s" % [far_x, far_z, str(spawn_pos)])
	world.reveal_around(Vector3(100, 0, 100), 16.0)
	_check("reveal marks explored", world.is_explored(100.0, 100.0), "")

	# ⑤ 小地图按钮存在且可打开大地图
	var open_btn: Button = main.get_node_or_null("HUD/MiniMap/OpenMapButton") as Button
	_check("minimap open-map button", open_btn != null, "")
	if open_btn != null:
		open_btn.pressed.emit()
		await get_tree().process_frame
		_check("minimap button opens large map", main.large_map.is_open(), "")
		main.large_map.close()
		await get_tree().process_frame

	# ⑥ 大地图地形纹理可生成（全屏地图底图）
	var span: Rect2 = main.large_map._compute_span()
	main.large_map._rebuild_texture(span)
	_check("large map texture built", main.large_map._terrain_tex != null, str(span))

	# ⑦ 世界实体（篝火）随世界态持久化
	var fire: CampfireProp = CampfireProp.new()
	main.add_child(fire)
	fire.global_position = Vector3(50, world.get_height(50, 50), 50)
	main._save_world_live()
	var live_state: Dictionary = SaveSystem.load_world_live(_world_id)
	var entities: Dictionary = live_state.get("entities", {})
	var saved_props: int = (entities.get("buildings", []) as Array).size()
	_check("buildings saved in world live", saved_props >= 1, "count=%d" % saved_props)
	main.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

	# ⑧ 重新进入：迷雾与实体恢复
	var main2: Main3D = await _spawn_main(_char_data)
	var world2: TerrainWorld = main2.terrain_world
	_check("explored persisted", world2.is_explored(100.0, 100.0), "")
	var restored_fire: bool = false
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if node is CampfireProp:
			var pos: Vector3 = (node as Node3D).global_position
			if Vector2(pos.x - 50.0, pos.z - 50.0).length() < 3.0:
				restored_fire = true
	_check("campfire restored from world live", restored_fire, "")
	_check("player still clamped inside", world2.is_inside_bounds(main2.player.global_position.x, main2.player.global_position.z), str(main2.player.global_position))

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

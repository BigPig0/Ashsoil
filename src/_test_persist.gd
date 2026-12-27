extends Node
## 临时校验脚本（用后删除）：泰拉瑞亚式持久层——世界态跨会话保持 / 换角色地貌不变 / 角色态按世界×角色分离 / 边界

var _fails: int = 0
var _main: Main3D = null
var _world_id: String = ""
var _char_a: String = ""
var _char_b: String = ""


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("persist")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _spawn_main(char_name: String, reuse_data: Dictionary = {}) -> Main3D:
	var char_data: Dictionary = reuse_data
	if char_data.is_empty():
		char_data = GameManager.create_new_character(
			{"skin_color": "#888888"}, char_name, {"strength": 10, "agility": 10, "speed": 10}, [])
	GameManager.current_character = char_data
	GameManager.enter_game(char_data, GameManager.current_world_meta)
	var main3d: Main3D = (load("res://Scenes/Main3D.tscn") as PackedScene).instantiate()
	add_child(main3d)
	for i in 15:
		await get_tree().process_frame
	return main3d


func _save_current_char_state() -> void:
	if _main != null:
		_main._save_current_character_world_state()


func _count_lifetime_pickups(target_lifetime: float) -> int:
	var n: int = 0
	for node in get_tree().get_nodes_in_group("item_pickups"):
		if node is ItemPickup and is_equal_approx((node as ItemPickup).lifetime, target_lifetime):
			n += 1
	return n


func _on_mods_loaded(_data = null) -> void:
	# 创建世界（供持久层绑定 world_id）
	var meta: Dictionary = GameManager.create_new_world({"world_name": "持久测试", "seed_str": "persist", "difficulty": 1, "death_rule": "all", "world_size": Vector2(400, 400)})
	GameManager.current_world_meta = meta
	_world_id = str(meta.get("world_id"))
	var main_a: Main3D = await _spawn_main("角色甲")
	_char_a = str(GameManager.current_character.get("char_id"))
	var player: Player3D = main_a.player
	var world: TerrainWorld = main_a.terrain_world
	_main = main_a

	# ① 甲：编辑地形（抬升）→ 3s 去抖自动保存世界态（后台线程序列化/写盘）
	var probe: Vector3 = Vector3(20, 0, 20)
	probe.y = world.get_height(probe.x, probe.z)
	world.apply_brush(probe, "raise", 5.0, 1.0, "", 2.0)
	var edited_height: float = world.get_height(20.0, 20.0)
	for i in 400:
		await get_tree().process_frame
		if _main._world_live_save_debounce <= 0.0:
			break
	# 强制走完去抖并等待后台保存完成
	_main._world_live_save_debounce = 0.01
	for i in 600:
		await get_tree().process_frame
		if _main._async_world_save_count > 0 and _main._world_save_task_id < 0 \
				and not SaveSystem.load_world_live(_world_id).is_empty():
			break
	_check("world live auto-save dispatched on background task", _main._async_world_save_count > 0, "count=%d" % _main._async_world_save_count)
	_check("world live auto-saved after edit", not SaveSystem.load_world_live(_world_id).is_empty()
		and SaveSystem._world_live_hash.has(_world_id), "")
	# 预览图缩放/PNG 编码异步任务（主线程只交图，后台写盘）
	var preview_img: Image = Image.create(32, 18, false, Image.FORMAT_RGBA8)
	preview_img.fill(Color(0.3, 0.5, 0.2, 1.0))
	var preview_tid: int = SaveSystem.save_world_preview_async(_world_id, preview_img)
	for i in 600:
		if SaveSystem.is_async_task_completed(preview_tid):
			break
		await get_tree().process_frame
	var preview_done: bool = preview_tid >= 0 and SaveSystem.finish_world_preview_async(preview_tid)
	_check("world preview async encode/write completes", preview_done and SaveSystem.load_world_preview(_world_id) != null,
		"task=%d done=%s" % [preview_tid, str(preview_done)])

	# ② 甲：角色态自动保存（改位置/背包）
	player.add_item("item.wood", 5)
	player.global_position = Vector3(33, world.get_height(33, 33) + 0.2, 33)
	_save_current_char_state()
	main_a.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

	# ③ 甲重新进入（新 Main3D 实例）：地形改动保持 + 位置恢复
	GameManager.current_character = {"char_id": _char_a, "name": "角色甲", "appearance": {}, "attributes": {}, "skills": []}
	GameManager.current_world_meta = meta
	var char_a_data: Dictionary = GameManager.current_character.duplicate(true)
	_char_a = str(char_a_data.get("char_id"))
	var main_a2: Main3D = await _spawn_main("角色甲", char_a_data)
	var player_a2: Player3D = main_a2.player
	var restored_height: float = main_a2.terrain_world.get_height(20.0, 20.0)
	_check("terrain edits persist across sessions", absf(restored_height - edited_height) < 0.5, "edited=%.2f restored=%.2f" % [edited_height, restored_height])
	var pos_xz: Vector2 = Vector2(player_a2.global_position.x, player_a2.global_position.z)
	_check("char A position restored", pos_xz.distance_to(Vector2(33, 33)) < 1.0, str(player_a2.global_position))
	_check("char A inventory restored", player_a2.get_item_count("item.wood") >= 5, "wood=%d" % player_a2.get_item_count("item.wood"))
	_check("starter talents on first enter", player_a2.talents.size() == 2, "count=%d" % player_a2.talents.size())

	# ④ 角色乙首次进入同一世界：地貌保持甲的修改，位置从出生点开始（角色态分离）
	_char_b = ""
	var char_b_data: Dictionary = GameManager.create_new_character({"skin_color": "#444444"}, "角色乙", {}, [])
	GameManager.current_character = char_b_data
	_char_b = str(char_b_data.get("char_id"))
	GameManager.enter_game(char_b_data, meta)
	var main_b: Main3D = (load("res://Scenes/Main3D.tscn") as PackedScene).instantiate()
	add_child(main_b)
	for i in 15:
		await get_tree().process_frame
	var player_b: Player3D = main_b.player
	var b_height: float = main_b.terrain_world.get_height(20.0, 20.0)
	_check("char B sees char A's terrain edits", absf(b_height - edited_height) < 0.5, "h=%.2f" % b_height)
	_check("char B starts at arrival point (own char state)",
		Vector2(player_b.global_position.x, player_b.global_position.z)
			.distance_to(Vector2(main_b.arrival_point_position.x, main_b.arrival_point_position.z)) < 1.0,
		str(player_b.global_position) + " arrival=" + str(main_b.arrival_point_position) + " type=" + main_b.arrival_point_type)
	_check("char B has own talents (2, fresh)", player_b.talents.size() == 2, "count=%d" % player_b.talents.size())

	# ⑤ 世界边界：区块界外不生成
	main_b.terrain_world.world_bounds = Vector2i(400, 400)
	var outside: TerrainChunk = main_b.terrain_world.create_chunk(Vector2i(50, 50))
	_check("world bounds block chunks", outside == null, "")

	# ⑥ 死亡掉落包过期（§2.12）：数据驱动时长 + 快照保留剩余时间 + 到期消失
	var rules_v = DataRegistry.get_data("worldgen", "worldgen.rules.default")
	_check("death drop lifetime config exists", rules_v is Dictionary
		and float((rules_v as Dictionary).get("death_drop_lifetime_seconds", 0.0)) > 0.0, str(rules_v))
	var lifetime_cfg: float = main_b._get_death_drop_lifetime()
	_check("death drop lifetime read from data", is_equal_approx(lifetime_cfg, 600.0), "%.0f" % lifetime_cfg)
	player_b.add_item("item.wood", 3)
	var death_pickups_before: int = _count_lifetime_pickups(lifetime_cfg)
	main_b._on_player_died()
	await get_tree().process_frame
	_check("death drop pickups carry lifetime", _count_lifetime_pickups(lifetime_cfg) > death_pickups_before,
		"%d→%d" % [death_pickups_before, _count_lifetime_pickups(lifetime_cfg)])
	var temp_drop: ItemPickup = ItemPickup.new()
	temp_drop.setup({"id": "item.wood", "name": "木材", "quantity": 1})
	temp_drop.lifetime = 100.0
	temp_drop._age = 30.0
	main_b.add_child(temp_drop)
	temp_drop.global_position = Vector3(30, main_b.terrain_world.get_height(30, 30) + 0.1, 30)
	var remaining: float = -1.0
	for entry in main_b._collect_entities_snapshot().get("pickups", []):
		if entry is Dictionary and is_equal_approx(float(entry.get("lifetime", -1.0)), 100.0):
			remaining = 100.0 - float(entry.get("age", 0.0))
	_check("pickup remaining lifetime persisted", is_equal_approx(remaining, 70.0), "%.0f" % remaining)
	temp_drop.lifetime = 0.05
	temp_drop._age = 0.0
	await get_tree().create_timer(0.2).timeout
	_check("pickup expires after lifetime", not is_instance_valid(temp_drop) or temp_drop.is_queued_for_deletion(), "")

	# ⑦ 删除世界/角色：递归删除后不再留下存档项（用户反馈：删除后重进又出现）
	if is_instance_valid(main_a2):
		main_a2.queue_free()
	if is_instance_valid(main_b):
		main_b.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	var world_dir: String = SaveSystem.SAVE_ROOT + "/" + _world_id
	var world_deleted: bool = SaveSystem.delete_world(_world_id)
	_check("delete world removes dir recursively", world_deleted and not DirAccess.dir_exists_absolute(world_dir), world_dir)
	var char_a_path: String = SaveSystem.CHARACTERS_DIR + "/" + _char_a + ".json"
	var char_b_path: String = SaveSystem.CHARACTERS_DIR + "/" + _char_b + ".json"
	var char_deleted: bool = SaveSystem.delete_character(_char_a) and SaveSystem.delete_character(_char_b)
	_check("delete characters removes files", char_deleted and not FileAccess.file_exists(char_a_path) and not FileAccess.file_exists(char_b_path), "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

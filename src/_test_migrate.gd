extends Node
## 临时校验脚本（用后删除）：2D 存档迁移——tiles→涂刷 / 像素位置→世界坐标 / 背包 30→100 格 / 清空缓存

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	# 构造模拟 2D 存档（格式对齐 WorldGenerator/Main.apply_save_data）
	var tiles: Dictionary = {}
	for x in range(20, 40):
		for y in range(20, 40):
			tiles["(%d, %d)" % [x, y]] = {"type": "sand", "layer": 0}
	var inv_30: Array = []
	inv_30.resize(30)
	inv_30[0] = {"id": "item.wood", "name": "木头", "quantity": 7, "max_stack": 99}
	inv_30[1] = {"id": "item.stone", "name": "石头", "quantity": 3, "max_stack": 99}
	var hotbar: Array = [null, null, null, null, null, null, null, null, null, {"id": "item.wood", "name": "木头", "quantity": 2, "max_stack": 99}]
	GameManager.current_save_data = {
		"slot": 2,
		"player": {
			"position": [1600.0, 960.0],		# 2D 像素坐标 → 3D (50, 30)
			"current_health": 73,
			"hotbar_index": 4,
			"inventory": inv_30,
			"hotbar": hotbar,
			"appearance": {"skin_color": "#3366cc", "upper_color": "#ffaa00", "hairstyle": 3},
		},
		"world": {
			"seed": 777,
			"tiles": tiles,
			"spawn_point": Vector2(30, 30),
			"size": 512,
		},
	}
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_run_checks()


func _run_checks() -> void:
	var player: Player3D = _main.player
	var world: TerrainWorld = _main.terrain_world

	# ① 种子迁移
	_check("seed migrated", world.world_seed == 777, "seed=%d" % world.world_seed)

	# ② tiles→涂刷：(20..39, 20..39) 都应是沙地
	var paint_idx: int = 2		# sand
	var all_sand: bool = true
	for probe in [Vector2(20.5, 20.5), Vector2(30, 30), Vector2(39.5, 39.5)]:
		var chunk: TerrainChunk = world.get_chunk(world._chunk_coords_at(probe.x, probe.y))
		if chunk == null:
			continue
		var lx: int = clampi(int(floor(probe.x)) % 32, 0, 31)
		var lz: int = clampi(int(floor(probe.y)) % 32, 0, 31)
		if int(chunk.paint[lz * TerrainChunk.VERTS + lx]) != paint_idx:
			all_sand = false
	_check("tiles migrated to sand paint", all_sand, "")
	# 迁移区外恢复为「按基础高度推导的默认涂刷」（数据驱动，非固定草地）
	var outside: TerrainChunk = world.get_chunk(Vector2i(0, 0))
	var expected_default: int = world.default_paint_for_height(world.get_base_height(16, 16))
	var outside_default: bool = int(outside.paint[16 * TerrainChunk.VERTS + 16]) == expected_default
	_check("outside region default paint", outside_default, "paint=%d expected=%d" % [int(outside.paint[16 * TerrainChunk.VERTS + 16]), expected_default])

	# ③ 位置迁移：像素 (1600, 960) → 世界 (50, 30)
	var px_ok: bool = absf(player.global_position.x - 50.0) < 1.0 and absf(player.global_position.z - 30.0) < 1.0
	_check("position migrated from px", px_ok, str(player.global_position))

	# ④ 背包迁移：30 格补齐 100，物品在位
	_check("inventory migrated to 100 slots", player.inv.inventory.size() == 100, "size=%d" % player.inv.inventory.size())
	_check("items restored", player.get_item_count("item.wood") == 9 and player.get_item_count("item.stone") == 3, "wood=%d stone=%d" % [player.get_item_count("item.wood"), player.get_item_count("item.stone")])
	_check("hotbar migrated", player.inv.hotbar[9] is Dictionary and int(player.inv.hotbar[9].get("quantity", 0)) == 2, "")
	_check("hotbar index migrated", player.inv.hotbar_index == 4, "idx=%d" % player.inv.hotbar_index)

	# ⑤ HP 迁移
	_check("hp migrated", is_equal_approx(player.hp, 73.0), "hp=%.0f" % player.hp)

	# ⑥ 外观迁移：#3366cc 皮肤色
	var model: CharacterModel = player.get_model()
	_check("appearance migrated from 2D format", is_equal_approx(model._skin_mat.albedo_color.r, 0.2) and is_equal_approx(model._skin_mat.albedo_color.b, 0.8), str(model._skin_mat.albedo_color))
	_check("hairstyle migrated", int(model.appearance.get("hairstyle", 0)) == 3, "")

	# ⑦ 迁移缓存已清空（不重复消费）
	_check("save cache cleared", GameManager.current_save_data.is_empty(), "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

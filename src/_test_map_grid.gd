extends Node
## 临时校验脚本（用后删除）：地图网格（肥力/湿度/占用/持久化）+ 批量建造（绿/灰/红/批量落成）

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("map_grid")
	SaveSystem.save_character({
		"char_id": "char_grid_test", "name": "网格测试", "created_at": 1,
		"appearance": {}, "attributes": {}, "skills": [],
	})
	SaveSystem.save_world_meta("world_grid_test", {
		"world_name": "网格测试世界", "seed": 7, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character("char_grid_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_grid_test")
	GameManager.current_world_meta["world_id"] = "world_grid_test"
	GameManager.current_world_meta["creative_mode"] = true
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	await _run_checks()


func _clear_nearby_entities() -> void:
	for group in ["world_props", "buildings3d", "npc3d"]:
		for node in get_tree().get_nodes_in_group(group):
			node.queue_free()
	await get_tree().process_frame


func _find_flat_start(data: Dictionary, length: int) -> Vector2i:
	## 在出生点附近找一条沿 +X 的连续可建造线
	var origin: Vector3 = _main.player.global_position
	for radius in range(3, 16):
		for angle_deg in range(0, 360, 20):
			var angle: float = deg_to_rad(float(angle_deg))
			var x: float = floorf(origin.x + cos(angle) * float(radius)) + 0.5
			var z: float = floorf(origin.z + sin(angle) * float(radius)) + 0.5
			var ok: bool = true
			for i in length:
				var cell: Vector2i = Vector2i(int(floor(x)) + i, int(floor(z)))
				if not _main._can_place_at(_main.map_grid.cell_to_world(cell), data, 0.0):
					ok = false
					break
			if ok:
				return Vector2i(int(floor(x)), int(floor(z)))
	return Vector2i(-9999, -9999)


func _run_checks() -> void:
	await _clear_nearby_entities()
	var grid: MapGrid = _main.map_grid
	var player: Player3D = _main.player
	_check("map grid exists", grid != null, "")

	# ① 逐格属性（肥力 0-100 / 湿度 0-250 制 / 保水度 0-100 / 污染度，确定性生成）
	var cell: Vector2i = Vector2i(18, 18)
	var info: Dictionary = grid.get_cell_info(grid.cell_center_2d(cell).x, grid.cell_center_2d(cell).y)
	var fert: float = float(info.get("fertility", -1.0))
	var moist: float = float(info.get("moisture", -1.0))
	var ret: float = float(info.get("water_retention", -1.0))
	var poll: float = float(info.get("pollution", -1.0))
	_check("cell has full attributes", fert >= 0.0 and fert <= 100.0 and moist >= 0.0 and moist <= 250.0
		and ret >= 0.0 and ret <= 100.0 and poll >= 0.0,
		"fert=%.1f moist=%.1f ret=%.1f poll=%.1f" % [fert, moist, ret, poll])
	_check("cell attributes deterministic", is_equal_approx(grid.get_fertility_cell(cell), fert)
		and is_equal_approx(grid.get_moisture_cell(cell), moist)
		and is_equal_approx(grid.get_water_retention_cell(cell), ret)
		and is_equal_approx(grid.get_pollution_cell(cell), poll), "")

	# ② 属性修改 + 快照往返（v2：含保水度/污染度）
	grid.set_fertility_cell(cell, 12.3)
	grid.set_moisture_cell(cell, 45.6)
	grid.set_water_retention_cell(cell, 95.0)
	grid.set_pollution_cell(cell, 7.5)
	var snapshot: Dictionary = grid.get_save_snapshot()
	_check("snapshot stores overrides", (snapshot.get("cells", []) as Array).size() >= 1, str(snapshot))
	var grid2: MapGrid = MapGrid.new()
	grid2.setup(_main.terrain_world, 7)
	grid2.restore_from_snapshot(snapshot)
	_check("override restored", is_equal_approx(grid2.get_fertility_cell(cell), 12.3)
		and is_equal_approx(grid2.get_moisture_cell(cell), 45.6)
		and is_equal_approx(grid2.get_water_retention_cell(cell), 95.0)
		and is_equal_approx(grid2.get_pollution_cell(cell), 7.5), "")
	grid2.free()

	# ③ 建筑按网格占地：放置 → 占用；拆除 → 释放
	var wall: Dictionary = DataRegistry.get_data("buildings", "building.wall")
	var wall_cell: Vector2i = _find_flat_start(wall, 1)
	_check("found wall cell", wall_cell.x > -999, str(wall_cell))
	var wall_pos: Vector3 = grid.cell_to_world(wall_cell)
	_check("grid free before build", grid.get_occupant(wall_cell) == "", "")
	_check("wall placed", _main.try_place_building(wall, wall_pos, 0.0), "")
	_check("grid occupied after build", grid.get_occupant(wall_cell) == "building.wall", grid.get_occupant(wall_cell))
	var wall_node: BuildingProp = null
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if node is BuildingProp and str((node as BuildingProp).building_data.get("id", "")) == "building.wall":
			wall_node = node
			break
	_main._on_building_destroyed(wall_node)
	_check("grid freed after demolish", grid.get_occupant(wall_cell) == "", grid.get_occupant(wall_cell))

	# ④ 占地格数：2×1 工作台（yaw 0 → 2 格；yaw 90° → 2 格，位置不同）
	var bench: Dictionary = DataRegistry.get_data("buildings", "building.workbench")
	var bench_anchor: Vector3 = grid.cell_to_world(Vector2i(20, 20))
	var bench_pos_0: Vector3 = _main._snap_build_position(bench_anchor, bench, 0.0)
	var bench_pos_90: Vector3 = _main._snap_build_position(bench_anchor, bench, PI * 0.5)
	var bench_cells_0: Array = _main.building_cells_for(bench_pos_0, bench, 0.0)
	var bench_cells_90: Array = _main.building_cells_for(bench_pos_90, bench, PI * 0.5)
	_check("2x1 footprint = 2 cells", bench_cells_0.size() == 2, "n=%d %s" % [bench_cells_0.size(), str(bench_cells_0)])
	_check("rotated 2x1 still 2 cells", bench_cells_90.size() == 2, "n=%d %s" % [bench_cells_90.size(), str(bench_cells_90)])
	_check("rotation changes occupied cells", bench_cells_0 != bench_cells_90, str(bench_cells_0) + " vs " + str(bench_cells_90))

	# ⑤ 批量建造：木篱笆 batch_build，材料按顺序绿/灰，非法格单独红色
	var fence: Dictionary = DataRegistry.get_data("buildings", "building.fence_wood")
	_check("fence has batch_build", bool(fence.get("batch_build", false)), "")
	GameManager.current_world_meta["creative_mode"] = false
	player.set_creative_mode(false)		# 同步玩家侧标记（创意模式关闭后材料真实扣除）
	player.consume_item("item.wood", player.get_item_count("item.wood"))
	player.add_item("item.wood", 6)		# 每段 3 木材 → 2 段可建
	var start: Vector2i = _find_flat_start(fence, 5)
	_check("found batch line", start.x > -999, str(start))
	_main._set_build_mode(true)
	_main._on_build_entry_pressed("building.fence_wood")
	_check("batch placement active", _main._placement_active and _main._placement_batch, "")
	_main._placement_base = grid.cell_to_world(start)
	_main._update_placement_validity()
	_main._placement_begin_drag()
	_check("batch drag started", _main._placement_dragging, "")
	_main._batch_end = Vector2i(start.x + 4, start.y)
	_main._refresh_batch_previews()
	_check("line fills 5 ghosts", _main._batch_cells.size() == 5 and _main._batch_previews.size() >= 5,
		"cells=%d" % _main._batch_cells.size())
	var states: Array = _main._batch_states
	_check("first two green (materials)", int(states[0]) == 1 and int(states[1]) == 1, str(states))
	_check("rest gray (materials)", int(states[2]) == 2 and int(states[3]) == 2 and int(states[4]) == 2, str(states))
	# 中间一格被占用 → 只有该格红色
	var blocked_cell: Vector2i = Vector2i(start.x + 2, start.y)
	grid.occupy_cells([blocked_cell], "test.blocker")
	_main._placement_dragging = true
	_main._refresh_batch_previews()
	states = _main._batch_states
	_check("middle blocked cell is red only", int(states[2]) == 0 and int(states[0]) == 1 and int(states[4]) == 2, str(states))
	grid.free_cells([blocked_cell])
	# 给足材料 → 全绿，松手批量落成 5 段
	player.add_item("item.wood", 9)
	_main._refresh_batch_previews()
	_check("all green with enough materials", int(_main._batch_states[4]) == 1, str(_main._batch_states))
	_main._placement_confirm()
	for i in 30:
		await get_tree().process_frame
	var fence_count: int = 0
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if node is BuildingProp and str((node as BuildingProp).building_data.get("id", "")) == "building.fence_wood":
			fence_count += 1
	_check("batch built 5 fences", fence_count == 5, "count=%d" % fence_count)
	var occupied: int = 0
	for i in 5:
		if grid.get_occupant(Vector2i(start.x + i, start.y)) == "building.fence_wood":
			occupied += 1
	_check("batch occupies 5 cells", occupied == 5, "occupied=%d" % occupied)
	_check("batch consumed wood", player.get_item_count("item.wood") == 0, "wood=%d" % player.get_item_count("item.wood"))
	_check("build mode ends after batch", not _main.build_mode and not _main._placement_active, "")

	# ⑥ 出售模式：返还全部建造材料（命令与征服式）
	var sell_start: Vector2i = _find_flat_start(wall, 1)
	if sell_start.x > -999:
		player.add_item("item.wood", int(wall.get("material_cost", [])[0].get("count", 5)))
		var wood_before_build: int = player.get_item_count("item.wood")
		var sell_pos: Vector3 = grid.cell_to_world(sell_start)
		var placed_ok: bool = _main.try_place_building(wall, sell_pos, 0.0)
		var sell_node: BuildingProp = null
		for node in get_tree().get_nodes_in_group("buildings3d"):
			if node is BuildingProp and (node as BuildingProp).global_position.distance_to(sell_pos) < 0.2 \
					and str((node as BuildingProp).building_data.get("id", "")) == "building.wall":
				sell_node = node
				break
		var wood_after_build: int = player.get_item_count("item.wood")
		_main._on_sell_toggled(true)
		_main._sell_building(sell_node)
		await get_tree().process_frame
		_check("sell refunds full cost", placed_ok and player.get_item_count("item.wood") == wood_before_build,
			"before=%d after_build=%d after_sell=%d" % [wood_before_build, wood_after_build, player.get_item_count("item.wood")])
		_check("sell removes building", not is_instance_valid(sell_node) or sell_node.is_queued_for_deletion(), "")
		_check("sell frees grid", grid.get_occupant(sell_start) == "", grid.get_occupant(sell_start))

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

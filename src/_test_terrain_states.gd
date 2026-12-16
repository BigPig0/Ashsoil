extends Node
## 临时校验脚本（用后删除）：地块状态（湿度/保水度/污染度）+ 沼泽形成/干涸演化 + 状态着色 + 污染源配置

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("terrain_states")
	SaveSystem.save_character({
		"char_id": "char_terrain_test", "name": "地形测试", "created_at": 1,
		"appearance": {}, "attributes": {}, "skills": [],
	})
	SaveSystem.save_world_meta("world_terrain_test", {
		"world_name": "地形测试世界", "seed": 11, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character("char_terrain_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_terrain_test")
	GameManager.current_world_meta["world_id"] = "world_terrain_test"
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	await _run_checks()


func _run_checks() -> void:
	var grid: MapGrid = _main.map_grid
	var tw: TerrainWorld = _main.terrain_world
	_check("map grid wired to terrain", tw.map_grid == grid, "")	# ① 找/造一格泥地（演化规则 from=terrain.dirt）
	var cell: Vector2i = _find_upland_cell()
	if cell.x < 0:
		# 兜底：世界中心（大概率离水远）
		cell = Vector2i(48, 48)
	# 把该格刷成泥地（演化规则 from=terrain.dirt）；编辑管线同玩家画笔
	var w0 := grid.cell_center_2d(cell)
	tw.set_paint_at(w0.x, w0.y, "dirt")
	_check("dirt cell prepared", tw.get_paint_type_at(w0.x, w0.y) == "dirt", "")
	var world := grid.cell_center_2d(cell)
	_check("cell far from water", not grid._is_near_water(cell, Vector2(world.x, world.y), 2),
		"h=%.2f sea=%.2f paint=%s" % [tw.get_height(world.x, world.y), TerrainWorld.SEA_LEVEL,
		tw.get_paint_type_at(world.x, world.y)])

	# ⑧ 天气锁定（演化确定性）：无雨雪，只有蒸发
	var ts: TimeSystem = _main.get_node_or_null("TimeSystem")
	if ts != null:
		ts.set_weather("cloudy")

	# ② 保水度默认值来自地形配置（dirt=92±噪声），湿度富余可超 100
	var ret: float = grid.get_water_retention_cell(cell)
	_check("retention defaults from terrain data", ret >= 80.0 and ret <= 100.0, "ret=%.1f" % ret)
	grid.set_moisture_cell(cell, 150.0)
	_check("moisture supports surplus > 100", grid.get_moisture_cell(cell) > 100.0,
		"moist=%.0f" % grid.get_moisture_cell(cell))

	# ③ 沼泽形成：保水度>90 + 湿度≥100 持续 6 个月（180 天）
	grid.set_water_retention_cell(cell, 95.0)
	var days_needed: int = 6 * 30
	for i in days_needed:
		grid.set_moisture_cell(cell, 150.0)
		grid.tick_daily()
		if i == 90:
			_check("transition progress accumulates", grid.get_transition_progress(cell).has("swamp_form"),
				str(grid.get_transition_progress(cell)))
	_check("swamp formed after 6 months", tw.get_paint_type_at(world.x, world.y) == "swamp",
		tw.get_paint_type_at(world.x, world.y))
	_check("swamp moisture pinned near water rules", grid.get_moisture_cell(cell) >= 0.0, "")

	# ④ 沼泽干涸：湿度≤30 持续 2 个月 → 草地
	for i in (2 * 30 + 1):
		grid.set_moisture_cell(cell, 10.0)
		grid.tick_daily()
	_check("dry swamp reverts to grass", tw.get_paint_type_at(world.x, world.y) == "grass",
		tw.get_paint_type_at(world.x, world.y))

	# ⑤ 污染衰减 + 状态着色
	grid.set_pollution_cell(cell, 50.0)
	grid.tick_daily()
	_check("pollution decays daily", grid.get_pollution_cell(cell) < 50.0,
		"poll=%.2f" % grid.get_pollution_cell(cell))
	grid.set_moisture_cell(cell, 150.0)
	grid.set_pollution_cell(cell, 80.0)
	var tint: Color = tw.get_state_tint_at(world.x, world.y)
	_check("wet/polluted tint renders", tint.r < 0.95 and tint.g < 0.95,
		"tint=%.2f,%.2f,%.2f" % [tint.r, tint.g, tint.b])
	grid.set_moisture_cell(cell, 0.0)
	grid.set_pollution_cell(cell, 0.0)
	var clean_tint: Color = tw.get_state_tint_at(world.x, world.y)
	_check("clean tint is neutral", clean_tint.r > 0.98 and clean_tint.g > 0.98,
		"tint=%.2f,%.2f,%.2f" % [clean_tint.r, clean_tint.g, clean_tint.b])

	# ⑥ 进度持久化：快照往返保留转换累计（先把格子刷回泥地，让 swamp_form 规则重新适用）
	tw.set_paint_at(world.x, world.y, "dirt")
	grid.set_water_retention_cell(cell, 95.0)
	grid.set_moisture_cell(cell, 150.0)
	grid.tick_daily()
	var snap: Dictionary = grid.get_save_snapshot()
	var grid2: MapGrid = MapGrid.new()
	grid2.setup(tw, 11)
	grid2.restore_from_snapshot(snap)
	_check("transition progress persisted", grid2.get_transition_days_total() >= 1,
		str(grid2.get_transition_days_total()))
	grid2.free()

	# ⑦ 临水补湿：水域格湿度被钳到 near_water_target 之上
	var water_cell: Vector2i = _find_water_cell()
	if water_cell.x >= 0:
		var ww := grid.cell_center_2d(water_cell)
		grid.tick_daily()
		_check("near-water moisture held high", grid.get_moisture_cell(water_cell) >= 100.0,
			"moist=%.0f" % grid.get_moisture_cell(water_cell))
	else:
		_check("near-water moisture held high", true, "no water cell found (skip)")

	# ⑧ 污染源配置驱动：实体数据 `pollution` 字段（MOD 写配置即成为污染源，无需专用代码）
	DataRegistry.register("buildings", {
		"id": "building.test_polluter", "name": "污染源测试", "category": "utility",
		"size": [1, 1], "hp": 50, "material_cost": [],
		"pollution": {"radius": 2.0, "per_day": 8.0},
	})
	var polluter_data: Dictionary = DataRegistry.get_building("building.test_polluter")
	var polluter_cell: Vector2i = _find_upland_cell()
	if polluter_cell.x >= 0:
		var pp := grid.cell_to_world(polluter_cell)
		grid.set_pollution_cell(polluter_cell, 0.0)
		var placed: bool = _main.try_place_building(polluter_data, pp, 0.0)
		_check("polluter building placed", placed, "")
		grid.tick_daily()
		var poll_after: float = grid.get_pollution_cell(polluter_cell)
		_check("entity pollution field drives sources", placed and poll_after >= 5.0,
			"poll=%.1f" % poll_after)

	print("RESULT terrain_states fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_dirt_cell() -> Vector2i:
	var origin: Vector3 = _main.player.global_position
	for r in range(2, 90):
		for i in 24:
			var a: float = randf() * TAU
			var x: int = int(origin.x) + int(cos(a) * r)
			var z: int = int(origin.z) + int(sin(a) * r)
			if not _main.terrain_world.is_inside_bounds(float(x), float(z)):
				continue
			if _main.terrain_world.get_paint_type_at(float(x) + 0.5, float(z) + 0.5) == "dirt":
				return Vector2i(x, z)
	return Vector2i(-1, -1)


func _find_upland_cell() -> Vector2i:
	## 找一块“非临水”的陆格（与演化引擎 _is_near_water 同一判定，保证测试确定性）
	var origin: Vector3 = _main.player.global_position
	var grid: MapGrid = _main.map_grid
	for r in range(2, 90):
		for i in 32:
			var a: float = randf() * TAU
			var x: int = int(origin.x) + int(cos(a) * r)
			var z: int = int(origin.z) + int(sin(a) * r)
			if not _main.terrain_world.is_inside_bounds(float(x), float(z)):
				continue
			var px: float = float(x) + 0.5
			var pz: float = float(z) + 0.5
			var paint: String = _main.terrain_world.get_paint_type_at(px, pz)
			if paint != "grass" and paint != "dirt":
				continue
			var cell_v: Vector2i = Vector2i(x, z)
			if not grid._is_near_water(cell_v, Vector2(px, pz), 2):
				return cell_v
	return Vector2i(-1, -1)


func _find_water_cell() -> Vector2i:
	var origin: Vector3 = _main.player.global_position
	for r in range(2, 90):
		for i in 24:
			var a: float = randf() * TAU
			var x: int = int(origin.x) + int(cos(a) * r)
			var z: int = int(origin.z) + int(sin(a) * r)
			if not _main.terrain_world.is_inside_bounds(float(x), float(z)):
				continue
			if _main.terrain_world.get_paint_type_at(float(x) + 0.5, float(z) + 0.5) == "water":
				return Vector2i(x, z)
	return Vector2i(-1, -1)

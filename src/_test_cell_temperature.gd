extends Node
## 单元格温度系统回归：每格独立温度 / 外部气温基准 / 石头响应更快更极端 / 高湿变化更慢 /
## 热天蒸发降温 / 水体降温 / 浅水(-10°C)与深水(-50°C)结冰 / 角色·单位·作物按所在格结算

var _main: Main3D = null
var _ct: CellTemperatureSystem = null
var _tw: TerrainWorld = null
var _grid: MapGrid = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("cell_temperature")
	SaveSystem.save_character({
		"char_id": "char_ct_test", "name": "温度测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_ct_test", {
		"world_name": "单元格温度测试世界", "seed": 37, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character("char_ct_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_ct_test")
	GameManager.current_world_meta["world_id"] = "world_ct_test"
	GameManager.current_world_meta["creative_mode"] = true
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	await _run_checks()
	print("RESULT cell_temperature fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_cells() -> Dictionary:
	var bounds: Vector2i = _tw.world_bounds
	var max_x: int = mini(bounds.x, 128)
	var max_z: int = mini(bounds.y, 128)
	var grass: Array[Vector2i] = []
	var stone: Array[Vector2i] = []
	var shallow: Vector2i = Vector2i(-1, -1)
	var deep: Vector2i = Vector2i(-1, -1)
	var shallow_depth: float = float(_ct._cfg.get("water", {}).get("shallow_depth_m", 2.0))
	for z in range(0, max_z):
		for x in range(0, max_x):
			var wx: float = float(x) + 0.5
			var wz: float = float(z) + 0.5
			var h: float = _tw.get_height(wx, wz)
			var depth: float = TerrainWorld.SEA_LEVEL - h
			if depth > 0.1:
				if depth <= shallow_depth and shallow.x < 0:
					shallow = Vector2i(x, z)
				elif depth > shallow_depth + 0.5 and deep.x < 0:
					deep = Vector2i(x, z)
				continue
			if h < TerrainWorld.SEA_LEVEL + 1.0:
				continue
			var paint: String = _tw.get_paint_type_at(wx, wz)
			if paint == "grass" and grass.size() < 10:
				grass.append(Vector2i(x, z))
			elif paint == "stone" and stone.size() < 2:
				stone.append(Vector2i(x, z))
	return {"grass": grass, "stone": stone, "shallow": shallow, "deep": deep}


func _find_open_water() -> Vector2i:
	## 找一块周围 5×5 全是水面的开阔水域（用于冰面行走测试，避免几步就走上岸）
	var bounds: Vector2i = _tw.world_bounds
	var max_x: int = mini(bounds.x, 128) - 2
	var max_z: int = mini(bounds.y, 128) - 2
	for z in range(2, max_z):
		for x in range(2, max_x):
			var all_water: bool = true
			for dz in range(-2, 3):
				for dx in range(-2, 3):
					if TerrainWorld.SEA_LEVEL - _tw.get_height(float(x + dx) + 0.5, float(z + dz) + 0.5) < 0.6:
						all_water = false
						break
				if not all_water:
					break
			if all_water:
				return Vector2i(x, z)
	return Vector2i(-1, -1)


func _reset_cell(cell: Vector2i, base_air: float) -> float:
	_ct.invalidate_cell(cell)
	_ct.set_air_temperature_override(base_air)
	return _ct.get_temperature_cell(cell)


func _run_checks() -> void:
	# ① 配置与系统挂载
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.cell_temperature")
	var cfg: Dictionary = cfg_v if cfg_v is Dictionary else {}
	_check("cell temperature config loaded", not cfg.is_empty() and bool(cfg.get("enabled", false))
		and (cfg.get("terrain_thermal", {}) as Dictionary).has("stone")
		and is_equal_approx(float((cfg.get("water", {}) as Dictionary).get("shallow_freeze_c", 0.0)), -10.0)
		and is_equal_approx(float((cfg.get("water", {}) as Dictionary).get("deep_freeze_c", 0.0)), -50.0),
		str(cfg.keys()))
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	_ct = _main.cell_temperature
	_tw = _main.terrain_world
	_grid = _main.map_grid
	_check("main wires cell temperature system", _ct != null and _main.get_node_or_null("CellTemperature") == _ct
		and _grid.cell_temperature == _ct and _main.player.environment_temperature != 0.0, "")
	if _ct == null:
		return
	var cells: Dictionary = _find_cells()
	var grass_cells: Array = cells.get("grass", [])
	var stone_cells: Array = cells.get("stone", [])
	var shallow_cell: Vector2i = cells.get("shallow", Vector2i(-1, -1))
	var deep_cell: Vector2i = cells.get("deep", Vector2i(-1, -1))
	_check("test terrain has land/stone/shallow/deep cells", grass_cells.size() >= 4 and stone_cells.size() >= 1
		and shallow_cell.x >= 0 and deep_cell.x >= 0,
		"grass=%d stone=%d shallow=%s deep=%s" % [grass_cells.size(), stone_cells.size(), str(shallow_cell), str(deep_cell)])
	if grass_cells.size() < 4 or stone_cells.size() < 1 or shallow_cell.x < 0 or deep_cell.x < 0:
		return

	# ② 单元格独立温度 + 外部气温为全局基准
	var g0: Vector2i = grass_cells[0]
	_ct.set_air_temperature_override(20.0)
	_ct.invalidate_cell(g0)
	var t0: float = _ct.get_temperature_cell(g0)
	_ct.set_air_temperature_override(40.0)
	_ct.step(5.0)
	var t1: float = _ct.get_temperature_cell(g0)
	_check("cell warms toward external air baseline", absf(t0 - 20.0) < 4.0 and t1 > t0 + 3.0 and t1 < 45.0,
		"%.2f→%.2f" % [t0, t1])
	# 不同地表条件产生不同格温
	var wet_cell: Vector2i = grass_cells[1]
	_grid.set_moisture_cell(g0, 0.0)
	_grid.set_moisture_cell(wet_cell, 160.0)
	_ct.set_air_temperature_override(20.0)
	_ct.invalidate_cell(g0)
	_ct.invalidate_cell(wet_cell)
	_ct.get_temperature_cell(g0)
	_ct.get_temperature_cell(wet_cell)
	_ct.set_air_temperature_override(45.0)
	_ct.step(2.0)
	var dry_t: float = _ct.get_temperature_cell(g0)
	var wet_t: float = _ct.get_temperature_cell(wet_cell)
	_check("cells have distinct local temperatures (evaporation cooling wetter cooler)",
		dry_t > wet_t + 1.0 and wet_t >= 20.0,
		"dry=%.2f wet=%.2f" % [dry_t, wet_t])

	# ③ 高湿地块温度变化更慢（冷环境无蒸发干扰）
	var slow_cell: Vector2i = grass_cells[2]
	_grid.set_moisture_cell(wet_cell, 0.0)
	_grid.set_moisture_cell(slow_cell, 180.0)
	_ct.set_air_temperature_override(20.0)
	_ct.invalidate_cell(wet_cell)
	_ct.invalidate_cell(slow_cell)
	var dry_base: float = _ct.get_temperature_cell(wet_cell)
	var slow_base: float = _ct.get_temperature_cell(slow_cell)
	_ct.set_air_temperature_override(-20.0)
	_ct.step(2.0)
	var dry_cold: float = _ct.get_temperature_cell(wet_cell)
	var slow_cold: float = _ct.get_temperature_cell(slow_cell)
	_check("higher moisture changes temperature slower",
		absf(dry_cold - dry_base) > absf(slow_cold - slow_base) + 1.0,
		"dryΔ=%.2f slowΔ=%.2f" % [absf(dry_cold - dry_base), absf(slow_cold - slow_base)])

	# ④ 石头地区变化更快且更冷/更热
	var stone_cell: Vector2i = stone_cells[0]
	_grid.set_moisture_cell(g0, 0.0)
	_grid.set_moisture_cell(stone_cell, 0.0)
	_ct.set_air_temperature_override(20.0)
	_ct.invalidate_cell(g0)
	_ct.invalidate_cell(stone_cell)
	_ct.get_temperature_cell(g0)
	_ct.get_temperature_cell(stone_cell)
	_ct.set_air_temperature_override(45.0)
	_ct.step(2.0)
	var grass_hot: float = _ct.get_temperature_cell(g0)
	var stone_hot: float = _ct.get_temperature_cell(stone_cell)
	_check("stone heats faster and hotter", stone_hot > grass_hot + 2.0,
		"stone=%.2f grass=%.2f" % [stone_hot, grass_hot])
	_ct.set_air_temperature_override(20.0)
	_ct.invalidate_cell(g0)
	_ct.invalidate_cell(stone_cell)
	_ct.get_temperature_cell(g0)
	_ct.get_temperature_cell(stone_cell)
	_ct.set_air_temperature_override(-20.0)
	_ct.step(2.0)
	var grass_cold2: float = _ct.get_temperature_cell(g0)
	var stone_cold: float = _ct.get_temperature_cell(stone_cell)
	_check("stone cools faster and colder", stone_cold < grass_cold2 - 2.0,
		"stone=%.2f grass=%.2f" % [stone_cold, grass_cold2])

	# ⑤ 热天水中可以降温
	var water_cell: Vector2i = shallow_cell
	_ct.set_air_temperature_override(20.0)
	_ct.invalidate_cell(g0)
	_ct.invalidate_cell(water_cell)
	_ct.get_temperature_cell(g0)
	_ct.get_temperature_cell(water_cell)
	_ct.set_air_temperature_override(45.0)
	_ct.step(3.0)
	var land_hot: float = _ct.get_temperature_cell(g0)
	var water_hot: float = _ct.get_temperature_cell(water_cell)
	_check("water cools in hot weather", water_hot < land_hot - 2.0,
		"water=%.2f land=%.2f" % [water_hot, land_hot])

	# ⑥ 浅水低于 -10°C 结冰、深水低于 -50°C 结冰
	_ct.set_air_temperature_override(20.0)
	_ct.invalidate_cell(shallow_cell)
	_ct.invalidate_cell(deep_cell)
	_ct.get_temperature_cell(shallow_cell)
	_ct.get_temperature_cell(deep_cell)
	_ct.set_air_temperature_override(-15.0)
	_ct.step(30.0)
	var shallow_t: float = _ct.get_temperature_cell(shallow_cell)
	var deep_t: float = _ct.get_temperature_cell(deep_cell)
	_check("shallow water freezes below -10C while deep water does not",
		shallow_t <= -10.0 and _ct.is_water_frozen_cell(shallow_cell)
		and not _ct.is_water_frozen_cell(deep_cell) and deep_t > -50.0,
		"shallow=%.1f deep=%.1f" % [shallow_t, deep_t])
	_check("map grid exposes per-cell frozen/temperature info",
		bool(_grid.get_cell_info(float(shallow_cell.x) + 0.5, float(shallow_cell.y) + 0.5).get("frozen", false))
		and _grid.is_water_frozen(float(shallow_cell.x) + 0.5, float(shallow_cell.y) + 0.5)
		and is_equal_approx(_grid.get_temperature(float(shallow_cell.x) + 0.5, float(shallow_cell.y) + 0.5), shallow_t)
		and not _ct.is_water_frozen_cell(g0), "")
	_ct.set_air_temperature_override(-60.0)
	_ct.step(80.0)
	var deep_t2: float = _ct.get_temperature_cell(deep_cell)
	_check("deep water freezes below -50C", deep_t2 <= -50.0 and _ct.is_water_frozen_cell(deep_cell)
		and _ct.get_water_state_at(float(deep_cell.x) + 0.5, float(deep_cell.y) + 0.5) == "deep_frozen",
		"deep=%.1f" % deep_t2)
	_check("terrain exposes walkable frozen surface height/depth", is_equal_approx(
		_tw.get_walk_surface_height(float(deep_cell.x) + 0.5, float(deep_cell.y) + 0.5), TerrainWorld.SEA_LEVEL)
		and is_zero_approx(_tw.get_walk_water_depth(float(deep_cell.x) + 0.5, float(deep_cell.y) + 0.5)), "")

	# ⑥b 冰冻水面上可以行走：玩家站上冰面不游泳/不沉入水下，可横向移动；路行单位可在冰面行走
	_ct.set_air_temperature_override(-60.0)
	var ice_cell: Vector2i = _find_open_water()
	_check("open water area found for ice walk test", ice_cell.x >= 0, str(ice_cell))
	if ice_cell.x >= 0:
		var ice_pos: Vector3 = Vector3(float(ice_cell.x) + 0.5, TerrainWorld.SEA_LEVEL + 0.8, float(ice_cell.y) + 0.5)
		_check("open water freezes at extreme cold", _ct.is_water_frozen_at(ice_pos.x, ice_pos.z)
			or _ct.get_temperature_at_world(ice_pos) <= -10.0, "t=%.1f" % _ct.get_temperature_at_world(ice_pos))
		_main.player.set_creative_mode(false)
		_main.player.input_enabled = true
		_main.player.set_physics_process(true)
		_main.player.global_position = ice_pos
		_main.player.velocity = Vector3.ZERO
		_main.player._cam_yaw = 0.0
		await _wait_physics_frames(25)
		_check("player stands on frozen water instead of swimming",
			_main.player.is_on_ice and not _main.player.is_swimming
			and absf(_main.player.global_position.y - TerrainWorld.SEA_LEVEL) < 0.1,
			"on_ice=%s swim=%s y=%.2f" % [_main.player.is_on_ice, _main.player.is_swimming, _main.player.global_position.y])
		var ice_start: Vector3 = _main.player.global_position
		Input.action_press("move_right")
		await _wait_physics_frames(18)
		Input.action_release("move_right")
		var ice_walked: float = Vector2(_main.player.global_position.x - ice_start.x, _main.player.global_position.z - ice_start.z).length()
		_check("player walks across frozen ice surface",
			ice_walked > 0.15 and absf(_main.player.global_position.y - TerrainWorld.SEA_LEVEL) < 0.12
			and _main.player.is_on_ice and not _main.player.is_swimming,
			"moved=%.2f y=%.2f on_ice=%s swim=%s" % [ice_walked, _main.player.global_position.y,
				_main.player.is_on_ice, _main.player.is_swimming])
		# 路行 NPC 同样可在冰面站立/行走（Locomotion 允许 + 冰面支撑）
		var ice_npc_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.normal")
		var ice_npc: NPC3D = NPC3D.new()
		ice_npc.setup(ice_npc_data, _tw, _main.player)
		ice_npc.time_system = _main.time_system
		ice_npc.aggro_range = 100.0
		ice_npc.day_aggro_range = 100.0
		_main.add_child(ice_npc)
		ice_npc.global_position = Vector3(float(ice_cell.x) + 0.5, TerrainWorld.SEA_LEVEL + 0.5, float(ice_cell.y) + 0.5)
		await _wait_physics_frames(30)
		_check("walking NPC stands/walks on frozen ice",
			ice_npc.is_on_ice and absf(ice_npc.global_position.y - TerrainWorld.SEA_LEVEL) < 0.15
			and Locomotion.can_occupy(_tw, Locomotion.WALKING, float(ice_cell.x) + 0.5, float(ice_cell.y) + 0.5,
				Locomotion.mode_cfg(Locomotion.WALKING)),
			"on_ice=%s y=%.2f" % [ice_npc.is_on_ice, ice_npc.global_position.y])
		ice_npc.queue_free()

	# ⑦ 角色：environment_temperature 读取所在格温度
	_ct.set_air_temperature_override(25.0)
	_ct.step(200.0)
	var p_cell: Vector2i = g0
	_main.player.set_physics_process(false)
	_main.player.global_position = Vector3(float(p_cell.x) + 0.5, _tw.get_height(float(p_cell.x) + 0.5, float(p_cell.y) + 0.5) + 1.0, float(p_cell.y) + 0.5)
	await get_tree().process_frame
	await get_tree().process_frame
	var p_cell_temp: float = _ct.get_temperature_at_world(_main.player.global_position)
	_check("player environment temperature follows local cell",
		absf(_main.player.environment_temperature - p_cell_temp) < 0.5,
		"env=%.2f cell=%.2f" % [_main.player.environment_temperature, p_cell_temp])

	# ⑧ 作物：Main3D 种植的植株按所在格温度结算
	var crop_pos: Vector3 = Vector3(float(g0.x) + 0.5, 0.0, float(g0.y) + 0.5)
	var plot: WorldProp = _main.create_farm_plot(crop_pos)
	_main.try_plant_seed(plot, "item.wheat_seed")
	_check("planted crop reads local cell temperature", plot != null and plot.cell_temperature == _ct
		and absf(plot._current_outdoor_temperature() - _ct.get_temperature_at_world(plot.global_position)) < 0.5,
		"crop_t=%.2f cell_t=%.2f" % [plot._current_outdoor_temperature() if plot != null else -999.0,
			_ct.get_temperature_at_world(crop_pos)] if plot != null else "")
	if plot != null:
		plot.queue_free()

	# ⑨ 单位：所在格温度 + 极端格温伤害（全图单位统一走该温度）
	_ct.set_air_temperature_override(20.0)
	_ct.step(200.0)
	var npc_cell: Vector2i = grass_cells[3]
	var npc_pos: Vector3 = Vector3(float(npc_cell.x) + 0.5, _tw.get_height(float(npc_cell.x) + 0.5, float(npc_cell.y) + 0.5) + 0.5, float(npc_cell.y) + 0.5)
	var zombie_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	var npc: NPC3D = NPC3D.new()
	npc.setup(zombie_data, _tw, _main.player)
	npc.time_system = _main.time_system
	npc.max_hp = 500.0
	npc.hp = 500.0
	_main.add_child(npc)
	npc.global_position = npc_pos
	await _wait_physics_frames(40)
	var npc_cell_temp: float = _ct.get_temperature_at_world(npc.global_position)
	_check("unit environment temperature follows local cell",
		absf(npc.environment_temperature - npc_cell_temp) < 1.5,
		"unit=%.2f cell=%.2f" % [npc.environment_temperature, npc_cell_temp])
	_check("normal cell temperature causes no unit stress", npc.temperature_stress == "", npc.temperature_stress)
	# 极热环境伤害（提升外部气温并推进该格温度到阈值以上）
	_ct.set_air_temperature_override(110.0)
	_ct.step(40.0)
	_ct.invalidate_cell(npc_cell)
	await _wait_physics_frames(50)
	_check("extreme hot cell damages unit over time", npc.temperature_stress == "heat" and npc.hp < 500.0
		and npc.environment_temperature > float(_ct.get_unit_effects_cfg().get("heat_threshold_c", 55.0)),
		"stress=%s hp=%.2f temp=%.1f" % [npc.temperature_stress, npc.hp, npc.environment_temperature])
	npc.queue_free()
	_ct.clear_air_temperature_override()


func _wait_physics_frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

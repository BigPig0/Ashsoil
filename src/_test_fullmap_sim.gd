extends Node
## 回归测试：创建世界地形类型多选保证 / 全图分块多线程作物模拟 / 种植未发芽与条件发芽 /
## 作物自然死亡（成熟埋种不掉落、未成熟清空）/ 干旱应激 / 全图单位不休眠

var _main: Main3D = null
var _fails: int = 0
var _events: Array = []


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _on_death(data) -> void:
	if data is Dictionary:
		_events.append((data as Dictionary).duplicate(true))


func _ready() -> void:
	SaveSystem.use_test_storage("fullmap_sim")
	SaveSystem.save_character({
		"char_id": "char_fm_test", "name": "全图测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_fm_test", {
		"world_name": "全图模拟测试世界", "seed": 37, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [256, 256],
	})
	GameManager.current_character = SaveSystem.load_character("char_fm_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_fm_test")
	GameManager.current_world_meta["world_id"] = "world_fm_test"
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	await _run_checks()
	print("RESULT fullmap_sim fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _count_props_at(pos: Vector3, radius: float, crop_only: bool = true) -> Array:
	var out: Array = []
	for node in get_tree().get_nodes_in_group("world_props"):
		if not (node is WorldProp):
			continue
		var p: WorldProp = node as WorldProp
		if crop_only and p.kind != WorldProp.Kind.CROP:
			continue
		if Vector2(p.global_position.x - pos.x, p.global_position.z - pos.z).length() <= radius:
			out.append(p)
	return out


func _run_checks() -> void:
	# ① 配置：可选地形类型 6 种 + i18n + 地图模拟配置
	var terrain_v = DataRegistry.get_data("worldgen", "worldgen.terrain")
	var fr_v = (terrain_v as Dictionary).get("feature_regions", {}) if terrain_v is Dictionary else {}
	var tdefs: Array = (fr_v as Dictionary).get("types", []) if fr_v is Dictionary else []
	var tids: Array = []
	var i18n_ok: bool = true
	for td_v in tdefs:
		if td_v is Dictionary:
			var tid: String = str((td_v as Dictionary).get("id", ""))
			tids.append(tid)
			var nk: String = str((td_v as Dictionary).get("name_key", ""))
			if nk.is_empty() or I18nManager.t(nk) == nk:
				i18n_ok = false
	_check("6 selectable terrain types configured", tdefs.size() == 6
		and tids.has("mountains") and tids.has("rainforest") and tids.has("desert")
		and tids.has("coast") and tids.has("island") and tids.has("archipelago"), str(tids))
	_check("terrain type names translated", i18n_ok, "")
	var sim_cfg = DataRegistry.get_data("worldgen", "worldgen.map_simulation")
	_check("map simulation config exists", sim_cfg is Dictionary and bool((sim_cfg as Dictionary).get("enabled", false))
		and float((sim_cfg as Dictionary).get("tick_seconds", 0.0)) > 0.0, str(sim_cfg))

	# ② 世界创建 UI：6 个地形多选框 + 配置/元数据携带 + 语言切换保留
	var ui: WorldCreationUI3D = WorldCreationUI3D.new()
	add_child(ui)
	ui.open()
	_check("world creation has 6 terrain checkboxes", ui._terrain_checks.size() == 6
		and ui._terrain_checks.has("rainforest") and ui._terrain_checks.has("island"), str(ui._terrain_checks.keys()))
	(ui._terrain_checks["rainforest"] as CheckBox).button_pressed = true
	(ui._terrain_checks["island"] as CheckBox).button_pressed = true
	(ui._terrain_checks["desert"] as CheckBox).button_pressed = true
	var cfg: Dictionary = ui._build_config()
	_check("world config carries selected terrain types", (cfg.get("terrain_types", []) as Array).has("rainforest")
		and (cfg.get("terrain_types", []) as Array).has("island") and (cfg.get("terrain_types", []) as Array).has("desert"),
		str(cfg.get("terrain_types", [])))
	var snap: Dictionary = ui._snapshot_form()
	_check("form snapshot keeps terrain types", (snap.get("terrain_types", []) as Array).size() == 3, str(snap.get("terrain_types", [])))
	ui.queue_free()

	# ③ 强制地形区域：每种被选类型保证至少一块区域且自然接口可感知
	var all_types: Array = ["mountains", "rainforest", "desert", "coast", "island", "archipelago"]
	var tw: TerrainWorld = TerrainWorld.new()
	tw.set_world_seed(37)
	tw.world_bounds = Vector2i(256, 256)
	tw.set_terrain_types(all_types)
	tw.get_terrain_pipeline()
	var missing: Array = []
	for tid2 in all_types:
		if not tw.has_feature_region(str(tid2)):
			missing.append(tid2)
	_check("every selected terrain type has a region", missing.is_empty(), str(missing))
	# 各类型自然表现：山区高地 / 雨林气候+高森林因子 / 沙漠气候 / 海滨有陆有海 / 岛屿陆地 / 群岛多岛
	var m_center: Vector2 = tw.get_feature_region_center("mountains")
	_check("mountains region rises high", tw.get_base_height(int(m_center.x), int(m_center.y)) > TerrainWorld.SEA_LEVEL + 4.5,
		"h=%.1f" % tw.get_base_height(int(m_center.x), int(m_center.y)))
	var r_center: Vector2 = tw.get_feature_region_center("rainforest")
	_check("rainforest region is rainforest with dense trees", tw.get_climate_at(r_center.x, r_center.y) == "rainforest"
		and tw.get_forest_factor_at(r_center.x, r_center.y) > 0.5,
		"cl=%s ff=%.2f" % [tw.get_climate_at(r_center.x, r_center.y), tw.get_forest_factor_at(r_center.x, r_center.y)])
	var d_center: Vector2 = tw.get_feature_region_center("desert")
	_check("desert region is desert", tw.get_climate_at(d_center.x, d_center.y) == "desert", "")
	var c_center: Vector2 = tw.get_feature_region_center("coast")
	var coast_land: bool = false
	var coast_water: bool = false
	for oz in range(-20, 21, 2):
		for ox in range(-20, 21, 2):
			var cx: float = c_center.x + float(ox)
			var cz: float = c_center.y + float(oz)
			if tw.get_terrain_feature_at(cx, cz) != "coast":
				continue
			var ch: float = tw.get_base_height(int(floor(cx)), int(floor(cz)))
			if ch >= TerrainWorld.SEA_LEVEL + 0.4:
				coast_land = true
			if ch < TerrainWorld.SEA_LEVEL - 0.3:
				coast_water = true
	_check("coast region has both land and sea", coast_land and coast_water, "land=%s water=%s" % [coast_land, coast_water])
	var i_center: Vector2 = tw.get_feature_region_center("island")
	_check("island region center is island land", tw.get_base_height(int(i_center.x), int(i_center.y)) >= TerrainWorld.SEA_LEVEL + 0.8
		and tw.is_island_land(i_center.x, i_center.y), "h=%.1f" % tw.get_base_height(int(i_center.x), int(i_center.y)))
	var a_center: Vector2 = tw.get_feature_region_center("archipelago")
	var arch_land: int = 0
	var arch_water: int = 0
	for oz2 in range(-20, 21, 2):
		for ox2 in range(-20, 21, 2):
			var ax: float = a_center.x + float(ox2)
			var az: float = a_center.y + float(oz2)
			if tw.get_terrain_feature_at(ax, az) != "archipelago":
				continue
			var ah: float = tw.get_base_height(int(floor(ax)), int(floor(az)))
			if ah >= TerrainWorld.SEA_LEVEL + 0.6:
				arch_land += 1
			elif ah < TerrainWorld.SEA_LEVEL - 0.3:
				arch_water += 1
	_check("archipelago region has multiple islands and sea", arch_land >= 4 and arch_water >= 4,
		"land=%d water=%d" % [arch_land, arch_water])
	# 确定性 + 未选时不生成
	var tw_same: TerrainWorld = TerrainWorld.new()
	tw_same.set_world_seed(37)
	tw_same.world_bounds = Vector2i(256, 256)
	tw_same.set_terrain_types(all_types)
	_check("feature regions deterministic", tw_same.get_feature_region_center("island").distance_to(i_center) < 0.01
		and is_equal_approx(tw_same.get_base_height(int(i_center.x), int(i_center.y)), tw.get_base_height(int(i_center.x), int(i_center.y))), "")
	tw_same.free()
	var tw_none: TerrainWorld = TerrainWorld.new()
	tw_none.set_world_seed(37)
	tw_none.world_bounds = Vector2i(256, 256)
	_check("no feature region when none selected", not tw_none.has_feature_region("island"), "")
	tw_none.free()
	tw.free()
	var meta_test: Dictionary = GameManager.create_new_world({
		"world_name": "地形元数据测试", "seed_str": "fm_meta_test", "world_size": Vector2(128, 128),
		"terrain_types": ["island", "rainforest", "island"],
	})
	_check("world meta stores selected terrain types", meta_test.get("terrain_types", []) == ["island", "rainforest"],
		str(meta_test.get("terrain_types", [])))

	# ④ 主场景 + 全图作物分块模拟
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_fm_test")
	GameManager.current_world_meta["world_id"] = "world_fm_test"
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	_check("main has map crop simulation", _main.map_crop_sim != null and _main.map_crop_sim.is_enabled(), "")
	var sim: MapCropSimulation = _main.map_crop_sim
	if sim == null:
		return
	for wait_i in 360:
		if sim.get_pending_gen_count() <= 0:
			break
		await get_tree().process_frame
	_check("full map crop data generated across chunks", sim.get_pending_gen_count() == 0 and sim.get_sim_chunk_count() > 0
		and sim.get_total_record_count() > 0,
		"pending=%d chunks=%d records=%d" % [sim.get_pending_gen_count(), sim.get_sim_chunk_count(), sim.get_total_record_count()])
	# 找一个远离玩家且含作物记录的区块
	var far_coords: Vector2i = Vector2i(-9999, -9999)
	var far_rec_count: int = 0
	var best_dist: float = -1.0
	for coords_v in sim._chunks.keys():
		var coords: Vector2i = coords_v
		var recs: Array = (sim._chunks[coords] as Dictionary).get("records", [])
		if recs.is_empty():
			continue
		var center_pos: Vector3 = Vector3((float(coords.x) + 0.5) * 32.0, 0.0, (float(coords.y) + 0.5) * 32.0)
		var d: float = center_pos.distance_to(_main.player.global_position)
		if d > best_dist:
			best_dist = d
			far_coords = coords
			far_rec_count = recs.size()
	_check("found far-away simulated crop chunk", far_coords.x > -9999 and far_rec_count > 0,
		"coords=%s records=%d dist=%.0f" % [str(far_coords), far_rec_count, best_dist])

	# ⑤ 高温全图同步死亡：远处理论 maturity→埋种，事件广播且不再掉落物品
	EventBus.subscribe("crop_temp_death", _on_death)
	_events.clear()
	var pickups_before: int = get_tree().get_nodes_in_group("item_pickups").size()
	var ts: TimeSystem = _main.time_system
	ts._current_temperature = 80.0
	var buried_after: int = 0
	for tick_i in 40:
		sim.force_simulate_now(0.5)
		buried_after = sim.get_buried_count()
	_check("far crops die from heat and become buried seeds", buried_after > 0 and _events.size() > 0,
		"buried=%d events=%d" % [buried_after, _events.size()])
	var far_events: int = 0
	var buried_event_ok: bool = true
	for ev_v in _events:
		var ev: Dictionary = ev_v
		var ev_pos_v = ev.get("position", null)
		if ev_pos_v is Vector3 and (ev_pos_v as Vector3).distance_to(_main.player.global_position) > 64.0:
			far_events += 1
		if bool(ev.get("buried_seed", false)) and not bool(ev.get("mature", false)):
			buried_event_ok = false
	_check("far crop death events broadcast with buried seed flag", far_events > 0 and buried_event_ok,
		"far_events=%d total=%d" % [far_events, _events.size()])
	_check("natural death drops no item pickups", get_tree().get_nodes_in_group("item_pickups").size() == pickups_before,
		"%d→%d" % [pickups_before, get_tree().get_nodes_in_group("item_pickups").size()])

	# ⑥ 走近区块生成可见节点：继承后台模拟的埋种状态且不重复触发死亡通知
	var far_recs_before: Array = sim.get_chunk_records_debug(far_coords)
	var sample_rec: Dictionary = {}
	for rv in far_recs_before:
		if rv is Dictionary and bool((rv as Dictionary).get("buried", false)):
			sample_rec = (rv as Dictionary).duplicate(true)
			break
	var events_before_claim: int = _events.size()
	var rc_cfg: Dictionary = _main._get_region_content_cfg()
	_main._generate_region_chunk_content(far_coords, rc_cfg)
	await get_tree().process_frame
	var claimed_nodes: Array = []
	if not sample_rec.is_empty():
		claimed_nodes = _count_props_at(Vector3(float(sample_rec["x"]), 0.0, float(sample_rec["z"])), 0.4, true)
	var buried_node_ok: bool = false
	for n_v in claimed_nodes:
		var wp: WorldProp = n_v as WorldProp
		if wp.buried_seed and not wp.germinated and not wp.can_harvest():
			buried_node_ok = true
	_check("claimed region chunk renders simulated buried seed state", not sample_rec.is_empty()
		and buried_node_ok and _events.size() == events_before_claim,
		"rec=%s nodes=%d events_delta=%d" % [str(not sample_rec.is_empty()), claimed_nodes.size(), _events.size() - events_before_claim])

	# ⑦ 降温+湿度足够：后台埋种重新发芽生长
	ts._current_temperature = 20.0
	var germinated_again: bool = false
	for tick_j in 30:
		sim.force_simulate_now(0.5)
		for coords2_v in sim._chunks.keys():
			var cd: Dictionary = sim._chunks[coords2_v]
			for rec_v in cd.get("records", []):
				if rec_v is Dictionary and bool((rec_v as Dictionary).get("germinated", false)) and not bool((rec_v as Dictionary).get("buried", false)):
					germinated_again = true
					break
			if germinated_again:
				break
		if germinated_again:
			break
	_check("buried far seeds germinate when temperature/humidity allow", germinated_again, "")

	# ⑧ 单株作物：种植未发芽（需温度+湿度）/ 干旱应激 / 成熟自然死亡埋种→条件满足再发芽
	var grid: MapGrid = _main.map_grid
	var cell_pos: Vector3 = grid.cell_to_world(Vector2i(20, 20))
	grid.set_moisture_cell(Vector2i(20, 20), 80.0)
	var wheat_v = DataRegistry.get_data("plants", "plant.crop.wheat")
	var wheat: WorldProp = WorldProp.new()
	wheat.setup_plant(wheat_v as Dictionary)
	wheat.planted_in_plot = true
	wheat.is_planted = true
	wheat.map_grid = grid
	add_child(wheat)
	wheat.global_position = cell_pos
	wheat.set_physics_process(false)
	_check("planted seed starts ungerminated", not wheat.germinated and not wheat.can_harvest(), "")
	ts._current_temperature = -10.0
	wheat._physics_process(2.0)
	_check("cold seed does not germinate", not wheat.germinated and is_zero_approx(wheat.germ_timer), "timer=%.2f" % wheat.germ_timer)
	ts._current_temperature = 20.0
	grid.set_moisture_cell(Vector2i(20, 20), 0.0)
	wheat._physics_process(2.0)
	_check("dry seed does not germinate", not wheat.germinated and is_zero_approx(wheat.germ_timer), "timer=%.2f" % wheat.germ_timer)
	grid.set_moisture_cell(Vector2i(20, 20), 80.0)
	var germ_ticks: int = 0
	while not wheat.germinated and germ_ticks < 200:
		wheat._physics_process(0.5)
		germ_ticks += 1
	_check("seed germinates when temperature and moisture fit", wheat.germinated and germ_ticks > 1 and germ_ticks < 200,
		"ticks=%d" % germ_ticks)
	# 干旱应激（温度舒适但土壤极干）
	ts._current_temperature = 20.0
	grid.set_moisture_cell(Vector2i(20, 20), 0.0)
	wheat.hp = wheat.max_hp
	wheat._update_temperature_stress(1.0)
	_check("drought causes gradual stress damage", wheat._temp_status == "drought" and wheat.hp < wheat.max_hp,
		"status=%s hp=%.1f" % [wheat._temp_status, wheat.hp])
	# 成熟自然死亡：埋种、无掉落、再发芽
	grid.set_moisture_cell(Vector2i(20, 20), 80.0)
	wheat.germinated = true
	wheat.is_mature = true
	wheat.growth_progress = wheat.growth_time
	wheat.hp = wheat.max_hp
	wheat._temp_status = ""
	_events.clear()
	ts._current_temperature = 80.0
	var death_ticks: int = 0
	while not wheat.buried_seed and death_ticks < 200:
		wheat._update_temperature_stress(0.5)
		death_ticks += 1
	_check("mature natural death buries a seed without removing crop", wheat.buried_seed and not wheat.is_mature
		and not wheat.germinated and not wheat.can_harvest() and is_instance_valid(wheat), "ticks=%d" % death_ticks)
	_check("mature death event flagged buried seed", _events.size() == 1 and bool(_events[0].get("buried_seed", false))
		and bool(_events[0].get("mature", false)), str(_events))
	ts._current_temperature = 20.0
	var regerm_ticks: int = 0
	while not wheat.germinated and regerm_ticks < 200:
		wheat._physics_process(0.5)
		regerm_ticks += 1
	_check("buried seed sprouts again after conditions recover", wheat.germinated and not wheat.buried_seed
		and not wheat.is_mature and is_zero_approx(wheat.growth_progress), "ticks=%d" % regerm_ticks)
	wheat.queue_free()
	EventBus.unsubscribe("crop_temp_death", _on_death)

	# ⑨ 地图单位远离玩家不休眠：远程单位仍运行 AI 状态计算
	var zombie_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	var far_pos: Vector3 = _main.player.global_position + Vector3(100.0, 0.0, 0.0)
	far_pos.x = clampf(far_pos.x, 2.0, 254.0)
	far_pos.z = clampf(far_pos.z, 2.0, 254.0)
	far_pos.y = _main.terrain_world.get_height(far_pos.x, far_pos.z) + 0.5
	var npc: NPC3D = NPC3D.new()
	npc.setup(zombie_data, _main.terrain_world, _main.player)
	npc.time_system = _main.time_system
	npc.aggro_range = 1000.0
	npc.day_aggro_range = 1000.0
	_main.add_child(npc)
	npc.global_position = far_pos
	for f_i in 12:
		await get_tree().physics_frame
	_check("far map unit still runs AI state", npc.global_position.distance_to(_main.player.global_position) > 64.0
		and (npc.state == NPC3D.AIState.CHASE or npc.state == NPC3D.AIState.ATTACK),
		"dist=%.0f state=%s" % [npc.global_position.distance_to(_main.player.global_position), str(npc.state)])
	npc.queue_free()

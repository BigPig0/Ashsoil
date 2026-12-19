extends Node
## 降临点 + 势力单位统计回归：
## ① 配置/六类型/i18n/场景工具 ② 气候沙漠涂色 ③ 首次进入生成降临点并记录类型+位置
## ④ 1~3 个补给箱（场景工具 + 生活物资）⑤ 确定性与世界态持久化 ⑥ 势力单位统计与阵营上限

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("arrival")
	SaveSystem.save_character({
		"char_id": "char_arr_test", "name": "降临测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_arr_test", {
		"world_name": "降临测试世界", "seed": 37, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [128, 128],
	})
	GameManager.current_character = SaveSystem.load_character("char_arr_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_arr_test")
	GameManager.current_world_meta["world_id"] = "world_arr_test"
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	await _run_checks()
	print("RESULT arrival fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 降临点配置：六类型齐全 + 特质 + 场景工具 + i18n
	var cfg = DataRegistry.get_data("worldgen", "worldgen.arrival")
	_check("arrival config exists", cfg is Dictionary and not (cfg as Dictionary).is_empty())
	if not (cfg is Dictionary) or (cfg as Dictionary).is_empty():
		return
	var cfg_d: Dictionary = cfg
	var types_v = cfg_d.get("types", [])
	var type_ids: Array = []
	if types_v is Array:
		for t in types_v:
			if t is Dictionary:
				type_ids.append(str((t as Dictionary).get("id", "")))
	_check("arrival has 6 types", type_ids == ["city", "village", "island", "desert", "hills", "forest"], str(type_ids))
	var cfg_bad: Array = []
	var expected_tools: Dictionary = {
		"forest": "tool.axe.wood", "hills": "tool.pickaxe.wood",
		"desert": "item.waterskin", "island": "tool.fishing_rod.wood",
	}
	for t_v in types_v:
		if not (t_v is Dictionary):
			continue
		var t: Dictionary = t_v
		var tid: String = str(t.get("id", ""))
		var name_key: String = str(t.get("name_key", ""))
		if name_key.is_empty() or I18nManager.t(name_key) == name_key:
			cfg_bad.append("i18n:" + tid)
		if not (t.get("traits", null) is Dictionary) or (t.get("traits") as Dictionary).is_empty():
			cfg_bad.append("traits:" + tid)
		var sc_v = t.get("starter_chests", null)
		if not (sc_v is Dictionary):
			cfg_bad.append("chests:" + tid)
			continue
		var sc: Dictionary = sc_v
		var supplies_v = sc.get("supplies", [])
		if not (supplies_v is Array) or (supplies_v as Array).is_empty():
			cfg_bad.append("supplies:" + tid)
		else:
			for s in supplies_v:
				var sid: String = str((s as Dictionary).get("id", "")) if s is Dictionary else ""
				if sid.is_empty() or (DataRegistry.get_item(sid).is_empty()
						and (DataRegistry.get_data("tools", sid) as Dictionary).is_empty()):
					cfg_bad.append("supply:" + sid)
		if expected_tools.has(tid):
			var tools_v = sc.get("tool_items", [])
			if not (tools_v is Array) or not (tools_v as Array).has(expected_tools[tid]):
				cfg_bad.append("tool:" + tid)
			elif DataRegistry.get_item(str(expected_tools[tid])).is_empty() \
					and (DataRegistry.get_data("tools", str(expected_tools[tid])) as Dictionary).is_empty():
				cfg_bad.append("tool_missing:" + str(expected_tools[tid]))
	_check("arrival types complete (traits/i18n/chests/tools)", cfg_bad.is_empty(), str(cfg_bad))

	# ② 入口：实例化主场景（seed 37 / 128×128）
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	var tw: TerrainWorld = _main.terrain_world
	var ss: SpawnSystem3D = _main.spawn_system
	_check("main world ready", tw != null and _main.player != null and ss != null)
	if tw == null or _main.player == null or ss == null:
		return

	# 气候：遍历世界，统计沙漠/温带；沙漠陆地涂沙（不改变高度）
	var climate_counts: Dictionary = {"desert": 0, "temperate": 0}
	var desert_land: bool = false
	var desert_paint_ok: bool = true
	for wz in range(1, 128, 3):
		for wx in range(1, 128, 3):
			var cl: String = tw.get_climate_at(float(wx), float(wz))
			climate_counts[cl] = int(climate_counts.get(cl, 0)) + 1
			if cl == "desert" and not desert_land:
				var hh: float = tw.get_base_height(wx, wz)
				if hh >= TerrainWorld.SEA_LEVEL + 0.6 and hh <= TerrainWorld.SEA_LEVEL + 4.5:
					desert_land = true
					if tw.get_paint_type_at(float(wx), float(wz)) != "sand":
						desert_paint_ok = false
	_check("climate noise yields both zones", int(climate_counts["desert"]) > 0 and int(climate_counts["temperate"]) > 0,
		str(climate_counts))
	_check("desert land painted sand", desert_land and desert_paint_ok, "desert_land=%s paint_ok=%s" % [desert_land, desert_paint_ok])

	# ③ 降临点：类型合法 + 位置干燥 + 与重分类一致 + 记录在 Main3D
	var arr_type: String = _main.arrival_point_type
	var arr_pos: Vector3 = _main.arrival_point_position
	_check("arrival type recorded", type_ids.has(arr_type), arr_type)
	_check("arrival position dry land", tw.is_inside_bounds(arr_pos.x, arr_pos.z)
		and tw.get_height(arr_pos.x, arr_pos.z) >= TerrainWorld.SEA_LEVEL + 0.5, str(arr_pos))
	var recl: String = _main._classify_arrival_at(arr_pos.x, arr_pos.z, tw.get_base_height(int(arr_pos.x), int(arr_pos.z)), types_v)
	_check("arrival position matches recorded type", recl == arr_type, "reclass=%s type=%s" % [recl, arr_type])
	var info: Dictionary = _main.get_arrival_info()
	_check("get_arrival_info type/traits/name_key", str(info.get("type", "")) == arr_type
		and (info.get("traits", {}) as Dictionary).size() > 0
		and not str(info.get("name_key", "")).is_empty(), str(info))
	_check("player placed at arrival point", Vector2(_main.player.global_position.x, _main.player.global_position.z)
		.distance_to(Vector2(arr_pos.x, arr_pos.z)) < 1.0,
		"%s vs %s" % [str(_main.player.global_position), str(arr_pos)])

	# ④ 补给箱：1~3 个且近降临点、落陆地；内容含场景工具（若该类型有）+ 生活物资
	var arr_chests: Array = []
	for node in get_tree().get_nodes_in_group("world_props"):
		if node is WorldProp and (node as WorldProp).kind == WorldProp.Kind.CHEST \
				and str((node as WorldProp).object_data.get("id", "")) == "object.arrival_chest":
			arr_chests.append(node)
	_check("arrival chests count 1~3", arr_chests.size() >= 1 and arr_chests.size() <= 3, str(arr_chests.size()))
	var chest_bad: Array = []
	var saw_tool: bool = false
	for c_v in arr_chests:
		var c: WorldProp = c_v
		var dist: float = Vector2(c.global_position.x - arr_pos.x, c.global_position.z - arr_pos.z).length()
		if dist > 10.0 or dist < 1.0:
			chest_bad.append("dist:%.1f" % dist)
		if tw.get_height(c.global_position.x, c.global_position.z) < TerrainWorld.SEA_LEVEL + 0.3:
			chest_bad.append("water")
		var loot_v = c.object_data.get("fixed_loot", [])
		if not (loot_v is Array) or (loot_v as Array).is_empty():
			chest_bad.append("empty_loot")
			continue
		for dr in (loot_v as Array):
			var did: String = str((dr as Dictionary).get("id", ""))
			if DataRegistry.get_item(did).is_empty() and (DataRegistry.get_data("tools", did) as Dictionary).is_empty():
				chest_bad.append("bad_item:" + did)
			if expected_tools.has(arr_type) and did == str(expected_tools[arr_type]):
				saw_tool = true
	_check("arrival chest contents valid", chest_bad.is_empty(), str(chest_bad))
	if expected_tools.has(arr_type):
		_check("arrival chest includes scenario tool", saw_tool, arr_type + " → " + str(expected_tools[arr_type]))
	else:
		_check("arrival chest supplies-only for %s" % arr_type, not saw_tool, "")

	# ⑤ 进入时随机（换角色重新随机）+ 记录在角色×世界状态（世界态不存单一降临点）+ 补给箱持久化
	var distinct_rolls: Dictionary = {}
	for s_i in 8:
		var rng_t: RandomNumberGenerator = RandomNumberGenerator.new()
		rng_t.seed = 101 + s_i
		var roll: Dictionary = _main._select_arrival_point(Vector3(16.5, 0, 16.5), rng_t)
		distinct_rolls[str(roll.get("type", "")) + "@" + str(roll.get("position", Vector3.ZERO))] = true
	_check("arrival roll is random per entry (roster picked randomly)", distinct_rolls.size() >= 2,
		"%d distinct of 8" % distinct_rolls.size())
	var char_a_id: String = str(GameManager.current_character.get("char_id", ""))
	var state_a: Dictionary = SaveSystem.load_world_character("world_arr_test", char_a_id)
	var arr_a_v = state_a.get("arrival", null)
	_check("arrival recorded in character×world state", arr_a_v is Dictionary
		and str((arr_a_v as Dictionary).get("type", "")) == arr_type
		and ((arr_a_v as Dictionary).get("position", []) as Array).size() == 3, str(arr_a_v))
	_main._save_world_live()
	var live: Dictionary = SaveSystem.load_world_live("world_arr_test")
	_check("world live has no single arrival point", not live.has("arrival"), str(live.keys()))
	var saved_chest_loot: bool = false
	for ent in (live.get("entities", {}) as Dictionary).get("props", []):
		if ent is Dictionary and str((ent as Dictionary).get("object_id", "")) == "object.arrival_chest":
			var od_v = (ent as Dictionary).get("object_data", null)
			if od_v is Dictionary and ((od_v as Dictionary).get("fixed_loot", []) as Array).size() > 0:
				saved_chest_loot = true
	_check("arrival chest loot persisted in entities snapshot", saved_chest_loot, "")

	# ⑤b 换角色进入同一世界：新角色重新随机降临点；原角色记录保留；原角色再进入沿用其记录
	SaveSystem.save_character({
		"char_id": "char_arr_test_b", "name": "降临测试乙", "created_at": 2,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	GameManager.current_character = SaveSystem.load_character("char_arr_test_b")
	var main_b: Main3D = Main3D.new()
	add_child(main_b)
	for i in 12:
		await get_tree().process_frame
	var b_type: String = main_b.arrival_point_type
	var b_pos: Vector3 = main_b.arrival_point_position
	var state_b: Dictionary = SaveSystem.load_world_character("world_arr_test", "char_arr_test_b")
	var arr_b_v = state_b.get("arrival", null)
	_check("new character entering same world rolls own arrival", type_ids.has(b_type)
		and arr_b_v is Dictionary and str((arr_b_v as Dictionary).get("type", "")) == b_type
		and tw.get_height(b_pos.x, b_pos.z) >= TerrainWorld.SEA_LEVEL + 0.5
		and Vector2(main_b.player.global_position.x, main_b.player.global_position.z).distance_to(Vector2(b_pos.x, b_pos.z)) < 1.0,
		"type=%s pos=%s" % [b_type, str(b_pos)])
	_check("character A arrival record unchanged",
		str((SaveSystem.load_world_character("world_arr_test", char_a_id).get("arrival", {}) as Dictionary).get("type", "")) == arr_type, "")
	main_b.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	GameManager.current_character = SaveSystem.load_character(char_a_id)
	var main_a2: Main3D = Main3D.new()
	add_child(main_a2)
	for i in 12:
		await get_tree().process_frame
	_check("same character re-entry keeps recorded arrival", main_a2.arrival_point_type == arr_type
		and main_a2.arrival_point_position.is_equal_approx(arr_pos) and not main_a2._entry_is_new,
		"%s@%s vs %s@%s" % [main_a2.arrival_point_type, str(main_a2.arrival_point_position), arr_type, str(arr_pos)])
	main_a2.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

	# ⑤c 整图地表单位初始化（worldgen.population.initial_surface）：铺满整张地图 + 常驻不回收 + 上限内
	for node in get_tree().get_nodes_in_group("npc3d"):
		node.queue_free()
	await get_tree().process_frame
	ss.begin_initial_surface_population()
	for wait_i in 240:
		if ss.is_initial_surface_done():
			break
		await get_tree().process_frame
	var map_units: Array = []
	var min_u: Vector2 = Vector2(1e9, 1e9)
	var max_u: Vector2 = Vector2(-1e9, -1e9)
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node is NPC3D and (node as NPC3D).persistent_map_unit:
			map_units.append(node)
			var up: Vector2 = Vector2((node as NPC3D).global_position.x, (node as NPC3D).global_position.z)
			min_u = Vector2(minf(min_u.x, up.x), minf(min_u.y, up.y))
			max_u = Vector2(maxf(max_u.x, up.x), maxf(max_u.y, up.y))
	var span: Vector2 = max_u - min_u
	_check("initial surface units spread across whole map", ss.is_initial_surface_done() and map_units.size() >= 8
		and span.x > 50.0 and span.y > 50.0 and int(ss._initial_spawned) == map_units.size(),
		"units=%d spawned=%d span=%.0fx%.0f" % [map_units.size(), ss._initial_spawned, span.x, span.y])
	var over_cap: bool = false
	var counts_now: Dictionary = ss.get_faction_unit_counts()
	for fid_v in counts_now.keys():
		var cap_now: int = ss.get_faction_unit_cap(str(fid_v))
		if cap_now > 0 and int(counts_now[fid_v]) > cap_now:
			over_cap = true
	_check("initial surface units obey faction caps", not over_cap, str(counts_now))
	ss._despawn_far()
	var still_persistent: int = 0
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node is NPC3D and (node as NPC3D).persistent_map_unit and is_instance_valid(node):
			still_persistent += 1
	_check("persistent map units not despawned far from player", still_persistent == map_units.size()
		and still_persistent > 0, "%d/%d" % [still_persistent, map_units.size()])
	for node in map_units:
		if is_instance_valid(node):
			node.queue_free()
	await get_tree().process_frame

	# ⑥ 势力单位统计：caps 来自 factions.json unit_cap；存活计数按阵营；上限拒绝生成
	var cap_wild: int = ss.get_faction_unit_cap("faction.wildlife")
	var cap_zombie: int = ss.get_faction_unit_cap("faction.zombie")
	_check("faction unit caps from JSON", cap_wild > 0 and cap_zombie > 0 and ss.get_faction_unit_cap("faction.demon") > 0
		and ss.get_faction_unit_cap("faction.boss") > 0,
		"wildlife=%d zombie=%d" % [cap_wild, cap_zombie])
	var pop_cfg = DataRegistry.get_data("worldgen", "worldgen.population")
	_check("population config data-driven", pop_cfg is Dictionary and (pop_cfg as Dictionary).get("enemy_pool", []) is Array
		and float((pop_cfg as Dictionary).get("spawn_interval", 0.0)) > 0.0, str(pop_cfg))
	# 生成一只丧尸 → 归入 zombie 阵营计数
	var zombie_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	var z_before: int = ss.get_faction_unit_count("faction.zombie")
	var z_npc: NPC3D = ss._spawn_creature_at(zombie_data, _main.player.global_position + Vector3(6, 0, 0))
	_check("enemy spawn counted under zombie faction", z_npc != null and z_npc.faction_id == "faction.zombie"
		and ss.get_faction_unit_count("faction.zombie") == z_before + 1,
		"faction=%s count=%d" % [z_npc.faction_id if z_npc != null else "null", ss.get_faction_unit_count("faction.zombie")])
	# 野生动物：持续生成直到上限，之后被上限拒绝
	var w_count: int = ss.get_faction_unit_count("faction.wildlife")
	for i in cap_wild + 4:
		if ss.get_faction_unit_count("faction.wildlife") >= cap_wild:
			break
		ss._spawn_animal()
	w_count = ss.get_faction_unit_count("faction.wildlife")
	_check("wildlife population capped", w_count == cap_wild, "%d/%d" % [w_count, cap_wild])
	var before_extra: int = ss.get_faction_unit_count("faction.wildlife")
	var blocked: NPC3D = ss._spawn_creature_at(DataRegistry.get_data("creatures", "creature.rabbit"),
		_main.player.global_position + Vector3(8, 0, 0))
	_check("spawn blocked at faction cap", blocked == null and not ss.can_spawn_faction("faction.wildlife")
		and ss.get_faction_unit_count("faction.wildlife") == before_extra, "count=%d" % ss.get_faction_unit_count("faction.wildlife"))
	var counts: Dictionary = ss.get_faction_unit_counts()
	_check("unit stats aggregate by faction", int(counts.get("faction.wildlife", 0)) == w_count
		and int(counts.get("faction.zombie", 0)) == z_before + 1, str(counts))

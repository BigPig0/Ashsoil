extends Node
## 地域内容扩充回归：新增物品/建筑/植物/矿物/野生动物数据 + 模型与图标资产 +
## 降临点类型散布配置（城市木石稀缺/森林松树/山丘铜矿/沙漠仙人掌/小岛椰树贝壳）+
## 城市/乡村建筑布置 + 地域生成条件过滤（spawn_conditions region/climate/island）

const NEW_ITEMS: Array = ["item.cactus_flesh", "item.coconut", "item.pine_resin", "item.copper_ore", "item.seashell"]
const NEW_OBJECTS: Array = ["object.cactus", "object.palm_tree", "object.pine_tree", "object.ore_copper", "object.seashell"]
const NEW_CREATURES: Array = ["creature.fox", "creature.desert_scorpion", "creature.seagull"]
const NEW_BUILDINGS: Array = ["building.house", "building.market_stall", "building.well"]

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("region_content")
	SaveSystem.save_character({
		"char_id": "char_reg_test", "name": "地域测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_reg_test", {
		"world_name": "地域内容测试世界", "seed": 37, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [128, 128],
	})
	GameManager.current_character = SaveSystem.load_character("char_reg_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_reg_test")
	GameManager.current_world_meta["world_id"] = "world_reg_test"
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	await _run_checks()
	print("RESULT region_content fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _asset_ok(data: Dictionary, need_icon: bool = true) -> bool:
	var mp: String = PathResolver.model_path_for_data(data)
	if mp == "" or not FileAccess.file_exists(mp):
		return false
	if need_icon:
		var ip: String = PathResolver.icon_path_for_data(data)
		if ip == "" or not FileAccess.file_exists(ip):
			return false
	return true


func _count_props(object_id: String) -> int:
	var n: int = 0
	for node in get_tree().get_nodes_in_group("world_props"):
		if node is WorldProp and str((node as WorldProp).object_data.get("id", "")) == object_id:
			n += 1
	return n


func _run_checks() -> void:
	# ① 新增数据存在 + 字段完整 + 模型/图标资产可解析
	var bad: Array = []
	for cid in NEW_ITEMS:
		var d = DataRegistry.get_item(str(cid))
		if not (d is Dictionary) or (d as Dictionary).is_empty():
			bad.append("missing:" + str(cid)); continue
		if not _asset_ok(d):
			bad.append("asset:" + str(cid))
	for oid in NEW_OBJECTS:
		var d = DataRegistry.get_data("objects", str(oid))
		if not (d is Dictionary) or (d as Dictionary).is_empty():
			bad.append("missing:" + str(oid)); continue
		if not _asset_ok(d):
			bad.append("asset:" + str(oid))
		for it in (d as Dictionary).get("interactions", []):
			for dr in (it as Dictionary).get("drops", []):
				var did: String = str((dr as Dictionary).get("id", ""))
				if DataRegistry.get_item(did).is_empty() and (DataRegistry.get_data("tools", did) as Dictionary).is_empty():
					bad.append("drop:" + did)
	for cid in NEW_CREATURES:
		var d = DataRegistry.get_data("creatures", str(cid))
		if not (d is Dictionary) or (d as Dictionary).is_empty():
			bad.append("missing:" + str(cid)); continue
		if not _asset_ok(d):
			bad.append("asset:" + str(cid))
		for dr in (d as Dictionary).get("drops", []):
			var did2: String = str((dr as Dictionary).get("id", ""))
			if DataRegistry.get_item(did2).is_empty():
				bad.append("drop:" + did2)
	for bid in NEW_BUILDINGS:
		var d = DataRegistry.get_building(str(bid))
		if not (d is Dictionary) or (d as Dictionary).is_empty():
			bad.append("missing:" + str(bid)); continue
		if not _asset_ok(d):
			bad.append("asset:" + str(bid))
	_check("new content data + models/icons resolve", bad.is_empty(), str(bad))

	# ② 数据语义要点
	var flesh: Dictionary = DataRegistry.get_item("item.cactus_flesh")
	var coconut: Dictionary = DataRegistry.get_item("item.coconut")
	_check("desert/island foods restore thirst", float((flesh.get("food", {}) as Dictionary).get("thirst", 0)) >= 15
		and float((coconut.get("food", {}) as Dictionary).get("thirst", 0)) >= 12, "")
	var fox: Dictionary = DataRegistry.get_data("creatures", "creature.fox")
	var scorp: Dictionary = DataRegistry.get_data("creatures", "creature.desert_scorpion")
	var gull: Dictionary = DataRegistry.get_data("creatures", "creature.seagull")
	_check("new wildlife registered as wildlife faction",
		str(fox.get("faction", "")) == "faction.wildlife" and str(scorp.get("faction", "")) == "faction.wildlife"
		and str(gull.get("faction", "")) == "faction.wildlife" and bool(fox.get("wild", false))
		and bool(scorp.get("wild", false)) and bool(gull.get("wild", false)), "")
	_check("spawn conditions carry region/climate/island",
		str((fox.get("spawn_conditions", {}) as Dictionary).get("region", "")) == "wild"
		and str((scorp.get("spawn_conditions", {}) as Dictionary).get("climate", "")) == "desert"
		and bool((gull.get("spawn_conditions", {}) as Dictionary).get("island", false)), "")

	# ③ 世界配置：降临点散布配置 + 城市/乡村建筑清单
	var scatter: Dictionary = DataRegistry.get_data("worldgen", "worldgen.scatter.default")
	var profiles_v = scatter.get("arrival_profiles", {})
	_check("arrival scatter profiles for 6 types", profiles_v is Dictionary
		and (profiles_v as Dictionary).size() == 6
		and str(((profiles_v as Dictionary).get("desert", {}) as Dictionary).get("tree_id", "")) == "object.cactus"
		and str(((profiles_v as Dictionary).get("island", {}) as Dictionary).get("tree_id", "")) == "object.palm_tree"
		and str(((profiles_v as Dictionary).get("hills", {}) as Dictionary).get("tree_id", "")) == "object.pine_tree", str((profiles_v as Dictionary).keys() if profiles_v is Dictionary else profiles_v))
	var city_ids: Array = []
	for b in scatter.get("city_buildings", []):
		if b is Dictionary:
			city_ids.append(str((b as Dictionary).get("id", "")))
	var village_ids: Array = []
	for b in scatter.get("village_buildings", []):
		if b is Dictionary:
			village_ids.append(str((b as Dictionary).get("id", "")))
	_check("city buildings expanded (house/market/well)",
		city_ids.has("building.house") and city_ids.has("building.market_stall") and city_ids.has("building.well"),
		str(city_ids))
	_check("village buildings configured", village_ids.has("ashsoil.farming:building.barn")
		and village_ids.has("building.well") and village_ids.has("ashsoil.farming:building.scarecrow"), str(village_ids))
	# 全限定 ID 解析（本体配置可引用 MOD 内容）
	_check("namespaced id resolves building", not (DataRegistry.get_building("ashsoil.farming:building.barn") as Dictionary).is_empty(), "")

	# ④ 主场景：世界启动后城市/乡村建筑已布置；区域散布配置生效；生成条件过滤
	_main = Main3D.new()
	add_child(_main)
	for i in 24:
		await get_tree().process_frame
	var placed_ids: Dictionary = {}
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if node is BuildingProp:
			placed_ids[str((node as BuildingProp).building_data.get("id", ""))] = true
	_check("city landmark buildings placed", placed_ids.has("building.house") or placed_ids.has("building.market_stall")
		or placed_ids.has("building.well"), str(placed_ids.keys()))
	_check("village buildings placed", placed_ids.has("building.barn") or placed_ids.has("building.chicken_coop")
		or placed_ids.has("building.silo") or placed_ids.has("building.kitchen") or placed_ids.has("building.scarecrow"),
		str(placed_ids.keys()))

	var gather: Dictionary = scatter.get("gather", {})
	var spawn: Vector3 = _main.arrival_point_position
	var c0: int = _count_props("object.cactus")
	var s0: int = _count_props("object.seashell")
	var p0: int = _count_props("object.palm_tree")
	_main.arrival_point_type = "desert"
	_main._scatter_gather(spawn, scatter, gather)
	_check("desert profile scatters cacti only", _count_props("object.cactus") > c0
		and _count_props("object.seashell") == s0 and _count_props("object.palm_tree") == p0,
		"cactus=%d→%d" % [c0, _count_props("object.cactus")])
	var s1: int = _count_props("object.seashell")
	var p1: int = _count_props("object.palm_tree")
	_main.arrival_point_type = "island"
	_main._scatter_gather(spawn, scatter, gather)
	_check("island profile scatters palms + seashells", _count_props("object.seashell") > s1
		and _count_props("object.palm_tree") > p1,
		"seashell=%d→%d palm=%d→%d" % [s1, _count_props("object.seashell"), p1, _count_props("object.palm_tree")])

	# 生成条件过滤（在真实地形点上校验 region/climate 匹配）
	var tw: TerrainWorld = _main.terrain_world
	var ss: SpawnSystem3D = _main.spawn_system
	var found_temp_wild: bool = false
	var found_desert: bool = false
	var found_island: bool = false
	var temp_ok: bool = true
	var desert_ok: bool = true
	var island_ok: bool = true
	for wz in range(2, 128, 4):
		for wx in range(2, 128, 4):
			var pos := Vector3(float(wx) + 0.5, 0, float(wz) + 0.5)
			if tw.get_base_height(wx, wz) < TerrainWorld.SEA_LEVEL + 1.0:
				continue
			var region: String = tw.get_region_at(pos.x, pos.z)
			var climate: String = tw.get_climate_at(pos.x, pos.z)
			var isl: bool = tw.is_island_land(pos.x, pos.z)
			if region == "wild" and climate == "temperate" and not isl and not found_temp_wild:
				found_temp_wild = true
				if not ss._spawn_conditions_match(fox, pos, true):
					temp_ok = false
				if ss._spawn_conditions_match(scorp, pos, true):
					temp_ok = false
			if region == "wild" and climate == "desert" and not isl and not found_desert:
				found_desert = true
				if not ss._spawn_conditions_match(scorp, pos, true):
					desert_ok = false
				if ss._spawn_conditions_match(fox, pos, true):
					desert_ok = false
			if isl and not found_island:
				found_island = true
				var dpos := Vector3(pos.x, 0, pos.z)
				if not ss._spawn_conditions_match(gull, dpos, true):
					island_ok = false
	_check("fox matches wild temperate, not desert", found_temp_wild and temp_ok, "found=%s" % found_temp_wild)
	_check("scorpion matches desert only", found_desert and desert_ok, "found=%s" % found_desert)
	if found_island:
		_check("seagull matches island land", island_ok, "")
	else:
		_check("seagull island condition evaluated (no island on map, skip)", true, "skip")

	# ⑤ 区域内容生成（worldgen.region_content）：在 512m 采样范围挑选城市/乡村/森林区块生成
	# 清空降临点附近原有散布物/建筑并把玩家移远，避免随机降临点占格干扰确定性数量断言
	for grp in ["world_props", "buildings3d", "npc3d"]:
		for node in get_tree().get_nodes_in_group(str(grp)):
			node.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	_main.map_grid.clear_occupancy()
	_main.player.global_position = Vector3(-999.0, 0.0, -999.0)
	tw.world_bounds = Vector2i(512, 512)
	var already_b: Dictionary = {}
	for node in get_tree().get_nodes_in_group("buildings3d"):
		already_b[node.get_instance_id()] = true
	var already_p: Dictionary = {}
	for node in get_tree().get_nodes_in_group("world_props"):
		already_p[node.get_instance_id()] = true
	var rc_cfg: Dictionary = _main._get_region_content_cfg()
	_check("region content config loaded", not rc_cfg.is_empty()
		and (rc_cfg.get("forest", {}) as Dictionary).has("tree_ids")
		and (rc_cfg.get("city", {}) as Dictionary).has("buildings")
		and (rc_cfg.get("village", {}) as Dictionary).has("crop_ids"), str(rc_cfg.keys()))
	if not rc_cfg.is_empty():
		var city_chunks: Array[Vector2i] = []
		var village_chunks: Array[Vector2i] = []
		var forest_chunks: Array[Vector2i] = []
		for cz in 16:
			for cx in 16:
				var coords: Vector2i = Vector2i(cx, cz)
				var has_city: bool = false
				var has_village: bool = false
				var has_forest: bool = false
				for sz in 4:
					for sx in 4:
						var px: float = float(cx * 32) + (float(sx) + 0.5) * 8.0
						var pz: float = float(cz * 32) + (float(sz) + 0.5) * 8.0
						if tw.get_height(px, pz) < TerrainWorld.SEA_LEVEL + 0.8:
							continue
						var reg: String = tw.get_region_at(px, pz)
						if reg == "city":
							has_city = true
						elif reg == "village":
							has_village = true
						elif tw.get_forest_factor_at(px, pz) > 0.25:
							has_forest = true
				if has_city and city_chunks.size() < 8:
					city_chunks.append(coords)
				elif has_village and village_chunks.size() < 12:
					village_chunks.append(coords)
				elif has_forest and forest_chunks.size() < 6:
					forest_chunks.append(coords)
		var test_chunks: Array[Vector2i] = []
		for c in city_chunks:
			test_chunks.append(c)
		for c in village_chunks:
			if not test_chunks.has(c):
				test_chunks.append(c)
		for c in forest_chunks:
			if not test_chunks.has(c):
				test_chunks.append(c)
		for coords in test_chunks:
			_main._generate_region_chunk_content(coords, rc_cfg)
		var city_new: int = 0
		var village_b_new: int = 0
		var b_bad: int = 0
		for node in get_tree().get_nodes_in_group("buildings3d"):
			if not (node is Node3D) or already_b.has(node.get_instance_id()):
				continue
			var pos: Vector3 = (node as Node3D).global_position
			var reg: String = tw.get_region_at(pos.x, pos.z)
			if reg == "city":
				city_new += 1
			elif reg == "village":
				village_b_new += 1
			else:
				b_bad += 1
		var crops_new: int = 0
		var crops_bad: int = 0
		var trees_new: int = 0
		var trees_bad: int = 0
		for node in get_tree().get_nodes_in_group("world_props"):
			if not (node is WorldProp) or already_p.has(node.get_instance_id()):
				continue
			var prop: WorldProp = node
			var pos2: Vector3 = prop.global_position
			if prop.kind == WorldProp.Kind.CROP:
				crops_new += 1
				if tw.get_region_at(pos2.x, pos2.z) != "village":
					crops_bad += 1
			elif prop.kind == WorldProp.Kind.TREE:
				var oid: String = str(prop.object_data.get("id", ""))
				if oid == "object.tree.oak" or oid == "object.pine_tree":
					trees_new += 1
					if tw.get_forest_factor_at(pos2.x, pos2.z) <= 0.02:
						trees_bad += 1
		_check("city region generates houses", city_new >= 5 and b_bad == 0,
			"city=%d bad=%d village_b=%d chunks=%d" % [city_new, b_bad, village_b_new, test_chunks.size()])
		_check("village region generates crops and farm buildings", crops_new >= 10 and village_b_new >= 1 and crops_bad == 0,
			"crops=%d bad=%d village_b=%d" % [crops_new, crops_bad, village_b_new])
		_check("forest region generates dense trees", trees_new >= 10 and trees_bad == 0,
			"trees=%d bad=%d" % [trees_new, trees_bad])

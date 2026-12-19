extends Node
## 临时校验脚本（用后删除）：分阶段世界生成——宏观形态/地貌/海平面/区域/道路/城市建筑/确定性

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("worldgen_stages")
	SaveSystem.save_character({
		"char_id": "char_wg_test", "name": "生成测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_wg_test", {
		"world_name": "生成测试世界", "seed": 37, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [128, 128],
	})
	GameManager.current_character = SaveSystem.load_character("char_wg_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_wg_test")
	GameManager.current_world_meta["world_id"] = "world_wg_test"
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	await _run_checks()


func _run_checks() -> void:
	var tw: TerrainWorld = _main.terrain_world
	print("DBG check start paint(16.5,25.5)=", tw.get_paint_type_at(16.5, 25.5),
		" edited=", tw._edited_chunks.has(Vector2i(0, 0)),
		" loaded=", tw.get_chunk(Vector2i(0, 0)) != null)
	_check("pipeline config loaded", not tw.get_terrain_pipeline().is_empty(), "")
	for cell_v in _main._road_cells.keys():
		var c2: Vector2i = cell_v
		var w2 := _main.map_grid.cell_to_world(c2)
		var pt2: String = tw.get_paint_type_at(w2.x, w2.y)
		if pt2 != "dirt":
			var cc: Vector2i = Vector2i(int(c2.x) / 32, int(c2.y) / 32)
			var chunk: TerrainChunk = tw.get_chunk(cc)
			var idx: int = (int(c2.y) % 32) * TerrainChunk.VERTS + (int(c2.x) % 32)
			var rec: Dictionary = tw._edited_chunks.get(cc, {})
			var rec_paint: int = int(rec["paint"][idx]) if rec.has("paint") else -9
			var live_paint: int = int(chunk.paint[idx]) if chunk != null and chunk.paint.size() > idx else -9
			print("DBG non-dirt cell=", c2, " paint=", pt2, " live=", live_paint, " edited=", rec_paint,
				" rec_found=", rec.has("paint"), " chunk_loaded=", chunk != null)

	# ① 阶段①②③：宏观形态/地貌/海平面——全图采样（每 2m）
	var samples: Array[float] = []
	var ocean: int = 0
	var total: int = 0
	for wz in range(0, 128, 2):
		for wx in range(0, 128, 2):
			var h: float = tw.get_base_height(wx, wz)
			samples.append(h)
			total += 1
			if h < TerrainWorld.SEA_LEVEL - 0.2:
				ocean += 1
	samples.sort()
	var h_min: float = samples[0]
	var h_max: float = samples[samples.size() - 1]
	var ocean_ratio: float = float(ocean) / float(total)
	_check("ocean band exists", h_min < TerrainWorld.SEA_LEVEL - 2.0, "min=%.1f" % h_min)
	_check("inland gentle highlands exist", h_max > TerrainWorld.SEA_LEVEL + 6.0 and h_max < TerrainWorld.SEA_LEVEL + 11.0,
		"max=%.1f" % h_max)
	_check("ocean fraction sane (8~65%)", ocean_ratio > 0.08 and ocean_ratio < 0.65,
		"ratio=%.2f" % ocean_ratio)
	# 连贯地形：大区域决定高低，同一地方只有一点点起伏（局部坡度小、高处占比低、无随机高崖块）
	var slope_avg: float = 0.0
	var slope_max: float = 0.0
	var slope_n: int = 0
	var high_count: int = 0
	var grid_n: int = 0
	for wz in range(0, 126, 2):
		for wx in range(0, 126, 2):
			var ha: float = tw.get_base_height(wx, wz)
			var hb: float = tw.get_base_height(wx + 2, wz)
			var hc: float = tw.get_base_height(wx, wz + 2)
			var sa: float = absf(hb - ha) * 0.5
			var sb: float = absf(hc - ha) * 0.5
			slope_avg += sa + sb
			slope_n += 2
			slope_max = maxf(slope_max, maxf(sa, sb))
			grid_n += 1
			if ha > TerrainWorld.SEA_LEVEL + 5.0:
				high_count += 1
	slope_avg /= float(maxi(slope_n, 1))
	_check("terrain cohesive gentle local undulation", slope_avg < 0.45 and slope_max < 2.2,
		"avg=%.2f max=%.2f" % [slope_avg, slope_max])
	_check("high raised regions kept sparse", float(high_count) / float(maxi(grid_n, 1)) < 0.35,
		"high_ratio=%.2f" % (float(high_count) / float(maxi(grid_n, 1))))
	_check("world cliffs disabled by default", tw.get_cliff_rules().is_empty(), "")
	var coast: bool = false
	for h in samples:
		if h >= TerrainWorld.SEA_LEVEL + 0.4 and h <= TerrainWorld.SEA_LEVEL + 2.0:
			coast = true
			break
	_check("coast band exists", coast, "")

	# ② 区域划分：ocean/city/village/wild 全部存在（128×128 世界）
	var regions := {"ocean": 0, "city": 0, "village": 0, "wild": 0}
	for wz in range(0, 128, 2):
		for wx in range(0, 128, 2):
			regions[tw.get_region_at(float(wx) + 0.5, float(wz) + 0.5)] += 1
	_check("all four regions present", regions["ocean"] > 0 and regions["city"] > 0
		and regions["village"] > 0 and regions["wild"] > 0, str(regions))

	# ③ 道路：格数充足且地表为道路类型；散布物避让
	var road_cells: Dictionary = _main._road_cells
	_check("roads generated", road_cells.size() >= 8, "cells=%d" % road_cells.size())
	var dirt_paint: int = tw._paint_index("dirt")
	var road_painted: int = 0
	var props_on_road: int = 0
	for cell_v in road_cells.keys():
		var cell: Vector2i = cell_v
		var vertex := Vector2(float(cell.x), float(cell.y))
		var chunk: TerrainChunk = tw.get_chunk(Vector2i(int(cell.x) / 32, int(cell.y) / 32))
		if chunk == null:
			continue		# 未加载区块：paint 将在区块创建时从 _edited_chunks 恢复
		if tw.get_paint_type_at(vertex.x, vertex.y) == "dirt":
			road_painted += 1
		for node in get_tree().get_nodes_in_group("world_props"):
			if node is Node3D and (node as Node3D).global_position.distance_to(Vector3(vertex.x, 0, vertex.y)) < 0.6:
				props_on_road += 1
	var loaded_road_cells: int = 0
	for cell_v in road_cells.keys():
		var cell: Vector2i = cell_v
		if tw.get_chunk(Vector2i(int(cell.x) / 32, int(cell.y) / 32)) != null:
			loaded_road_cells += 1
	_check("road cells painted", loaded_road_cells == 0 or road_painted >= int(loaded_road_cells * 0.9),
		"%d/%d loaded=%d" % [road_painted, road_cells.size(), loaded_road_cells])
	_check("props avoid roads", props_on_road == 0, "on_road=%d" % props_on_road)

	# ④ 城市建筑：按配置数量放置于城市区（可建造平地）
	var expected_buildings: int = 0
	var scatter_cfg: Dictionary = tw.get_terrain_rules() if false else (
		DataRegistry.get_data("worldgen", "worldgen.scatter.default") as Dictionary)
	var cb_v = scatter_cfg.get("city_buildings", [])
	if cb_v is Array:
		for b in cb_v:
			if b is Dictionary:
				expected_buildings += int((b as Dictionary).get("count", 1))
	var buildings3d: int = 0
	for node in get_tree().get_nodes_in_group("buildings3d"):
		buildings3d += 1
	_check("city buildings placed", buildings3d >= expected_buildings,
		"placed=%d expected>=%d" % [buildings3d, expected_buildings])

	# ⑤ 确定性：同种子两次生成的基础高度一致（含区域整平项）
	var tw2: TerrainWorld = TerrainWorld.new()
	tw2.set_world_seed(37)
	var same: bool = true
	for i in 40:
		var wx: int = randi() % 128
		var wz: int = randi() % 128
		if not is_equal_approx(tw.get_base_height(wx, wz), tw2.get_base_height(wx, wz)):
			same = false
			break
	_check("staged heights deterministic", same, "")
	tw2.free()

	# ⑥ 城市平地可建造：城市区内抽查格子坡度平缓（建筑规则放行）
	var flat_ok: bool = false
	for wz in range(0, 126, 4):
		for wx in range(0, 126, 4):
			if tw.get_region_at(float(wx) + 0.5, float(wz) + 0.5) != "city":
				continue
			var h0: float = tw.get_height(float(wx) + 0.5, float(wz) + 0.5)
			var slope: float = maxf(absf(tw.get_height(float(wx) + 2.5, float(wz) + 0.5) - h0),
				absf(tw.get_height(float(wx) + 0.5, float(wz) + 2.5) - h0))
			if slope < 0.9:
				flat_ok = true
				break
		if flat_ok:
			break
	_check("city district flat & buildable", flat_ok, "")

	print("RESULT worldgen_stages fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)

extends Node
## 掉落表随机回归：区间数量（0~4 二项式，中间高两边低）、固定数量、概率、自定义权重、植物种子掉落配置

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
	for i in 3:
		await get_tree().process_frame
	_run_checks()
	print("RESULT loot_table fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 固定数量保持原样
	_check("fixed count unchanged", LootTable.roll_count({"count": 3}) == 3, "")
	_check("range count min", LootTable.roll_count({"count_min": 2, "count_max": 2}) == 2, "")

	# ② 0~4 二项式分布：全部落在 0..4，2 最常见、0/4 最稀有
	var counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0, 4: 0}
	var out_of_range: int = 0
	var samples: int = 20000
	for i in samples:
		var c: int = LootTable.roll_count({"count_min": 0, "count_max": 4})
		if c < 0 or c > 4:
			out_of_range += 1
			continue
		counts[c] += 1
	_check("bell counts within range", out_of_range == 0, "bad=%d" % out_of_range)
	_check("middle count most likely", int(counts[2]) > int(counts[0]) and int(counts[2]) > int(counts[4])
		and int(counts[2]) > int(counts[1]) and int(counts[2]) > int(counts[3]),
		str(counts))
	_check("edges rare", int(counts[0]) < int(counts[1]) and int(counts[4]) < int(counts[3]), str(counts))
	var freq2: float = float(counts[2]) / float(samples)
	_check("bell peak near 6/16", absf(freq2 - 0.375) < 0.03, "freq=%.3f" % freq2)
	var freq0: float = float(counts[0]) / float(samples)
	_check("bell edge near 1/16", absf(freq0 - 0.0625) < 0.02, "freq=%.3f" % freq0)

	# ③ 自定义权重覆盖分布
	var zero_hits: int = 0
	for i in 500:
		zero_hits += LootTable.roll_count({"count_min": 0, "count_max": 2, "count_weights": [1, 0, 0]})
	_check("custom weights force low", zero_hits == 0, str(zero_hits))
	var high_hits: int = 0
	for i in 200:
		high_hits += LootTable.roll_count({"count_min": 0, "count_max": 2, "count_weights": [0, 0, 1]})
	_check("custom weights force high", high_hits == 400, str(high_hits))

	# ④ chance 与 roll_drops
	for i in 200:
		if not LootTable.roll_drops([{"id": "item.wood", "count": 1, "chance": 0.0}]).is_empty():
			_check("chance 0 drops nothing", false, "")
			break
	_check("chance 0 drops nothing", true, "")
	var rolled: Array = LootTable.roll_drops([{"id": "item.oak_seed", "chance": 1.0, "count_min": 0, "count_max": 4}])
	var rolled_bad: bool = false
	for entry in rolled:
		var c: int = int((entry as Dictionary).get("count", 0))
		if c < 0 or c > 4:
			rolled_bad = true
	_check("roll_drops seed count 0..4", not rolled_bad, str(rolled))

	# ⑤ 植物配置：每种植物的种子只在成熟阶段掉落，且数量为 0~4 区间
	var plant_ids: Array = []
	for plant in DataRegistry.get_all("plants"):
		if plant is Dictionary and str((plant as Dictionary).get("seed_item", "")) != "":
			plant_ids.append(str((plant as Dictionary).get("id", "")))
	_check("plants with seeds discovered", plant_ids.size() >= 10, str(plant_ids.size()))
	var bad: Array = []
	for pid in plant_ids:
		var p: Dictionary = DataRegistry.get_data("plants", pid)
		var seed_id: String = str(p.get("seed_item", ""))
		var defs: Array = p.get("stage_defs", [])
		if defs.is_empty():
			bad.append("no-stages:" + pid)
			continue
		var found_seed: bool = false
		for i in defs.size():
			var drops: Array = (defs[i] as Dictionary).get("drops", [])
			for drop in drops:
				if str((drop as Dictionary).get("id", "")) != seed_id:
					continue
				if i != defs.size() - 1:
					bad.append("seed-too-early:" + pid)
				if not (drop as Dictionary).has("count_min") or int((drop as Dictionary).get("count_max", -1)) != 4:
					bad.append("seed-count:" + pid)
				found_seed = true
		if not found_seed:
			bad.append("no-seed-drop:" + pid)
	_check("all plants drop 0-4 seeds at mature stage only", bad.is_empty(), str(bad))

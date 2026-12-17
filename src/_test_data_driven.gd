extends Node
## 架构数据驱动回归：difficulties / faction relations / loadouts / worldgen
## 验证数据来自 JSON 且消费方（DifficultyManager / FactionManager / Main3D）正确读取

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
	for i in 3:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT data_driven fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① difficulties JSON 四档齐全且数值正确
	var diff_by_level: Dictionary = {}
	for data in DataRegistry.get_all("difficulties"):
		if data is Dictionary and (data as Dictionary).has("level"):
			diff_by_level[int((data as Dictionary)["level"])] = data
	_check("difficulties four levels", diff_by_level.size() == 4, str(diff_by_level.keys()))
	var expected_hp: Dictionary = {0: 0.7, 1: 1.0, 2: 1.5, 3: 2.2}
	var expected_ids: Array = ["difficulty.easy", "difficulty.normal", "difficulty.hard", "difficulty.nightmare"]
	var diff_bad: Array = []
	for level in expected_hp.keys():
		if not diff_by_level.has(level):
			diff_bad.append("missing:%d" % level)
			continue
		var row: Dictionary = diff_by_level[level]
		if not is_equal_approx(float(row.get("enemy_hp_mult", -1.0)), float(expected_hp[level])):
			diff_bad.append("hp:%d" % level)
		if String(row.get("id", "")) != String(expected_ids[level]):
			diff_bad.append("id:%d" % level)
	_check("difficulties values", diff_bad.is_empty(), str(diff_bad))

	# ② DifficultyManager 消费 JSON
	DifficultyManager.set_difficulty(2)
	_check("DifficultyManager reads JSON",
		is_equal_approx(DifficultyManager.get_enemy_hp_mult(), 1.5) and DifficultyManager.get_max_enemies() == 25,
		"hp=%.2f max=%d" % [DifficultyManager.get_enemy_hp_mult(), DifficultyManager.get_max_enemies()])
	DifficultyManager.set_difficulty(1)

	# ③ faction relations 数据驱动
	var r_bad: Array = []
	if FactionManager.get_relation("faction.player", "faction.zombie") != FactionManager.Relation.HOSTILE:
		r_bad.append("player>zombie")
	if FactionManager.get_relation("faction.wildlife", "faction.zombie") != FactionManager.Relation.FLEE:
		r_bad.append("wildlife>zombie")
	if FactionManager.get_relation("faction.zombie", "faction.wildlife") != FactionManager.Relation.ATTACK:
		r_bad.append("zombie>wildlife")
	if FactionManager.get_relation("faction.boss", "faction.demon") != FactionManager.Relation.NEUTRAL:
		r_bad.append("boss>demon")
	_check("faction relations from JSON", r_bad.is_empty(), str(r_bad))
	var faction_bad: Array = []
	for fid in ["faction.player", "faction.wildlife", "faction.zombie", "faction.demon", "faction.boss"]:
		var fdata = DataRegistry.get_data("factions", fid)
		if not (fdata is Dictionary) or not ((fdata as Dictionary).get("relations", null) is Dictionary):
			faction_bad.append(fid)
	_check("faction JSON has relations", faction_bad.is_empty(), str(faction_bad))

	# ④ loadouts JSON
	var loadout_v = DataRegistry.get_data("loadouts", "loadout.starter")
	var entries: Array = []
	if loadout_v is Dictionary:
		var raw = (loadout_v as Dictionary).get("entries", [])
		if raw is Array:
			entries = raw
	_check("loadout entries count", entries.size() == 9, str(entries.size()))
	var loadout_bad: Array = []
	for entry in entries:
		if not (entry is Dictionary):
			loadout_bad.append("not_dict")
			continue
		var iid: String = str((entry as Dictionary).get("id", ""))
		if DataRegistry.get_item(iid).is_empty() and DataRegistry.get_data("tools", iid).is_empty():
			loadout_bad.append(iid)
	_check("loadout ids resolvable", loadout_bad.is_empty(), str(loadout_bad))

	# ⑤ worldgen JSON
	var wg_v = DataRegistry.get_data("worldgen", "worldgen.scatter.default")
	var wg_bad: Array = []
	if not (wg_v is Dictionary):
		wg_bad.append("missing")
	else:
		var wg: Dictionary = wg_v
		var gather = wg.get("gather", {})
		if not (gather is Dictionary) or int((gather as Dictionary).get("tree_count", 0)) != 26 \
				or int((gather as Dictionary).get("rock_count", 0)) != 12:
			wg_bad.append("gather")
		var ores = wg.get("ores", [])
		if not (ores is Array) or (ores as Array).size() < 3:
			wg_bad.append("ores")
		else:
			for spec in ores:
				if not (spec is Dictionary):
					wg_bad.append("ore_not_dict")
					continue
				var oid: String = str((spec as Dictionary).get("id", ""))
				if DataRegistry.get_data("objects", oid).is_empty():
					wg_bad.append(oid)
	_check("worldgen scatter config", wg_bad.is_empty(), str(wg_bad))

	# ⑥ Main3D 实际消费 loadout（开局物资入包）
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	var player: Player3D = _main.player
	if player == null:
		_check("Main3D player exists", false)
		return
	_check("starter wood applied", player.inv.count_item("item.wood") == 12, str(player.inv.count_item("item.wood")))
	_check("starter pickaxe applied", player.inv.count_item("tool.pickaxe.stone") == 1, str(player.inv.count_item("tool.pickaxe.stone")))

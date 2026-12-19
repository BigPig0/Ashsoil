extends Node
## P2 宝箱与探索奖励回归：数据、世界散布、一次性开启掉落

var _main: Main3D = null
var _player: Player3D = null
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
	print("RESULT chests fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 两种宝箱数据与掉落引用
	var chest_ids: Array = ["object.chest_wood", "object.chest_cave"]
	var chest_bad: Array = []
	var drop_bad: Array = []
	for cid in chest_ids:
		var data = DataRegistry.get_data("objects", str(cid))
		if not (data is Dictionary):
			chest_bad.append(str(cid))
			continue
		for interaction in (data as Dictionary).get("interactions", []):
			for drop in (interaction as Dictionary).get("drops", []):
				var did: String = str((drop as Dictionary).get("id", ""))
				if DataRegistry.get_item(did).is_empty() and DataRegistry.get_data("tools", did).is_empty():
					drop_bad.append(did)
	_check("2 chest objects exist", chest_bad.is_empty(), str(chest_bad))
	_check("chest drops resolve to items", drop_bad.is_empty(), str(drop_bad))
	# ①b 随机内容配置：1~5 种、总价值预算、种子入池
	var loot_bad: Array = []
	var seed_ids: Array = ["item.wheat_seed", "item.carrot_seed", "item.cabbage_seed", "item.corn_seed",
		"item.potato_seed", "item.pumpkin_seed", "item.rice_seed", "item.tomato_seed", "item.chili_seed", "item.oak_seed"]
	for cid in chest_ids:
		var data: Dictionary = DataRegistry.get_data("objects", str(cid))
		var loot_v = data.get("loot", {})
		if not (loot_v is Dictionary):
			loot_bad.append("no-loot:" + str(cid))
			continue
		var loot: Dictionary = loot_v
		if float(loot.get("value_min", 0.0)) <= 0.0 or float(loot.get("value_max", 0.0)) < float(loot.get("value_min", 0.0)):
			loot_bad.append("bad-value:" + str(cid))
		if ((loot.get("types_weights", []) as Array).size() < 5):
			loot_bad.append("types-weights:" + str(cid))
		var pool_seed: bool = false
		for entry in loot.get("pool", []):
			var eid: String = str((entry as Dictionary).get("id", ""))
			if DataRegistry.get_item(eid).is_empty() and DataRegistry.get_data("tools", eid).is_empty():
				loot_bad.append("pool-id:" + eid)
			if eid in seed_ids:
				pool_seed = true
		if not pool_seed:
			loot_bad.append("no-seed:" + str(cid))
	_check("chest loot config valid with seeds", loot_bad.is_empty(), str(loot_bad))

	# ①c 随机内容统计：种类 1~5 且 1 种最多、越多越少；总价值接近预算
	var wood_data: Dictionary = DataRegistry.get_data("objects", "object.chest_wood")
	var loot_cfg: Dictionary = wood_data.get("loot", {})
	var type_counts: Dictionary = {1: 0, 2: 0, 3: 0, 4: 0, 5: 0}
	var value_bad: int = 0
	var saw_seed: bool = false
	var unique_bad: int = 0
	var samples: int = 3000
	for i in samples:
		var rolled: Array = LootTable.roll_chest_loot(wood_data)
		if rolled.is_empty() or rolled.size() > 5:
			unique_bad += 1
			continue
		type_counts[rolled.size()] = int(type_counts.get(rolled.size(), 0)) + 1
		var seen: Dictionary = {}
		var total_value: float = 0.0
		for entry in rolled:
			var eid: String = str((entry as Dictionary).get("id", ""))
			if seen.has(eid):
				unique_bad += 1
			seen[eid] = true
			total_value += LootTable.item_value(eid) * float((entry as Dictionary).get("count", 1))
			if eid in seed_ids:
				saw_seed = true
		var vmin: float = float(loot_cfg.get("value_min", 18.0))
		var vmax: float = float(loot_cfg.get("value_max", 34.0))
		if total_value < vmin * 0.5 or total_value > vmax * 1.6:
			value_bad += 1
	_check("chest rolls 1-5 unique item types", unique_bad == 0, "bad=%d" % unique_bad)
	_check("1 type most likely", int(type_counts[1]) > int(type_counts[2])
		and int(type_counts[2]) > int(type_counts[3]) and int(type_counts[3]) > int(type_counts[5]),
		str(type_counts))
	_check("chest value matches budget", value_bad <= samples / 50, "bad=%d/%d" % [value_bad, samples])
	_check("seeds appear in chest loot", saw_seed, "")
	var wg = DataRegistry.get_data("worldgen", "worldgen.scatter.default")
	var chest_specs: Array = (wg as Dictionary).get("chests", []) if wg is Dictionary else []
	_check("worldgen chest config", chest_specs.size() == 2, str(chest_specs.size()))

	# ② 场景生成宝箱
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("Main3D player exists", false)
		return
	var chests: Array = []
	for prop in get_tree().get_nodes_in_group("world_props"):
		if prop is WorldProp and (prop as WorldProp).kind == WorldProp.Kind.CHEST:
			chests.append(prop)
	_check("chests scattered in world", chests.size() >= 8, str(chests.size()))

	# ②b 每日随机宝箱：每次生成 per_day 个，总数受 max_total 限制
	var daily_cfg = (wg as Dictionary).get("daily_chests", {}) if wg is Dictionary else {}
	_check("daily chest config exists", daily_cfg is Dictionary and (daily_cfg as Dictionary).has("per_day")
		and (daily_cfg as Dictionary).has("max_total"), str(daily_cfg))
	var per_day: int = int((daily_cfg as Dictionary).get("per_day", 1)) if daily_cfg is Dictionary else 1
	var max_total: int = int((daily_cfg as Dictionary).get("max_total", 0)) if daily_cfg is Dictionary else 0
	var before_daily: int = _main._count_chests_in_world()
	_main._spawn_daily_chests()
	var after_daily: int = _main._count_chests_in_world()
	_check("daily spawn adds chests", after_daily > before_daily,
		"%d→%d (per_day=%d)" % [before_daily, after_daily, per_day])
	_check("daily spawn respects per_day", after_daily - before_daily <= per_day,
		"+%d" % (after_daily - before_daily))
	for i in 30:
		_main._spawn_daily_chests()
	_check("daily chest total capped", max_total <= 0 or _main._count_chests_in_world() <= max_total,
		"%d/%d" % [_main._count_chests_in_world(), max_total])

	# ③ 开启木箱：掉落入包 + 节点释放
	var wood_chest: WorldProp = null
	for prop in chests:
		if str((prop as WorldProp).object_data.get("id", "")) == "object.chest_wood":
			wood_chest = prop
			break
	if wood_chest == null:
		_check("wood chest found", false)
		return
	var before_total: int = _count_all_items()
	var block_msg: String = wood_chest.hit_by_tool([{"attack_type": "harvest"}], 5.0, _player)
	wood_chest.take_damage(50.0, _player)
	_check("chest cannot be attacked", is_instance_valid(wood_chest) and not wood_chest.destroyed
		and block_msg == I18nManager.t("game.interact.chest_cannot_attack") and _count_all_items() == before_total, block_msg)
	_main._open_chest(wood_chest)
	await get_tree().process_frame
	var after_total: int = _count_all_items()
	_check("opening chest grants loot", after_total > before_total, "%d→%d" % [before_total, after_total])
	_check("opened chest is removed", not is_instance_valid(wood_chest) or wood_chest.is_queued_for_deletion())


func _count_all_items() -> int:
	var total: int = 0
	for slot in _player.inv.inventory:
		if slot is Dictionary:
			total += int((slot as Dictionary).get("quantity", 1))
	for slot in _player.inv.hotbar:
		if slot is Dictionary:
			total += int((slot as Dictionary).get("quantity", 1))
	return total

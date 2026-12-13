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
				if DataRegistry.get_item(did) == null and DataRegistry.get_data("tools", did) == null:
					drop_bad.append(did)
	_check("2 chest objects exist", chest_bad.is_empty(), str(chest_bad))
	_check("chest drops resolve to items", drop_bad.is_empty(), str(drop_bad))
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
	wood_chest.hit_by_tool([{"attack_type": "harvest"}], 5.0, _player)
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

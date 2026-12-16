extends Node
## P2 事件框架回归：兽潮数据、波次生成、掉落倍率、开始/结束事件

var _main: Main3D = null
var _fails: int = 0
var _started_count: int = 0
var _ended_count: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("event_started", _on_started)
	EventBus.subscribe("event_ended", _on_ended)
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_started(_data = null) -> void:
	_started_count += 1


func _on_ended(_data = null) -> void:
	_ended_count += 1


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT events fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 事件数据与事件敌人
	var event_data = DataRegistry.get_data("events", "event.beast_tide")
	_check("beast tide event exists", event_data is Dictionary)
	if event_data is Dictionary:
		_check("event has 3 waves", int((event_data as Dictionary).get("waves", 0)) == 3,
			str((event_data as Dictionary).get("waves", 0)))
	var table: Array = (event_data as Dictionary).get("spawn_table", []) if event_data is Dictionary else []
	var bad_creature: Array = []
	for entry in table:
		var cid: String = str((entry as Dictionary).get("id", ""))
		var data = DataRegistry.get_data("creatures", cid)
		if not (data is Dictionary) or bool((data as Dictionary).get("wild", false)):
			bad_creature.append(cid)
	_check("event spawn table uses hostile creatures", bad_creature.is_empty(), str(bad_creature))
	# 第一夜营地事件：仅第 1 天白天触发一次（V4.0 首日生存引导）
	var prep = DataRegistry.get_data("events", "event.first_night_prep")
	_check("first night prep event exists", prep is Dictionary)
	if prep is Dictionary:
		var prep_trigger: Dictionary = (prep as Dictionary).get("trigger", {})
		_check("prep triggers on day 1 daytime once",
			int(prep_trigger.get("day_min", 0)) == 1 and int(prep_trigger.get("day_max", -1)) == 1
			and str(prep_trigger.get("time", "")) == "day" and bool(prep_trigger.get("once", false)))

	# ② 实例化主场景（关闭自动生成，手动驱动事件）
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	if _main.spawn_system == null:
		_check("spawn system exists", false)
		return
	_main.spawn_system.set_process(false)
	_main.spawn_system._refresh_event_data()
	_check("event pool loads events", _main.spawn_system._event_pool.size() >= 1,
		str(_main.spawn_system._event_pool.size()))
	# 触发条件过滤：day_min=5 前不可选；D5 后可选
	var cycle: float = GameManager.get_cycle_duration_seconds()
	GameManager.game_time = 1.0 * cycle + 60.0		# D2
	_check("event not pickable before day_min", _main.spawn_system._pick_event().is_empty())
	GameManager.game_time = 0.5 * cycle				# D1 白天
	# 主场景在首帧可能已自动触发一次性引导事件，清空触发记录后单独验证可抽取性
	_main.spawn_system._fired_once_events.clear()
	_main.spawn_system._last_event_day = -99
	var prep_pick: Dictionary = _main.spawn_system._pick_event(true, true)
	_check("first night prep pickable on day 1", str(prep_pick.get("id", "")) == "event.first_night_prep",
		str(prep_pick.get("id", "")))
	GameManager.game_time = 5.0 * cycle + 60.0		# D6
	_check("event pickable at day 6", not _main.spawn_system._pick_event().is_empty())

	# ③ 启动事件 → 波次生成 3 只敌人（掉落倍率 2 + buff 伤害倍率 1.2）
	var before_enemies: int = _count_event_enemies()
	_main.spawn_system._start_event(event_data)
	_check("event starts", _main.spawn_system._event_active)
	_check("event_started emitted", _started_count >= 1, str(_started_count))
	_check("active event id matches", str(_main.spawn_system._active_event.get("id", "")) == "event.beast_tide")
	_main.spawn_system._spawn_event_wave()
	await get_tree().process_frame
	var after_enemies: int = _count_event_enemies()
	_check("wave spawns 3 enemies", after_enemies - before_enemies == 3, "%d→%d" % [before_enemies, after_enemies])
	var all_loot_doubled: bool = true
	var buff_applied: bool = false
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and (npc as NPC3D).loot_mult > 1.0:
			if (npc as NPC3D).loot_mult < 2.0:
				all_loot_doubled = false
			# buff damage_mult=1.2：damage 应等于基础值 ×1.2（变异狼 12→14.4 / 巨鼠 6→7.2）
			var base_damage: float = float((npc as NPC3D).enemy_data.get("damage", 0))
			if is_equal_approx((npc as NPC3D).damage, base_damage * 1.2):
				buff_applied = true
	_check("event enemies have 2x loot", all_loot_doubled)
	_check("event buff damage mult applied", buff_applied)

	# ④ 结束事件（rewards 掉落结算）
	var pickups_before: int = get_tree().get_nodes_in_group("item_pickups").size()
	_main.spawn_system._end_event()
	await get_tree().process_frame
	var pickups_after: int = get_tree().get_nodes_in_group("item_pickups").size()
	_check("event ends", not _main.spawn_system._event_active)
	_check("event_ended emitted", _ended_count >= 1, str(_ended_count))
	_check("event rewards drop pickups", pickups_after >= pickups_before + 1, "%d→%d" % [pickups_before, pickups_after])

	# ⑤ 事件开关：core 默认开启；MOD 可向前覆盖关闭
	_check("event enabled by default", bool((event_data as Dictionary).get("enabled", true)))
	var mod_root: String = "user://cache/mods/_test_events_mod/"
	_write_json(mod_root + "manifest.json", {
		"id": "_test_events_mod", "name": "事件开关测试", "version": "0.0.1", "dependencies": ["core"],
	})
	_write_json(mod_root + "data/events/disable_beast_tide.json", {
		"override": "core:event.beast_tide", "fields": ["enabled"], "enabled": false,
	})
	ModManager._scan_mod_directory(mod_root, true)
	ModManager._load_single_mod("_test_events_mod")
	var merged = DataRegistry.get_data_by_ns("core", "event.beast_tide", "events")
	_check("mod override disables core event",
		merged == null or (merged is Dictionary and ((merged as Dictionary).is_empty()
		or not bool((merged as Dictionary).get("enabled", true)))))
	_main.spawn_system._event_pool.clear()
	_main.spawn_system._refresh_event_data()
	var remaining_ids: Array = []
	for ev in _main.spawn_system._event_pool:
		remaining_ids.append(str((ev as Dictionary).get("id", "")))
	_check("disabled event excluded from pool", not remaining_ids.has("event.beast_tide"), str(remaining_ids))
	_check("other events remain in pool", remaining_ids.has("event.first_night_prep"), str(remaining_ids))
	_cleanup_mod(mod_root)


func _write_json(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(data))
		file.close()


func _cleanup_mod(root: String) -> void:
	for rel in ["manifest.json", "data/events/disable_beast_tide.json"]:
		if FileAccess.file_exists(root + rel):
			DirAccess.remove_absolute(root + rel)
	DirAccess.remove_absolute(root + "data/events")
	DirAccess.remove_absolute(root + "data")
	DirAccess.remove_absolute(root)


func _count_event_enemies() -> int:
	var count: int = 0
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and (npc as NPC3D).loot_mult > 1.0:
			count += 1
	return count

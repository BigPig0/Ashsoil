extends Node
## P1 收尾回归：钓鱼（数据/甩竿/咬钩/起竿/耐久）与保暖接入温度（防具+暖茶）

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
	print("RESULT fishing_warmth fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_water(center: Vector3) -> Vector3:
	for i in 400:
		var p: Vector3 = center + Vector3(randf_range(-90, 90), 0, randf_range(-90, 90))
		if not _main.terrain_world.is_inside_bounds(p.x, p.z):
			continue
		if _main.terrain_world.get_height(p.x, p.z) < TerrainWorld.SEA_LEVEL - 0.3:
			p.y = TerrainWorld.SEA_LEVEL
			return p
	return Vector3.ZERO


func _run_checks() -> void:
	# ① 鱼类与钓竿数据
	var item_bad: Array = []
	for iid in ["item.fish_big", "item.fish_deep"]:
		if DataRegistry.get_item(str(iid)).is_empty():
			item_bad.append(str(iid))
	_check("fish items exist", item_bad.is_empty(), str(item_bad))
	var rod_bad: Array = []
	for rid in ["tool.rod.wood", "tool.rod.iron", "tool.rod.adamant"]:
		var tool = DataRegistry.get_data("tools", str(rid))
		if not (tool is Dictionary) or not (tool as Dictionary).has("fishing"):
			rod_bad.append(str(rid))
	_check("fishing rods exist with fishing config", rod_bad.is_empty(), str(rod_bad))
	var pool_bad: Array = []
	for rid in ["tool.rod.wood", "tool.rod.iron", "tool.rod.adamant"]:
		var tool: Dictionary = DataRegistry.get_data("tools", str(rid))
		for entry in (tool.get("fishing", {}) as Dictionary).get("pool", []):
			var pid: String = str((entry as Dictionary).get("id", ""))
			if DataRegistry.get_item(pid).is_empty():
				pool_bad.append(pid)
	_check("rod fish pools resolve", pool_bad.is_empty(), str(pool_bad))

	# ② 实例化主场景
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("Main3D player exists", false)
		return

	# ③ 温度修正单字段 temperature_mod（正=保暖 / 负=降温）：皮甲 4 件 = +4；暖茶临时 +6
	for slot in ["head", "body_top", "body_bottom", "shoes"]:
		_player.equipment[slot] = {"id": "item.%s_leather" % slot_name(slot), "temperature_mod": 1, "durability": 100}
	_check("armor temperature_mod sums to 4", is_equal_approx(_player.get_temperature_mod(), 4.0),
		"%.0f" % _player.get_temperature_mod())
	_player.consume_food(DataRegistry.get_item("item.warm_tea"))
	_check("warm tea adds timed +6", is_equal_approx(_player._body_temp_buff_offset, 6.0)
		and is_equal_approx(_player._body_temp_buff_duration, 300.0), "offset=%.0f" % _player._body_temp_buff_offset)
	# 保暖抬升体感温度：环境 -5 + 装备 4 + 暖茶 6 = 5°C；体温模型下掉血改由体温判定
	_player.hp = 100.0
	_player.environment_temperature = -5.0
	_player.fire_warmth = 0.0
	_player.shelter_ratio = 0.0
	_check("warmth raises felt temperature", is_equal_approx(_player.get_felt_temperature(), 5.0),
		"felt=%.1f" % _player.get_felt_temperature())
	_player.body_temperature = 34.0
	_player._apply_temperature_damage(1.0)
	_check("hypothermia drains hp", _player.hp < 100.0, "hp=%.1f" % _player.hp)
	# 暖茶过期后体感温度回落 6°C
	_player._warm_tea_timer = 0.0
	_player._warm_tea_bonus = 0.0
	_player._body_temp_buff_timer = 0.0
	_player._body_temp_buff_offset = 0.0
	_check("felt drops without warm tea", is_equal_approx(_player.get_felt_temperature(), -1.0),
		"felt=%.1f" % _player.get_felt_temperature())
	_player.body_temperature = 37.0
	_player.environment_temperature = 20.0
	_player.hp = 100.0

	# ④ 钓鱼：木钓竿 → 甩竿 → 咬钩 → 起竿（成功率 55%，最多重试 20 次）
	_player.inv.hotbar[0] = {"id": "tool.fishing_rod.wood", "quantity": 1, "durability": 80}
	_player.inv.hotbar_index = 0
	var water: Vector3 = _find_water(_player.global_position)
	if water == Vector3.ZERO:
		print("SKIP  no water found for fishing test")
	else:
		var started: bool = _player.try_fishing_click(water)
		_check("cast fishing rod at water", started and _player._fishing_state == Player3D.FISHING_WAIT, str(_player._fishing_state))
		var caught: bool = false
		for attempt in 20:
			if _player._fishing_state == Player3D.FISHING_IDLE:
				_player.try_fishing_click(water)
			_player._fishing_timer = 0.0
			_player._update_fishing(0.016)
			if _player._fishing_state != Player3D.FISHING_HOOKED:
				continue
			_player.try_fishing_click(water)
			if _player.get_item_count("item.fish_small") >= 1:
				caught = true
				break
		_check("reel in catches fish", caught and _player._fishing_state == Player3D.FISHING_IDLE,
			"fish=%d state=%d" % [_player.get_item_count("item.fish_small"), _player._fishing_state])
		var rod_slot: Dictionary = _player.get_hotbar_selected_item()
		_check("fishing consumes rod durability", int(rod_slot.get("durability", 80)) < 80,
			str(rod_slot.get("durability", 80)))
	# 陆地点击不消费（交给移动）
	var land: Vector3 = _find_land(_player.global_position)
	var land_ok: bool = _player.try_fishing_click(land)
	_check("land click not consumed by fishing", not land_ok and _player._fishing_state == Player3D.FISHING_IDLE, "%s h=%.1f" % [str(land_ok), _main.terrain_world.get_height(land.x, land.z)])


func _find_land(center: Vector3) -> Vector3:
	for i in 800:
		var p: Vector3 = center + Vector3(randf_range(-90, 90), 0, randf_range(-90, 90))
		if not _main.terrain_world.is_inside_bounds(p.x, p.z):
			continue
		var h: float = _main.terrain_world.get_height(p.x, p.z)
		if h > TerrainWorld.SEA_LEVEL + 1.0:
			p.y = h
			return p
	return center


func slot_name(slot: String) -> String:
	## 装备槽 → 防具物品 ID 片段
	match slot:
		"head":
			return "helmet"
		"body_top":
			return "chest"
		"body_bottom":
			return "legs"
		"shoes":
			return "boots"
	return slot

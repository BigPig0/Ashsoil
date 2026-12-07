extends Node
## 套装效果回归（内容体系 §6.3）：数据归属、4 件激活/脱件失效、皮甲疾跑、铁甲减伤、精金冷却、深渊夜视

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
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_run_checks()


func _unequip_all(player: Player3D) -> void:
	for slot in ["head", "body_top", "body_bottom", "shoes", "left_hand", "right_hand"]:
		player.unequip_slot(slot)


func _equip_set(player: Player3D, item_ids: Array) -> void:
	for item_id in item_ids:
		player.add_item(str(item_id), 1)
		var data = DataRegistry.get_item(str(item_id))
		if data is Dictionary:
			player.equip_item((data as Dictionary).duplicate(true))


func _run_checks() -> void:
	var player: Player3D = _main.player
	var sets: Dictionary = {
		"set.fiber": ["item.helmet_fiber", "item.chest_fiber", "item.legs_fiber", "item.boots_fiber"],
		"set.leather": ["item.helmet_leather", "item.chest_leather", "item.legs_leather", "item.boots_leather"],
		"set.iron": ["item.helmet_iron", "item.chest_iron", "item.legs_iron", "item.boots_iron"],
		"set.adamant": ["item.helmet_adamant", "item.chest_adamant", "item.legs_adamant", "item.boots_adamant"],
		"set.abyss": ["item.helmet_abyss", "item.chest_abyss", "item.legs_abyss", "item.boots_abyss"],
	}
	# ① 数据归属：五套各 4 件；四个有被动的套装 buff 可解析
	var set_counts: Dictionary = {}
	for set_id in sets.keys():
		set_counts[set_id] = 0
	for item in DataRegistry.get_all("items"):
		if not (item is Dictionary):
			continue
		var set_id: String = str((item as Dictionary).get("set_id", ""))
		if set_counts.has(set_id):
			set_counts[set_id] = int(set_counts[set_id]) + 1
	var set_bad: Array = []
	for set_id in set_counts.keys():
		if int(set_counts[set_id]) != 4:
			set_bad.append("%s=%d" % [set_id, int(set_counts[set_id])])
	_check("each armor set has 4 pieces with set_id", set_bad.is_empty(), str(set_bad))
	var buff_effects: Dictionary = {
		"set.leather": "sprint_boost", "set.iron": "guard",
		"set.adamant": "cooldown_reduction", "set.abyss": "night_vision",
	}
	var buff_bad: Array = []
	for set_id in buff_effects.keys():
		var matched: bool = false
		for buff in DataRegistry.get_all("buffs"):
			if buff is Dictionary and str((buff as Dictionary).get("type", "")) == "armor_set" and str((buff as Dictionary).get("set_id", "")) == str(set_id):
				matched = str((buff as Dictionary).get("effect", "")) == str(buff_effects[set_id])
		if not matched:
			buff_bad.append(str(set_id))
	_check("armor_set buffs resolvable", buff_bad.is_empty(), str(buff_bad))

	# ② 皮甲：3 件不激活；4 件激活疾跑；脱一件立即失效
	_unequip_all(player)
	_equip_set(player, (sets["set.leather"] as Array).slice(0, 3))
	_check("3 pieces do not activate", player.get_armor_set_buff().is_empty(), str(player.get_armor_set_buff()))
	_equip_set(player, [(sets["set.leather"] as Array)[3]])
	var leather_buff: Dictionary = player.get_armor_set_buff()
	_check("4 pieces activate leather set", str(leather_buff.get("set_id", "")) == "set.leather" and player.has_armor_set_effect("sprint_boost"), str(leather_buff.get("id", "")))
	var base_mult: float = player.get_move_speed_multiplier()
	player._activate_sprint_boost()
	var sprint_mult: float = player.get_move_speed_multiplier()
	_check("sprint boost +15%", is_equal_approx(sprint_mult, base_mult * 1.15) and player._sprint_timer > 0.0, "%.3f" % sprint_mult)
	player.unequip_slot("head")
	# 隔离环境倍率（天气/温度 Debuff/异能加速），只验证套装失效本身，避免时序抖动
	player.weather_speed_mult = 1.0
	player._debuffs.clear()
	player._speed_buff_timer = 0.0
	player._sprint_timer = 0.0
	_check("removing one piece deactivates", player.get_armor_set_buff().is_empty() and is_equal_approx(player.get_move_speed_multiplier(), 1.0), "%.3f" % player.get_move_speed_multiplier())

	# ③ 铁甲：首次受击不享受，1s 内下一次伤害 -20%
	_unequip_all(player)
	_equip_set(player, sets["set.iron"])
	_check("iron set activates guard", player.has_armor_set_effect("guard"), str(player.get_armor_set_buff().get("id", "")))
	player.hp = 100.0
	player.player_armor = 0.0		# 临时清零，单独观察减伤窗口
	player.take_damage(10.0)
	var first_loss: float = 100.0 - player.hp
	player.take_damage(10.0)
	var second_loss: float = 90.0 - player.hp
	_check("guard: first 10 / next 8", is_equal_approx(first_loss, 10.0) and is_equal_approx(second_loss, 8.0), "%.1f/%.1f" % [first_loss, second_loss])

	# ④ 精金：采集/攻击冷却 -10%
	_unequip_all(player)
	_equip_set(player, sets["set.adamant"])
	_check("adamant set cooldown -10%", player.has_armor_set_effect("cooldown_reduction") and is_equal_approx(player.get_attack_cooldown_multiplier(), 0.9), "%.2f" % player.get_attack_cooldown_multiplier())

	# ⑤ 深渊：夜间微光视界开启，白天/脱件关闭
	_unequip_all(player)
	_equip_set(player, sets["set.abyss"])
	_check("abyss set activates night vision", player.has_armor_set_effect("night_vision"), "")
	player.set_night(true)
	var light_ok: bool = player._set_vision_light != null and player._set_vision_light.visible and is_equal_approx(player._set_vision_light.omni_range, 6.0)
	_check("night vision light on at night", light_ok, "")
	player.set_night(false)
	_check("night vision light off at day", player._set_vision_light != null and not player._set_vision_light.visible, "")
	player.set_night(true)
	player.unequip_slot("head")
	_check("unequip abyss disables night vision", not player._set_vision_light.visible and player.get_armor_set_buff().is_empty(), "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

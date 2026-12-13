extends Node
## 配饰 5 栏回归（内容体系 §7）：10 件配饰数据、5 栏装备/同名去重/满栏替换、五类核心加成、配方链

var _main: Main3D = null
var _fails: int = 0

const ALL_SLOTS: Array = [
	"head", "body_top", "body_bottom", "shoes", "left_hand", "right_hand",
	"accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5",
]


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
	for slot in ALL_SLOTS:
		player.unequip_slot(str(slot))


func _equip(player: Player3D, item_id: String) -> bool:
	player.add_item(item_id, 1)
	var data = DataRegistry.get_item(item_id)
	if not (data is Dictionary):
		return false
	return player.equip_item((data as Dictionary).duplicate(true))


func _run_checks() -> void:
	var player: Player3D = _main.player
	var accessory_ids: Array = [
		"acc.swift_boots", "acc.power_bracer", "acc.warm_jade", "acc.lucky_coin", "acc.life_charm",
		"acc.magnet_glove", "acc.thorn_ring", "acc.night_goggle", "acc.harvest_badge", "acc.eagle_pendant",
	]
	var supported_keys: Array = [
		"move_speed", "mining_power", "knockback", "warmth", "temperature_mod", "drop_rate",
		"max_hp", "pickup_radius", "thorns", "night_vision", "harvest_bonus", "arrow_damage",
	]
	# ① 数据完整性：10 件配饰 + 效果键合法
	var data_bad: Array = []
	for accessory_id in accessory_ids:
		var data = DataRegistry.get_item(str(accessory_id))
		if not (data is Dictionary):
			data_bad.append("missing:" + str(accessory_id))
			continue
		var acc_data: Dictionary = data
		if str(acc_data.get("type", "")) != "accessory":
			data_bad.append("type:" + str(accessory_id))
		var effects: Array = acc_data.get("accessory_effects", [])
		if effects.is_empty():
			data_bad.append("effects:" + str(accessory_id))
		for effect in effects:
			if not supported_keys.has(str((effect as Dictionary).get("key", ""))):
				data_bad.append("key:" + str(accessory_id))
	_check("10 accessories with valid effect keys", data_bad.is_empty(), str(data_bad))

	# ② 5 个可制作配方引用可解析
	var recipe_ids: Array = [
		"recipe.acc.swift_boots", "recipe.acc.power_bracer", "recipe.acc.warm_jade",
		"recipe.acc.life_charm", "recipe.acc.harvest_badge",
	]
	var recipe_bad: Array = []
	for recipe_id in recipe_ids:
		var recipe = DataRegistry.get_data("recipes", str(recipe_id))
		if not (recipe is Dictionary):
			recipe_bad.append("missing:" + str(recipe_id))
			continue
		for material in (recipe as Dictionary).get("materials", []):
			var material_id: String = str((material as Dictionary).get("id", ""))
			if not (DataRegistry.get_item(material_id) is Dictionary):
				recipe_bad.append("mat:" + str(recipe_id) + ":" + material_id)
		var result_id: String = str(((recipe as Dictionary).get("result", {}) as Dictionary).get("id", ""))
		if not (DataRegistry.get_item(result_id) is Dictionary):
			recipe_bad.append("result:" + str(recipe_id))
	_check("accessory recipes resolvable", recipe_bad.is_empty(), str(recipe_bad))

	# ③ 5 栏装备 + 同名配饰只生效一次
	_unequip_all(player)
	_equip(player, "acc.lucky_coin")
	_equip(player, "acc.lucky_coin")
	var lucky_slots: int = 0
	for slot in ["accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5"]:
		var item: Dictionary = player.equipment.get(slot, {})
		if str(item.get("id", "")) == "acc.lucky_coin":
			lucky_slots += 1
	_check("same accessory occupies two slots", lucky_slots == 2, str(lucky_slots))
	_check("duplicate accessory counted once", is_equal_approx(player.get_accessory_bonus("drop_rate"), 0.15), "%.2f" % player.get_accessory_bonus("drop_rate"))

	# ④ 满 5 栏后第 6 件替换第 1 栏
	_equip(player, "acc.life_charm")
	_equip(player, "acc.warm_jade")
	_equip(player, "acc.magnet_glove")
	_equip(player, "acc.power_bracer")
	_check("6th accessory swaps slot 1", str(player.equipment.get("accessory_1", {}).get("id", "")) == "acc.power_bracer", str(player.equipment.get("accessory_1", {}).get("id", "")))

	# ⑤ 核心加成逐项校验（隔离天气/Debuff/临时加速，避免时序抖动）
	_unequip_all(player)
	player.weather_speed_mult = 1.0
	player._debuffs.clear()
	player._speed_buff_timer = 0.0
	player._sprint_timer = 0.0
	_equip(player, "acc.swift_boots")
	_check("swift boots move +10%", is_equal_approx(player.get_move_speed_multiplier(), 1.10), "%.2f" % player.get_move_speed_multiplier())
	_unequip_all(player)
	var base_max: float = player.max_hp
	_equip(player, "acc.life_charm")
	_check("life charm max hp +20", is_equal_approx(player.max_hp, base_max + 20.0), "%.0f→%.0f" % [base_max, player.max_hp])
	_unequip_all(player)
	_equip(player, "acc.warm_jade")
	_check("warm jade warmth +6", is_equal_approx(player.get_warmth_bonus(), 6.0), "%.0f" % player.get_warmth_bonus())
	_unequip_all(player)
	_equip(player, "acc.magnet_glove")
	_check("magnet glove pickup 4m", is_equal_approx(player.get_pickup_radius(), 4.0), "%.1f" % player.get_pickup_radius())
	_unequip_all(player)
	_equip(player, "acc.night_goggle")
	player.set_night(true)
	var vision_range: float = player._set_vision_light.omni_range if player._set_vision_light != null else -1.0
	_check("night goggle vision 5m at night", player._set_vision_light != null and player._set_vision_light.visible and is_equal_approx(vision_range, 5.0), "%.1f" % vision_range)
	player.set_night(false)

	# ⑥ 挖掘力 +2（对比装备力量护腕前后的采集上下文伤害）
	_unequip_all(player)
	player.add_item("tool.pickaxe.iron", 1)
	player.equip_item((DataRegistry.get_data("tools", "tool.pickaxe.iron") as Dictionary).duplicate(true))
	var dummy_prop: WorldProp = WorldProp.new()
	dummy_prop.setup_object(DataRegistry.get_data("objects", "object.rock"), WorldProp.Kind.ROCK)
	_main.add_child(dummy_prop)
	var mine_before: float = float(player._attack_context(dummy_prop).get("damage", 0.0))
	_equip(player, "acc.power_bracer")
	var mine_after: float = float(player._attack_context(dummy_prop).get("damage", 0.0))
	_check("power bracer mining +2", is_equal_approx(mine_after - mine_before, 2.0), "%.0f→%.0f" % [mine_before, mine_after])
	dummy_prop.queue_free()

	# ⑦ 弓箭伤害 +15%
	_unequip_all(player)
	player.add_item("tool.bow.iron", 1)
	player.add_item("item.arrow", 2)
	var quiver_stack: Dictionary = (DataRegistry.get_item("item.arrow") as Dictionary).duplicate(true)
	quiver_stack["quantity"] = 2
	player.equip_item_direct(quiver_stack)
	player.equip_item((DataRegistry.get_data("tools", "tool.bow.iron") as Dictionary).duplicate(true))
	var arrow_target: Node3D = Node3D.new()
	_main.add_child(arrow_target)
	var arrow_before: float = float(player._attack_context(arrow_target).get("damage", 0.0))
	_equip(player, "acc.eagle_pendant")
	var arrow_after: float = float(player._attack_context(arrow_target).get("damage", 0.0))
	_check("eagle pendant arrow +15%", is_equal_approx(arrow_after, arrow_before * 1.15), "%.1f→%.1f" % [arrow_before, arrow_after])
	arrow_target.queue_free()

	# ⑧ 荆棘反伤：假人近战攻击玩家 → 反弹 15%
	_unequip_all(player)
	_equip(player, "acc.thorn_ring")
	var dummy_npc: NPC3D = NPC3D.new()
	dummy_npc.setup({"id": "test.dummy", "name": "假人", "hp": 200.0}, _main.terrain_world, player)
	_main.add_child(dummy_npc)
	var npc_hp_before: float = dummy_npc.hp
	player.hp = 100.0
	player.player_armor = 0.0
	player.take_damage(10.0, dummy_npc)
	var reflected: float = npc_hp_before - dummy_npc.hp
	_check("thorn ring reflects 15%", is_equal_approx(reflected, 1.5), "%.2f" % reflected)
	dummy_npc.queue_free()

	# ⑨ 装备快照包含配饰栏
	var snapshot: Dictionary = player.get_equipment_snapshot()
	_check("equipment snapshot includes accessory slots", snapshot.has("accessory_1"), str(snapshot.keys()))

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

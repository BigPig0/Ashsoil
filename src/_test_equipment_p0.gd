extends Node
## 内容体系 P0 回归：五级材质/工具、防具 20 件、配方引用完整性、mine_tier 门控、防具耐久/修复、冶炼链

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


func _id_exists(item_id: String) -> bool:
	if item_id == "":
		return false
	for category in ["items", "tools", "buildings", "objects", "skills", "recipe_types", "ores"]:
		var data = DataRegistry.get_data(category, item_id)
		if data is Dictionary and not (data as Dictionary).is_empty():
			return true
	return false


func _run_checks() -> void:
	var player: Player3D = _main.player
	# ① 五级工具（镐/斧/剑 level 0~4）
	var suffixes: Array = ["wood", "stone", "iron", "adamantine", "abyss"]
	var missing_tools: Array = []
	for tier in suffixes.size():
		for base in ["pickaxe", "axe", "sword"]:
			var tool_id: String = "tool.%s.%s" % [base, suffixes[tier]]
			var data = DataRegistry.get_data("tools", tool_id)
			if not (data is Dictionary) or int((data as Dictionary).get("level", -1)) != tier:
				missing_tools.append(tool_id)
	_check("five-tier pickaxe/axe/sword 0~4", missing_tools.is_empty(), str(missing_tools))
	# 弓：T0 木 / T2 铁 / T3 精金 / T4 深渊（T1 无弓）
	var bow_levels: Dictionary = {"tool.bow.wood": 0, "tool.bow.iron": 2, "tool.bow.adamantine": 3, "tool.bow.abyss": 4}
	var bad_bows: Array = []
	for bow_id in bow_levels.keys():
		var bow_data = DataRegistry.get_data("tools", str(bow_id))
		if not (bow_data is Dictionary) or int((bow_data as Dictionary).get("level", -1)) != int(bow_levels[bow_id]):
			bad_bows.append(bow_id)
	if _id_exists("tool.bow.stone"):
		bad_bows.append("tool.bow.stone should not exist")
	_check("bow matrix T0/T2/T3/T4", bad_bows.is_empty(), str(bad_bows))
	# 全部工具都有耐久与可解析修复材料（仅校验本轮 P0 工具族；MOD 旧工具不在范围内）
	var tool_patterns: Array = ["tool.pickaxe.", "tool.axe.", "tool.sword.", "tool.bow.", "tool.shield.", "tool.battleaxe.", "tool.warhammer.", "tool.spear.", "tool.fishing_rod."]
	var bad_repair: Array = []
	for tool in DataRegistry.get_all("tools"):
		if not (tool is Dictionary):
			continue
		var tool_id: String = str((tool as Dictionary).get("id", ""))
		var in_scope: bool = false
		for pattern in tool_patterns:
			if tool_id.begins_with(str(pattern)):
				in_scope = true
				break
		if not in_scope:
			continue
		if int((tool as Dictionary).get("durability", 0)) <= 0:
			bad_repair.append("dur:" + tool_id)
		var material: String = str((tool as Dictionary).get("repair_material", ""))
		if not _id_exists(material):
			bad_repair.append("mat:" + tool_id + ":" + material)
	_check("tools durability + repair_material", bad_repair.is_empty(), str(bad_repair))

	# ② 防具 20 件与数值锚点（内容体系 §6.2）
	var armor_sets: Dictionary = {
		"fiber": {"ids": ["item.helmet_fiber", "item.chest_fiber", "item.legs_fiber", "item.boots_fiber"], "armor": 2, "warmth": 2},
		"leather": {"ids": ["item.helmet_leather", "item.chest_leather", "item.legs_leather", "item.boots_leather"], "armor": 5, "warmth": 4},
		"iron": {"ids": ["item.helmet_iron", "item.chest_iron", "item.legs_iron", "item.boots_iron"], "armor": 13, "warmth": 3},
		"adamant": {"ids": ["item.helmet_adamant", "item.chest_adamant", "item.legs_adamant", "item.boots_adamant"], "armor": 21, "warmth": 3},
		"abyss": {"ids": ["item.helmet_abyss", "item.chest_abyss", "item.legs_abyss", "item.boots_abyss"], "armor": 33, "warmth": 6},
	}
	var armor_bad: Array = []
	for set_key in armor_sets.keys():
		var spec: Dictionary = armor_sets[set_key]
		var total_armor: int = 0
		var total_warmth: int = 0
		for armor_id in spec["ids"]:
			var data = DataRegistry.get_item(str(armor_id))
			if not (data is Dictionary):
				armor_bad.append("missing:" + str(armor_id))
				continue
			var armor_data: Dictionary = data
			if str(armor_data.get("armor_slot", "")) == "":
				armor_bad.append("slot:" + str(armor_id))
			if int(armor_data.get("durability", 0)) <= 0 or int(armor_data.get("max_durability", 0)) != int(armor_data.get("durability", -1)):
				armor_bad.append("dur:" + str(armor_id))
			if not _id_exists(str(armor_data.get("repair_material", ""))):
				armor_bad.append("repair:" + str(armor_id))
			total_armor += int(armor_data.get("armor_value", -999))
			total_warmth += int(armor_data.get("temperature_mod", 0))
		if total_armor != int(spec["armor"]):
			armor_bad.append("%s armor %d!=%d" % [set_key, total_armor, int(spec["armor"])])
		if total_warmth != int(spec["warmth"]):
			armor_bad.append("%s warmth %d!=%d" % [set_key, total_warmth, int(spec["warmth"])])
	_check("five armor sets 4-piece totals", armor_bad.is_empty(), str(armor_bad))

	# ③ 配方引用完整性（仅本轮 P0 装备/工具/冶炼链；MOD 食材 tag 配方不在范围内）
	var p0_result_prefixes: Array = [
		"item.iron_bar", "item.adamant_bar", "item.abyss_alloy", "item.arrow_iron", "item.arrow_abyss",
		"item.helmet_", "item.chest_", "item.legs_", "item.boots_",
		"tool.pickaxe.", "tool.axe.", "tool.sword.", "tool.bow.",
		"tool.battleaxe.", "tool.warhammer.", "tool.spear.", "tool.fishing_rod.",
	]
	var unresolved: Array = []
	for recipe in DataRegistry.get_all("recipes"):
		if not (recipe is Dictionary):
			continue
		var recipe_dict: Dictionary = recipe
		var recipe_id: String = str(recipe_dict.get("id", ""))
		var result: Dictionary = recipe_dict.get("result", {})
		var result_id: String = str(result.get("id", ""))
		var in_scope: bool = false
		for prefix in p0_result_prefixes:
			if result_id.begins_with(str(prefix)):
				in_scope = true
				break
		if not in_scope:
			continue
		var recipe_type: String = str(recipe_dict.get("recipe_type", ""))
		if recipe_type != "" and not _id_exists(recipe_type):
			unresolved.append("type:" + recipe_id + ":" + recipe_type)
		for material in recipe_dict.get("materials", []):
			if not _id_exists(str((material as Dictionary).get("id", ""))):
				unresolved.append("mat:" + recipe_id + ":" + str((material as Dictionary).get("id", "")))
		if not _id_exists(result_id):
			unresolved.append("result:" + recipe_id + ":" + result_id)
	_check("P0 recipe references resolvable", unresolved.is_empty(), str(unresolved))

	# ④ 矿物 mine_tier 数据
	var ore_tiers: Dictionary = {"ore.coal": 1, "ore.iron": 1, "ore.adamantine": 2}
	var ore_objects: Dictionary = {"ore.coal": "object.ore_coal", "ore.iron": "object.ore_iron", "ore.adamantine": "object.ore_adamant"}
	var ore_bad: Array = []
	for ore_id in ore_tiers.keys():
		var ore_data = DataRegistry.get_data("ores", str(ore_id))
		if not (ore_data is Dictionary) or int((ore_data as Dictionary).get("mine_tier", -1)) != int(ore_tiers[ore_id]):
			ore_bad.append(str(ore_id))
		var object_data = DataRegistry.get_data("objects", str(ore_objects[ore_id]))
		if not (object_data is Dictionary) or int((object_data as Dictionary).get("mine_tier", -1)) != int(ore_tiers[ore_id]):
			ore_bad.append(str(ore_objects[ore_id]))
	_check("ore + object mine_tier", ore_bad.is_empty(), str(ore_bad))

	# ⑤ 防具穿戴 → 护甲 → 受击耐久 → 归零失效 → 修复
	for slot in ["head", "body_top", "body_bottom", "shoes", "left_hand", "right_hand"]:
		player.unequip_slot(slot)
	var chest_data: Dictionary = (DataRegistry.get_item("item.chest_iron") as Dictionary).duplicate(true)
	player.add_item("item.chest_iron")
	var equipped: bool = player.equip_item(chest_data)
	var armor_with: float = player.player_armor
	_check("armor equip adds armor", equipped and armor_with >= 5.0, "armor=%.0f" % armor_with)
	var dur_before: int = int(player.equipment.get("body_top", {}).get("durability", -1))
	player.take_damage(5.0)
	var dur_after: int = int(player.equipment.get("body_top", {}).get("durability", -2))
	_check("armor durability -1 per hit", dur_after == dur_before - 1, "%d→%d" % [dur_before, dur_after])
	# 未损坏（耐久 100/240）可修复并恢复 25%
	player.equipment["body_top"]["durability"] = 100
	player.add_item("item.iron_bar", 1)
	var chest_option: Dictionary = {}
	for option in player.get_repair_options():
		if str((option as Dictionary).get("item_id", "")) == "item.chest_iron" and str((option as Dictionary).get("location", "")) == "equipment":
			chest_option = option
			break
	_check("repair option for damaged armor", not chest_option.is_empty(), "")
	var repaired: bool = player.repair_item(chest_option)
	var repaired_dur: int = int(player.equipment.get("body_top", {}).get("durability", 0))
	_check("repair restores 25% durability", repaired and repaired_dur == 100 + int(ceili(240.0 * 0.25)) and player.player_armor >= 5.0, "dur=%d armor=%.0f" % [repaired_dur, player.player_armor])
	# 耐久归零 → 保留装备、护甲失效、不再可修复
	player.equipment["body_top"]["durability"] = 1
	player.take_damage(5.0)
	var broken_armor: float = player.player_armor
	_check("broken armor stops contributing", int(player.equipment["body_top"]["durability"]) == 0
		and player.equipment.has("body_top") and is_equal_approx(broken_armor, armor_with - 5.0), "armor=%.0f" % broken_armor)
	var broken_option: Dictionary = {}
	for option in player.get_repair_options():
		if str((option as Dictionary).get("item_id", "")) == "item.chest_iron" and str((option as Dictionary).get("location", "")) == "equipment":
			broken_option = option
			break
	_check("broken armor cannot be repaired", broken_option.is_empty() and not player.repair_item({"location": "equipment", "equip_slot": "body_top", "repair_material": "item.iron_bar", "repair_material_count": 1, "repair_amount": 60}), "")
	player.unequip_slot("body_top")

	# ⑥ mine_tier 门控：低等级工具伤害减半且只掉石块；达标工具正常掉矿
	var iron_object: Dictionary = DataRegistry.get_data("objects", "object.ore_iron")
	var poor_ore: WorldProp = WorldProp.new()
	poor_ore.setup_object(iron_object, WorldProp.Kind.ROCK)
	add_child(poor_ore)
	var poor_hp: float = poor_ore.hp
	poor_ore.hit_by_tool([{"attack_type": "mine"}], 20.0, player, 0)
	_check("under-tier mining halves damage", is_equal_approx(poor_ore.hp, poor_hp - 10.0), "%.0f→%.0f" % [poor_hp, poor_ore.hp])
	poor_ore.hit_by_tool([{"attack_type": "mine"}], 500.0, player, 0)
	var poor_drops: Array = poor_ore.get_drops()
	var poor_only_stone: bool = not poor_drops.is_empty()
	for drop in poor_drops:
		if str((drop as Dictionary).get("id", "")) != "item.stone":
			poor_only_stone = false
	_check("under-tier ore drops stone only", poor_ore.destroyed and poor_only_stone, str(poor_drops))
	poor_ore.queue_free()
	var good_ore: WorldProp = WorldProp.new()
	good_ore.setup_object(iron_object, WorldProp.Kind.ROCK)
	add_child(good_ore)
	good_ore.hit_by_tool([{"attack_type": "mine"}], 500.0, player, 1)
	var has_iron: bool = false
	for drop in good_ore.get_drops():
		if str((drop as Dictionary).get("id", "")) == "item.iron_ore":
			has_iron = true
	_check("tier-qualified ore drops iron", good_ore.destroyed and has_iron, str(good_ore.get_drops()))
	good_ore.queue_free()

	# ⑦ 制作站过滤：随身制作永远可用，工作台需要靠近
	var stations: Array = _main._get_nearby_station_types()
	_check("basic station always available", stations.has("recipe_type.basic"), str(stations))
	_check("workbench requires proximity", not stations.has("recipe_type.workbench"), str(stations))

	# ⑧ 冶炼链：铁矿×3+煤×1 → 铁锭（熔炉配方）
	player.add_item("item.iron_ore", 3)
	player.add_item("item.coal", 1)
	var bar_before: int = player.get_item_count("item.iron_bar")
	_main.crafting_ui._on_craft_pressed(DataRegistry.get_data("recipes", "recipe.iron_bar"))
	_check("furnace smelting iron_ore→iron_bar", player.get_item_count("item.iron_bar") == bar_before + 1, "bar=%d" % player.get_item_count("item.iron_bar"))

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

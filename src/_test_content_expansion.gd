extends Node
## 内容规模与引用完整性回归：本体 + 各 MOD 的物品/工具/建筑/单位/敌人/植物/配方总量、引用可解析、
## 新防具套装 4 件套 + 套装 Buff、植物成熟阶段种子 0~4 掉落。

const MIN_COUNTS: Dictionary = {
	"items": 440, "tools": 80, "buildings": 75, "recipes": 500, "plants": 30,
}
const EXPANSION_ITEM_IDS: Array = [
	"acc.angler_ring", "acc.ash_band", "acc.deep_pearl", "acc.dune_charm",
	"acc.ember_pendant", "acc.frost_charm", "acc.frost_heart", "acc.garden_bell",
	"acc.gardener_gloves", "acc.gas_mask", "acc.geiger_charm", "acc.glow_lantern",
	"acc.hunter_charm", "acc.life_bloom", "acc.milk_charm", "acc.miner_lantern",
	"acc.mutant_heart", "acc.scope", "acc.spiked_pad", "acc.stone_belt",
	"acc.storm_ring", "acc.straw_hat", "acc.tactical_vest", "acc.treant_charm",
	"acc.venom_ring", "acc.void_eye_charm", "item.ability_crystal_dust", "item.ancient_bark",
	"item.anti_awaken_serum", "item.ap_round", "item.arrow_burst", "item.arrow_frost",
	"item.arrow_venom", "item.ash_husk", "item.ash_potato", "item.ash_potato_cake",
	"item.ash_potato_seed", "item.awakening_stabilizer", "item.battery", "item.berry_pie",
	"item.bio_sample", "item.blood_rice", "item.blood_rice_bowl", "item.blood_rice_seed",
	"item.boots_awakened", "item.boots_bone", "item.boots_hazmat", "item.boots_riot",
	"item.boots_treant", "item.boots_venom", "item.butter", "item.canned_food",
	"item.cheese", "item.chemicals", "item.chest_awakened", "item.chest_bone",
	"item.chest_hazmat", "item.chest_riot", "item.chest_treant", "item.chest_venom",
	"item.chitin_boots", "item.chitin_helmet", "item.chitin_legs", "item.clean_cloth",
	"item.combat_ration", "item.comfort_tea", "item.crystal_berry", "item.crystal_berry_seed",
	"item.crystal_berry_tart", "item.dough", "item.duck_egg", "item.dune_core",
	"item.dune_dew", "item.dune_gland", "item.electronic_parts", "item.energy_crystal",
	"item.energy_drink", "item.energy_elixir", "item.essence.body", "item.essence.earth",
	"item.essence.fire", "item.essence.healing", "item.essence.ice", "item.essence.lightning",
	"item.essence.plant", "item.essence.psychic", "item.essence.shadow", "item.essence.spatial",
	"item.essence.universal", "item.essence.wind", "item.explosive_round", "item.fish_bait",
	"item.fish_stew", "item.flesh_pepper", "item.flesh_pepper_sauce", "item.flesh_pepper_seed",
	"item.focus_tonic", "item.frost_broth", "item.frost_crystal", "item.frost_salve",
	"item.fuel", "item.garlic", "item.garlic_bread", "item.garlic_seed",
	"item.glow_dust", "item.glow_melon", "item.glow_melon_seed", "item.glow_melon_slice",
	"item.goat_milk", "item.grape", "item.grape_juice", "item.grape_seed",
	"item.grilled_goat", "item.hazmat_fabric", "item.helmet_awakened", "item.helmet_bone",
	"item.helmet_hazmat", "item.helmet_riot", "item.helmet_treant", "item.helmet_venom",
	"item.incendiary_shell", "item.infection_blocker", "item.jerky", "item.kevlar_fiber",
	"item.legs_awakened", "item.legs_bone", "item.legs_hazmat", "item.legs_riot",
	"item.legs_treant", "item.legs_venom", "item.lettuce", "item.lettuce_seed",
	"item.living_wood", "item.mapo_tofu", "item.meat_skewer", "item.medical_supplies",
	"item.medkit", "item.minor_energy_potion", "item.mushroom_meat_stew", "item.mutant_antidote",
	"item.mutant_corn", "item.mutant_corn_pottage", "item.mutant_corn_seed", "item.mutant_feather",
	"item.mutant_wheat", "item.mutant_wheat_flour", "item.mutant_wheat_seed", "item.mutant_wool",
	"item.onion", "item.onion_seed", "item.onion_soup", "item.poison_antidote",
	"item.raw_duck", "item.raw_goat", "item.raw_goose", "item.raw_turkey",
	"item.reptile_scale", "item.riot_plate", "item.roast_feast", "item.roast_turkey",
	"item.rotten_meat", "item.scrap_metal", "item.smoked_fish", "item.smoked_meat",
	"item.sniper_round", "item.soy_milk", "item.soybean", "item.soybean_seed",
	"item.stamina_shot", "item.steel_bar", "item.strawberry", "item.strawberry_cake",
	"item.strawberry_jam", "item.strawberry_seed", "item.string", "item.strong_antibiotic",
	"item.strong_rad_pill", "item.tea", "item.tea_leaf", "item.tea_seed",
	"item.tofu", "item.totem_dune", "item.totem_treant", "item.treant_heart",
	"item.treant_tonic", "item.veggie_wrap", "item.venom_sac", "item.void_lotus",
	"item.void_lotus_seed", "item.void_lotus_soup", "item.water", "item.watermelon",
	"item.watermelon_salad", "item.watermelon_seed", "item.weapon_parts", "item.wolf_fang",
]
const NEW_ARMOR_SETS: Array = ["set.bone", "set.treant", "set.venom", "set.riot", "set.hazmat", "set.chitin", "set.awakened"]
const ASSET_CATS: Array = ["items", "tools", "buildings", "creatures", "enemies", "plants", "objects", "skills", "abilities"]
const REF_CATS: Array = ["items", "tools", "buildings", "objects", "skills", "recipes", "buffs", "status_attrs", "projectiles"]

var _fails: int = 0
var _resolved_cache: Dictionary = {}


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
	print("RESULT content_expansion fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _resolves(id: String) -> bool:
	if id.is_empty() or id.begins_with("tag."):
		return true
	if _resolved_cache.has(id):
		return bool(_resolved_cache[id])
	var ok: bool = false
	for cat in REF_CATS:
		var data_v = DataRegistry.get_data(str(cat), id)
		if data_v is Dictionary and not (data_v as Dictionary).is_empty():
			ok = true
			break
	_resolved_cache[id] = ok
	return ok


func _run_checks() -> void:
	var counts: Dictionary = {}
	for cat in ["items", "tools", "buildings", "creatures", "enemies", "plants", "recipes", "abilities"]:
		counts[cat] = DataRegistry.get_all(str(cat)).size()
	var count_bad: Array = []
	for cat in MIN_COUNTS.keys():
		if int(counts.get(cat, 0)) < int(MIN_COUNTS[cat]):
			count_bad.append("%s=%d<%d" % [str(cat), int(counts.get(cat, 0)), int(MIN_COUNTS[cat])])
	_check("content volume expanded (core + mods total)", count_bad.is_empty(), str(counts))
	_check("unit pool (creatures + enemies) >= 75",
		int(counts.get("creatures", 0)) + int(counts.get("enemies", 0)) >= 75,
		"creatures=%d enemies=%d" % [int(counts.get("creatures", 0)), int(counts.get("enemies", 0))])


	# 新增的 196 件物品都必须有合成公式（配方产出覆盖）
	var expansion_no_recipe: Array = []
	var recipe_results: Dictionary = {}
	for recipe_v in DataRegistry.get_all("recipes"):
		if recipe_v is Dictionary:
			var rv = (recipe_v as Dictionary).get("result", {})
			if rv is Dictionary and str((rv as Dictionary).get("id", "")) != "":
				recipe_results[str((rv as Dictionary).get("id", ""))] = true
	for exp_id in EXPANSION_ITEM_IDS:
		if not recipe_results.has(str(exp_id)):
			expansion_no_recipe.append(str(exp_id))
	_check("all expanded items have crafting recipes", expansion_no_recipe.is_empty(), str(expansion_no_recipe))
	# 所有内容条目必须同时具备 icon + model 字段，且资源路径可解析（允许通用占位资源）
	var asset_bad: Array = []
	var asset_checked: int = 0
	for cat in ASSET_CATS:
		for entry_v in DataRegistry.get_all(str(cat)):
			if not (entry_v is Dictionary):
				continue
			var entry: Dictionary = entry_v
			var eid: String = str(entry.get("id", "?"))
			asset_checked += 1
			if str(entry.get("icon", "")) == "" or PathResolver.icon_path_for_data(entry) == "":
				asset_bad.append("icon:%s:%s" % [str(cat), eid])
			if str(entry.get("model", "")) == "" or PathResolver.model_path_for_data(entry) == "":
				asset_bad.append("model:%s:%s" % [str(cat), eid])
	_check("all content entries have icon + model assets", asset_bad.is_empty(),
		"checked=%d bad=%s" % [asset_checked, str(asset_bad.slice(0, 12))])
	# 图标均为按内容制作的专属图标（不再使用通用占位图）
	var placeholder_icons: Array = []
	for cat in ASSET_CATS:
		for entry_v in DataRegistry.get_all(str(cat)):
			if entry_v is Dictionary and str((entry_v as Dictionary).get("icon", "")).contains("textures/placeholders/"):
				placeholder_icons.append("%s:%s" % [str(cat), str((entry_v as Dictionary).get("id", "?"))])
	_check("all content entries use dedicated icons", placeholder_icons.is_empty(),
		"placeholder=%d %s" % [placeholder_icons.size(), str(placeholder_icons.slice(0, 12))])

	# 代表条目存在
	var reps: Dictionary = {
		"item.wolf_fang": "items", "item.essence.fire": "items", "item.mutant_wheat_seed": "items",
		"tool.dagger.abyss": "tools", "tool.gun.sniper": "tools", "tool.resonance_pickaxe": "tools",
		"building.loom": "buildings", "building.core_vault": "buildings", "building.mutant_kitchen": "buildings",
		"creature.ancient_treant": "creatures", "creature.desert_matriarch": "creatures",
		"enemy.zombie.queen": "enemies", "enemy.awakened.overseer": "enemies",
		"plant.crop.watermelon": "plants", "plant.crop.void_lotus": "plants",
	}
	var rep_bad: Array = []
	for rid in reps.keys():
		var d = DataRegistry.get_data(str(reps[rid]), str(rid))
		if not (d is Dictionary) or (d as Dictionary).is_empty():
			rep_bad.append(str(rid))
	_check("representative expanded entries registered", rep_bad.is_empty(), str(rep_bad))

	# 配方引用完整性（允许 MOD 食材 tag，跳过 tag.*）
	var recipe_bad: Array = []
	for recipe_v in DataRegistry.get_all("recipes"):
		if not (recipe_v is Dictionary):
			continue
		var rec: Dictionary = recipe_v
		var rec_id: String = str(rec.get("id", "?"))
		var result: Dictionary = rec.get("result", {})
		if not _resolves(str(result.get("id", ""))):
			recipe_bad.append("res:" + rec_id)
		var rtype: String = str(rec.get("recipe_type", ""))
		if rtype != "":
			var rt = DataRegistry.get_data("recipe_types", rtype)
			if not (rt is Dictionary) or (rt as Dictionary).is_empty():
				recipe_bad.append("type:" + rec_id + ":" + rtype)
		for mat_v in rec.get("materials", []):
			if mat_v is Dictionary and not _resolves(str((mat_v as Dictionary).get("id", ""))):
				recipe_bad.append("mat:" + rec_id + ":" + str((mat_v as Dictionary).get("id", "")))
		if recipe_bad.size() > 20:
			break
	_check("all recipe refs resolvable", recipe_bad.is_empty(), str(recipe_bad))

	# 工具修复材料
	var tool_bad: Array = []
	for tool_v in DataRegistry.get_all("tools"):
		if not (tool_v is Dictionary):
			continue
		var tool: Dictionary = tool_v
		var rm: String = str(tool.get("repair_material", ""))
		if rm != "" and not _resolves(rm):
			tool_bad.append(str(tool.get("id", "?")) + ":" + rm)
	_check("all tool repair materials resolvable", tool_bad.is_empty(), str(tool_bad))

	# 单位/敌人掉落与 Boss 召唤
	var drop_bad: Array = []
	for cat in ["creatures", "enemies"]:
		for unit_v in DataRegistry.get_all(str(cat)):
			if not (unit_v is Dictionary):
				continue
			var unit: Dictionary = unit_v
			var uid: String = str(unit.get("id", "?"))
			for drop_v in unit.get("drops", []) + unit.get("first_kill_drops", []):
				if drop_v is Dictionary and not _resolves(str((drop_v as Dictionary).get("id", ""))):
					drop_bad.append(uid + ":" + str((drop_v as Dictionary).get("id", "")))
			for bs_v in unit.get("boss_skills", []):
				if bs_v is Dictionary and str((bs_v as Dictionary).get("type", "")) == "summon":
					var cid: String = str((bs_v as Dictionary).get("creature", ""))
					var cd = DataRegistry.get_data("creatures", cid)
					if not (cd is Dictionary) or (cd as Dictionary).is_empty():
						drop_bad.append(uid + ":summon:" + cid)
	_check("all unit drops / boss summons resolvable", drop_bad.is_empty(), str(drop_bad))

	# 晶核来源：敌人数据不得写死新人类晶核；由 ashsoil.ability 击杀触发脚本按属性动态生成
	var hardcoded_core: Array = []
	var cross_mod_ability_drops: Array = []
	for unit_v in DataRegistry.get_all("enemies"):
		if not (unit_v is Dictionary):
			continue
		var unit: Dictionary = unit_v
		var uid: String = str(unit.get("id", "?"))
		var enemy_ns: String = DataRegistry.get_owner_ns("enemies", uid)
		for table_key in ["drops", "first_kill_drops"]:
			for drop_v in unit.get(table_key, []):
				if not (drop_v is Dictionary):
					continue
				var did: String = str((drop_v as Dictionary).get("id", ""))
				if did.begins_with("item.core."):
					hardcoded_core.append(uid + ":" + did)
				if enemy_ns != "ashsoil.ability" and DataRegistry.get_owner_ns("items", did) == "ashsoil.ability":
					cross_mod_ability_drops.append(uid + ":" + did)
	_check("enemy data does not hardcode ability cores", hardcoded_core.is_empty(), str(hardcoded_core.slice(0, 12)))
	_check("other MODs enemy drops do not reference ability MOD items", cross_mod_ability_drops.is_empty(), str(cross_mod_ability_drops.slice(0, 12)))
	var trigger_cfg_v = DataRegistry.get_data("worldgen", "worldgen.ability_core_drops")
	var trigger_cfg: Dictionary = trigger_cfg_v if trigger_cfg_v is Dictionary else {}
	var trigger_affs: Dictionary = {}
	for rule_v in trigger_cfg.get("affinity_rules", []):
		if rule_v is Dictionary:
			trigger_affs[str((rule_v as Dictionary).get("affinity", ""))] = true
	var boss_cfg_v = trigger_cfg.get("boss", {})
	var boss_cfg: Dictionary = boss_cfg_v if boss_cfg_v is Dictionary else {}
	var boss_guaranteed: bool = false
	for bdrop_v in boss_cfg.get("drops", []):
		if bdrop_v is Dictionary and int((bdrop_v as Dictionary).get("tier", -1)) == 4 and float((bdrop_v as Dictionary).get("chance", 0.0)) >= 1.0:
			boss_guaranteed = true
	var trigger_bands = trigger_cfg.get("level_bands", [])
	_check("ability kill-trigger config covers 12 affinities + boss guaranteed tier4",
		bool(trigger_cfg.get("enabled", false)) and trigger_affs.size() >= 12
		and trigger_bands is Array and not (trigger_bands as Array).is_empty() and boss_guaranteed,
		"affs=%d bands=%d boss_tier4=%s" % [trigger_affs.size(), (trigger_bands as Array).size() if trigger_bands is Array else -1, str(boss_guaranteed)])
	var frag_recipe_v = DataRegistry.get_data("recipes", "recipe.core_fragment")
	var frag_recipe: Dictionary = frag_recipe_v if frag_recipe_v is Dictionary else {}
	var frag_mats: Array = frag_recipe.get("materials", [])
	var frag_ok: bool = frag_mats.size() == 1 and frag_mats[0] is Dictionary \
		and str((frag_mats[0] as Dictionary).get("id", "")) == "item.core.universal.0" \
		and int((frag_mats[0] as Dictionary).get("count", 0)) == 1
	_check("crystal fragment recipe consumes broken crystal", frag_ok, str(frag_mats))

	# 植物：成熟阶段种子 0~4 且只掉一次种子
	var plant_bad: Array = []
	for plant_v in DataRegistry.get_all("plants"):
		if not (plant_v is Dictionary):
			continue
		var plant: Dictionary = plant_v
		var sid: String = str(plant.get("seed_item", ""))
		if sid == "":
			continue
		var pid: String = str(plant.get("id", "?"))
		var defs: Array = plant.get("stage_defs", [])
		if defs.is_empty():
			plant_bad.append("no-stages:" + pid)
			continue
		var seed_ok: bool = false
		for i in defs.size():
			for dr_v in (defs[i] as Dictionary).get("drops", []):
				if dr_v is Dictionary and str((dr_v as Dictionary).get("id", "")) == sid:
					var dr: Dictionary = dr_v
					if i != defs.size() - 1 or int(dr.get("count_min", -1)) != 0 or int(dr.get("count_max", -1)) != 4:
						plant_bad.append("bad-seed-drop:" + pid)
					seed_ok = true
		if not seed_ok:
			plant_bad.append("no-seed-drop:" + pid)
		if not _resolves(sid):
			plant_bad.append("seed-unresolved:" + pid + ":" + sid)
	_check("all plants seed drops mature stage 0~4", plant_bad.is_empty(), str(plant_bad))

	# 新防具套装 4 件 + 套装 Buff
	var set_counts: Dictionary = {}
	for item_v in DataRegistry.get_all("items"):
		if item_v is Dictionary:
			var set_id: String = str((item_v as Dictionary).get("set_id", ""))
			if NEW_ARMOR_SETS.has(set_id):
				set_counts[set_id] = int(set_counts.get(set_id, 0)) + 1
	var buff_sets: Dictionary = {}
	for buff_v in DataRegistry.get_all("buffs"):
		if buff_v is Dictionary and str((buff_v as Dictionary).get("type", "")) == "armor_set":
			buff_sets[str((buff_v as Dictionary).get("set_id", ""))] = true
	var set_bad: Array = []
	for set_id in NEW_ARMOR_SETS:
		if int(set_counts.get(set_id, 0)) != 4:
			set_bad.append("%s=%d" % [str(set_id), int(set_counts.get(set_id, 0))])
		if not buff_sets.has(set_id):
			set_bad.append("no-buff:" + str(set_id))
	_check("new armor sets have 4 pieces + set buff", set_bad.is_empty(), str(set_bad))

	# 菜品：代表新食物可直接恢复饱食/生命
	var food_bad: Array = []
	for fid in ["item.fish_stew", "item.mapo_tofu", "item.void_lotus_soup", "item.canned_food"]:
		var fd = DataRegistry.get_item(str(fid))
		if not (fd is Dictionary) or not ((fd as Dictionary).get("food", null) is Dictionary):
			food_bad.append(str(fid))
	_check("expanded foods carry food restore data", food_bad.is_empty(), str(food_bad))

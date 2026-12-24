extends Node
## 内容规模与引用完整性回归：本体 + 各 MOD 的物品/工具/建筑/单位/敌人/植物/配方总量、引用可解析、
## 新防具套装 4 件套 + 套装 Buff、植物成熟阶段种子 0~4 掉落。

const MIN_COUNTS: Dictionary = {
	"items": 440, "tools": 80, "buildings": 75, "recipes": 450, "plants": 30,
}
const NEW_ARMOR_SETS: Array = ["set.bone", "set.treant", "set.venom", "set.riot", "set.hazmat", "set.chitin", "set.awakened"]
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

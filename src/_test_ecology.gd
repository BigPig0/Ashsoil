extends Node
## 生态分层回归（§12.1）：地貌带阈值、分层生物池、时间过滤、分层生成、精英新规则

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
	print("RESULT ecology fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	var cfg = DataRegistry.get_data("worldgen", "worldgen.ecology")
	_check("ecology config exists", cfg is Dictionary)
	if not (cfg is Dictionary):
		return
	_check("ecology has 3 bands", ((cfg as Dictionary).get("bands", []) as Array).size() == 3)
	_main = Main3D.new()
	add_child(_main)
	for i in 6:
		await get_tree().process_frame
	var spawn: SpawnSystem3D = _main.spawn_system
	_check("ecology band cave (h=3)", spawn._band_at_height(3.0) == "cave")
	_check("ecology band surface (h=10)", spawn._band_at_height(10.0) == "surface")
	_check("ecology band deep (h=13)", spawn._band_at_height(13.0) == "deep")
	# 分层生物池
	_check("ecology pool non-empty", spawn._ecology_pool.size() >= 6, str(spawn._ecology_pool.size()))
	var ids: Array = []
	for data in spawn._ecology_pool:
		ids.append(str((data as Dictionary).get("id", "")))
	for cid in ["creature.wolf_mutant", "creature.rat_giant", "creature.mutant_lizard",
			"creature.rock_crab", "creature.cave_spider", "creature.abyss_worm"]:
		_check("ecology pool has %s" % cid, ids.has(cid))
	_check("passive animals excluded", not ids.has("creature.rabbit") and not ids.has("creature.deer"))
	# 分带 + 时间过滤
	var cave_day: Array = spawn._ecology_candidates("cave", true)
	var cave_ids: Array = _ids(cave_day)
	_check("cave band has spider", cave_ids.has("creature.cave_spider"))
	_check("cave band has lizard", cave_ids.has("creature.mutant_lizard"))
	var surface_day: Array = _ids(spawn._ecology_candidates("surface", true))
	_check("surface day has rat", surface_day.has("creature.rat_giant"))
	_check("wolf is night-only", not surface_day.has("creature.wolf_mutant"))
	var surface_night: Array = _ids(spawn._ecology_candidates("surface", false))
	_check("surface night has wolf", surface_night.has("creature.wolf_mutant"))
	var deep_day: Array = _ids(spawn._ecology_candidates("deep", true))
	_check("deep band has crab", deep_day.has("creature.rock_crab"))
	_check("deep band has worm", deep_day.has("creature.abyss_worm"))
	# 分层生成：指定生物 → ecology3d 组 + 带标记
	var crab = DataRegistry.get_data("creatures", "creature.rock_crab")
	var npc: NPC3D = spawn._spawn_creature_at(crab, _main.player.global_position + Vector3(6, 0, 0))
	_check("ecology spawn tagged", npc != null and npc.get_groups().has("ecology3d"))
	_check("ecology band stored", npc != null and npc.ecology_band == "deep", npc.ecology_band if npc != null else "")
	# 精英新规则（§12.1）
	var rule = DataRegistry.get_data("creatures", "creature_rule.elite")
	_check("elite chance 5%", rule is Dictionary and is_equal_approx(float((rule as Dictionary).get("chance", 0)), 0.05))
	_check("elite hp x3", rule is Dictionary and is_equal_approx(float((rule as Dictionary).get("hp_mult", 0)), 3.0))
	_check("elite scale x1.5", rule is Dictionary and is_equal_approx(float((rule as Dictionary).get("scale", 0)), 1.5))
	_check("elite guaranteed accessory material",
		rule is Dictionary and str(((rule as Dictionary).get("guaranteed_drop", {}) as Dictionary).get("id", "")) == "item.leather")
	# 新素材与配方
	_check("abyss shard item registered", not DataRegistry.get_item("item.abyss_shard").is_empty())
	_check("carapace item registered", not DataRegistry.get_item("item.carapace").is_empty())
	var recipe = DataRegistry.get_recipe("recipe.abyss_shard")
	_check("abyss shard refine recipe", recipe is Dictionary
		and str((recipe as Dictionary).get("result", {}).get("id", "")) == "item.abyss_crystal")


func _ids(pool: Array) -> Array:
	var out: Array = []
	for data in pool:
		out.append(str((data as Dictionary).get("id", "")))
	return out

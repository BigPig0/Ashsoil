extends Node
## 异能体系回归：晶核觉醒（只觉醒一次/按技能配置等级随机属性）、施放异能获得经验、消耗同系晶核升级（每次升级按当前等级重掷全部技能属性/至少翻倍增强/获得新技能）、存档快照

var _main: Main3D = null
var _player: Player3D = null
var _ability: AbilitySystem = null
var _fails: int = 0

const ROLL_FIELDS: Array = ["damage", "range", "aoe", "cooldown", "heal", "shield"]
const POS_FIELDS: Array = ["damage", "range", "aoe", "heal", "shield"]


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("ability_system_test")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 12:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT ability_system fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _in_range(value: float, rng_v) -> bool:
	if not (rng_v is Array) or (rng_v as Array).size() < 2:
		return false
	return value >= float((rng_v as Array)[0]) - 0.0001 and value <= float((rng_v as Array)[1]) + 0.0001


func _roll_in_cfg(roll: Dictionary, cfg_row: Dictionary) -> bool:
	for f in ROLL_FIELDS:
		if not _in_range(float(roll.get(f, -1.0)), cfg_row.get(f, null)):
			return false
	return true


func _run_checks() -> void:
	_player = _main.player
	_ability = _main.ability_system
	_check("ability system loaded from JSON", _ability != null and _ability.is_enabled()
		and (_ability.config.get("affinities", []) as Array).size() == 12,
		"config=%s" % str(_ability.config.keys() if _ability != null else []))
	if _ability == null or _player == null:
		return
	_check("player starts unawakened", not _player.ability_awakened and _player.ability_affinity == ""
		and _player.ability_level == 0, "")
	var max_level: int = int((_ability.config.get("progression", {}) as Dictionary).get("max_level", 20))

	# ① 技能配置文件包含每级属性范围，且每级正向属性至少翻倍提升
	var cfg_bad: Array = []
	var level_growth_bad: Array = []
	var checked_skills: int = 0
	for skill_v in DataRegistry.get_all("skills"):
		if not (skill_v is Dictionary):
			continue
		var sk: Dictionary = skill_v
		var sid: String = str(sk.get("id", ""))
		if not sid.begins_with("ability."):
			continue
		checked_skills += 1
		var lr = sk.get("level_ranges", null)
		if not (lr is Dictionary):
			cfg_bad.append("no-level-ranges:" + sid)
			continue
		var lr_dict: Dictionary = lr
		for lv in range(1, max_level + 1):
			var row_v = lr_dict.get(str(lv), null)
			if not (row_v is Dictionary):
				cfg_bad.append("no-lv%d:%s" % [lv, sid])
				continue
			var row: Dictionary = row_v
			for f in ROLL_FIELDS:
				var rv = row.get(f, null)
				if not (rv is Array) or (rv as Array).size() != 2 or float((rv as Array)[0]) <= 0.0 or float((rv as Array)[0]) > float((rv as Array)[1]):
					cfg_bad.append("bad-range:%s:l%d:%s" % [sid, lv, f])
			if lv > 1:
				var prev: Dictionary = lr_dict.get(str(lv - 1), {})
				for f in POS_FIELDS:
					var cur_r = row.get(f, [0.0, 0.0])
					var prev_r = prev.get(f, [0.0, 0.0])
					if float((cur_r as Array)[0]) < float((prev_r as Array)[1]) * 2.0 - 0.0001:
						level_growth_bad.append("%s:l%d:%s %.3f<2*%.3f" % [sid, lv, f, float((cur_r as Array)[0]), float((prev_r as Array)[1])])
				var cur_cd = row.get("cooldown", [0.0, 0.0])
				var prev_cd = prev.get("cooldown", [0.0, 0.0])
				if float((cur_cd as Array)[1]) > float((prev_cd as Array)[0]) * 0.5 + 0.0001 and float((cur_cd as Array)[1]) > 0.05:
					level_growth_bad.append("%s:l%d:cooldown %.3f>0.5*%.3f" % [sid, lv, float((cur_cd as Array)[1]), float((prev_cd as Array)[0])])
	_check("all ability skills configure per-level ranges", checked_skills >= 96 and cfg_bad.is_empty(),
		"skills=%d bad=%s" % [checked_skills, str(cfg_bad.slice(0, 8))])
	_check("per-level positive attributes grow at least 2x (cooldown halves)", level_growth_bad.is_empty(),
		str(level_growth_bad.slice(0, 8)))

	# ② 技能随机属性按当前等级范围生成：多次生成有差异且落在配置范围内
	var fireball: Dictionary = _main._get_skill_data("ability.fire.fireball")
	var lr1: Dictionary = (fireball.get("level_ranges", {}) as Dictionary).get("1", {})
	var lr2: Dictionary = (fireball.get("level_ranges", {}) as Dictionary).get("2", {})
	var roll_bad: Array = []
	var distinct_damage: Dictionary = {}
	for i in 40:
		var roll: Dictionary = _ability.roll_skill("ability.fire.fireball", 1)
		if not _roll_in_cfg(roll, lr1):
			roll_bad.append(str(roll))
		distinct_damage[snappedf(float(roll.get("damage", 0.0)), 0.0001)] = true
	var roll_l2: Dictionary = _ability.roll_skill("ability.fire.fireball", 2)
	_check("skill rolls use per-level ranges and random each time", roll_bad.is_empty() and distinct_damage.size() > 3
		and _roll_in_cfg(roll_l2, lr2) and float(roll_l2.get("damage", 0.0)) >= float(lr1["damage"][1]) * 2.0 - 0.0001,
		"bad=%d distinct=%d l2_dmg=%.3f l1max=%.3f" % [roll_bad.size(), distinct_damage.size(), float(roll_l2.get("damage", 0.0)), float(lr1["damage"][1])])

	# ③ 使用系别晶核觉醒（史诗品质 100%）；记录该等级随机属性并发放首个主动异能
	var fire5: Dictionary = DataRegistry.get_item("item.core.fire.5")
	_player.add_item("item.core.fire.5", 1)
	var count_before: int = _player.get_item_count("item.core.fire.5")
	var res: Dictionary = _ability.use_core(fire5)
	var first_skill: String = str(res.get("skill_id", ""))
	var first_data: Dictionary = _main._get_skill_data(first_skill)
	_check("core awakens player once (fixed affinity)", bool(res.get("ok", false)) and bool(res.get("success", false))
		and _player.ability_awakened and _player.ability_affinity == "fire" and _player.ability_level == 1
		and _player.ability_exp == 0.0 and _player.ability_skills.size() == 1 and first_skill != ""
		and str(first_data.get("type", "")) == "active",
		"res=%s skills=%s" % [str(res), str(_player.ability_skills)])
	_check("core consumed on awaken + first skill item granted", _player.get_item_count("item.core.fire.5") == count_before - 1
		and _player.get_item_count(first_skill) >= 1, "core=%d skill=%d" % [_player.get_item_count("item.core.fire.5"), _player.get_item_count(first_skill)])
	var first_roll_v = _player.ability_skill_rolls.get(first_skill, null)
	var first_cfg_l1: Dictionary = ((first_data.get("level_ranges", {}) as Dictionary).get("1", {}) as Dictionary)
	var first_roll_ok: bool = first_roll_v is Dictionary and _roll_in_cfg(first_roll_v as Dictionary, first_cfg_l1) and int((first_roll_v as Dictionary).get("level", 0)) == 1
	_check("awakened skill stores level-1 random attribute roll", first_roll_ok, str(first_roll_v))
	_check("ability level/status synced", _player.ability_exp_required > 0.0
		and is_equal_approx(_player.get_status_value("status.ability_level"), 1.0),
		"exp_need=%.0f status=%.0f" % [_player.ability_exp_required, _player.get_status_value("status.ability_level")])

	# ④ 觉醒只能一次：已觉醒后再用晶核只能走升级校验，不会改系别/重置
	_player.add_item("item.core.fire.5", 1)
	_player.add_item("item.core.ice.5", 1)
	var fire5_count: int = _player.get_item_count("item.core.fire.5")
	var ice5_count: int = _player.get_item_count("item.core.ice.5")
	var not_full: Dictionary = _ability.use_core(fire5)
	var wrong_aff: Dictionary = _ability.use_core(DataRegistry.get_item("item.core.ice.5"))
	_check("already awakened rejects re-awaken and wrong affinity", not bool(not_full.get("ok", true))
		and str(not_full.get("reason", "")) == "exp_not_enough" and not bool(wrong_aff.get("ok", true))
		and str(wrong_aff.get("reason", "")) == "wrong_affinity"
		and _player.ability_affinity == "fire" and _player.ability_level == 1
		and _player.get_item_count("item.core.fire.5") == fire5_count and _player.get_item_count("item.core.ice.5") == ice5_count,
		"not_full=%s wrong=%s" % [str(not_full), str(wrong_aff)])

	# ⑤ 施放异能提升经验（单次施放成功 + exp_per_cast，封顶当前升级需求）
	_player.energy = Player3D.ENERGY_MAX
	_player._skill_cooldowns.clear()
	var exp_before: float = _player.ability_exp
	var cast_ok: bool = _player.cast_skill_at(first_data, _player.global_position)
	var exp_gain_cfg: float = float((_ability.config.get("progression", {}) as Dictionary).get("exp_per_cast", 25.0))
	_check("casting ability grants ability exp", cast_ok and _player.ability_exp > exp_before
		and is_equal_approx(_player.ability_exp, minf(_player.ability_exp_required, exp_before + exp_gain_cfg)),
		"cast=%s exp=%.0f→%.0f need=%.0f" % [str(cast_ok), exp_before, _player.ability_exp, _player.ability_exp_required])

	# ⑥ 经验满后消耗同系晶核升级：全部已有技能按当前等级重新随机（至少 2 倍增强）+ 新技能
	var old_roll: Dictionary = (_player.ability_skill_rolls.get(first_skill, {}) as Dictionary).duplicate(true)
	var eff_before: Dictionary = _player.get_effective_skill_data(first_data)
	var old_skill_count: int = _player.ability_skills.size()
	_player.ability_exp = _player.ability_exp_required
	_ability.refresh_player_derived()
	_player.add_item("item.core.fire.0", 1)
	var fire0_before: int = _player.get_item_count("item.core.fire.0")
	_player._skill_cooldowns["ability.fire.fireball"] = 5.0
	_player.energy = 20.0
	var up: Dictionary = _ability.use_core(DataRegistry.get_item("item.core.fire.0"))
	var new_skill: String = str(up.get("new_skill", ""))
	_check("full exp + same-affinity core upgrades ability", bool(up.get("ok", false)) and bool(up.get("upgraded", false))
		and _player.ability_level == 2 and _player.ability_skills.size() == old_skill_count + 1
		and new_skill != "" and not _player.ability_skills.has("") and _player.get_item_count("item.core.fire.0") == fire0_before - 1
		and _player.get_item_count(new_skill) >= 1,
		"up=%s level=%d skills=%s" % [str(up), _player.ability_level, str(_player.ability_skills)])
	_check("level up refills energy and resets cooldowns", is_equal_approx(_player.energy, Player3D.ENERGY_MAX)
		and _player._skill_cooldowns.is_empty() and _player.ability_exp == 0.0
		and _player.ability_exp_required > 0.0,
		"energy=%.0f cd=%s exp_need=%.0f" % [_player.energy, str(_player._skill_cooldowns), _player.ability_exp_required])
	var new_roll: Dictionary = _player.ability_skill_rolls.get(first_skill, {}) as Dictionary
	var first_cfg_l2: Dictionary = ((first_data.get("level_ranges", {}) as Dictionary).get("2", {}) as Dictionary)
	var reroll_ok: bool = _roll_in_cfg(new_roll, first_cfg_l2) and int(new_roll.get("level", 0)) == 2
	var at_least_double: bool = true
	for f in POS_FIELDS:
		if float(new_roll.get(f, 0.0)) < float(old_roll.get(f, 0.0)) * 2.0 - 0.0001:
			at_least_double = false
	if float(new_roll.get("cooldown", 99.0)) > float(old_roll.get("cooldown", 0.0)) * 0.5 + 0.0001:
		at_least_double = false
	_check("level up rerolls existing skills >=2x with new level ranges", reroll_ok and at_least_double,
		"old=%s new=%s" % [str(old_roll), str(new_roll)])
	var eff_after: Dictionary = _player.get_effective_skill_data(first_data)
	var dmg_ratio: float = float(eff_after.get("base_damage", 0.0)) / maxf(float(eff_before.get("base_damage", 0.0)), 0.0001)
	var cd_ratio: float = float(eff_after.get("base_cooldown", 0.0)) / maxf(float(eff_before.get("base_cooldown", 0.0)), 0.0001)
	var new_skill_data: Dictionary = _main._get_skill_data(new_skill)
	var new_roll_v = _player.ability_skill_rolls.get(new_skill, null)
	var new_cfg_l2: Dictionary = ((new_skill_data.get("level_ranges", {}) as Dictionary).get("2", {}) as Dictionary)
	_check("effective skill enhanced and new skill rolled at current level", dmg_ratio >= 2.0 - 0.0001 and cd_ratio <= 0.5 + 0.0001
		and new_roll_v is Dictionary and _roll_in_cfg(new_roll_v as Dictionary, new_cfg_l2),
		"dmg_ratio=%.3f cd_ratio=%.3f new=%s" % [dmg_ratio, cd_ratio, str(new_roll_v)])
	_check("core tier gate scales with level", _ability.required_core_tier(1) == 0 and _ability.required_core_tier(6) == 1
		and _ability.required_core_tier(10) == 2, "t1=%d t6=%d t10=%d" % [_ability.required_core_tier(1), _ability.required_core_tier(6), _ability.required_core_tier(10)])

	# ⑦ 存档快照往返
	var snap: Dictionary = _player.get_ability_snapshot()
	_player.apply_ability_snapshot({})
	_player.apply_ability_snapshot(snap)
	_ability.refresh_player_derived()
	_check("ability snapshot roundtrip", _player.ability_awakened and _player.ability_affinity == "fire"
		and _player.ability_level == 2 and _player.ability_skills.size() == old_skill_count + 1
		and _player.ability_skill_rolls.has(first_skill) and _player.ability_skill_rolls.has(new_skill),
		"level=%d skills=%s" % [_player.ability_level, str(_player.ability_skills)])

	# ⑧ 击杀触发（横切注入）：新人类 MOD 脚本按被击杀单位属性实时生成晶核
	var ability_mod_info = ModManager.get_mod_info("ashsoil.ability")
	var trigger = ability_mod_info.instance if ability_mod_info != null else null
	_check("ability mod kill-trigger entry script loaded", trigger != null
		and trigger.has_method("roll_drops_for_unit") and trigger.has_method("compute_level")
		and trigger.has_method("resolve_affinity"), str(ability_mod_info != null))
	if trigger != null:
		var normal_attrs: Dictionary = {
			"entity_id": "enemy.zombie.normal", "entity_name": "普通丧尸", "category": "enemies",
			"race": "race.zombie", "faction": "", "behavior": "hostile", "movement": "walking",
			"damage_type": "physical", "abilities": ["ability.bite"],
			"max_hp": 50.0, "damage": 10.0, "armor": 0.0, "experience": 10,
			"is_boss": false, "is_elite": false, "is_boss_unit": false, "is_animal": false,
			"position": _player.global_position,
		}
		var fatty_attrs: Dictionary = normal_attrs.duplicate(true)
		fatty_attrs["entity_id"] = "enemy.zombie.fatty"
		fatty_attrs["entity_name"] = "胖子丧尸"
		fatty_attrs["max_hp"] = 150.0
		fatty_attrs["damage"] = 20.0
		fatty_attrs["armor"] = 5.0
		fatty_attrs["abilities"] = ["ability.bite", "ability.explode_death"]
		var runner_attrs: Dictionary = normal_attrs.duplicate(true)
		runner_attrs["entity_id"] = "enemy.zombie.runner"
		runner_attrs["entity_name"] = "奔跑者"
		runner_attrs["max_hp"] = 30.0
		runner_attrs["damage"] = 8.0
		runner_attrs["abilities"] = ["ability.bite", "ability.charge"]
		var armored_attrs: Dictionary = normal_attrs.duplicate(true)
		armored_attrs["entity_id"] = "enemy.zombie.armored"
		armored_attrs["entity_name"] = "装甲丧尸"
		armored_attrs["max_hp"] = 200.0
		armored_attrs["damage"] = 15.0
		armored_attrs["armor"] = 20.0
		armored_attrs["abilities"] = ["ability.bite", "ability.regenerate"]
		var queen_attrs: Dictionary = normal_attrs.duplicate(true)
		queen_attrs["entity_id"] = "enemy.zombie.queen"
		queen_attrs["entity_name"] = "尸母"
		queen_attrs["max_hp"] = 2600.0
		queen_attrs["damage"] = 38.0
		queen_attrs["armor"] = 16.0
		queen_attrs["is_boss"] = true
		queen_attrs["abilities"] = ["ability.queen_summon", "ability.plague_aura", "ability.acid_spray", "ability.regenerate"]
		var chicken_attrs: Dictionary = normal_attrs.duplicate(true)
		chicken_attrs["entity_id"] = "creature.chicken"
		chicken_attrs["entity_name"] = "鸡"
		chicken_attrs["category"] = "creatures"
		chicken_attrs["race"] = "herbivore"
		chicken_attrs["max_hp"] = 20.0
		chicken_attrs["damage"] = 1.0
		chicken_attrs["abilities"] = []
		var lv_normal: int = int(trigger.compute_level(normal_attrs))
		var lv_fatty: int = int(trigger.compute_level(fatty_attrs))
		var lv_queen: int = int(trigger.compute_level(queen_attrs))
		var lv_chicken: int = int(trigger.compute_level(chicken_attrs))
		_check("kill trigger computes level from victim attributes", lv_normal == 1 and lv_fatty == 3
			and lv_queen == 8 and lv_chicken == 0,
			"normal=%d fatty=%d queen=%d chicken=%d" % [lv_normal, lv_fatty, lv_queen, lv_chicken])
		var aff_rng: RandomNumberGenerator = RandomNumberGenerator.new()
		aff_rng.seed = 42
		var aff_normal: String = str(trigger.resolve_affinity(normal_attrs, aff_rng))
		var aff_fatty: String = str(trigger.resolve_affinity(fatty_attrs, aff_rng))
		var aff_runner: String = str(trigger.resolve_affinity(runner_attrs, aff_rng))
		var aff_armored: String = str(trigger.resolve_affinity(armored_attrs, aff_rng))
		_check("kill trigger resolves affinity from victim attributes", aff_normal == "universal"
			and aff_fatty == "fire" and aff_runner == "lightning" and aff_armored == "earth",
			"normal=%s fatty=%s runner=%s armored=%s" % [aff_normal, aff_fatty, aff_runner, aff_armored])
		var boss_rng: RandomNumberGenerator = RandomNumberGenerator.new()
		boss_rng.seed = 7
		var boss_drops: Array = trigger.roll_drops_for_unit(queen_attrs, boss_rng)
		var boss_tier4_ok: bool = false
		var boss_aff_ok: bool = true
		for bdrop_v in boss_drops:
			if not (bdrop_v is Dictionary):
				continue
			var bid: String = str((bdrop_v as Dictionary).get("item_id", ""))
			var bparts: PackedStringArray = bid.split(".")
			if bparts.size() >= 4:
				if bparts[3] == "4":
					boss_tier4_ok = true
				if bparts[2] == "universal" or bparts[2] == "":
					boss_aff_ok = false
		_check("boss kill guarantees tier4 core with non-universal affinity", not boss_drops.is_empty() and boss_tier4_ok and boss_aff_ok,
			str(boss_drops))
		var roll_rng: RandomNumberGenerator = RandomNumberGenerator.new()
		roll_rng.seed = 123
		var normal_drop_count: int = 0
		var normal_drop_bad: int = 0
		for i in 120:
			for dr_v in trigger.roll_drops_for_unit(normal_attrs, roll_rng):
				if dr_v is Dictionary:
					normal_drop_count += 1
					var nid: String = str((dr_v as Dictionary).get("item_id", ""))
					if not (nid.begins_with("item.core.universal.") and (nid.ends_with(".0") or nid.ends_with(".1"))):
						normal_drop_bad += 1
		_check("normal zombie kill trigger rolls universal broken/normal cores", normal_drop_count > 0 and normal_drop_bad == 0,
			"rolls=120 drops=%d bad=%d" % [normal_drop_count, normal_drop_bad])
		_check("weak animal kill trigger yields no core", trigger.roll_drops_for_unit(chicken_attrs, roll_rng).is_empty(), "")
		# 端到端：entity_death → MOD 触发脚本 → request_item_drop → Main3D 生成地面拾取物
		var pickups_before: int = get_tree().get_nodes_in_group("item_pickups").size()
		EventBus.emit("entity_death", queen_attrs)
		await get_tree().process_frame
		var pickups_after: Array = get_tree().get_nodes_in_group("item_pickups")
		var core_pickup_found: bool = false
		for node in pickups_after:
			if node is ItemPickup and str((node as ItemPickup).item_data.get("id", "")).begins_with("item.core."):
				core_pickup_found = true
		_check("entity_death trigger spawns core pickup via request_item_drop",
			pickups_after.size() > pickups_before and core_pickup_found,
			"%d→%d" % [pickups_before, pickups_after.size()])

extends Node
## 异能体系回归：晶核觉醒（只觉醒一次/属性随机波动）、施放异能获得经验、消耗同系晶核升级、技能大幅增强并获得新技能、存档快照

var _main: Main3D = null
var _player: Player3D = null
var _ability: AbilitySystem = null
var _fails: int = 0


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
	var awaken_cfg: Dictionary = _ability.config.get("awaken", {})
	var variance: float = float((_ability.config.get("roll", {}) as Dictionary).get("variance", 0.15))

	# ① 技能随机属性波动：范围内且多次生成有差异
	var roll_bad: Array = []
	var distinct_damage: Dictionary = {}
	for i in 40:
		var roll: Dictionary = _ability.roll_skill("ability.fire.fireball")
		for field in ["damage", "range", "aoe", "cooldown", "heal", "shield"]:
			var v: float = float(roll.get(field, -1.0))
			if v < 1.0 - variance - 0.0001 or v > 1.0 + variance + 0.0001:
				roll_bad.append("%s=%.3f" % [field, v])
		distinct_damage[snappedf(float(roll.get("damage", 0.0)), 0.0001)] = true
	_check("skill rolls within variance and random each time", roll_bad.is_empty() and distinct_damage.size() > 3,
		"bad=%s distinct=%d" % [str(roll_bad), distinct_damage.size()])

	# ② 使用系别晶核觉醒（史诗品质 100%）；成功后记录随机属性并发放首个主动异能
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
	var first_roll_ok: bool = first_roll_v is Dictionary
	if first_roll_ok:
		for field in ["damage", "range", "aoe", "cooldown", "heal", "shield"]:
			var rv: float = float((first_roll_v as Dictionary).get(field, 99.0))
			if rv < 1.0 - variance - 0.0001 or rv > 1.0 + variance + 0.0001:
				first_roll_ok = false
	_check("awakened skill stores random attribute roll", first_roll_ok, str(first_roll_v))
	_check("ability level/status synced", _player.ability_exp_required > 0.0
		and is_equal_approx(_player.get_status_value("status.ability_level"), 1.0),
		"exp_need=%.0f status=%.0f" % [_player.ability_exp_required, _player.get_status_value("status.ability_level")])

	# ③ 觉醒只能一次：已觉醒后再用晶核只能走升级校验，不会改系别/重置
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

	# ④ 施放异能提升经验（单次施放成功 + exp_per_cast，封顶当前升级需求）
	_player.energy = Player3D.ENERGY_MAX
	_player._skill_cooldowns.clear()
	var exp_before: float = _player.ability_exp
	var cast_ok: bool = _player.cast_skill_at(first_data, _player.global_position)
	var exp_gain_cfg: float = float((_ability.config.get("progression", {}) as Dictionary).get("exp_per_cast", 25.0))
	_check("casting ability grants ability exp", cast_ok and _player.ability_exp > exp_before
		and is_equal_approx(_player.ability_exp, minf(_player.ability_exp_required, exp_before + exp_gain_cfg)),
		"cast=%s exp=%.0f→%.0f need=%.0f" % [str(cast_ok), exp_before, _player.ability_exp, _player.ability_exp_required])

	# ⑤ 经验未满不能升级；经验满后消耗同系晶核升级：现有技能增强 + 获得新技能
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
	var eff_after: Dictionary = _player.get_effective_skill_data(first_data)
	var scaling_cfg: Dictionary = _ability.config.get("level_scaling", {})
	var dmg_expected: float = 1.0 + float(scaling_cfg.get("damage_per_level", 0.15))
	var dmg_ratio: float = float(eff_after.get("base_damage", 0.0)) / maxf(float(eff_before.get("base_damage", 0.0)), 0.0001)
	var cd_ratio: float = float(eff_after.get("base_cooldown", 0.0)) / maxf(float(eff_before.get("base_cooldown", 0.0)), 0.0001)
	var cd_expected: float = 1.0 - float(scaling_cfg.get("cooldown_reduction_per_level", 0.04))
	var new_roll_v = _player.ability_skill_rolls.get(new_skill, null)
	_check("existing skills greatly enhanced by level", exp_before < _player.ability_exp_required
		and is_equal_approx(dmg_ratio, dmg_expected) and cd_ratio < 1.0 and absf(cd_ratio - cd_expected) < 0.02
		and new_roll_v is Dictionary,
		"dmg_ratio=%.3f (exp %.3f) cd_ratio=%.3f" % [dmg_ratio, dmg_expected, cd_ratio])
	_check("core tier gate scales with level", _ability.required_core_tier(1) == 0 and _ability.required_core_tier(6) == 1
		and _ability.required_core_tier(10) == 2, "t1=%d t6=%d t10=%d" % [_ability.required_core_tier(1), _ability.required_core_tier(6), _ability.required_core_tier(10)])

	# ⑥ 存档快照往返
	var snap: Dictionary = _player.get_ability_snapshot()
	_player.apply_ability_snapshot({})
	_player.apply_ability_snapshot(snap)
	_ability.refresh_player_derived()
	_check("ability snapshot roundtrip", _player.ability_awakened and _player.ability_affinity == "fire"
		and _player.ability_level == 2 and _player.ability_skills.size() == old_skill_count + 1
		and _player.ability_skill_rolls.has(first_skill) and _player.ability_skill_rolls.has(new_skill),
		"level=%d skills=%s" % [_player.ability_level, str(_player.ability_skills)])

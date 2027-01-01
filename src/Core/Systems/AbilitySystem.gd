extends Node
class_name AbilitySystem
## 异能觉醒与升级系统（ashsoil.ability 数据驱动；无该 MOD 配置时不启用）
##
## 规则：
## - 未觉醒时使用任意晶核尝试觉醒；普通系别晶核绑定对应系别，通用晶核随机 12 系别名；成功后终身不可再觉醒
## - 觉醒时为首个技能生成随机属性波动（damage/range/aoe/cooldown/heal/shield 乘数）
## - 已觉醒后使用同系晶核：经验达到阈值且晶核品质达标时消耗 1 颗升级
## - 每次升级：全部已掌握技能按等级缩放增强（伤害/范围/冷却/治疗），并从同系剩余技能池随机获得新技能
## - 施放主动技能成功时通过 EventBus("ability_skill_used") 增加异能经验

signal state_changed

const CONFIG_ID: String = "worldgen.ability_system"

var player: Player3D = null
var config: Dictionary = {}

var _affinities: Array[String] = []
var _skill_pool: Dictionary = {}		## affinity → Array[Dictionary]
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	EventBus.subscribe("ability_skill_used", _on_ability_skill_used)


func _exit_tree() -> void:
	EventBus.unsubscribe("ability_skill_used", _on_ability_skill_used)


func setup(p_player: Player3D, p_config: Dictionary = {}) -> void:
	player = p_player
	if p_config.is_empty():
		var loaded = DataRegistry.get_data("worldgen", CONFIG_ID)
		config = (loaded as Dictionary).duplicate(true) if loaded is Dictionary else {}
	else:
		config = p_config.duplicate(true)
	_rng.randomize()
	_refresh_runtime()


func is_enabled() -> bool:
	return player != null and not config.is_empty() and bool(config.get("enabled", true))


func _refresh_runtime() -> void:
	_affinities.clear()
	var aff_v = config.get("affinities", [])
	if aff_v is Array:
		for a in aff_v:
			_affinities.append(str(a))
	_build_skill_pools()
	if player == null:
		return
	var prog: Dictionary = _prog()
	player.ability_max_level = int(prog.get("max_level", 20))
	refresh_player_derived()


func _prog() -> Dictionary:
	var v = config.get("progression", {})
	return v if v is Dictionary else {}


func _build_skill_pools() -> void:
	_skill_pool.clear()
	for aff in _affinities:
		_skill_pool[aff] = []
	for skill_v in DataRegistry.get_all("skills"):
		if not (skill_v is Dictionary):
			continue
		var skill: Dictionary = skill_v
		var sid: String = str(skill.get("id", ""))
		if not sid.begins_with("ability."):
			continue
		var parts: PackedStringArray = sid.split(".")
		if parts.size() < 3:
			continue
		var aff: String = str(parts[1])
		if not _skill_pool.has(aff):
			continue
		(_skill_pool[aff] as Array).append(skill)
	for aff in _skill_pool.keys():
		var arr: Array = _skill_pool[aff]
		arr.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return str(a.get("id", "")) < str(b.get("id", ""))
		)


func exp_required(level: int) -> float:
	## 当前等级升到下一级所需经验（等级从 1 开始）
	var prog: Dictionary = _prog()
	var base: float = float(prog.get("exp_base", 100.0))
	var growth: float = float(prog.get("exp_growth", 1.15))
	var lv: int = maxi(level, 1)
	return floorf(base * pow(growth, float(lv - 1)))


func required_core_tier(level: int) -> int:
	## 当前等级升级所需晶核最低品质
	var prog: Dictionary = _prog()
	var step: int = maxi(1, int(prog.get("core_tier_step", 4)))
	var max_tier: int = int(prog.get("max_core_tier", 5))
	return clampi(int((maxi(level, 1) - 1) / step), 0, max_tier)


func refresh_player_derived() -> void:
	if player == null:
		return
	player.ability_exp_required = exp_required(player.ability_level) if player.ability_awakened else 0.0
	if player._status_cfgs.has("status.ability_level"):
		player._set_status_value("status.ability_level", float(maxi(player.ability_level, 0)))
	player.refresh_skill_passives()


func _core_data(item: Dictionary) -> Dictionary:
	if item.is_empty():
		return {}
	var item_id: String = str(item.get("id", ""))
	if item.has("core_affinity") and item.has("core_tier"):
		return item
	if item_id == "":
		return item
	var data = DataRegistry.get_item(item_id)
	if data is Dictionary and not (data as Dictionary).is_empty():
		return data as Dictionary
	return item


func is_core_item(item: Dictionary) -> bool:
	if item.is_empty():
		return false
	var core: Dictionary = _core_data(item)
	return core.has("core_affinity") and core.has("core_tier")


func _consume_core(core: Dictionary) -> bool:
	var cid: String = str(core.get("id", ""))
	if cid == "" or player.get_item_count(cid) < 1:
		return false
	return player.consume_item(cid, 1)


func use_core(item: Dictionary) -> Dictionary:
	## 左键使用晶核入口：未觉醒 → 尝试觉醒；已觉醒 → 尝试消耗同系晶核升级
	if not is_enabled():
		return {"ok": false, "reason": "disabled"}
	var core: Dictionary = _core_data(item)
	if not (core.has("core_affinity") and core.has("core_tier")):
		return {"ok": false, "reason": "not_core"}
	if bool(player.ability_awakened):
		return _try_upgrade(core)
	return _try_awaken(core)


func _try_awaken(core: Dictionary) -> Dictionary:
	var cid: String = str(core.get("id", ""))
	if cid == "" or player.get_item_count(cid) < 1:
		_notify("ability.core.none", {})
		return {"ok": false, "reason": "no_core"}
	var aw: Dictionary = config.get("awaken", {}) if config.get("awaken", {}) is Dictionary else {}
	var core_aff: String = str(core.get("core_affinity", ""))
	var chosen_aff: String = core_aff
	if core_aff == "universal" or core_aff == "" or not _affinities.has(core_aff):
		chosen_aff = "fire"
		if not _affinities.is_empty():
			chosen_aff = _affinities[_rng.randi_range(0, _affinities.size() - 1)]
	if not _consume_core(core):
		_notify("ability.core.none", {})
		return {"ok": false, "reason": "no_core"}
	# 觉醒催化剂：自动消耗至多 max_boosters 个，提高本次成功率
	var bonus: float = 0.0
	var booster_item: String = str(aw.get("booster_item", ""))
	var max_boosters: int = maxi(0, int(aw.get("max_boosters", 1)))
	if booster_item != "" and max_boosters > 0:
		var booster_have: int = mini(max_boosters, player.get_item_count(booster_item))
		if booster_have > 0 and player.consume_item(booster_item, booster_have):
			bonus = float(aw.get("booster_bonus", 0.2)) * float(booster_have)
	var base_chance: float = float(core.get("awaken_chance", aw.get("base_chance", 0.05)))
	var chance: float = clampf(base_chance + bonus, 0.0, 1.0)
	if _rng.randf() > chance:
		# 失败：返还部分晶核能量
		var ratio: float = float(aw.get("fail_energy_ratio", 0.5))
		var restored: float = float(core.get("core_energy", 0.0)) * ratio
		if restored > 0.0:
			player.energy = minf(player.get_max_energy(), player.energy + restored)
			player.energy_changed.emit(player.energy, player.get_max_energy())
		_notify("ability.awaken.fail", {})
		state_changed.emit()
		return {"ok": false, "reason": "awaken_failed", "success": false, "chance": chance, "awakened": false}
	# 觉醒成功：终身绑定系别，只允许觉醒一次
	player.ability_awakened = true
	player.ability_affinity = chosen_aff
	player.ability_level = 1
	player.ability_exp = 0.0
	player.ability_skills.clear()
	player.ability_skill_rolls.clear()
	var learned: Array = []
	var first_count: int = maxi(1, int(aw.get("first_skills", 1)))
	for i in first_count:
		var skill_data: Dictionary = _pick_skill(chosen_aff, bool(aw.get("prefer_active_skill", true)), player.ability_skills)
		if skill_data.is_empty():
			break
		var sid: String = _grant_skill(skill_data, 1)
		if sid != "":
			learned.append(sid)
	refresh_player_derived()
	_notify("ability.awaken.success", {"affinity": _affinity_text(chosen_aff)})
	for sid in learned:
		_notify("ability.new_skill", {"skill": I18nManager.data_display_name(_skill_data(str(sid)), str(sid))})
	EventBus.emit("ability_awakened", {
		"affinity": chosen_aff, "level": 1, "skills": player.ability_skills.duplicate(),
		"rolls": player.ability_skill_rolls.duplicate(true),
	})
	state_changed.emit()
	return {
		"ok": true, "success": true, "awakened": true, "affinity": chosen_aff, "level": 1,
		"skill_id": str(learned[0]) if not learned.is_empty() else "", "learned": learned,
		"rolls": player.ability_skill_rolls.duplicate(true), "chance": chance,
	}


func _try_upgrade(core: Dictionary) -> Dictionary:
	var cid: String = str(core.get("id", ""))
	var core_aff: String = str(core.get("core_affinity", ""))
	if core_aff != player.ability_affinity:
		_notify("ability.upgrade.wrong_affinity", {"affinity": _affinity_text(player.ability_affinity)})
		return {"ok": false, "reason": "wrong_affinity", "affinity": player.ability_affinity}
	var prog: Dictionary = _prog()
	var max_level: int = int(prog.get("max_level", 20))
	if player.ability_level >= max_level:
		_notify("ability.upgrade.max_level", {"level": max_level})
		return {"ok": false, "reason": "max_level", "level": player.ability_level}
	var req: float = exp_required(player.ability_level)
	if player.ability_exp + 0.0001 < req:
		_notify("ability.upgrade.exp_not_enough", {"current": int(player.ability_exp), "need": int(req)})
		return {"ok": false, "reason": "exp_not_enough", "exp": player.ability_exp, "need": req}
	var need_tier: int = required_core_tier(player.ability_level)
	var tier: int = int(core.get("core_tier", -1))
	if tier < need_tier:
		_notify("ability.upgrade.core_tier_low", {"affinity": _affinity_text(player.ability_affinity), "tier": need_tier})
		return {"ok": false, "reason": "core_tier_low", "need_tier": need_tier}
	if cid == "" or player.get_item_count(cid) < 1:
		_notify("ability.core.none", {})
		return {"ok": false, "reason": "no_core"}
	if not player.consume_item(cid, 1):
		_notify("ability.core.none", {})
		return {"ok": false, "reason": "no_core"}
	player.ability_level += 1
	player.ability_exp = maxf(0.0, player.ability_exp - req)
	if bool(prog.get("refill_energy_on_level", true)):
		player.energy = player.get_max_energy()
		player.energy_changed.emit(player.energy, player.get_max_energy())
	if bool(prog.get("reset_cooldowns_on_level", true)):
		player._skill_cooldowns.clear()
		player._skill_cooldown_totals.clear()
	# 每次升级：已有技能全部按当前等级重新随机赋予属性（范围来自各技能配置文件 level_ranges）
	var new_level: int = player.ability_level
	for sid_v in player.ability_skills:
		var owned_id: String = str(sid_v)
		player.ability_skill_rolls[owned_id] = roll_skill(owned_id, new_level)
	var learned: Array = []
	var new_count: int = maxi(0, int(prog.get("skills_per_level", 1)))
	for i in new_count:
		var skill_data: Dictionary = _pick_skill(player.ability_affinity, true, player.ability_skills)
		if skill_data.is_empty():
			break
		var sid: String = _grant_skill(skill_data, new_level)
		if sid != "":
			learned.append(sid)
	refresh_player_derived()
	_notify("ability.level_up", {"level": player.ability_level})
	for sid in learned:
		_notify("ability.new_skill", {"skill": I18nManager.data_display_name(_skill_data(str(sid)), str(sid))})
	EventBus.emit("ability_level_up", {
		"level": player.ability_level, "new_skills": learned.duplicate(),
		"skills": player.ability_skills.duplicate(), "rolls": player.ability_skill_rolls.duplicate(true),
	})
	state_changed.emit()
	return {
		"ok": true, "upgraded": true, "level": player.ability_level, "new_skills": learned,
		"new_skill": str(learned[0]) if not learned.is_empty() else "",
		"skills": player.ability_skills.duplicate(),
	}


func roll_skill(skill_id: String = "", level: int = 1) -> Dictionary:
	## 按技能配置文件 level_ranges[当前等级] 给技能属性随机赋值（每次觉醒/升级独立随机）
	var lv: int = maxi(level, 1)
	var skill: Dictionary = _skill_data(skill_id) if skill_id != "" else {}
	var ranges_root = skill.get("level_ranges", {})
	var level_cfg: Dictionary = {}
	if ranges_root is Dictionary:
		var lv_v = (ranges_root as Dictionary).get(str(lv), null)
		if lv_v is Dictionary:
			level_cfg = lv_v
	var fields: Array = ["damage", "range", "aoe", "cooldown", "heal", "shield"]
	var out: Dictionary = {}
	for f in fields:
		var value: float = 1.0
		var rng_v = level_cfg.get(f, null)
		if rng_v is Array and (rng_v as Array).size() >= 2:
			var lo: float = float((rng_v as Array)[0])
			var hi: float = float((rng_v as Array)[1])
			value = _rng.randf_range(minf(lo, hi), maxf(lo, hi))
		out[str(f)] = value
	out["level"] = lv
	if skill_id != "":
		out["skill_id"] = skill_id
	return out


func _pick_skill(affinity: String, prefer_active: bool, owned: Array) -> Dictionary:
	var pool_v = _skill_pool.get(affinity, [])
	var pool: Array = pool_v if pool_v is Array else []
	var candidates: Array = []
	var active_candidates: Array = []
	for s_v in pool:
		if not (s_v is Dictionary):
			continue
		var skill: Dictionary = s_v
		if owned.has(str(skill.get("id", ""))):
			continue
		candidates.append(skill)
		if str(skill.get("type", "")) == "active" and not SkillResolver.is_passive(skill):
			active_candidates.append(skill)
	if prefer_active and not active_candidates.is_empty():
		candidates = active_candidates
	if candidates.is_empty():
		return {}
	var idx: int = _rng.randi_range(0, candidates.size() - 1)
	return candidates[idx]


func _grant_skill(skill_data: Dictionary, level: int = 1) -> String:
	var sid: String = str(skill_data.get("id", ""))
	if sid == "":
		return ""
	if not player.ability_skills.has(sid):
		player.ability_skills.append(sid)
	player.ability_skill_rolls[sid] = roll_skill(sid, level)
	_grant_skill_item(sid, skill_data)
	return sid


func _grant_skill_item(sid: String, skill_data: Dictionary) -> bool:
	if player.inv.count_item(sid) > 0:
		return true
	var item: Dictionary = skill_data.duplicate(true)
	item["quantity"] = 1
	if player.inv.store_item(item, 1) >= 0:
		return true
	for i in player.inv.hotbar.size():
		if player.inv.hotbar[i] == null:
			player.inv.hotbar[i] = item
			player.inv.changed()
			player.hotbar_changed.emit(i)
			return true
	return false


func _skill_data(sid: String) -> Dictionary:
	for cat in ["skills", "abilities"]:
		var data = DataRegistry.get_data(str(cat), sid)
		if data is Dictionary and not (data as Dictionary).is_empty():
			return data as Dictionary
	return {}


func _affinity_text(affinity: String) -> String:
	if affinity == "":
		return I18nManager.t("ability.affinity.none")
	var aff_key: String = "ability.affinity." + affinity
	return I18nManager.t(aff_key)


func _notify(key: String, params: Dictionary) -> void:
	if player != null:
		player.notify_toast.emit(I18nManager.t(key, params))


func _on_ability_skill_used(data = null) -> void:
	if not is_enabled() or player == null or not bool(player.ability_awakened):
		return
	if not (data is Dictionary):
		return
	var sid: String = str((data as Dictionary).get("skill_id", ""))
	if sid == "" or not sid.begins_with("ability."):
		return
	var prog: Dictionary = _prog()
	if bool(prog.get("exp_only_owned_skills", false)) and not player.ability_skills.has(sid):
		return
	var req: float = exp_required(player.ability_level)
	if player.ability_exp >= req - 0.0001:
		refresh_player_derived()
		return
	var gain: float = float(prog.get("exp_per_cast", 25.0))
	player.ability_exp = minf(req, player.ability_exp + gain)
	refresh_player_derived()
	EventBus.emit("ability_exp_changed", {
		"exp": player.ability_exp, "required": req, "level": player.ability_level,
		"skill_id": sid,
	})
	state_changed.emit()

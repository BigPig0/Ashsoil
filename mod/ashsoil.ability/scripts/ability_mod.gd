extends BaseMod
## 新人类 MOD 入口脚本（横切击杀触发，策划案-新人类 §17.4）
## 订阅本体广播的 entity_death 事件，按被击杀单位属性实时计算能级/系别并生成晶核掉落请求；
## 其他 MOD 的敌人数据无需也不得引用新人类 MOD 的晶核物品。

const CONFIG_ID: String = "worldgen.ability_core_drops"

var _cfg: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _on_load() -> void:
	_rng.randomize()
	_reload_config()
	subscribe("entity_death", _on_entity_death)
	subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_reload_config()


func _reload_config() -> void:
	var cfg_v = get_data(CONFIG_ID, "worldgen")
	if cfg_v is Dictionary:
		_cfg = (cfg_v as Dictionary).duplicate(true)
	else:
		_cfg = {}


func _unit_keywords(attrs: Dictionary) -> String:
	return (str(attrs.get("entity_id", "")) + " " + str(attrs.get("entity_name", ""))).to_lower()


func _as_str_array(v) -> Array:
	var out: Array = []
	if v is Array:
		for x in (v as Array):
			out.append(str(x))
	return out


func _matches(attrs: Dictionary, cond: Dictionary, keywords: String) -> bool:
	## 通用属性条件匹配：所有条件键均需满足（空条件视为匹配）
	if cond.is_empty():
		return true
	for key_v in cond.keys():
		var key: String = str(key_v)
		var want = cond[key_v]
		if key == "race_in":
			if not _as_str_array(want).has(str(attrs.get("race", ""))):
				return false
		elif key == "category_in":
			if not _as_str_array(want).has(str(attrs.get("category", ""))):
				return false
		elif key == "faction_in":
			if not _as_str_array(want).has(str(attrs.get("faction", ""))):
				return false
		elif key == "behavior_in":
			if not _as_str_array(want).has(str(attrs.get("behavior", ""))):
				return false
		elif key == "damage_type_in":
			if not _as_str_array(want).has(str(attrs.get("damage_type", ""))):
				return false
		elif key == "is_boss" or key == "is_elite" or key == "is_boss_unit" or key == "is_animal":
			if bool(attrs.get(key, false)) != bool(want):
				return false
		elif key == "min_hp":
			var hp: float = float(attrs.get("max_hp", attrs.get("hp", 0.0)))
			if hp < float(want):
				return false
		elif key == "max_hp":
			var hp2: float = float(attrs.get("max_hp", attrs.get("hp", 0.0)))
			if hp2 > float(want):
				return false
		elif key == "min_damage":
			if float(attrs.get("damage", 0.0)) < float(want):
				return false
		elif key == "min_armor":
			if float(attrs.get("armor", 0.0)) < float(want):
				return false
		elif key == "abilities_any":
			var abilities: Array = attrs.get("abilities", [])
			var hit: bool = false
			for token_v in _as_str_array(want):
				var token: String = str(token_v).to_lower()
				for ab_v in abilities:
					if str(ab_v).to_lower().contains(token):
						hit = true
						break
				if hit:
					break
			if not hit:
				return false
		elif key == "keywords_any":
			var hit_kw: bool = false
			for kw_v in _as_str_array(want):
				if keywords.contains(str(kw_v).to_lower()):
					hit_kw = true
					break
			if not hit_kw:
				return false
		else:
			return false
	return true


func compute_level(attrs: Dictionary) -> int:
	## 由被击杀单位属性推导异能能级（0 = 不产出晶核）
	var score_cfg_v = _cfg.get("combat_score", {})
	var score_cfg: Dictionary = score_cfg_v if score_cfg_v is Dictionary else {}
	var hp: float = float(attrs.get("max_hp", attrs.get("hp", 0.0)))
	var dmg: float = float(attrs.get("damage", 0.0))
	var arm: float = float(attrs.get("armor", 0.0))
	var exp: float = float(attrs.get("experience", 0.0))
	var divisor: float = maxf(float(score_cfg.get("divisor", 60.0)), 0.001)
	var score: float = (
		hp * float(score_cfg.get("hp_weight", 1.0))
		+ dmg * float(score_cfg.get("damage_weight", 2.0))
		+ arm * float(score_cfg.get("armor_weight", 2.0))
		+ exp * float(score_cfg.get("experience_weight", 0.0))
	) / divisor
	var bounds_v = _cfg.get("default_level_bounds", {})
	var lo: int = 0
	var hi: int = 10
	if bounds_v is Dictionary:
		lo = int((bounds_v as Dictionary).get("min", 0))
		hi = int((bounds_v as Dictionary).get("max", 10))
	var keywords: String = _unit_keywords(attrs)
	var rules_v = _cfg.get("level_rules", [])
	if rules_v is Array:
		for rule_v in (rules_v as Array):
			if not (rule_v is Dictionary):
				continue
			var rule: Dictionary = rule_v
			var cond_v = rule.get("when", {})
			var cond: Dictionary = cond_v if cond_v is Dictionary else {}
			if not _matches(attrs, cond, keywords):
				continue
			if rule.has("min"):
				lo = int(rule["min"])
			if rule.has("max"):
				hi = int(rule["max"])
			if rule.has("add_min"):
				lo += int(rule["add_min"])
			if rule.has("add_max"):
				hi += int(rule["add_max"])
			if lo > hi:
				hi = lo
	return clampi(int(floor(score)), lo, hi)


func resolve_affinity(attrs: Dictionary, rng: RandomNumberGenerator = null) -> String:
	## 按属性匹配系别规则；Boss 按配置从非通用池随机系别
	var r: RandomNumberGenerator = rng if rng != null else _rng
	var boss_cfg_v = _cfg.get("boss", {})
	var boss_cfg: Dictionary = boss_cfg_v if boss_cfg_v is Dictionary else {}
	if bool(attrs.get("is_boss", false)) and bool(boss_cfg.get("random_affinity", false)):
		var pool: Array = _as_str_array(boss_cfg.get("affinities", []))
		if not pool.is_empty():
			return str(pool[r.randi_range(0, pool.size() - 1)])
	var default_aff: String = str(_cfg.get("default_affinity", "universal"))
	var keywords: String = _unit_keywords(attrs)
	var rules_v = _cfg.get("affinity_rules", [])
	if rules_v is Array:
		for rule_v in (rules_v as Array):
			if not (rule_v is Dictionary):
				continue
			var rule: Dictionary = rule_v
			var aff: String = str(rule.get("affinity", default_aff))
			if bool(rule.get("always", false)):
				return aff
			var cond_v = rule.get("when", {})
			var cond: Dictionary = cond_v if cond_v is Dictionary else {}
			if _matches(attrs, cond, keywords):
				return aff
	return default_aff


func roll_drops_for_unit(attrs: Dictionary, rng: RandomNumberGenerator = null) -> Array:
	## 按属性实时掷出晶核掉落列表：[{item_id, count}]
	if not bool(_cfg.get("enabled", true)):
		return []
	var r: RandomNumberGenerator = rng if rng != null else _rng
	var level: int = compute_level(attrs)
	if level < int(_cfg.get("min_level", 1)):
		return []
	var is_boss: bool = bool(attrs.get("is_boss", false))
	var boss_cfg_v = _cfg.get("boss", {})
	var boss_cfg: Dictionary = boss_cfg_v if boss_cfg_v is Dictionary else {}
	var entries: Array = []
	var boss_drops_v = boss_cfg.get("drops", [])
	if is_boss and boss_drops_v is Array and not (boss_drops_v as Array).is_empty():
		entries = boss_drops_v
	else:
		var bands_v = _cfg.get("level_bands", [])
		if bands_v is Array:
			for band_v in (bands_v as Array):
				if not (band_v is Dictionary):
					continue
				var band: Dictionary = band_v
				if level >= int(band.get("min_level", 0)) and level <= int(band.get("max_level", 0)):
					var drops_v = band.get("drops", [])
					entries = drops_v if drops_v is Array else []
					break
	if entries.is_empty():
		return []
	var prefix: String = str(_cfg.get("item_prefix", "item.core."))
	var affinity: String = resolve_affinity(attrs, r)
	var result: Array = []
	for entry_v in entries:
		if not (entry_v is Dictionary):
			continue
		var entry: Dictionary = entry_v
		if r.randf() > float(entry.get("chance", 1.0)):
			continue
		var tier: int = int(entry.get("tier", 0))
		var item_id: String = "%s%s.%d" % [prefix, affinity, tier]
		var item_v = ModAPI.get_data(item_id, "items")
		if item_v is Dictionary and not (item_v as Dictionary).is_empty():
			result.append({"item_id": item_id, "count": maxi(1, int(entry.get("count", 1)))})
	return result


func _on_entity_death(data = null) -> void:
	## 本体 NPC3D._die 发出 entity_death（携带被击杀单位属性）；在此生成晶核掉落请求
	if not (data is Dictionary):
		return
	var attrs: Dictionary = data
	var drops: Array = roll_drops_for_unit(attrs)
	if drops.is_empty():
		return
	var pos_v = attrs.get("position", Vector3.ZERO)
	var pos: Vector3 = pos_v if pos_v is Vector3 else Vector3.ZERO
	for drop_v in drops:
		if not (drop_v is Dictionary):
			continue
		var drop: Dictionary = drop_v
		var item_id: String = str(drop.get("item_id", ""))
		if item_id.is_empty():
			continue
		var offset: Vector3 = Vector3(_rng.randf_range(-0.5, 0.5), 0.0, _rng.randf_range(-0.5, 0.5))
		publish("request_item_drop", {
			"item_id": item_id,
			"count": int(drop.get("count", 1)),
			"position": pos,
			"offset": offset,
			"source": mod_id,
		})

extends SkillBase
class_name ActiveSkill
## 主动技能子基类
## 提供主动技能公共字段读取（能量/冷却/伤害/AoE/射程/倍率），
## execute(caster, target_pos) 为执行入口，具体逻辑由各 origin 子类实现。

# ============================================================
# 主动技能公共字段（从合并数据读取）
# ============================================================
func energy_cost() -> int:
	return int(_data.get("energy_cost", 0))

func base_cooldown() -> float:
	return float(_data.get("base_cooldown", 0.0))

func base_damage() -> int:
	return int(_data.get("base_damage", 0))

func damage_type() -> String:
	return String(_data.get("damage_type", "physical"))

func base_range() -> float:
	return float(_data.get("base_range", 0.0))

func aoe() -> float:
	return float(_data.get("aoe", 0.0))

func stat_scaling() -> Dictionary:
	var v: Variant = _data.get("stat_scaling", {})
	return v if v is Dictionary else {}

func effects() -> Array:
	var v: Variant = _data.get("effects", [])
	return v if v is Array else []

## 技能伤害计算（含 stat_scaling 属性加成 + 天赋伤害加成 + 个体 seed 浮动）
## 属性取值：strength → 力量、agility → 敏捷、speed → 速度、armor → 护甲
func calc_damage(caster: Character) -> int:
	var dmg: float = float(base_damage())
	var scaling: Dictionary = stat_scaling()
	for k in scaling:
		var attr_val: float = _attr_value(caster, String(k))
		dmg += float(scaling[k]) * attr_val
	# 天赋伤害加成（战意等 damage_mult）
	var bonus_mult: float = 1.0
	if caster.has_method("get_talent_damage_mult"):
		bonus_mult += caster.get_talent_damage_mult()
	return int(round(dmg * bonus_mult * seed_multiplier()))

func _attr_value(caster: Character, attr: String) -> float:
	match attr:
		"strength":
			return float(caster.strength)
		"agility":
			return float(caster.agility)
		"speed":
			return float(caster.speed)
		"armor":
			return float(caster.armor)
	return 0.0

## 执行技能（由 origin 子类实现具体效果）
func execute(caster: Character, target_pos: Vector2) -> void:
	push_warning("[ActiveSkill] %s 未实现 execute（origin=%s）" % [skill_id, origin])
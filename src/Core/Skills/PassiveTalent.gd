extends SkillBase
class_name PassiveTalent
## 被动天赋子基类（originID = 被动模板）
## 提供被动技能的查询接口（属性加成/伤害加成/各类 modifier）。
## 每个 origin 子类实现对应的查询方法；未实现的方法返回默认值。

# ============================================================
# 被动查询接口（由 origin 子类实现）
# ============================================================

## 属性加成汇总：{ strength/agility/speed/max_health/armor: int }
func get_stat_bonus() -> Dictionary:
	return {}

## 旧版 stat_bonus 字段兼容读取（{ "<属性ID>": <数值> }），与 origin 无关，任意执行器均可叠加
func get_legacy_stat_bonus() -> Dictionary:
	var v: Variant = _data.get("stat_bonus", {})
	return v if v is Dictionary else {}

## 额外伤害加成（0 = 无加成，1.0 表示 +100%）
## 默认实现：直接读取数据中的 damage_mult 字段（任意 origin 均可声明，与旧版汇总逻辑等价）
func get_damage_mult() -> float:
	return float(_data.get("damage_mult", 0.0))

## 建造行为修正（build_modifier）：{ build_cost_mult, build_time_mult, build_hp_mult }
func get_build_modifiers() -> Dictionary:
	return {}

## 制造行为修正（craft_modifier）：{ craft_cost_mult, craft_durability_mult }
func get_craft_modifiers() -> Dictionary:
	return {}

## 背包扩容（inventory_expand）：新增格子数
func get_inventory_slots() -> int:
	return 0

## 收获量倍率（harvest_boost）：1.0 = 正常
func get_harvest_mult() -> float:
	return 1.0

## 制造升级（craft_upgrade）：{ upgrade_chance, upgrade_attrs }
func get_craft_upgrade() -> Dictionary:
	return {}

## 钓鱼概率修正（fishing_modifier）：{ fish_chance_mult, loot_chance_mult }
func get_fishing_modifiers() -> Dictionary:
	return {}
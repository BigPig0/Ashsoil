extends PassiveTalent
class_name FishingModifierTalent
## originID: fishing_modifier —— 修改钓鱼结果概率（钓鱼系）
## 读取字段：fish_chance_mult（鱼类概率乘数）、loot_chance_mult（其他物品概率乘数）
## 注意：当前尚无钓鱼系统，仅提供数据查询接口，接入时机见 §钓鱼系统

func get_fishing_modifiers() -> Dictionary:
	return {
		"fish_chance_mult": float(_data.get("fish_chance_mult", 1.0)),
		"loot_chance_mult": float(_data.get("loot_chance_mult", 1.0)),
	}
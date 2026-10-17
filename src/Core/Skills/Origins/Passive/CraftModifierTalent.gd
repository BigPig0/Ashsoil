extends PassiveTalent
class_name CraftModifierTalent
## originID: craft_modifier —— 修改制造行为参数（资源/耐久乘数）
## 读取字段：craft_cost_mult、craft_durability_mult（浮点乘数，1.0=正常）

func get_craft_modifiers() -> Dictionary:
	return {
		"craft_cost_mult": float(_data.get("craft_cost_mult", 1.0)),
		"craft_durability_mult": float(_data.get("craft_durability_mult", 1.0)),
	}
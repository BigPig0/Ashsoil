extends PassiveTalent
class_name BuildModifierTalent
## originID: build_modifier —— 修改建造行为参数（资源/时间/耐久乘数）
## 读取字段：build_cost_mult、build_time_mult、build_hp_mult（浮点乘数，1.0=正常）

func get_build_modifiers() -> Dictionary:
	return {
		"build_cost_mult": float(_data.get("build_cost_mult", 1.0)),
		"build_time_mult": float(_data.get("build_time_mult", 1.0)),
		"build_hp_mult": float(_data.get("build_hp_mult", 1.0)),
	}
extends PassiveTalent
class_name PassiveBoostTalent
## originID: passive_boost —— 通用被动数值增强（伤害/属性等），通过字段读取
## 读取字段：damage_mult（技能/普攻伤害加成，基类默认实现已覆盖）、attr_boosts（可选属性加成）

func get_stat_bonus() -> Dictionary:
	# 兼容持久化中的旧版 passive_boost（部分天赋同时带 attr_boosts）
	var total := {"strength": 0, "agility": 0, "speed": 0, "max_health": 0, "armor": 0}
	var ab: Variant = _data.get("attr_boosts", [])
	if ab is Array:
		for entry in (ab as Array):
			if entry is Dictionary and (entry as Dictionary).has("attr"):
				var attr: String = String((entry as Dictionary)["attr"])
				var value: int = int((entry as Dictionary).get("value", 0))
				_apply_attr(total, attr, value)
	return total

func _apply_attr(total: Dictionary, attr: String, value: int) -> void:
	match attr:
		"strength":
			total["strength"] = int(total["strength"]) + value
		"agility":
			total["agility"] = int(total["agility"]) + value
		"speed":
			total["speed"] = int(total["speed"]) + value
		"defense", "armor":
			total["armor"] = int(total["armor"]) + value
		"max_health", "health":
			total["max_health"] = int(total["max_health"]) + value
		_:
			push_warning("[PassiveBoost] 未识别属性 %s，已忽略" % attr)
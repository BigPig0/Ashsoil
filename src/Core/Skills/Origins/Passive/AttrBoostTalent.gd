extends PassiveTalent
class_name AttrBoostTalent
## originID: attr_boost —— 直接增加角色属性值（被动的属性撑值）
## 读取字段：attr_boosts（[{ "attr": "<属性ID>", "value": <数值> }]）

func get_stat_bonus() -> Dictionary:
	var total := {"strength": 0, "agility": 0, "speed": 0, "max_health": 0, "armor": 0}
	var ab: Variant = _data.get("attr_boosts", [])
	if ab is Array:
		for entry in (ab as Array):
			if entry is Dictionary and (entry as Dictionary).has("attr"):
				_apply_talent_attr(total, String((entry as Dictionary)["attr"]), int((entry as Dictionary).get("value", 0)))
	return total

## 属性ID → 可应用字段映射（与 Character._apply_talent_attr 保持一致）
func _apply_talent_attr(total: Dictionary, attr: String, value: int) -> void:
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
			push_warning("[AttrBoost] 未识别属性 %s，已忽略" % attr)
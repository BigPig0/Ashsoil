extends PassiveTalent
class_name CraftUpgradeTalent
## originID: craft_upgrade —— 制造的物品有几率升级、属性提升（制造系）
## 读取字段：upgrade_chance（0~1）、upgrade_attrs（属性提升列表）

func get_craft_upgrade() -> Dictionary:
	return {
		"upgrade_chance": float(_data.get("upgrade_chance", 0.0)),
		"upgrade_attrs": _data.get("upgrade_attrs", []),
	}
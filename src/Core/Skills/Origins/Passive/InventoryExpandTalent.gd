extends PassiveTalent
class_name InventoryExpandTalent
## originID: inventory_expand —— 扩容背包格子（空间系）
## 读取字段：inventory_slots（整数，新增格子数）

func get_inventory_slots() -> int:
	return int(_data.get("inventory_slots", 0))
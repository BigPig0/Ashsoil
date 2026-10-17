extends Node
class_name InventorySystem
## 背包系统
## 管理物品堆叠、移动、丢弃、使用

# ============================================================
# Constants
# ============================================================
const MAIN_SLOTS := 30
const HOTBAR_SLOTS := 10
const TOTAL_SLOTS := MAIN_SLOTS + HOTBAR_SLOTS

# ============================================================
# Public API
# ============================================================
func can_stack(item_a: Dictionary, item_b: Dictionary) -> bool:
	if item_a.is_empty() or item_b.is_empty():
		return false
	return item_a.get("id") == item_b.get("id")

func can_add_to_stack(item_container: Dictionary, quantity: int) -> bool:
	var max_stack: int = item_container.get("max_stack", 99)
	var current: int = item_container.get("quantity", 1)
	return current + quantity <= max_stack

func get_stack_space(item_container: Dictionary) -> int:
	var max_stack: int = item_container.get("max_stack", 99)
	var current: int = item_container.get("quantity", 1)
	return max(0, max_stack - current)

func create_item(id: String, quantity: int = 1) -> Dictionary:
	var data: Variant = DataRegistry.get_item(id)
	if data == null:
		push_warning("InventorySystem: 物品不存在 %s" % id)
		return {}
	var item: Dictionary = data.duplicate(true)
	item["quantity"] = quantity
	return item

func split_stack(item: Dictionary, quantity: int) -> Dictionary:
	if item.is_empty() or item.get("quantity", 1) <= quantity:
		return {}
	var new_item := item.duplicate(true)
	item["quantity"] = item.get("quantity", 1) - quantity
	new_item["quantity"] = quantity
	return new_item

func get_item_name(item: Dictionary) -> String:
	if item.is_empty():
		return ""
	var name_key := "mod.%s.item.%s.name" % [_extract_mod_id(item["id"]), item["id"]]
	if I18nManager.has_key(name_key):
		return I18nManager.translate(name_key)
	return item.get("name", item.get("id", "???"))

func get_item_description(item: Dictionary) -> String:
	if item.is_empty():
		return ""
	var desc_key := "mod.%s.item.%s.desc" % [_extract_mod_id(item["id"]), item["id"]]
	if I18nManager.has_key(desc_key):
		return I18nManager.translate(desc_key)
	return item.get("description", "")

func get_item_rarity_name(rarity: int) -> String:
	var key := "item.rarity." + _rarity_to_string(rarity)
	return I18nManager.translate(key)

func _rarity_to_string(rarity: int) -> String:
	match rarity:
		0: return "common"
		1: return "uncommon"
		2: return "rare"
		3: return "epic"
		4: return "legendary"
		5: return "mythic"
	return "common"

func _extract_mod_id(item_id: String) -> String:
	# item.core.fire.0 -> "core"
	# item.ashsoil.ability.skill -> "ashsoil.ability"
	var parts := item_id.split(".")
	if parts.size() >= 3 and parts[0] == "item":
		if parts[1] == "core":
			return "core"
		return parts[1]
	return "core"
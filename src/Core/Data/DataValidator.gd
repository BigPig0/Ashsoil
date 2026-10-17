extends Node
class_name DataValidator
## 数据验证器
## 验证游戏数据文件的完整性和格式正确性

# ============================================================
# Required Fields by Category
# ============================================================
const REQUIRED_FIELDS := {
	"items": ["id", "name", "type", "max_stack"],
	"tools": ["id", "name", "type", "base_damage", "damage_type"],
	"recipes": ["id", "name", "category", "ingredients", "result"],
	"buildings": ["id", "name", "category", "size"],
	"races": ["id", "name", "base_health", "base_strength", "base_agility", "base_speed"],
	"factions": ["id", "name", "hostile_to"],
	"damage_types": ["id", "name"],
	"attack_methods": ["id", "name"],
	"attack_types": ["id", "name"],
	"recipe_types": ["id", "name", "required_building"],
	"terrains": ["id", "name", "walkable"],
	"projectiles": ["id", "name", "speed", "damage"],
	"objects": ["id", "name", "type"],
	"ores": ["id", "name", "min_depth", "max_depth", "rarity"],
	"biomes": ["id", "name", "temperature", "humidity"],
	"status_attrs": ["id", "name", "type"],
	"skills": ["id", "name", "type", "base_cooldown", "energy_cost"],
	"talents": ["id", "name", "type", "origin"],
	"cores": ["id", "name", "core_tier", "core_affinity", "core_energy"],
	"buffs": ["id", "name", "duration", "effects"]
}

# ============================================================
# Public API
# ============================================================
func validate_category(category: String) -> Dictionary:
	## 验证某分类下所有数据，返回 { "valid": int, "errors": [String] }
	var result := {"valid": 0, "errors": []}
	var data_list: Array = DataRegistry.get_all(category)

	if data_list.is_empty():
		result["errors"].append("分类 %s 无数据" % category)
		return result

	var required: Array = REQUIRED_FIELDS.get(category, ["id"])
	for data in data_list:
		var errors: Array[String] = _validate_single(data, required, category)
		if errors.is_empty():
			result["valid"] += 1
		else:
			for err in errors:
				result["errors"].append(err)

	return result

func validate_all() -> Dictionary:
	## 验证所有分类，返回 { "category": { "valid": int, "errors": [...] } }
	var result := {}
	for cat in DataRegistry.get_categories():
		result[cat] = validate_category(cat)
	return result

func validate_id_format(id: String) -> bool:
	## 验证ID格式：category.subcategory.name
	var parts := id.split(".")
	return parts.size() >= 3

func validate_item(item: Dictionary) -> Array[String]:
	## 验证单个物品数据
	var errors: Array[String] = []

	if not item.has("id"):
		errors.append("物品缺少id字段")
		return errors

	if not validate_id_format(item["id"]):
		errors.append("物品ID格式错误: %s" % item["id"])

	if not item.has("type"):
		errors.append("物品 %s 缺少type字段" % item["id"])

	if item.get("max_stack", 0) <= 0:
		errors.append("物品 %s max_stack无效" % item["id"])

	return errors

# ============================================================
# Internal
# ============================================================
func _validate_single(data: Dictionary, required: Array[String], category: String) -> Array[String]:
	var errors: Array[String] = []
	var item_id: String = data.get("id", "???")

	for field in required:
		if not data.has(field):
			errors.append("[%s] %s 缺少必需字段: %s" % [category, item_id, field])

	return errors

func get_validation_summary() -> String:
	var result := validate_all()
	var summary := "数据验证报告:\n"
	var total_valid := 0
	var total_errors := 0

	for cat in result:
		var v: int = result[cat]["valid"]
		var e: int = result[cat]["errors"].size()
		total_valid += v
		total_errors += e
		summary += "  %s: %d 有效, %d 错误\n" % [cat, v, e]

	summary += "总计: %d 有效, %d 错误" % [total_valid, total_errors]
	return summary
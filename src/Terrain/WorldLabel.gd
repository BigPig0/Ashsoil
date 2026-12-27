extends RefCounted
class_name WorldLabel
## 世界物件 Label3D 统一规则（worldgen.world_labels）：随场景光照明暗 + 仅近处显示


static func config() -> Dictionary:
	var v = DataRegistry.get_data("worldgen", "worldgen.world_labels")
	return v if v is Dictionary else {}


static func apply_shading(label: Label3D) -> void:
	if label == null:
		return
	label.shaded = bool(config().get("shaded", true))


static func visible_range_sq() -> float:
	var r: float = maxf(float(config().get("visible_range", 5.0)), 0.5)
	return r * r


static func update_interval() -> float:
	return maxf(float(config().get("update_interval", 0.25)), 0.05)


static func find_player(node: Node) -> Node3D:
	if not node.is_inside_tree():
		return null
	return node.get_tree().get_first_node_in_group("player") as Node3D

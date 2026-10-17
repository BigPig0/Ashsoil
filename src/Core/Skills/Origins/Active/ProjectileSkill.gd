extends ActiveSkill
class_name ProjectileSkill
## originID: projectile —— 发射投射物，命中后结算伤害/附加效果
## 读取字段：projectile、damage、damage_type、range、aoe、effects（投射物配置复用 Projectile.gd）

func execute(caster: Character, target_pos: Vector2) -> void:
	var aim_dir: Vector2 = (target_pos - caster.position).normalized()
	if aim_dir.length() < 0.01:
		aim_dir = Vector2(1, 0)
	# 解析投射物配置（支持内嵌字典 / 数据注册表 String ID）
	var proj_data: Dictionary = _resolve_projectile()
	if proj_data.is_empty():
		EventBus.emit("action_feedback", {"text": "投射物配置缺失", "position": target_pos})
		return
	var start_pos: Vector2 = caster.position + aim_dir * 20.0
	var proj_script: Script = preload("res://Combat/Projectile.gd")
	var projectile: Area2D = Area2D.new()
	projectile.set_script(proj_script)
	var parent_node: Node = caster.get_parent()
	if parent_node:
		parent_node.add_child(projectile)
	else:
		caster.get_tree().current_scene.add_child(projectile)
	# 伤害/击退
	var dmg: int = calc_damage(caster)
	var kb: float = float(_data.get("knockback", 30.0))
	# 世界节点（用于 tile 碰撞）
	var world_node: Node = caster.get("_world") if caster.has_method("get") and caster.get("_world") != null else null
	if world_node == null:
		world_node = caster.get_tree().current_scene.get_node_or_null("World")
	# 构造 attack_type_def（Projectile 用 type/method 及 damage_type）
	var attack_def: Dictionary = {
		"type": "ranged",
		"method": String(_data.get("method", "arrow")),
		"damage_type": damage_type()
	}
	projectile.init(start_pos, aim_dir, proj_data, dmg, kb, world_node, caster, attack_def)
	_play_cast_anim(caster)
	EventBus.emit("action_feedback", {"text": "发射", "position": target_pos})

func _resolve_projectile() -> Dictionary:
	var pv: Variant = _data.get("projectile", {})
	if pv is Dictionary:
		return pv
	if pv is String and not String(pv).is_empty():
		var resolved: Dictionary = DataRegistry.get_data("projectiles", String(pv))
		if not resolved.is_empty():
			return resolved
	return {}

func _play_cast_anim(caster: Character) -> void:
	if caster.has_method("get") and caster.get("_visual") != null:
		var visual: Node = caster.get("_visual")
		if visual.has_method("start_attack"):
			visual.start_attack(String(_data.get("animation", "cast")))
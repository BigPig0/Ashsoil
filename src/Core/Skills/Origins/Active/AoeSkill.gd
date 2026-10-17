extends ActiveSkill
class_name AoeSkill
## originID: aoe —— 以自身/目标为中心的范围伤害
## 读取字段：aoe（格数）、damage、damage_type、duration、effects

func execute(caster: Character, target_pos: Vector2) -> void:
	var combat: Node = caster.get_node_or_null("/root/Main/CombatSystem")
	var dmg: int = calc_damage(caster)
	# aoe 缺省 2.0 格（与 legacy 兜底逻辑一致）
	var aoe_px: float = (aoe() if aoe() > 0.0 else 2.0) * 32.0
	var hit_count: int = 0
	for enemy in caster.get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(enemy):
			continue
		if enemy.position.distance_to(target_pos) > aoe_px:
			continue
		if combat != null and combat.has_method("deal_damage"):
			combat.deal_damage(caster, enemy, dmg, damage_type())
		hit_count += 1
	var skill_name: String = display_name if not display_name.is_empty() else "技能"
	EventBus.emit("action_feedback", {
		"text": skill_name + (" 命中 %d 个目标" % hit_count) if hit_count > 0 else skill_name + " 未命中",
		"position": target_pos
	})
	_play_cast_anim(caster)

func _play_cast_anim(caster: Character) -> void:
	if caster.get("_visual") != null:
		var visual: Node = caster.get("_visual")
		if visual.has_method("start_attack"):
			visual.start_attack("cast")
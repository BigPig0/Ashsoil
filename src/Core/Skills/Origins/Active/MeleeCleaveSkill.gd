extends ActiveSkill
class_name MeleeCleaveSkill
## originID: melee_cleave —— 近身范围挥砍（多目标）
## 读取字段：range（格数）、aoe（格数）、damage、damage_type、effects

func execute(caster: Character, target_pos: Vector2) -> void:
	# 范围：近身（range 优先，缺省 1 格）
	var range_px: float = base_range() * 32.0 if base_range() > 0.0 else 32.0
	var aoe_px: float = aoe() * 32.0 if aoe() > 0.0 else range_px * 0.5
	var dmg: int = calc_damage(caster)
	var combat: Node = caster.get_node_or_null("/root/Main/CombatSystem")
	var hit_count: int = 0
	for enemy in caster.get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(enemy):
			continue
		var dist: float = (enemy.position - caster.position).length()
		# 目标在挥砍范围（range 圆心 + aoe 半径）内
		if dist <= range_px + aoe_px:
			if combat != null and combat.has_method("deal_damage"):
				combat.deal_damage(caster, enemy, dmg, damage_type())
			hit_count += 1
	var skill_name: String = display_name if not display_name.is_empty() else "技能"
	EventBus.emit("action_feedback", {
		"text": skill_name + (" 命中 %d 个目标" % hit_count) if hit_count > 0 else skill_name + " 未命中",
		"position": caster.position
	})
	_play_cast_anim(caster)

func _play_cast_anim(caster: Character) -> void:
	var visual: Node = caster.get("_visual")
	if visual != null and visual.has_method("start_attack"):
		visual.start_attack("cleave")
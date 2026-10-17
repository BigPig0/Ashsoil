extends ActiveSkill
class_name DashSkill
## originID: dash —— 朝指定方向突进并撞击敌人
## 读取字段：range（格数，突进距离）、damage、effects
## 实现：将施法者沿目标方向瞬移 range 格，并结算路径上敌人伤害

func execute(caster: Character, target_pos: Vector2) -> void:
	var dir: Vector2 = (target_pos - caster.position).normalized()
	if dir.length() < 0.01:
		dir = Vector2(1, 0)
	var dash_px: float = base_range() * 32.0 if base_range() > 0.0 else 96.0
	# 划定突进终点（世界边界钳制）
	var dest: Vector2 = caster.position + dir * dash_px
	var world: Node = caster.get("_world") if caster.has_method("get") else null
	if world == null:
		world = caster.get_tree().current_scene.get_node_or_null("World")
	if world != null:
		var world_size: Vector2 = world.world_data.get("size", Vector2(200, 200))
		dest.x = clampf(dest.x, 16.0, world_size.x * 32.0 - 16.0)
		dest.y = clampf(dest.y, 16.0, world_size.y * 32.0 - 16.0)
	# 突进（AABBPhysics 会在 _physics_process 中推回，但突进可先直接挪位）
	caster.position = dest
	# 撞击敌人：沿路径区域（起点→终点）结算伤害
	var dmg: int = calc_damage(caster)
	var combat: Node = caster.get_node_or_null("/root/Main/CombatSystem")
	var hit_count: int = 0
	for enemy in caster.get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(enemy):
			continue
		# 点到线段距离（路径中心线附近视为被撞）
		var closest: Vector2 = _closest_point_on_segment(caster.position, dest, enemy.position)
		if (enemy.position - closest).length() <= 48.0:
			if combat != null and combat.has_method("deal_damage"):
				combat.deal_damage(caster, enemy, dmg, damage_type())
			hit_count += 1
	var skill_name: String = display_name if not display_name.is_empty() else "技能"
	EventBus.emit("action_feedback", {
		"text": skill_name + " 突进 %d 个目标" % hit_count if hit_count > 0 else skill_name + " 突进",
		"position": dest
	})
	_play_cast_anim(caster)

## 计算点在线段上的最近点
func _closest_point_on_segment(a: Vector2, b: Vector2, p: Vector2) -> Vector2:
	var ab: Vector2 = b - a
	if ab.length_squared() < 0.001:
		return a
	var t: float = clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return a + ab * t

func _play_cast_anim(caster: Character) -> void:
	var visual: Node = caster.get("_visual")
	if visual != null and visual.has_method("start_attack"):
		visual.start_attack("dash")
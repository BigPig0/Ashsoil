extends ActiveSkill
class_name SummonSkill
## originID: summon —— 在目标位置召唤实体（NPC 单位 / 召唤物）
## 读取字段：summon_id（敌人数据 ID）、range、duration

func execute(caster: Character, target_pos: Vector2) -> void:
	var summon_id: String = String(_data.get("summon_id", ""))
	if summon_id.is_empty():
		EventBus.emit("action_feedback", {"text": "召唤配置缺失（summon_id）", "position": target_pos})
		return
	var spawn_sys: Node = caster.get_node_or_null("/root/Main/SpawnSystem")
	if spawn_sys == null:
		EventBus.emit("action_feedback", {"text": "召唤系统不可用", "position": target_pos})
		return
	# 射程限制（有 range 时钳制召唤点在范围内）
	var target: Vector2 = target_pos
	var rng: float = base_range()
	if rng > 0.0:
		var to: Vector2 = target - caster.position
		if to.length() > rng * 32.0:
			target = caster.position + to.normalized() * (rng * 32.0)
	if spawn_sys.has_method("spawn_npc_at"):
		var summoned: Node = spawn_sys.spawn_npc_at(summon_id, target, {"skip_terrain_check": true})
		if summoned != null:
			EventBus.emit("action_feedback", {"text": "召唤成功", "position": target})
		else:
			EventBus.emit("action_feedback", {"text": "召唤失败（目标不可用）", "position": target})
	_play_cast_anim(caster)

func _play_cast_anim(caster: Character) -> void:
	if caster.get("_visual") != null:
		var visual: Node = caster.get("_visual")
		if visual.has_method("start_attack"):
			visual.start_attack("cast")
extends ActiveSkill
class_name SelfBuffSkill
## originID: self_buff —— 对自身附加 Buff（增益/护盾/加速）/ 治疗效果
## 读取字段：buff_apply、duration、effects、affinity（healing → 治疗）

func execute(caster: Character, target_pos: Vector2) -> void:
	var effects: Array = effects()
	var affinity: String = String(_data.get("affinity", ""))
	var is_heal: bool = affinity == "healing" or ("heal" in effects)
	var dmg: int = calc_damage(caster)
	if is_heal and dmg >= 0:
		if caster.has_method("heal"):
			caster.heal(max(1, dmg))
			EventBus.emit("action_feedback", {
				"text": display_name + " 恢复 " + str(dmg) + " HP",
				"position": caster.position
			})
	# 能量/饱食度类附加（effects 内含对应能力）
	if "energy" in effects and caster.get("status") is Dictionary:
		var gain: int = int(_data.get("energy_gain", 0))
		var status: Dictionary = caster.get("status")
		var cur: int = int(status.get("status.energy", 0))
		status["status.energy"] = cur + gain
	# buff 应用：依赖未来 buff 系统（当前仅预留接口，见 §2.18.12 buff_apply）
	var buff_apply: Array = _data.get("buff_apply", []) if _data.get("buff_apply", null) is Array else []
	if not buff_apply.is_empty():
		var main: Node = caster.get_tree().current_scene
		var buff_sys: Node = main.get_node_or_null("BuffSystem") if main != null else null
		if buff_sys != null and buff_sys.has_method("apply_buff"):
			for buff_id in buff_apply:
				buff_sys.apply_buff(caster, caster, String(buff_id), float(_data.get("duration", 0.0)))
	_play_cast_anim(caster)

func _play_cast_anim(caster: Character) -> void:
	if caster.get("_visual") != null:
		var visual: Node = caster.get("_visual")
		if visual.has_method("start_attack"):
			visual.start_attack("cast")
extends Node
## 异能全技能回归（2027-01-01）：96 技能逐一校验真实效果成立且施放产生视觉节点；被动汇总生效

var _main: Main3D = null
var _player: Player3D = null
var _fails: int = 0
var _detect_events: Array = []


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("ability_effects_test")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)
	EventBus.subscribe("skill_detect", _on_detect)


func _on_detect(data = null) -> void:
	if data is Dictionary:
		_detect_events.append(data)


func _on_mods_loaded(_data = null) -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT ability_effects fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _count_type(node: Node, cls: String) -> int:
	var total: int = 0
	for c in node.get_children():
		if c.is_class(cls):
			total += 1
		total += _count_type(c, cls)
	return total


func _count_visuals(node: Node) -> int:
	return _count_type(node, "MeshInstance3D") + _count_type(node, "CPUParticles3D") + _count_type(node, "Label3D")


func _count_zones(node: Node) -> int:
	var total: int = 0
	for c in node.get_children():
		if c is SkillZone3D:
			total += 1
		total += _count_zones(c)
	return total


func _free_zones(node: Node) -> void:
	for c in node.get_children():
		if c is SkillZone3D or c is Projectile3D:
			c.queue_free()
		else:
			_free_zones(c)


func _run_checks() -> void:
	_player = _main.player
	_check("main and player ready", _player != null, "")
	if _player == null:
		return
	if _main.spawn_system != null:
		_main.spawn_system.set_process(false)
		_main.spawn_system.set_physics_process(false)
	# 清理环境 NPC，仅保留测试假人
	for node in get_tree().get_nodes_in_group("npc3d"):
		node.queue_free()
	await get_tree().physics_frame

	var all_skills: Array = []
	for skill_v in DataRegistry.get_all("skills"):
		if skill_v is Dictionary and str((skill_v as Dictionary).get("id", "")).begins_with("ability."):
			all_skills.append(skill_v)
	_check("all 96 ability skills loaded", all_skills.size() == 96, "count=%d" % all_skills.size())

	# ---- 被动技能：逐一加入已掌握列表，验证汇总状态发生变化 ----
	var passive_ids: Array = []
	for skill_v in all_skills:
		var sk: Dictionary = skill_v
		if SkillResolver.is_passive(sk):
			passive_ids.append(str(sk.get("id", "")))
			_check("passive excluded from active cast item", not _player.is_active_skill_item(sk), str(sk.get("id", "")))
	_check("all passives configured", passive_ids.size() == 14, "count=%d" % passive_ids.size())
	var saved_skills: Array = _player.ability_skills.duplicate()
	for sid_v in passive_ids:
		var sid: String = str(sid_v)
		_player.ability_skills.clear()
		_player.refresh_skill_passives()
		var before: String = str(_player._passive_stats)
		_player.ability_skills.append(sid)
		_player.refresh_skill_passives()
		var after: String = str(_player._passive_stats)
		_check("passive applies real effect", before != after, sid)
	_player.ability_skills.clear()
	_player.refresh_skill_passives()
	var base_inv_size: int = _player.inv.inventory.size()
	# 关键被动具体效果断言
	_player.ability_skills.append("ability.body.immortal_body")
	_player.ability_skills.append("ability.universal.energy_master")
	_player.ability_skills.append("ability.spatial.dimensional_pocket")
	_player.refresh_skill_passives()
	_check("immortal body adds max hp", _player.max_hp >= 200.0, "max_hp=%.0f" % _player.max_hp)
	_check("energy master raises energy cap", is_equal_approx(_player.get_max_energy(), 150.0), "%.0f" % _player.get_max_energy())
	_check("dimensional pocket expands inventory", _player.inv.inventory.size() == base_inv_size + 10,
		"size=%d base=%d" % [_player.inv.inventory.size(), base_inv_size])
	_player.ability_skills = saved_skills.duplicate()
	_player.refresh_skill_passives()

	# ---- 假人目标 ----
	_player.mouse_facing_enabled = false
	_player.input_enabled = false
	_player.rotation.y = -PI / 2.0
	var world: TerrainWorld = _main.terrain_world
	var npc: NPC3D = NPC3D.new()
	add_child(npc)
	npc.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal"), world, _player)
	npc.combat_system = _main.combat_system
	var target_pos: Vector3 = _player.global_position + Vector3(1.5, 0, 0)
	if world != null:
		target_pos.y = world.get_height(target_pos.x, target_pos.z)
	npc.global_position = target_pos
	npc.aggro_range = 0.01
	npc.state = NPC3D.AIState.IDLE
	npc.set_process(false)
	npc.set_physics_process(false)
	await get_tree().physics_frame
	var start_pos: Vector3 = _player.global_position

	var active_checked: int = 0
	for skill_v in all_skills:
		var skill: Dictionary = skill_v
		if SkillResolver.is_passive(skill):
			continue
		var sid: String = str(skill.get("id", ""))
		active_checked += 1
		# 每轮重置状态
		for key_v in _player._skill_buffs.keys().duplicate():
			_player._remove_skill_buff(str(key_v))
		_player._skill_cooldowns.clear()
		_player._debuffs.clear()
		_player.clear_debuffs()
		_player.hp = 40.0
		var skill_cost: float = float(skill.get("energy_cost", 0))
		if sid in ["ability.universal.energy_absorb", "ability.universal.energy_convert"]:
			_player.energy = 50.0
		else:
			_player.energy = maxf(_player.get_max_energy(), skill_cost + 10.0)
		_player._shield_timer = 0.0
		_player.global_position = start_pos
		_player.velocity = Vector3.ZERO
		_player.rotation.y = -PI / 2.0
		_player.add_status_value("status.infection", 20.0 - _player.get_status_value("status.infection"))
		npc.hp = 100000.0
		npc.max_hp = 100000.0
		npc.state = NPC3D.AIState.IDLE
		npc._skill_control.clear()
		npc._skill_dots.clear()
		npc._knock_vel = Vector3.ZERO
		npc._set_skill_hidden(false)
		npc._clear_frozen_visual()
		npc.global_position = target_pos
		_free_zones(self)
		_detect_events.clear()
		var before_hp: float = npc.hp
		var before_player_hp: float = _player.hp
		var before_energy: float = _player.energy
		var before_pos: Vector3 = _player.global_position
		var before_infection: float = _player.get_status_value("status.infection")
		var before_zones: int = _count_zones(self)
		var before_labels: int = _count_type(npc, "Label3D")
		var before_visuals: int = _count_visuals(self)
		var cast_ok: bool = _player.cast_skill_at(skill, target_pos, npc)
		var after_visuals: int = _count_visuals(self)
		# 弹体技能等待命中
		var waited: int = 0
		while waited < 24:
			var effect_now: bool = npc.hp < before_hp - 0.01 or npc._skill_control.size() > 0 or npc._skill_dots.size() > 0 \
				or _count_zones(self) > before_zones or _count_type(npc, "Label3D") > before_labels
			if effect_now:
				break
			await get_tree().physics_frame
			waited += 1
		var effect_ok: bool = false
		var detail: String = ""
		if npc.hp < before_hp - 0.01:
			effect_ok = true
			detail = "dmg=%.0f" % (before_hp - npc.hp)
		elif npc._skill_control.size() > 0:
			effect_ok = true
			detail = "control=" + str(npc._skill_control.keys())
		elif npc._skill_dots.size() > 0:
			effect_ok = true
			detail = "dot"
		elif _count_zones(self) > before_zones:
			effect_ok = true
			detail = "zone"
		elif _player._skill_buffs.size() > 0:
			effect_ok = true
			detail = "buff=" + str(_player._skill_buffs.keys())
		elif absf(_player.hp - before_player_hp) > 0.01:
			effect_ok = true
			detail = "hp"
		elif sid in ["ability.universal.energy_absorb", "ability.universal.energy_convert"] and _player.energy > before_energy + 0.01:
			effect_ok = true
			detail = "energy"
		elif _player.global_position.distance_to(before_pos) > 0.05:
			effect_ok = true
			detail = "move"
		elif _detect_events.size() > 0:
			effect_ok = true
			detail = "detect"
		elif _count_type(npc, "Label3D") > before_labels:
			effect_ok = true
			detail = "reveal"
		elif _player._debuffs.size() != 0:
			pass
		elif absf(_player.get_status_value("status.infection") - before_infection) > 0.01:
			effect_ok = true
			detail = "status"
		_check("skill cast + effect: %s" % sid, cast_ok and effect_ok, "cast=%s detail=%s" % [str(cast_ok), detail])
		_check("skill visual spawned: %s" % sid, after_visuals > before_visuals,
			"before=%d after=%d" % [before_visuals, after_visuals])
	_check("all active skills checked", active_checked == 82, "count=%d" % active_checked)

	# ---- 关键效果真实运行断言：燃烧 DoT / 定身 / 震晕 / 领域 / 护盾 ----
	for key_v in _player._skill_buffs.keys().duplicate():
		_player._remove_skill_buff(str(key_v))
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	npc.hp = 100000.0
	npc._skill_control.clear()
	npc._skill_dots.clear()
	var fp: Dictionary = _fireball_skill()
	_player.cast_skill_at(fp, target_pos, npc)
	for i in 24:
		await get_tree().physics_frame
		if npc._skill_dots.size() > 0:
			break
	var hp_after_burn: float = npc.hp
	npc._update_skill_statuses(1.05)
	npc._update_skill_statuses(1.05)
	_check("burning dot ticks damage over time", npc.hp < hp_after_burn, "%.0f -> %.0f" % [hp_after_burn, npc.hp])
	var ice: Dictionary = _find_skill("ability.ice.ice_spike")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	_player.cast_skill_at(ice, target_pos, npc)
	for i in 24:
		await get_tree().physics_frame
		if npc.has_skill_status("frozen"):
			break
	_check("ice spike freezes target", npc.has_skill_status("frozen"), str(npc._skill_control.keys()))
	var eq: Dictionary = _find_skill("ability.earth.earthquake")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	_player.cast_skill_at(eq, _player.global_position, npc)
	_check("earthquake stuns area", npc.has_skill_status("stun"), str(npc._skill_control.keys()))
	var fs: Dictionary = _find_skill("ability.fire.firestorm")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	npc._skill_control.clear()
	npc._skill_dots.clear()
	npc.hp = 100000.0
	var fs_hp: float = npc.hp
	_player.cast_skill_at(fs, _player.global_position, npc)
	await get_tree().create_timer(1.1).timeout
	_check("firestorm zone damages continuously", npc.hp < fs_hp, "%.0f -> %.0f" % [fs_hp, npc.hp])
	var stealth: Dictionary = _find_skill("ability.shadow.shadow_stealth")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	_player.cast_skill_at(stealth, _player.global_position)
	_check("shadow stealth grants stealth flag", _player.has_skill_buff("stealth") and _player.has_debuff_flag("stealth"), "")
	var fly: Dictionary = _find_skill("ability.wind.flight")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	_player.cast_skill_at(fly, _player.global_position)
	_check("flight grants flight buff", _player.has_skill_buff("flight"), "")
	var lock_s: Dictionary = _find_skill("ability.spatial.spatial_lock")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	npc._skill_control.clear()
	_player.cast_skill_at(lock_s, target_pos, npc)
	_check("spatial lock roots and silences", npc.has_skill_status("root") and npc.has_skill_status("silence"), str(npc._skill_control.keys()))
	var banish_s: Dictionary = _find_skill("ability.spatial.dimensional_banish")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	_player.cast_skill_at(banish_s, target_pos, npc)
	_check("dimensional banish hides target", npc.has_skill_status("banish") and npc._skill_hidden, "")
	var tp: Dictionary = _find_skill("ability.spatial.teleport")
	_player._skill_cooldowns.clear()
	_player.energy = _player.get_max_energy()
	var before_tp: Vector3 = _player.global_position
	_player.cast_skill_at(tp, _player.global_position + Vector3(4, 0, 0))
	_check("teleport moves player", _player.global_position.distance_to(before_tp) > 1.0, "%.1f" % _player.global_position.distance_to(before_tp))


func _find_skill(sid: String) -> Dictionary:
	for skill_v in DataRegistry.get_all("skills"):
		if skill_v is Dictionary and str((skill_v as Dictionary).get("id", "")) == sid:
			return skill_v
	return {}


func _fireball_skill() -> Dictionary:
	return _find_skill("ability.fire.fireball")

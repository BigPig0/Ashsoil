extends Node
## P2 Boss 回归：数据/召唤物、召唤条件、锁场回血、阶段强化、掉落

var _main: Main3D = null
var _player: Player3D = null
var _fails: int = 0
var _stage_events: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("boss_stage_changed", _on_stage)
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_stage(_data = null) -> void:
	_stage_events += 1


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT boss fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_boss(boss_id: String) -> NPC3D:
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and (npc as NPC3D).npc_id == boss_id:
			return npc
	return null


func _count_minions(creature_id: String) -> int:
	var n: int = 0
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and (npc as NPC3D).npc_id == creature_id:
			n += 1
	return n


func _find_high(center: Vector3, min_h: float) -> Vector3:
	## 在玩家附近（半径 4~14m，保证召唤距离 ≤15）找**干燥**高地（水下/过远会导致召唤 too_far 或水下生成）
	for radius: float in [4.0, 7.0, 10.0, 14.0]:
		for step in 16:
			var angle: float = TAU * float(step) / 16.0
			var p: Vector3 = center + Vector3(cos(angle) * radius, 0, sin(angle) * radius)
			if not _main.terrain_world.is_inside_bounds(p.x, p.z):
				continue
			var h: float = _main.terrain_world.get_height(p.x, p.z)
			if h >= maxf(min_h, TerrainWorld.SEA_LEVEL + 0.8):
				p.y = h
				return p
	return Vector3.ZERO


func _run_checks() -> void:
	# ① 数据
	var boss_bad: Array = []
	var first_kill_bad: Array = []
	for bid in ["creature.abyss_guardian", "creature.doom_eye"]:
		var data = DataRegistry.get_data("creatures", str(bid))
		if not (data is Dictionary) or not bool((data as Dictionary).get("is_boss", false)):
			boss_bad.append(str(bid))
		if not (data is Dictionary) or not ((data as Dictionary).get("first_kill_drops", []) is Array) \
				or ((data as Dictionary).get("first_kill_drops", []) as Array).is_empty():
			first_kill_bad.append(str(bid))
	_check("2 boss creatures exist", boss_bad.is_empty(), str(boss_bad))
	_check("boss first kill drop tables exist", first_kill_bad.is_empty(), str(first_kill_bad))
	# Boss 技能表与召唤小怪数据
	var skill_bad: Array = []
	for bid in ["creature.abyss_guardian", "creature.doom_eye"]:
		var data = DataRegistry.get_data("creatures", str(bid))
		if not (data is Dictionary) or ((data as Dictionary).get("boss_skills", []) as Array).is_empty():
			skill_bad.append(str(bid))
	_check("boss skill tables exist", skill_bad.is_empty(), str(skill_bad))
	var minion_bad: Array = []
	for cid in ["creature.rock_crab", "creature.mutant_lizard"]:
		var c = DataRegistry.get_data("creatures", str(cid))
		if not (c is Dictionary) or not bool((c as Dictionary).get("event_only", false)):
			minion_bad.append(str(cid))
	_check("boss minion creatures exist", minion_bad.is_empty(), str(minion_bad))
	var summon_bad: Array = []
	for iid in ["item.totem_abyss", "item.eye_shadow"]:
		var item = DataRegistry.get_item(str(iid))
		if not (item is Dictionary) or str((item as Dictionary).get("summon_boss", "")).is_empty():
			summon_bad.append(str(iid))
	_check("summon items exist", summon_bad.is_empty(), str(summon_bad))
	var recipe_bad: Array = []
	for rid in ["recipe.totem_abyss", "recipe.eye_shadow"]:
		if not (DataRegistry.get_recipe(str(rid)) is Dictionary):
			recipe_bad.append(str(rid))
	_check("summon recipes exist", recipe_bad.is_empty(), str(recipe_bad))

	# ② 场景与召唤
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("Main3D player exists", false)
		return
	var high: Vector3 = _find_high(_player.global_position, 5.0)
	if high == Vector3.ZERO:
		print("SKIP  no highland for boss summon test")
	else:
		_player.global_position = high + Vector3(4, 0, 0)
		_player.add_item("item.totem_abyss", 1)
		_main._world_flags.clear()		# 隔离历史存档中的击杀标记
		var before: int = _player.get_item_count("item.totem_abyss")
		var ok: bool = _main._try_summon_boss("item.totem_abyss", high)
		_check("summon boss succeeds", ok and _player.get_item_count("item.totem_abyss") == before - 1,
			"%d→%d" % [before, _player.get_item_count("item.totem_abyss")])
		var boss: NPC3D = _find_boss("creature.abyss_guardian")
		_check("boss spawned", boss != null)
		if boss != null:
			_check("boss stats", is_equal_approx(boss.max_hp, 1800.0) and is_equal_approx(boss.armor, 15.0),
				"hp=%.0f armor=%.0f" % [boss.max_hp, boss.armor])
			_check("boss arena radius", is_equal_approx(boss.arena_radius, 15.0), "%.0f" % boss.arena_radius)
			_check("boss has 2 skills", boss._boss_skills.size() == 2, str(boss._boss_skills.size()))
			# P1 不释放 P2 技能
			boss._boss_skill_cd[0] = 0.0
			boss._boss_skill_cd[1] = 0.0
			boss._update_boss_skills(0.01)
			_check("phase1 boss casts no phase2 skill", boss._pending_skill.is_empty() and boss._boss_phase == 1)
			# 阶段 2
			var damage_before: float = boss.damage
			boss.hp = boss.max_hp * 0.4
			boss._update_boss_phase()
			_check("boss enters phase 2", boss._boss_phase == 2, str(boss._boss_phase))
			_check("boss phase 2 damage up", boss.damage > damage_before, "%.0f→%.0f" % [damage_before, boss.damage])
			_check("boss stage event emitted", _stage_events >= 1, str(_stage_events))
			# §12.5 阶段切换反馈：红色闪光 + 镜头震动
			_check("boss stage flash active", _main._boss_flash_timer > 0.0, "%.2f" % _main._boss_flash_timer)
			_check("boss stage shake active", _player._impact_shake > 0.0, "%.2f" % _player._impact_shake)
			# 锁场：玩家跑出 15m → Boss 回血
			boss.hp = boss.max_hp * 0.5
			var hp_before: float = boss.hp
			var original_pos: Vector3 = _player.global_position
			_player.global_position = boss._boss_arena_center + Vector3(20, 0, 0)
			boss.state = NPC3D.AIState.CHASE
			boss._run_fsm(0.1)
			_check("boss regenerates out of arena", boss.hp > hp_before, "%.0f→%.0f" % [hp_before, boss.hp])
			_player.global_position = original_pos
			# 阶段 2 技能：召唤 2 只岩甲蟹
			var crabs_before: int = _count_minions("creature.rock_crab")
			boss._boss_skill_cd[0] = 0.0
			boss._boss_skill_cd[1] = 0.0
			_player.global_position = boss.global_position + Vector3(2, 0, 0)
			boss._update_boss_skills(0.01)
			_check("boss summons 2 rock crabs", _count_minions("creature.rock_crab") - crabs_before == 2,
				"%d→%d" % [crabs_before, _count_minions("creature.rock_crab")])
			# 震地：前摇预警 → 范围内玩家掉血
			boss._boss_skill_cd[0] = 999.0
			boss._boss_skill_cd[1] = 0.0
			boss._update_boss_skills(0.01)
			_check("ground slam telegraph starts", not boss._pending_skill.is_empty() and boss._telegraph_node != null)
			_player.hp = _player.max_hp		# Boss 战中恢复满血（防止低血被震地打死复活干扰断言）
			var hp_before_slam: float = _player.hp
			boss._update_boss_skills(1.0)
			_check("ground slam damages player", _player.hp < hp_before_slam,
				"%.0f→%.0f" % [hp_before_slam, _player.hp])
			_player.global_position = original_pos
			# 击杀掉落
			boss.take_damage(99999.0, null)
			await get_tree().process_frame
			var crystal_pickups: int = 0
			for node in _main.get_children():
				if node is ItemPickup and str((node as ItemPickup).item_data.get("id", "")) == "item.abyss_crystal":
					crystal_pickups += int((node as ItemPickup).item_data.get("quantity", 1))
			_check("boss drops abyss crystals", crystal_pickups >= 5, str(crystal_pickups))
			# 首杀标记 + 重复击杀掉落表
			_check("first kill flag recorded", _main._world_flags.has("boss_defeated:creature.abyss_guardian"))
			boss.queue_free()
			await get_tree().process_frame
			await get_tree().process_frame
			_player.add_item("item.totem_abyss", 1)
			# 复盘：Boss 战后玩家可能被击退/坠崖远离原召唤点——第二次召唤在玩家附近重新找高地（同实战）
			var high2: Vector3 = _find_high(_player.global_position, 5.0)
			if high2 == Vector3.ZERO:
				high2 = _find_high(high, 5.0)
			if high2 == Vector3.ZERO:
				high2 = high
			_player.global_position = high2 + Vector3(2, 0, 0)
			_player.velocity = Vector3.ZERO
			var ok2: bool = _main._try_summon_boss("item.totem_abyss", high2)
			var boss2: NPC3D = _find_boss("creature.abyss_guardian")
			_check("second summon is repeat kill", ok2 and boss2 != null and not boss2.is_first_kill)

	# ③ Boss2 夜晚限制（白天使用失败且不消耗）
	if _main.time_system != null and _main.time_system.is_daytime():
		_player.add_item("item.eye_shadow", 1)
		var before_eye: int = _player.get_item_count("item.eye_shadow")
		_main._try_summon_boss("item.eye_shadow", _player.global_position + Vector3(3, 0, 0))
		_check("boss2 rejected in daytime", _player.get_item_count("item.eye_shadow") == before_eye
			and _find_boss("creature.doom_eye") == null)
	else:
		print("SKIP  daytime-only check (currently night)")

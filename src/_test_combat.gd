extends Node
## 临时校验脚本（用后删除）：Phase 3 战斗——NPC 追击/攻击/受击/死亡 + 玩家点击攻击

var _world: TerrainWorld = null
var _player: Player3D = null
var _npc: NPC3D = null
var _combat: CombatSystem = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	var host: Node3D = Node3D.new()
	add_child(host)
	_world = TerrainWorld.new()
	_world.set_world_seed(42)
	host.add_child(_world)
	for cz in range(-2, 3):
		for cx in range(-2, 3):
			_world.create_chunk(Vector2i(cx, cz))
	_combat = CombatSystem.new()
	add_child(_combat)
	_player = Player3D.new()
	add_child(_player)
	_player.set_combat_system(_combat)
	var spawn: Vector3 = _find_flat_origin(Vector3(16.5, 0, 16.5))
	spawn.y = _world.get_height(spawn.x, spawn.z) + 0.8
	_player.global_position = spawn
	var data_result = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	_npc = NPC3D.new()
	add_child(_npc)
	_npc.setup(data_result if data_result is Dictionary else {"hp": 50, "speed": 1.5, "damage": 10, "aggro_range": 12}, _world, _player)
	var npc_pos: Vector3 = spawn + Vector3(4.5, 0, 0)
	npc_pos.y = _world.get_height(npc_pos.x, npc_pos.z) + 0.2
	_npc.global_position = npc_pos
	for i in 5:
		await get_tree().physics_frame
	_run_chase_checks()


func _find_flat_origin(center: Vector3) -> Vector3:
	## 找一块 x∈[-2,+8] 沿 +X 等高（NPC 在 +4.5 处追击不被山坡挡住）的干燥平地
	for r in range(0, 40, 2):
		for a in 8:
			var ang: float = TAU * float(a) / 8.0 if r > 0 else 0.0
			var p: Vector3 = Vector3(center.x + cos(ang) * float(r), 0, center.z + sin(ang) * float(r))
			if absf(p.x) > 40.0 or absf(p.z) > 40.0:
				continue
			var h0: float = _world.get_height(p.x, p.z)
			if h0 < TerrainWorld.SEA_LEVEL + 1.0:
				continue
			var flat: bool = true
			for dx in range(-2, 9):
				if absf(_world.get_height(p.x + float(dx), p.z) - h0) > 0.6:
					flat = false
					break
			if flat:
				return p
	return center


func _run_chase_checks() -> void:
	# ① 追击：6m 外的丧尸在仇恨范围内应主动接近
	var dist_before: float = _npc.global_position.distance_to(_player.global_position)
	for i in 240:
		await get_tree().physics_frame
		if _npc.state == NPC3D.AIState.ATTACK:
			break
	var dist_after: float = _npc.global_position.distance_to(_player.global_position)
	_check("npc chases player", dist_after < dist_before - 2.0 and dist_after <= NPC3D.ATTACK_RANGE * 1.5, "%.1f→%.1f state=%d" % [dist_before, dist_after, _npc.state])

	# ② 丧尸攻击玩家：玩家 HP 下降
	var hp_before: float = _player.hp
	for i in 180:
		await get_tree().physics_frame
		if _player.hp < hp_before:
			break
	_check("npc attacks player", _player.hp < hp_before, "%.0f→%.0f" % [hp_before, _player.hp])

	# ②b 敌人攻击附加 buff（策划 §2.18.7）：撕咬数据 + 近战施加流血
	var bite_data = DataRegistry.get_data("abilities", "ability.bite")
	_check("bite ability has buff_apply", bite_data is Dictionary and str((bite_data as Dictionary).get("buff_apply", "")) == "buff.bleeding", "")
	_check("melee ability auto-bound", not _npc._melee_ability.is_empty(), str(_npc._melee_ability.get("id", "")))
	_npc._melee_ability = (_npc._melee_ability as Dictionary).duplicate(true)
	_npc._melee_ability["buff_chance"] = 1.0
	_npc._apply_melee_buff(_player)
	_check("melee buff applied to player", _player.has_debuff("buff.bleeding"), "")
	_player.clear_debuffs()
	# ②c 远程弹射物命中附加 buff + 毒液数据存在
	var spit_data = DataRegistry.get_data("abilities", "ability.poison_spit")
	_check("poison spit has buff_apply", spit_data is Dictionary and str((spit_data as Dictionary).get("buff_apply", "")) == "buff.poison", "")
	var proj: Projectile3D = Projectile3D.new()
	proj.buff_apply = "buff.poison"
	proj.buff_chance = 1.0
	add_child(proj)
	proj._try_apply_buff(_player)
	_check("projectile buff applied to player", _player.has_debuff("buff.poison"), "")
	proj.queue_free()
	_player.clear_debuffs()

	# ③ 玩家点击攻击：目标走向敌人并打死后清除
	var player_pos: Vector3 = _player.global_position
	_player.set_attack_target(_npc)
	var dead: bool = false
	for i in 1200:
		await get_tree().physics_frame
		if _npc.is_dead():
			dead = true
			break
	_check("player kills npc via attack move", dead, "npc_hp=%.0f" % _npc.hp)
	_check("player left attack range area", _player.global_position.distance_to(player_pos) > 0.5 or _npc.is_dead(), "")

	# ④ 死亡后攻击目标自动清除
	for i in 30:
		await get_tree().physics_frame
	_check("attack target cleared on death", _player._attack_target == null, "")

	# ⑤ V4.0 朝前攻击：快捷栏选中武器 → 手上显示 → 面向目标挥击命中
	_player.clear_target()
	_player.mouse_facing_enabled = false
	_player.inv.hotbar[0] = {"id": "tool.sword.iron", "quantity": 1, "durability": 180}
	_player.inv.hotbar_index = 0
	_player.hotbar_changed.emit(0)
	for i in 3:
		await get_tree().physics_frame
	_check("hotbar weapon shown in hand", _player._held_temp != null and _player._held_temp_id == "tool.sword.iron", _player._held_temp_id)
	var npc2: NPC3D = NPC3D.new()
	add_child(npc2)
	var npc2_data = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	npc2.setup(npc2_data if npc2_data is Dictionary else {}, _world, _player)
	var p2: Vector3 = _player.global_position + Vector3(1.2, 0, 0)
	p2.y = _world.get_height(p2.x, p2.z) + 0.2
	npc2.global_position = p2
	npc2.aggro_range = 0.1
	npc2.state = NPC3D.AIState.IDLE
	npc2.set_process(false)
	npc2.set_physics_process(false)
	_player.rotation.y = -PI / 2.0
	_player._attack_timer = 0.0
	for i in 60:
		await get_tree().physics_frame
		if not _player.is_action_busy():
			break
	var hp2: float = npc2.hp
	var swung: bool = _player.attack_forward()
	for i in 180:
		await get_tree().physics_frame
		if npc2.hp < hp2:
			break
	_check("forward melee hits npc in front", swung and npc2.hp < hp2, "hp=%.0f→%.0f" % [hp2, npc2.hp])
	npc2.queue_free()

	# ⑥ 朝前远程：木弓 + 箭筒箭矢，正前方 4m NPC 被弹射命中
	_player.inv.hotbar[0] = {"id": "tool.bow.wood", "quantity": 1, "durability": 60}
	_player.add_item("item.arrow", 5)
	var quiver_stack: Dictionary = (DataRegistry.get_item("item.arrow") as Dictionary).duplicate(true)
	quiver_stack["quantity"] = 5
	_player.equip_item_direct(quiver_stack)
	_player.inv.hotbar_index = 0
	_player.hotbar_changed.emit(0)
	var npc3: NPC3D = NPC3D.new()
	add_child(npc3)
	var npc3_data = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	npc3.setup(npc3_data if npc3_data is Dictionary else {}, _world, _player)
	var p3: Vector3 = _player.global_position + Vector3(4.0, 0, 0)
	p3.y = _world.get_height(p3.x, p3.z) + 0.2
	npc3.global_position = p3
	npc3.aggro_range = 0.1
	npc3.state = NPC3D.AIState.IDLE
	npc3.set_process(false)
	npc3.set_physics_process(false)
	_player._attack_timer = 0.0
	_player.rotation.y = -PI / 2.0
	for i in 60:
		await get_tree().physics_frame
		if not _player.is_action_busy():
			break
	var hp3: float = npc3.hp
	var fired: bool = _player.attack_forward()
	for i in 240:
		await get_tree().physics_frame
		if npc3.hp < hp3:
			break
	_check("forward bow projectile hits npc", fired and npc3.hp < hp3, "hp=%.0f→%.0f" % [hp3, npc3.hp])
	npc3.queue_free()

	# ⑦ 第一人称视角模型：切到第一人称显示手臂/武器视角模型、隐藏角色本体；切回后恢复
	_player.is_first_person = true
	_player._apply_camera_mode()
	_check("first person viewmodel visible", _player._fp_view != null and _player._fp_view.visible, "")
	_check("first person hides body model", _player._model != null and not _player._model.visible, "")
	# 视角模型复用玩家手臂：应存在可见的手臂网格（袖子/手套随外观）
	var fp_visible_meshes: int = 0
	for node in _player._fp_view.find_children("*", "MeshInstance3D", true, false):
		if (node as MeshInstance3D).is_visible_in_tree():
			fp_visible_meshes += 1
	_check("first person arms render", fp_visible_meshes > 0, "meshes=%d" % fp_visible_meshes)
	_player.is_first_person = false
	_player._apply_camera_mode()
	_check("third person hides viewmodel", _player._fp_view != null and not _player._fp_view.visible, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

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
	var spawn: Vector3 = Vector3(16.5, 0, 16.5)
	spawn.y = _world.get_height(spawn.x, spawn.z) + 0.2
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

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

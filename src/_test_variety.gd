extends Node
## 临时校验脚本（用后删除）：丧尸类型/异能 + 角色模型

var _world: TerrainWorld = null
var _player: Player3D = null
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
	for i in 5:
		await get_tree().physics_frame
	_run_checks(host)


func _find_flat_origin(center: Vector3) -> Vector3:
	## 找一块 x∈[-2,+10] 沿 +X 等高（敌人 +3~+8m 处不被山坡挡住）的干燥平地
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
			for dx in range(-2, 11):
				if absf(_world.get_height(p.x + float(dx), p.z) - h0) > 0.6:
					flat = false
					break
			if flat:
				return p
	return center


func _spawn_enemy(enemy_id: String, offset: float) -> NPC3D:
	var data_result = DataRegistry.get_data("enemies", enemy_id)
	var npc: NPC3D = NPC3D.new()
	add_child(npc)
	npc.setup(data_result if data_result is Dictionary else {}, _world, _player)
	npc.combat_system = _combat
	var pos: Vector3 = _player.global_position + Vector3(offset, 0, 0)
	pos.y = _world.get_height(pos.x, pos.z) + 0.2
	npc.global_position = pos
	return npc


func _run_checks(host: Node3D) -> void:
	# ① 模型染色：外观应用（皮肤色 → 材质）
	_player.set_appearance({"skin_color": Color(0.2, 0.4, 0.9), "upper_color": Color(0.9, 0.2, 0.2)})
	await get_tree().process_frame
	var model: CharacterModel = _player.get_model()
	_check("model exists", model != null, "")
	_check("skin color applied", is_equal_approx(model._skin_mat.albedo_color.r, 0.2) and is_equal_approx(model._skin_mat.albedo_color.b, 0.9), str(model._skin_mat.albedo_color))
	_check("appearance snapshot roundtrip", model.get_appearance_snapshot().has("skin_color"), "")

	# ② runner 与 normal 速度差（数据驱动）
	var normal: NPC3D = _spawn_enemy("enemy.zombie.normal", 10.0)
	var runner: NPC3D = _spawn_enemy("enemy.zombie.runner", 12.0)
	await get_tree().process_frame
	_check("runner faster than normal", runner.move_speed > normal.move_speed, "%.1f vs %.1f" % [runner.move_speed, normal.move_speed])
	_check("runner is night-only", str((runner.enemy_data.get("spawn", {}) as Dictionary).get("time", "")) == "night", "")

	# ③ spitter 远程：8m 外追击 → 保持距离喷射 → 玩家掉血
	var spitter: NPC3D = _spawn_enemy("enemy.zombie.spitter", 8.0)
	await get_tree().process_frame
	print("DBG spitter ranged_ability=", spitter._ranged_ability, " timers=", spitter._ability_timers)
	var hp_before: float = _player.hp
	var hit: bool = false
	for i in 900:
		await get_tree().physics_frame
		if i % 150 == 0:
			print("DBG i=%d spitter state=%d dist=%.1f npc_count=%d player_hp=%.0f" % [i, spitter.state, spitter.global_position.distance_to(_player.global_position), get_tree().get_nodes_in_group("npc3d").size(), _player.hp])
		if _player.hp < hp_before:
			hit = true
			break
	_check("spitter ranged damage", hit, "hp %.0f→%.0f" % [hp_before, _player.hp])

	# ④ burster 自爆：先放它近身咬两口，再由玩家击杀触发自爆 → 爆炸伤害
	var hp2: float = _player.hp
	var burster: NPC3D = _spawn_enemy("enemy.zombie.burster", 3.0)
	for i in 240:
		await get_tree().physics_frame
		if burster.state == NPC3D.AIState.ATTACK:
			break
	_player.set_attack_target(burster)
	var exploded: bool = false
	for i in 900:
		await get_tree().physics_frame
		if not is_instance_valid(burster) or burster.is_dead():
			exploded = true
			break
	await get_tree().process_frame
	_check("burster explodes on death", exploded, "")
	_check("explosion damaged player", _player.hp < hp2, "hp %.0f→%.0f" % [hp2, _player.hp])

	# ⑤ 巨型丧尸：数据加载（高血量）
	var giant: NPC3D = _spawn_enemy("enemy.zombie.giant", 14.0)
	await get_tree().process_frame
	_check("giant data driven", giant.max_hp >= 800.0, "hp=%.0f" % giant.max_hp)

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

extends Node
## 临时校验脚本（用后删除）：异能施法——火球 AoE/治愈/护盾减伤/冷却能量门禁

var _main: Main3D = null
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
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_run_checks()


func _run_checks() -> void:
	var player: Player3D = _main.player
	# 传送到沿 +X 的开阔平地跑道（悬崖地形下保证弹道/技能落点测试稳定）
	var wall: Dictionary = DataRegistry.get_data("buildings", "building.wall")
	for r in range(2, 60):
		var runway_ok := true
		var h_start: float = _main.terrain_world.get_base_height(
			int(floor(player.global_position.x + float(r))), int(floor(player.global_position.z)))
		if h_start < TerrainWorld.SEA_LEVEL + 1.0:
			continue
		for dx in range(0, 15):
			var cp: Vector3 = player.global_position + Vector3(float(r + dx), 0, 0)
			if not _main._can_place_at(cp, wall, 0.0):
				runway_ok = false
				break
			if absf(_main.terrain_world.get_base_height(int(floor(cp.x)), int(floor(cp.z))) - h_start) > 1.0:
				runway_ok = false		# 弹道跑道需沿 +X 平坦（1×1 _can_place_at 检不出坡度）
				break
		if runway_ok:
			var tp: Vector3 = player.global_position + Vector3(float(r), 0, 0)
			# 跑道可能超出已加载区块：同步生成周围 3×3 区块保证碰撞
			var pc: Vector2i = Vector2i(int(floor(tp.x / float(TerrainWorld.CHUNK_SIZE))),
				int(floor(tp.z / float(TerrainWorld.CHUNK_SIZE))))
			for dz2 in range(-1, 2):
				for dx2 in range(-1, 2):
					_main.terrain_world.create_chunk(pc + Vector2i(dx2, dz2))
			tp.y = _main.terrain_world.get_height(tp.x, tp.z) + 0.8
			player.global_position = tp
			player.velocity = Vector3.ZERO
			for i2 in 20:
				await get_tree().physics_frame
			break
	var world: TerrainWorld = _main.terrain_world

	# ① 起始技能在快捷栏 0（火球）
	print("DBG skills_count=", DataRegistry.get_count("skills"), " abilities_count=", DataRegistry.get_count("abilities"), " cats=", DataRegistry.get_categories())
	var fb_data = _main._get_skill_data("ability.fire.fireball")
	print("DBG fb_data=", fb_data)
	var fireball: Dictionary = player.get_hotbar_selected_item()
	_check("fireball in hotbar slot 0", player.is_active_skill_item(fireball), str(fireball.get("id")))
	_check("fireball orb shown in hand", player._hand_fire != null, "")

	# ② 火球 AoE：4m 外自爆者（25HP），朝其方向发射，弹射命中爆炸带走
	player.mouse_facing_enabled = false
	player.rotation.y = -PI / 2.0		# 面朝 +X（火球朝前发射，不再跟随点击点）
	var data_result = DataRegistry.get_data("enemies", "enemy.zombie.burster")
	var npc_a: NPC3D = NPC3D.new()
	add_child(npc_a)
	npc_a.setup(data_result if data_result is Dictionary else {}, world, player)
	npc_a.combat_system = _main.combat_system
	var target_pos: Vector3 = player.global_position + Vector3(4, 0, 0)
	# 沿 +X（弹道方向）找一块平缓落点（悬崖地形下固定偏移可能被崖壁阻挡/中断弹道）
	var found_flat := false
	for dist_i in range(2, 9):
		var cp: Vector3 = player.global_position + Vector3(float(dist_i), 0, 0)
		var mid: Vector3 = player.global_position + Vector3(float(dist_i) * 0.5, 0, 0)
		var h0: float = world.get_height(player.global_position.x, player.global_position.z)
		if absf(world.get_height(cp.x, cp.z) - h0) < 0.6 \
				and absf(world.get_height(mid.x, mid.z) - h0) < 1.5:
			target_pos = cp
			found_flat = true
			break
	if not found_flat:
		target_pos = player.global_position + Vector3(3, 0, 0)
	target_pos.y = world.get_height(target_pos.x, target_pos.z)
	npc_a.global_position = target_pos
	# 把自爆者钉在原地（避免游荡/自爆/近战干扰弹道断言）
	npc_a.state = NPC3D.AIState.IDLE
	npc_a.aggro_range = 0.1
	npc_a.set_process(false)
	npc_a.set_physics_process(false)
	# 隔离：关闭刷怪并清掉场上其他单位（朝前弹道会被路径上的其他丧尸拦截，导致断言不稳定）
	if _main.spawn_system != null:
		_main.spawn_system.set_process(false)
		_main.spawn_system.set_physics_process(false)
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node != npc_a:
			node.queue_free()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var cast_ok: bool = player.cast_skill_at(fireball, target_pos, npc_a)
	_check("cast fireball accepted", cast_ok, "energy=%.0f" % player.energy)
	_check("energy consumed", player.energy == Player3D.ENERGY_MAX - float(fireball.get("energy_cost", 15)), "%.0f" % player.energy)
	var second: bool = player.cast_skill_at(fireball, target_pos)
	_check("cooldown gates recast", not second, "")
	var proj_dbg: Array = []
	for i in 60:
		await get_tree().physics_frame
		if i % 20 == 0:
			var samples: Array = []
			for node in get_tree().get_nodes_in_group("projectiles3d"):
				if node is Projectile3D:
					samples.append([node.global_position, node._direction])
			proj_dbg.append(samples)
	print("DBG projectile samples=", proj_dbg)
	var aoe_hit: bool = false
	for i in 240:
		await get_tree().physics_frame
		if not is_instance_valid(npc_a) or npc_a.hp < npc_a.max_hp:
			aoe_hit = true
			break
	_check("fireball aoe damages npc", aoe_hit, "npc_hp=%.0f/%.0f" % [(npc_a.hp if is_instance_valid(npc_a) else 0.0), (npc_a.max_hp if is_instance_valid(npc_a) else 0.0)])

	# ④ 治愈之光：扣血后施放回复 30%
	player.hp = 40.0
	var heal: Dictionary = _main._get_skill_data("ability.healing.healing_light")
	var heal_ok: bool = player.cast_skill_at(heal, player.global_position)
	_check("heal restores 30%", heal_ok and player.hp >= 65.0, "hp=%.0f" % player.hp)

	# ⑤ 护甲增益：钢铁皮肤 → 受伤减半
	var iron: Dictionary = _main._get_skill_data("ability.body.iron_skin")
	player.energy = Player3D.ENERGY_MAX
	var iron_ok: bool = player.cast_skill_at(iron, player.global_position)
	var hp_shielded: float = player.hp
	player.take_damage(20.0)
	var lost: float = hp_shielded - player.hp
	_check("iron skin adds armor and shield reduces damage", iron_ok and lost <= 10.0 and lost >= 1.0
		and player._shield_timer > 0.0 and player.has_skill_buff("armor") and player.get_skill_armor_bonus() >= 39.0,
		"lost=%.0f armor=%.0f" % [lost, player.get_skill_armor_bonus()])

	# ⑥ 能量不足拒绝
	player.energy = 5.0
	var poor_cast: bool = player.cast_skill_at(_main._get_skill_data("ability.fire.fireball"), player.global_position + Vector3(2, 0, 0))
	_check("insufficient energy rejected", not poor_cast, "energy=%.0f" % player.energy)

	# ⑦ 专属原型：雷击（落雷打击单体）/ 冰锥（锥体弹）
	var lightning: Dictionary = _main._get_skill_data("ability.lightning.lightning_strike")
	var ice: Dictionary = _main._get_skill_data("ability.ice.ice_spike")
	var npc_b: NPC3D = NPC3D.new()
	add_child(npc_b)
	npc_b.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal"), world, player)
	npc_b.combat_system = _main.combat_system
	var pos_b: Vector3 = player.global_position + Vector3(3, 0, 2)
	pos_b.y = world.get_height(pos_b.x, pos_b.z)
	npc_b.global_position = pos_b
	npc_b.aggro_range = 0.1
	npc_b.state = NPC3D.AIState.IDLE
	npc_b.set_process(false)
	npc_b.set_physics_process(false)
	var npc_b_hp_before: float = npc_b.hp
	player.energy = Player3D.ENERGY_MAX
	player.rotation.y = atan2(-3.0, -2.0)	# 面朝冰锥目标（+X,+Z）
	player.cast_skill_at(lightning, pos_b, npc_b)
	_check("lightning strike damages target", npc_b.hp < npc_b_hp_before, "%.0f→%.0f" % [npc_b_hp_before, npc_b.hp])
	await get_tree().process_frame
	player.energy = Player3D.ENERGY_MAX
	var ice_before: float = npc_b.hp
	player.cast_skill_at(ice, pos_b, npc_b)
	_check("ice spike projectile fired", player._skill_cooldowns.get("ability.ice.ice_spike", 0.0) > 0.0, "")
	var ice_hit: bool = false
	var proj_trace: Array = []
	for i in 180:
		await get_tree().physics_frame
		for node in get_tree().get_nodes_in_group("projectiles3d"):
			if node is Projectile3D:
				proj_trace.append([node.global_position, node.point_target])
		if npc_b.hp < ice_before:
			ice_hit = true
			break
	print("DBG ice trace=", proj_trace)
	_check("ice spike projectile hits", ice_hit, "%.0f→%.0f" % [ice_before, npc_b.hp])

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

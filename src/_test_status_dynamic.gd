extends Node
## 临时校验脚本（用后删除）：个体属性动态化 + 感染度按策划 + 消耗品 status_delta +
## 环境触发（尸群/血月）+ 阶段效果 + 满值尸变 + enabled:false 通用禁用

var _main: Main3D = null
var _player: Player3D = null
var _fails: int = 0
var _died_fired: bool = false


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("status_dynamic")
	SaveSystem.save_character({
		"char_id": "char_status_test", "name": "状态测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_status_test", {
		"world_name": "状态测试世界", "seed": 31, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character("char_status_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_status_test")
	GameManager.current_world_meta["world_id"] = "world_status_test"
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("player exists", false)
		print("RESULT status_dynamic fails=%d" % _fails)
		get_tree().quit(1)
		return
	_player.died.connect(func() -> void: _died_fired = true)
	await _run_checks()


func _run_checks() -> void:
	var ts: TimeSystem = _main.get_node_or_null("TimeSystem")
	if ts != null:
		ts.set_weather("cloudy")		# 锁天气（排除雨天感染外的干扰）

	# ① 通用禁用：enabled:false 移除同名条目；enabled:true 重新启用
	DataRegistry.register("items", {"id": "item.dynamic_test", "name": "动态测试", "category": "items"})
	_check("dynamic entry registered", not not _has_item("item.dynamic_test"), "")
	DataRegistry.register("items", {"id": "item.dynamic_test", "enabled": false, "category": "items"})
	_check("enabled:false removes entry", not _has_item("item.dynamic_test")
		and DataRegistry.is_disabled("items", "item.dynamic_test"),
		"get=%s disabled=%s" % [str(DataRegistry.get_item("item.dynamic_test")),
		str(DataRegistry.is_disabled("items", "item.dynamic_test"))])
	DataRegistry.register("items", {"id": "item.dynamic_test", "name": "动态测试", "enabled": true, "category": "items"})
	_check("enabled:true re-registers", not not _has_item("item.dynamic_test"), "")

	# ② 个体属性动态化：同一 creature 数据生成的两个 NPC 互不影响（生成时赋值）
	var normal_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	var npc_a: NPC3D = NPC3D.new()
	var npc_b: NPC3D = NPC3D.new()
	npc_a.setup(normal_data.duplicate(true), _main.terrain_world, _player)
	npc_b.setup(normal_data.duplicate(true), _main.terrain_world, _player)
	npc_b.max_hp = 777.0
	npc_b.hp = 777.0
	_check("instances own their stats", is_equal_approx(npc_a.max_hp, float(normal_data.get("hp", 50)))
		and is_equal_approx(npc_b.max_hp, 777.0),
		"a=%.0f b=%.0f" % [npc_a.max_hp, npc_b.max_hp])
	_check("infection per-attack loaded", is_equal_approx(npc_a.status_damage.get("status.infection", 0.0), 10.0),
		str(npc_a.status_damage))
	npc_a.free()
	npc_b.free()

	# ③ 丧尸攻击感染（策划 §2.2 普通丧尸 +8~12 → 配置 10/次）
	_player.add_status_value("status.infection", 0.0)
	var zombie: NPC3D = NPC3D.new()
	zombie.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal").duplicate(true),
		_main.terrain_world, _player)
	zombie.global_position = _player.global_position + Vector3(1.0, 0.2, 0)
	zombie.combat_system = _main.combat_system
	zombie.state = NPC3D.AIState.ATTACK
	zombie._attack_timer = 0.0
	add_child(zombie)
	var infect_before: float = _player.get_status_value("status.infection")
	for i in 6:
		await get_tree().physics_frame
	var infect_gain: float = _player.get_status_value("status.infection") - infect_before
	_check("zombie melee infects per config", infect_gain >= 5.0 and infect_gain <= 12.0,
		"gain=%.1f" % infect_gain)
	zombie.free()

	# ④ 消耗品 status_delta（腐肉+15 / 抗感染药-30 / 血清-60，含 0 下限钳制）
	var base_infect: float = _player.get_status_value("status.infection")
	_player.consume_food(DataRegistry.get_item("item.rotten_flesh"))
	var after_rotten: float = _player.get_status_value("status.infection")
	_check("rotten flesh infects +15", absf(after_rotten - base_infect - 15.0) < 0.01,
		"base=%.0f after=%.0f" % [base_infect, after_rotten])
	_player.consume_food(DataRegistry.get_item("item.anti_infection_pill"))
	var after_pill: float = _player.get_status_value("status.infection")
	_check("anti-infection pill -30", absf(after_pill - maxf(0.0, after_rotten - 30.0)) < 0.01,
		"before=%.0f after=%.0f" % [after_rotten, after_pill])
	_player.add_status_value("status.infection", 40.0)
	var before_serum: float = _player.get_status_value("status.infection")
	_player.consume_food(DataRegistry.get_item("item.serum"))
	var after_serum: float = _player.get_status_value("status.infection")
	_check("serum -60 clamps at 0", absf(after_serum - maxf(0.0, before_serum - 60.0)) < 0.01,
		"before=%.0f after=%.0f" % [before_serum, after_serum])

	# ⑤ 阶段效果（策划 §2.3）：重度感染 移速-10%/攻击-15%/回血-50%/泛绿
	_player.add_status_value("status.infection", -_player.get_status_value("status.infection"))
	_player.add_status_value("status.infection", 70.0)
	await get_tree().physics_frame
	_check("stage3 speed mult", absf(_player.get_move_speed_multiplier() - 0.9) < 0.05,
		"mult=%.2f" % _player.get_move_speed_multiplier())
	_check("stage3 screen tint", _player.get_screen_tint().a > 0.1, "a=%.2f" % _player.get_screen_tint().a)
	_check("stage3 regen mult", absf(_player.get_regen_mult() - 0.5) < 0.05,
		"mult=%.2f" % _player.get_regen_mult())

	# ⑥ 环境触发：丧尸密集区（>5 只，15m 内）+0.2/秒（清除攻击携带的感染，只测环境项）
	_player.add_status_value("status.infection", -_player.get_status_value("status.infection"))
	var horde: Array = []
	for i in 6:
		var z: NPC3D = NPC3D.new()
		z.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal").duplicate(true),
			_main.terrain_world, _player)
		z.global_position = _player.global_position + Vector3(cos(float(i)) * 4.0, 0.2, sin(float(i)) * 4.0)
		z.status_damage = {}		# 只测环境触发，排除攻击感染
		add_child(z)
		horde.append(z)
	for i in 90:
		await get_tree().physics_frame
	var env_gain: float = _player.get_status_value("status.infection")
	_check("horde ambient infection", env_gain >= 0.15 and env_gain <= 0.5,
		"gain=%.2f" % env_gain)
	for z in horde:
		z.free()

	# ⑦ 满值尸变：感染 100 → 死亡 + 原地生成玩家丧尸
	var p_zombies_before: int = _count_player_zombies()
	_player.add_status_value("status.infection", 100.0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check("infection max kills player", _died_fired, "")
	var p_zombies_after: int = _count_player_zombies()
	_check("zombify spawns player zombie", p_zombies_after > p_zombies_before,
		"before=%d after=%d" % [p_zombies_before, p_zombies_after])
	_check("infection resets after zombify", _player.get_status_value("status.infection") <= 5.0,
		"infect=%.0f" % _player.get_status_value("status.infection"))

	# ⑧ 复活回归：复活把会衰减的状态重置为默认值（防饿死/渴死复活即再死的死亡循环，审计 #1/#5）
	_player.add_status_value("status.satiety", -_player.get_status_value("status.satiety"))
	_player.add_status_value("status.thirst", -_player.get_status_value("status.thirst"))
	_player.revive_at(_player.global_position)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check("revive resets satiety/thirst", _player.get_status_value("status.satiety") >= 99.0
		and _player.get_status_value("status.thirst") >= 99.0 and _player.hp > 0.0,
		"hp=%.0f satiety=%.0f thirst=%.0f" % [_player.hp,
		_player.get_status_value("status.satiety"), _player.get_status_value("status.thirst")])

	# ⑧ attack_methods 不再有 motion（动作表现单轨由 poses/actions 承载）
	var am: Dictionary = DataRegistry.get_data("attack_methods", "attack_method.magic")
	_check("attack_methods motion removed", not (am as Dictionary).has("motion"), "")

	print("RESULT status_dynamic fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _count_player_zombies() -> int:
	var count := 0
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node is NPC3D and str((node as NPC3D).npc_id) == "enemy.zombie.player":
			count += 1
	return count


func _has_item(id: String) -> bool:
	## get_item 缺失时返回 null（get_data 对空结果返回 null），统一为布尔判断
	var v = DataRegistry.get_item(id)
	return v != null and (v as Dictionary).is_empty() == false

extends Node
## 回归（2026-12-20）：速度属性移速差异 / 奔跑技能消耗体力 / 技能物品不可丢弃且不丢失

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("speed_sprint_protect")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	await _run_checks()


func _find_slot(inv: InventoryData, item_id: String) -> int:
	for i in inv.inventory.size():
		if inv.inventory[i] is Dictionary and str(inv.inventory[i].get("id", "")) == item_id:
			return i
	return -1


func _run_checks() -> void:
	var player: Player3D = _main.player
	var inv: InventoryData = player.inv

	# ① 速度属性：8 与 14 实测移速倍率明显不同（8=-10%，14=+20%，差值 30%）
	player._speed_buff_timer = 0.0
	player._sprint_timer = 0.0
	player._run_timer = 0.0
	player._status_speed_mult = 1.0
	player.weather_speed_mult = 1.0
	player.attributes["speed"] = 8
	var slow: float = player.get_move_speed_multiplier()
	player.attributes["speed"] = 14
	var fast: float = player.get_move_speed_multiplier()
	_check("speed 8 vs 14 differs obviously", absf(slow - 0.90) < 0.001 and absf(fast - 1.20) < 0.001 and fast / slow > 1.3,
		"slow=%.3f fast=%.3f" % [slow, fast])
	# 攻击追击移动也乘速度属性倍率
	var dummy: Node3D = Node3D.new()
	add_child(dummy)
	dummy.global_position = player.global_position + Vector3(8, 0, 0)
	player._attack_target = dummy
	player.input_enabled = true
	player.attributes["speed"] = 14
	player._handle_attack_move(0.016)
	var attack_fast: float = Vector2(player.velocity.x, player.velocity.z).length()
	player.attributes["speed"] = 8
	player._handle_attack_move(0.016)
	var attack_slow: float = Vector2(player.velocity.x, player.velocity.z).length()
	player._attack_target = null
	dummy.queue_free()
	_check("attack chase move scales with speed attr",
		absf(attack_fast - Player3D.WALK_SPEED * 1.2) < 0.01 and absf(attack_slow - Player3D.WALK_SPEED * 0.9) < 0.01,
		"fast=%.2f slow=%.2f" % [attack_fast, attack_slow])

	# ② 奔跑技能（skill.core.sprint）：使用消耗体力、提供移速加成、体力不足拒绝、施法动作路径不锁移动
	player.attributes["speed"] = 10
	player._speed_buff_timer = 0.0
	player._sprint_timer = 0.0
	player._run_timer = 0.0
	player._status_speed_mult = 1.0
	player.weather_speed_mult = 1.0
	player.stamina = 100.0
	player.energy = Player3D.ENERGY_MAX
	player._skill_cooldowns.clear()
	var sprint_v = _main._get_skill_data("skill.core.sprint")
	var sprint_ok: bool = sprint_v is Dictionary and not (sprint_v as Dictionary).is_empty() \
		and str((sprint_v as Dictionary).get("category", "")) == "skill" \
		and str((sprint_v as Dictionary).get("type", "")) == "active" \
		and "sprint" in ((sprint_v as Dictionary).get("effects", []) as Array)
	_check("sprint skill data exists", sprint_ok, str((sprint_v as Dictionary).get("id", "")) if sprint_v is Dictionary else "")
	if sprint_ok:
		var cost: float = float((sprint_v as Dictionary).get("stamina_cost", 0.0))
		var bonus: float = float((sprint_v as Dictionary).get("move_bonus", 0.0))
		var base_mult: float = player.get_move_speed_multiplier()
		var cast_ok: bool = player.cast_skill_at(sprint_v, player.global_position)
		_check("sprint cast consumes stamina", cast_ok and cost > 0.0 and is_equal_approx(player.stamina, 100.0 - cost),
			"stamina=%.1f cost=%.1f" % [player.stamina, cost])
		_check("sprint boosts move speed", is_equal_approx(player.get_move_speed_multiplier(), base_mult * (1.0 + bonus)),
			"%.3f→%.3f" % [base_mult, player.get_move_speed_multiplier()])
		var has_run_buff: bool = false
		for b in player.get_active_buffs():
			if b is Dictionary and str((b as Dictionary).get("id", "")) == "buff.run":
				has_run_buff = true
		_check("sprint buff shown in HUD list", has_run_buff, "")
		_check("sprint recast blocked while active", not player.cast_skill_at(sprint_v, player.global_position), "")
		player._run_timer = 0.0
		player._skill_cooldowns.clear()
		player.stamina = maxf(cost - 1.0, 0.0)
		var poor_stamina: float = player.stamina
		_check("sprint requires stamina", not player.cast_skill_at(sprint_v, player.global_position)
			and is_equal_approx(player.stamina, poor_stamina), "stamina=%.1f" % player.stamina)
		player.stamina = 100.0
		player._run_timer = 0.0
		player._skill_cooldowns.clear()
		var via_action: bool = player.cast_skill_with_action(sprint_v, player.global_position)
		_check("sprint cast via action path no cast lock", via_action and player._run_timer > 0.0 and player._pending_cast.is_empty(),
			"timer=%.2f" % player._run_timer)
		player._run_timer = 0.0
		player._skill_cooldowns.clear()
		player.stamina = 100.0

	# ③ 技能物品保护：不可丢弃(Q)/不可消耗/不可存储物箱/死亡与掉落规则均不丢失
	var harvest_v: Dictionary = DataRegistry.get_skill("skill.core.harvest")
	_check("harvest skill data exists", not harvest_v.is_empty() and InventoryData.is_protected_item(harvest_v), str(harvest_v.get("id", "")))
	_check("fallback hotbar skill item recognized as protected", inv.hotbar[0] is Dictionary
		and InventoryData.is_protected_item(inv.hotbar[0]), str(inv.hotbar[0].get("id", "")) if inv.hotbar[0] is Dictionary else "")
	inv.hotbar[4] = harvest_v.duplicate(true)
	inv.hotbar_index = 4
	var pickups_before: int = get_tree().get_nodes_in_group("item_pickups").size()
	var dropped_skill: Dictionary = player.drop_hotbar_selected()
	_check("Q rejects skill in hotbar", dropped_skill.is_empty() and inv.hotbar[4] is Dictionary
		and str(inv.hotbar[4].get("id", "")) == "skill.core.harvest"
		and get_tree().get_nodes_in_group("item_pickups").size() == pickups_before,
		"dropped=%s" % str(dropped_skill))
	inv.hotbar[4] = null
	# Q 对普通物品仍生效（证明拒绝来自技能保护而非丢弃无效）
	inv.hotbar[5] = {"id": "test.drop_me", "name": "Test", "category": "misc", "max_stack": 99, "quantity": 2}
	inv.hotbar_index = 5
	var dropped_normal: Dictionary = player.drop_hotbar_selected()
	_check("Q drops non-skill hotbar item", not dropped_normal.is_empty()
		and str(dropped_normal.get("id", "")) == "test.drop_me" and inv.hotbar[5] == null, str(dropped_normal))
	inv.hotbar_index = 0

	# 不可消耗
	inv.store_item(harvest_v.duplicate(true), 1)
	var harvest_slot: int = _find_slot(inv, "skill.core.harvest")
	var harvest_count: int = inv.count_item("skill.core.harvest")
	_check("skill cannot be consumed", harvest_slot >= 0 and not player.consume_item("skill.core.harvest", 1)
		and inv.count_item("skill.core.harvest") == harvest_count, "count=%d" % inv.count_item("skill.core.harvest"))

	# 不可存入储物箱
	var inv_ui: InventoryUI3D = _main.inventory_ui
	inv_ui._storage_items = [null, null]
	var hold_copy: Dictionary = harvest_v.duplicate(true)
	var returned: Dictionary = inv_ui._storage_place(0, hold_copy)
	_check("storage rejects skill item", not returned.is_empty()
		and str(returned.get("id", "")) == "skill.core.harvest" and inv_ui._storage_items[0] == null,
		str(returned.get("id", "")))
	inv_ui._storage_items = []

	# drop_inventory_only（保留快捷栏死亡规则）不丢背包技能
	inv.store_item({"id": "test.phase_drop", "name": "Test", "category": "misc", "max_stack": 99}, 1)
	var dropped_inv: Array = inv.drop_inventory_only()
	var protected_in_inv_drop: bool = false
	for it in dropped_inv:
		if it is Dictionary and InventoryData.is_protected_item(it):
			protected_in_inv_drop = true
	_check("drop_inventory_only keeps skills", not protected_in_inv_drop
		and inv.count_item("skill.core.harvest") == harvest_count and inv.count_item("test.phase_drop") == 0
		and inv.inventory[harvest_slot] is Dictionary,
		"dropped=%d" % dropped_inv.size())

	# drop_all（全部掉落死亡规则）只掉非技能
	inv.store_item({"id": "test.phase_drop2", "name": "Test", "category": "misc", "max_stack": 99}, 1)
	var skill_sum_before: int = inv.count_item("skill.core.harvest") + inv.count_item("ability.fire.fireball") \
		+ inv.count_item("ability.healing.healing_light") + inv.count_item("skill.core.sprint")
	var dropped_all: Array = inv.drop_all()
	var protected_in_all_drop: bool = false
	for it in dropped_all:
		if it is Dictionary and InventoryData.is_protected_item(it):
			protected_in_all_drop = true
	var skill_sum_after: int = inv.count_item("skill.core.harvest") + inv.count_item("ability.fire.fireball") \
		+ inv.count_item("ability.healing.healing_light") + inv.count_item("skill.core.sprint")
	_check("drop_all keeps skills and drops others", not protected_in_all_drop
		and skill_sum_after == skill_sum_before and inv.count_item("test.phase_drop2") == 0,
		"%d→%d" % [skill_sum_before, skill_sum_after])

	# 死亡结算：普通物品掉落，技能保留
	player.add_item("item.wood", 2)
	var death_skill_before: int = inv.count_item("skill.core.harvest") + inv.count_item("ability.fire.fireball") \
		+ inv.count_item("ability.healing.healing_light") + inv.count_item("skill.core.sprint")
	_main._on_player_died()
	await get_tree().process_frame
	var death_skill_after: int = inv.count_item("skill.core.harvest") + inv.count_item("ability.fire.fireball") \
		+ inv.count_item("ability.healing.healing_light") + inv.count_item("skill.core.sprint")
	_check("death drop preserves skills, removes non-skills", death_skill_after == death_skill_before
		and inv.count_item("item.wood") == 0, "%d→%d" % [death_skill_before, death_skill_after])

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

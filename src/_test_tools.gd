extends Node
## 临时校验脚本（用后删除）：工具/攻击类型系统——斧砍树/镐挖石/剑对甲/弓远程/耐久/工具门控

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


func _select_slot(slot: int) -> void:
	_main.player.inv.hotbar_index = slot
	_main.player.hotbar_changed.emit(slot)


func _spawn_tree(offset: float) -> WorldProp:
	var world: TerrainWorld = _main.terrain_world
	var tree: WorldProp = WorldProp.new()
	tree.setup_object(DataRegistry.get_data("objects", "object.tree.oak"), WorldProp.Kind.TREE)
	tree.prop_destroyed.connect(_main._on_prop_destroyed)
	_main.add_child(tree)
	var pos: Vector3 = _main.player.global_position + Vector3(offset, 0, 0)
	tree.global_position = Vector3(pos.x, world.get_height(pos.x, pos.z), pos.z)
	return tree


func _spawn_rock(offset: float) -> WorldProp:
	var world: TerrainWorld = _main.terrain_world
	var rock: WorldProp = WorldProp.new()
	rock.setup_object(DataRegistry.get_data("objects", "object.rock"), WorldProp.Kind.ROCK)
	rock.prop_destroyed.connect(_main._on_prop_destroyed)
	_main.add_child(rock)
	var pos: Vector3 = _main.player.global_position + Vector3(offset, 0, 0)
	rock.global_position = Vector3(pos.x, world.get_height(pos.x, pos.z), pos.z)
	return rock


func _run_checks() -> void:
	var player: Player3D = _main.player
	var world: TerrainWorld = _main.terrain_world

	# ① 起始工具组入包
	_check("tools in inventory", player.get_item_count("tool.axe.stone") == 1 and player.get_item_count("tool.bow.wood") == 1 and player.get_item_count("item.arrow") == 20, "arrow=%d" % player.get_item_count("item.arrow"))

	# ② 石斧砍树：attack_types 含 chop → 掉落木头 + 耐久扣减
	_select_slot(4)		# 石斧（起始 kit：0-1 技能 2-5 工具，具体槽位按 store 顺序）
	var axe_slot: int = -1
	for i in player.inv.hotbar.size():
		if player.inv.hotbar[i] is Dictionary and str(player.inv.hotbar[i].get("id", "")) == "tool.axe.stone":
			axe_slot = i
			break
	# 斧可能在背包格（前 4 被技能占用）→ 从背包放到快捷栏
	if axe_slot == -1:
		for i in player.inv.inventory.size():
			if player.inv.inventory[i] is Dictionary and str(player.inv.inventory[i].get("id", "")) == "tool.axe.stone":
				var item: Dictionary = player.inv.pickup_slot(i, false)
				var back: Dictionary = player.inv.place_slot(item, 5, true)
				axe_slot = 5
				break
	_select_slot(axe_slot)
	var tree: WorldProp = _spawn_tree(1.5)
	var wood_before: int = player.get_item_count("item.wood")
	var hp_before: float = tree.hp
	var err: String = tree.hit_by_tool(_attack_types_of("tool.axe.stone"), 5.0, player)
	_check("axe chops tree (no gate error)", err == "", err)
	_check("axe damage applied", tree.hp == hp_before - 5.0, "%.0f→%.0f" % [hp_before, tree.hp])
	# 模拟砍完
	for i in 5:
		tree.hit_by_tool(_attack_types_of("tool.axe.stone"), 5.0, player)
	await get_tree().process_frame
	_check("tree destroyed and drops wood", (not is_instance_valid(tree) or tree.destroyed) and player.get_item_count("item.wood") > wood_before, "wood %d→%d" % [wood_before, player.get_item_count("item.wood")])

	# ③ 门控：空手/剑砍树被拒
	var sword_err: String = _spawn_rock(2.0).hit_by_tool(_attack_types_of("tool.sword.stone"), 18.0, player)
	_check("sword cannot mine rock", sword_err != "", sword_err)
	var fist_err: String = _spawn_tree(2.5).hit_by_tool([{"attack_type": "attack"}], 5.0, player)
	_check("fists cannot chop tree", fist_err != "", fist_err)

	# ④ 镐挖石：mine 门控通过 + 石头掉落
	var rock: WorldProp = _spawn_rock(3.0)
	var stone_before: int = player.get_item_count("item.stone")
	var pick_err: String = rock.hit_by_tool(_attack_types_of("tool.pickaxe.iron"), 12.0, player)
	_check("pickaxe mines rock", pick_err == "", pick_err)
	for i in 2:
		if is_instance_valid(rock) and not rock.destroyed:
			rock.hit_by_tool(_attack_types_of("tool.pickaxe.iron"), 12.0, player)
	await get_tree().process_frame
	_check("rock drops stone", (not is_instance_valid(rock) or rock.destroyed) and player.get_item_count("item.stone") > stone_before, "stone %d→%d" % [stone_before, player.get_item_count("item.stone")])

	# ⑤ 护甲减伤：armored 丧尸（armor 5）被铁剑（18）命中 → 13 伤害
	var armored_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.armored")
	var npc: NPC3D = NPC3D.new()
	add_child(npc)
	npc.setup(armored_data if armored_data is Dictionary else {"hp": 60, "armor": 5, "speed": 1.0, "damage": 5, "aggro_range": 0.1}, world, player)
	var pos: Vector3 = player.global_position + Vector3(4, 0, 4)
	pos.y = world.get_height(pos.x, pos.z)
	npc.global_position = pos
	npc.aggro_range = 0.1
	var hp0: float = npc.hp
	npc.take_damage(18.0)
	var expected: float = maxf(1.0, 18.0 - npc.armor)
	_check("armor reduces damage", absf((hp0 - npc.hp) - expected) < 0.5, "lost=%.0f expected=%.0f armor=%.0f" % [hp0 - npc.hp, expected, npc.armor])

	# ⑥ 弓远程：箭筒里的箭矢被消耗 + 弹道命中
	_select_slot(_find_bow_slot())
	player.add_item("item.arrow", 5)
	var quiver_arrows: Dictionary = (DataRegistry.get_item("item.arrow") as Dictionary).duplicate(true)
	quiver_arrows["quantity"] = 5
	player.equip_item_direct(quiver_arrows)
	var arrows: int = int(player.equipment.get("quiver", {}).get("quantity", 0))
	var target_npc: NPC3D = NPC3D.new()
	add_child(target_npc)
	target_npc.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal"), world, player)
	target_npc.combat_system = _main.combat_system
	var tpos: Vector3 = player.global_position + Vector3(8, 0, 0)
	# 沿 +X（箭矢弹道方向）找平缓落点（悬崖地形下箭矢可能被崖壁阻挡）
	var found_flat := false
	for dist_i in range(2, 12):
		var cp: Vector3 = player.global_position + Vector3(float(dist_i), 0, 0)
		var mid: Vector3 = player.global_position + Vector3(float(dist_i) * 0.5, 0, 0)
		var h0: float = world.get_height(player.global_position.x, player.global_position.z)
		if absf(world.get_height(cp.x, cp.z) - h0) < 0.8 \
				and absf(world.get_height(mid.x, mid.z) - h0) < 1.5:
			tpos = cp
			found_flat = true
			break
	if not found_flat:
		tpos = player.global_position + Vector3(6, 0, 0)
	tpos.y = world.get_height(tpos.x, tpos.z)
	target_npc.global_position = tpos
	target_npc.aggro_range = 0.1
	# 等物理把 NPC 落到真实碰撞面上（get_height 双线性与三角网格面存在差异），再瞄准
	await get_tree().physics_frame
	await get_tree().physics_frame
	target_npc.set_physics_process(false)		# 固定目标避免箭矢飞行期间游走导致随机脱靶
	# 投射物现在会被墙壁/树木/矿石/物品阻挡：清空射线走廊上的随机世界物件，避免测试路径被随机内容挡住
	var seg_a: Vector2 = Vector2(player.global_position.x, player.global_position.z)
	var seg_b: Vector2 = Vector2(target_npc.global_position.x, target_npc.global_position.z)
	var seg_v: Vector2 = seg_b - seg_a
	var seg_len2: float = maxf(seg_v.length_squared(), 0.0001)
	for group in ["world_props", "buildings3d", "placed_items3d", "item_pickups"]:
		for node in get_tree().get_nodes_in_group(group):
			if not (node is Node3D):
				continue
			var n3: Node3D = node as Node3D
			var p2: Vector2 = Vector2(n3.global_position.x, n3.global_position.z)
			var t: float = clampf((p2 - seg_a).dot(seg_v) / seg_len2, 0.0, 1.0)
			var closest: Vector2 = seg_a + seg_v * t
			if p2.distance_to(closest) < 1.4:
				n3.queue_free()
	await get_tree().process_frame
	var ctx: Dictionary = player._attack_context(target_npc)
	_check("bow consumes quiver arrow", bool(ctx.get("ranged", false))
		and int(player.equipment.get("quiver", {}).get("quantity", 0)) == arrows - 1,
		"quiver=%d" % int(player.equipment.get("quiver", {}).get("quantity", 0)))
	player._fire_player_arrow(target_npc, ctx)
	var arrow_trace: Array = []
	var arrow_hit: bool = false
	for i in 240:
		await get_tree().physics_frame
		for node in get_tree().get_nodes_in_group("projectiles3d"):
			if node is Projectile3D:
				arrow_trace.append(node.global_position)
		if target_npc.hp < float((DataRegistry.get_data("enemies", "enemy.zombie.normal") as Dictionary).get("hp", 50)):
			arrow_hit = true
			break
	_check("arrow projectile hits", arrow_hit, "")

	# ⑦ 耐久：1 耐久石斧挥击后损坏
	var dur_slot: int = -1
	for i in player.inv.hotbar.size():
		if player.inv.hotbar[i] is Dictionary and str(player.inv.hotbar[i].get("id", "")) == "tool.axe.stone":
			dur_slot = i
	if dur_slot == -1:
		player.inv.store_item(DataRegistry.get_data("tools", "tool.axe.stone").duplicate(true), 1)
		for i in player.inv.inventory.size():
			if player.inv.inventory[i] is Dictionary and str(player.inv.inventory[i].get("id", "")) == "tool.axe.stone":
				var item: Dictionary = player.inv.pickup_slot(i, false)
				player.inv.place_slot(item, 7, true)
				dur_slot = 7
	_select_slot(dur_slot)
	player.inv.hotbar[dur_slot]["durability"] = 1
	var tree2: WorldProp = _spawn_tree(1.2)
	tree2.hit_by_tool(_attack_types_of("tool.axe.stone"), 5.0, player)
	player._consume_durability()
	_check("durability breaks tool", player.inv.hotbar[dur_slot] == null or (player.inv.hotbar[dur_slot] is Dictionary and int(player.inv.hotbar[dur_slot].get("durability", 99)) <= 0), "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _attack_types_of(tool_id: String) -> Array:
	var data: Dictionary = DataRegistry.get_data("tools", tool_id)
	if data is Dictionary:
		return data.get("attack_types", [])
	return []


func _find_bow_slot() -> int:
	for i in _main.player.inv.hotbar.size():
		if _main.player.inv.hotbar[i] is Dictionary and str(_main.player.inv.hotbar[i].get("id", "")) == "tool.bow.wood":
			return i
	# 从背包拿弓放快捷栏 6
	for i in _main.player.inv.inventory.size():
		if _main.player.inv.inventory[i] is Dictionary and str(_main.player.inv.inventory[i].get("id", "")) == "tool.bow.wood":
			var item: Dictionary = _main.player.inv.pickup_slot(i, false)
			_main.player.inv.place_slot(item, 6, true)
			return 6
	return 6

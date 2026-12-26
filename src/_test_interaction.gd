extends Node
## 互动（F）+ 行动方式回归：
## ① movement 字段与 worldgen.locomotion 配置 ② 路行禁入水/水生需水/飞行悬浮水面/两栖水陆皆可
## ③ 可互动对象靠近显示黄色光边 + F 提示（宝箱/储物箱/门文案不同）
## ④ 宝箱不可被攻击、F 打开获得掉落 ⑤ 门 F 开关（碰撞禁用/恢复） ⑥ 储物箱 F 打开/存入/取出/快照字段

var _main: Main3D = null
var _player: Player3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("interaction")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	SaveSystem.save_character({
		"char_id": "char_int_test", "name": "互动测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_int_test", {
		"world_name": "互动测试世界", "seed": 37, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [256, 256],
	})
	GameManager.current_character = SaveSystem.load_character("char_int_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_int_test")
	GameManager.current_world_meta["world_id"] = "world_int_test"
	_main = Main3D.new()
	add_child(_main)
	for i in 15:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT interaction fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_points() -> Dictionary:
	var tw: TerrainWorld = _main.terrain_world
	var out: Dictionary = {"water": Vector3(999, 0, 999), "land": Vector3(999, 0, 999)}
	for wz in range(4, 252, 4):
		for wx in range(4, 252, 4):
			var h: float = tw.get_base_height(wx, wz)
			if h < TerrainWorld.SEA_LEVEL - 1.6 and out["water"].x > 500:
				out["water"] = Vector3(float(wx) + 0.5, 0.0, float(wz) + 0.5)
			elif h > TerrainWorld.SEA_LEVEL + 1.2 and h < TerrainWorld.SEA_LEVEL + 4.0 and out["land"].x > 500:
				# 平坦陆地
				var flat: bool = true
				for off in [Vector2(2, 0), Vector2(-2, 0), Vector2(0, 2), Vector2(0, -2)]:
					if absf(tw.get_base_height(int(wx + off.x), int(wz + off.y)) - h) > 0.6:
						flat = false
						break
				if flat:
					out["land"] = Vector3(float(wx) + 0.5, tw.get_height(float(wx) + 0.5, float(wz) + 0.5), float(wz) + 0.5)
			if out["water"].x < 500 and out["land"].x < 500:
				return out
	return out


func _run_checks() -> void:
	_player = _main.player
	var tw: TerrainWorld = _main.terrain_world
	if _player == null or tw == null:
		_check("main ready", false)
		return

	# ① 行动方式数据
	var bird: Dictionary = DataRegistry.get_data("creatures", "creature.bird")
	var bat: Dictionary = DataRegistry.get_data("creatures", "creature.bat")
	var gull: Dictionary = DataRegistry.get_data("creatures", "creature.seagull")
	var worm: Dictionary = DataRegistry.get_data("creatures", "creature.abyss_worm")
	var crab: Dictionary = DataRegistry.get_data("creatures", "creature.rock_crab")
	var lizard: Dictionary = DataRegistry.get_data("creatures", "creature.mutant_lizard")
	var zombie: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	_check("movement modes data-driven", Locomotion.mode_of(bird) == "flying" and Locomotion.mode_of(bat) == "flying"
		and Locomotion.mode_of(gull) == "flying" and Locomotion.mode_of(worm) == "aquatic"
		and Locomotion.mode_of(crab) == "amphibious" and Locomotion.mode_of(lizard) == "amphibious"
		and Locomotion.mode_of(zombie) == "walking",
		"%s/%s/%s/%s/%s/%s/%s" % [Locomotion.mode_of(bird), Locomotion.mode_of(bat), Locomotion.mode_of(gull),
			Locomotion.mode_of(worm), Locomotion.mode_of(crab), Locomotion.mode_of(lizard), Locomotion.mode_of(zombie)])
	_check("locomotion config loaded", not Locomotion.mode_cfg("flying").is_empty()
		and Locomotion.param("flying", "hover_height", 0.0) > 0.5, "")

	# ② 可达性判定
	var pts: Dictionary = _find_points()
	var water: Vector3 = pts["water"]
	var land: Vector3 = pts["land"]
	_check("test water/land points found", water.x < 500 and land.x < 500, "%s %s" % [str(water), str(land)])
	var water_depth: float = Locomotion.water_depth_at(tw, water.x, water.z)
	_check("walking restricted from deep water", not Locomotion.can_occupy(tw, "walking", water.x, water.z)
		and Locomotion.can_occupy(tw, "walking", land.x, land.z), "depth=%.1f" % water_depth)
	_check("aquatic restricted to water", Locomotion.can_occupy(tw, "aquatic", water.x, water.z)
		and not Locomotion.can_occupy(tw, "aquatic", land.x, land.z), "depth=%.1f" % water_depth)
	_check("flying crosses water and land", Locomotion.can_occupy(tw, "flying", water.x, water.z)
		and Locomotion.can_occupy(tw, "flying", land.x, land.z), "")
	_check("amphibious uses water and land", Locomotion.can_occupy(tw, "amphibious", water.x, water.z)
		and Locomotion.can_occupy(tw, "amphibious", land.x, land.z), "")
	# 出生高度：飞行悬浮在水面上方；水生贴近水面
	var fly_spawn: Vector3 = Locomotion.spawn_position(tw, bird, water)
	var swim_spawn: Vector3 = Locomotion.spawn_position(tw, worm, water)
	_check("spawn heights follow movement mode", fly_spawn.y >= TerrainWorld.SEA_LEVEL + 2.0
		and swim_spawn.y <= TerrainWorld.SEA_LEVEL and swim_spawn.y > TerrainWorld.SEA_LEVEL - 1.5,
		"fly_y=%.2f swim_y=%.2f sea=%.1f" % [fly_spawn.y, swim_spawn.y, TerrainWorld.SEA_LEVEL])

	# ③ 单位实际移动：飞行在水面上空保持悬浮；水生留在水里不爬岸；路行被水岸阻挡
	var bird_npc: NPC3D = NPC3D.new()
	bird_npc.setup(bird, tw, null)
	bird_npc.player_ref = null
	_main.add_child(bird_npc)
	bird_npc.global_position = fly_spawn
	bird_npc.velocity = Vector3.ZERO
	for i in 6:
		await get_tree().physics_frame
	_check("flying unit hovers above water", is_instance_valid(bird_npc) and bird_npc.global_position.y >= TerrainWorld.SEA_LEVEL + 1.5,
		"y=%.2f" % (bird_npc.global_position.y if is_instance_valid(bird_npc) else -99.0))
	var worm_npc: NPC3D = NPC3D.new()
	worm_npc.setup(worm, tw, null)
	worm_npc.player_ref = null
	_main.add_child(worm_npc)
	worm_npc.global_position = swim_spawn
	worm_npc.velocity = Vector3.ZERO
	for i in 8:
		await get_tree().physics_frame
	_check("aquatic unit stays in water near surface", is_instance_valid(worm_npc)
		and worm_npc.global_position.y > TerrainWorld.SEA_LEVEL - 1.6
		and worm_npc.global_position.y < TerrainWorld.SEA_LEVEL + 0.6,
		"y=%.2f" % (worm_npc.global_position.y if is_instance_valid(worm_npc) else -99.0))
	# 路行单位：站在岸边向深水方向移动，不应进入深水
	var walk_npc: NPC3D = NPC3D.new()
	walk_npc.setup(zombie, tw, null)
	walk_npc.player_ref = null
	_main.add_child(walk_npc)
	var shore_land: Vector3 = land
	walk_npc.global_position = Vector3(shore_land.x, tw.get_height(shore_land.x, shore_land.z) + 0.3, shore_land.z)
	walk_npc.velocity = Vector3.ZERO
	# 直接验证可达性 + 阻挡：向深水点方向设置速度，_restrict_horizontal 必须清零或仅沿岸滑动
	var dir_to_water: Vector3 = Vector3(water.x - shore_land.x, 0.0, water.z - shore_land.z).normalized()
	walk_npc.velocity = dir_to_water * 4.0
	walk_npc._restrict_horizontal(0.1)
	var next_xz: Vector2 = Vector2(walk_npc.global_position.x, walk_npc.global_position.z) \
		+ Vector2(walk_npc.velocity.x, walk_npc.velocity.z) * 0.1
	_check("walking blocked from stepping into deep water", walk_npc.can_occupy_position(next_xz.x, next_xz.y),
		"vel=(%.2f,%.2f)" % [walk_npc.velocity.x, walk_npc.velocity.z])
	walk_npc.queue_free()
	bird_npc.queue_free()
	worm_npc.queue_free()
	await get_tree().process_frame

	# ④ 互动提示/黄色光边/F 打开宝箱（不可攻击）
	var chest_data: Dictionary = DataRegistry.get_data("objects", "object.chest_wood")
	chest_data = chest_data.duplicate(true)
	chest_data["fixed_loot"] = [{"id": "item.wood", "count": 2, "chance": 1.0}]
	var chest: WorldProp = WorldProp.new()
	chest.setup_object(chest_data, WorldProp.Kind.CHEST)
	chest.prop_destroyed.connect(_main._on_prop_destroyed)
	_main.add_child(chest)
	var base_pos: Vector3 = land
	chest.global_position = Vector3(base_pos.x, tw.get_height(base_pos.x, base_pos.z), base_pos.z)
	_player.global_position = Vector3(base_pos.x + 1.2, tw.get_height(base_pos.x + 1.2, base_pos.z) + 0.8, base_pos.z)
	_player.velocity = Vector3.ZERO
	for i in 4:
		await get_tree().physics_frame
	_face_interact(chest)
	_main._update_interaction(0.2)
	_check("near chest becomes interaction target", _main._interaction_target == chest and _main._interact_prompt != null
		and _main._interact_prompt.visible and _main._interact_prompt.text.contains("F")
		and _main._interact_prompt.text.contains(I18nManager.t("game.interact.open")),
		_main._interact_prompt.text if _main._interact_prompt != null else "no prompt")
	_check("interaction target uses yellow outline", _main._outline_color_kind == "interact" and _main._outline_yellow != null
		and _main._outline_meshes.size() > 0 and _main._outline_target == chest,
		"kind=%s meshes=%d" % [_main._outline_color_kind, _main._outline_meshes.size()])
	var hp_before: float = chest.hp
	var block_msg: String = chest.hit_by_tool([{"attack_type": "harvest"}], 5.0, _player)
	chest.take_damage(20.0, _player)
	_check("chest cannot be attacked", is_instance_valid(chest) and not chest.destroyed
		and is_equal_approx(chest.hp, hp_before) and block_msg == I18nManager.t("game.interact.chest_cannot_attack"), block_msg)
	var wood_before: int = _player.get_item_count("item.wood")
	var f_event: InputEventAction = InputEventAction.new()
	f_event.action = "interact_key"
	f_event.pressed = true
	_main._input(f_event)
	await get_tree().process_frame
	_check("F opens chest and grants loot", _player.get_item_count("item.wood") == wood_before + 2
		and (not is_instance_valid(chest) or chest.is_queued_for_deletion()),
		"wood %d→%d" % [wood_before, _player.get_item_count("item.wood")])

	# ⑤ 门：提示 开门/关门，F 切换碰撞与模型旋转
	var door_data: Dictionary = DataRegistry.get_data("buildings", "building.door")
	var door: BuildingProp = BuildingProp.new()
	door.setup(door_data.duplicate(true))
	door.destroyed.connect(_main._on_building_destroyed)
	_main.add_child(door)
	door.global_position = Vector3(base_pos.x + 1.5, tw.get_height(base_pos.x + 1.5, base_pos.z), base_pos.z)
	_player.global_position = Vector3(base_pos.x + 1.5, tw.get_height(base_pos.x + 1.5, base_pos.z) + 0.8, base_pos.z + 1.0)
	_player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	_face_interact(door)
	_main._update_interaction(0.2)
	_check("door prompt says open", _main._interaction_target == door and _main._interact_prompt.visible
		and _main._interact_prompt.text.contains(I18nManager.t("game.interact.door_open")),
		_main._interact_prompt.text)
	var door_interact: bool = _main._perform_interaction()
	_check("F opens door (collision off, model turned)", door_interact and door.is_open
		and door._col != null and door._col.disabled and not is_zero_approx(door._model.rotation.y),
		"open=%s disabled=%s rot=%.2f" % [door.is_open, door._col.disabled if door._col != null else true,
			door._model.rotation.y if door._model != null else 0.0])
	_main._update_interaction(0.2)
	_check("open door prompt says close", _main._interact_prompt.text.contains(I18nManager.t("game.interact.door_close")),
		_main._interact_prompt.text)
	_main._perform_interaction()
	_check("F closes door again", not door.is_open and door._col != null and not door._col.disabled
		and is_zero_approx(door._model.rotation.y), "open=%s" % door.is_open)

	# ⑥ 储物箱：F 同时打开背包 + 储物面板（存储面板在背包上方），统一拖拽到背包/快捷栏/装备
	var storage_data: Dictionary = DataRegistry.get_data("buildings", "building.chest")
	var storage: BuildingProp = BuildingProp.new()
	storage.setup(storage_data.duplicate(true))
	storage.destroyed.connect(_main._on_building_destroyed)
	_main.add_child(storage)
	storage.global_position = Vector3(base_pos.x - 1.5, tw.get_height(base_pos.x - 1.5, base_pos.z), base_pos.z)
	_player.global_position = Vector3(base_pos.x - 1.5, tw.get_height(base_pos.x - 1.5, base_pos.z) + 0.8, base_pos.z + 1.0)
	_player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	_face_interact(storage)
	_main._update_interaction(0.2)
	_check("storage prompt says open", _main._interaction_target == storage and _main._interact_prompt.visible
		and _main._interact_prompt.text.contains(I18nManager.t("game.interact.open")),
		_main._interact_prompt.text)
	_main._perform_interaction()
	await get_tree().process_frame
	await get_tree().process_frame
	var inv_ui: InventoryUI3D = _main.inventory_ui
	_check("F opens storage and inventory together", _main._is_storage_open() and _main._storage_open_prop == storage
		and inv_ui != null and inv_ui.is_open() and inv_ui.has_storage_open()
		and storage.storage_items.size() == int(storage_data.get("storage_slots", 0)),
		"slots=%d" % storage.storage_items.size())
	_check("storage panel sits above inventory panel", inv_ui._storage_panel != null and inv_ui._panel != null
		and inv_ui._storage_panel.visible
		and inv_ui._storage_panel.get_global_rect().end.y <= inv_ui._panel.get_global_rect().position.y,
		"storage_bottom=%.0f inv_top=%.0f" % [inv_ui._storage_panel.get_global_rect().end.y,
			inv_ui._panel.get_global_rect().position.y])
	# 拖拽幽灵层级：装备面板之上
	var ghost_layer: CanvasLayer = inv_ui._ghost_layer
	_check("drag ghost layer above equipment panel", ghost_layer != null and inv_ui._ghost.get_parent() == ghost_layer
		and ghost_layer.layer > (_main.equipment_ui.layer if _main.equipment_ui != null else 0),
		"ghost_layer=%d eq_layer=%d" % [ghost_layer.layer if ghost_layer != null else -1,
			_main.equipment_ui.layer if _main.equipment_ui != null else -1])
	# 背包 → 储物箱（拖拽）；先清空默认开局物品避免目标格被占触发交换
	for si in _player.inv.inventory.size():
		_player.inv.inventory[si] = null
	for si in _player.inv.hotbar.size():
		_player.inv.hotbar[si] = null
	inv_ui._held_item = {}
	inv_ui._drag_key = ""
	_player.inv.inventory[0] = {"id": "item.wood", "name": "木材", "quantity": 5, "max_stack": 99}
	inv_ui.refresh()
	await get_tree().process_frame
	var inv_cell0: Control = inv_ui._cells[0] as Control
	var stor_cell0: Control = inv_ui._storage_cells[0] as Control
	inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, true, inv_cell0.get_global_rect().get_center()))
	inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, false, stor_cell0.get_global_rect().get_center()))
	_check("drag inventory item into storage", _player.inv.inventory[0] == null
		and storage.storage_items[0] is Dictionary
		and str((storage.storage_items[0] as Dictionary).get("id", "")) == "item.wood"
		and int((storage.storage_items[0] as Dictionary).get("quantity", 0)) == 5,
		str(storage.storage_items[0]))
	# 储物箱 → 背包格（拖拽）
	var inv_cell2: Control = inv_ui._cells[2] as Control
	inv_ui.refresh()
	await get_tree().process_frame
	stor_cell0 = inv_ui._storage_cells[0] as Control
	inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, true, stor_cell0.get_global_rect().get_center()))
	inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, false, inv_cell2.get_global_rect().get_center()))
	_check("drag storage item into inventory", storage.storage_items[0] == null
		and _player.inv.inventory[2] is Dictionary
		and str((_player.inv.inventory[2] as Dictionary).get("id", "")) == "item.wood"
		and int((_player.inv.inventory[2] as Dictionary).get("quantity", 0)) == 5,
		str(_player.inv.inventory[2]))
	# 背包 → 快捷栏（拖拽）
	var hotbar_cell0: Control = inv_ui._hotbar_cells[0] as Control
	inv_ui.refresh()
	await get_tree().process_frame
	inv_cell2 = inv_ui._cells[2] as Control
	hotbar_cell0 = inv_ui._hotbar_cells[0] as Control
	inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, true, inv_cell2.get_global_rect().get_center()))
	inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, false, hotbar_cell0.get_global_rect().get_center()))
	_check("drag inventory item into hotbar", _player.inv.inventory[2] == null
		and _player.inv.hotbar[0] is Dictionary
		and str((_player.inv.hotbar[0] as Dictionary).get("id", "")) == "item.wood",
		str(_player.inv.hotbar[0]))
	# 储物箱 -> 装备面板（储物箱打开时打开装备面板，不收起储物箱）
	_main._toggle_equipment_pair()
	await get_tree().process_frame
	_check("equipment panel opens alongside storage", _main.equipment_ui != null and _main.equipment_ui.is_open()
		and _main._is_storage_open() and inv_ui.is_open(), "")
	var helm: Dictionary = DataRegistry.get_item("item.helmet_leather").duplicate(true)
	storage.storage_items[0] = helm
	inv_ui.refresh()
	await get_tree().process_frame
	stor_cell0 = inv_ui._storage_cells[0] as Control
	var eq_slot: Control = inv_ui._equipment_slots.get("head", null) as Control
	_check("equipment slot registered for unified drag", eq_slot != null and eq_slot.is_visible_in_tree(), "")
	if eq_slot != null:
		inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, true, stor_cell0.get_global_rect().get_center()))
		inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, false, eq_slot.get_global_rect().get_center()))
	var head_equipped = _player.equipment.get("head", {})
	_check("drag storage item into equipment slot", storage.storage_items[0] == null
		and head_equipped is Dictionary and not (head_equipped as Dictionary).is_empty()
		and str((head_equipped as Dictionary).get("id", "")) == "item.helmet_leather", str(head_equipped))
	# 装备槽 → 储物箱（拖拽：按下装备槽 → 移动触发拖起 → 在储物格松开）
	if eq_slot != null and head_equipped is Dictionary and not (head_equipped as Dictionary).is_empty():
		inv_ui.refresh()
		await get_tree().process_frame
		stor_cell0 = inv_ui._storage_cells[0] as Control
		var eq_center: Vector2 = eq_slot.get_global_rect().get_center()
		inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, true, eq_center))
		inv_ui._input(_mouse_motion(eq_center + Vector2(12, 0)))
		inv_ui._input(_mouse_button(MOUSE_BUTTON_LEFT, false, stor_cell0.get_global_rect().get_center()))
	var head_after = _player.equipment.get("head", {})
	_check("drag equipped item back into storage", (head_after is Dictionary and (head_after as Dictionary).is_empty())
		and storage.storage_items[0] is Dictionary
		and str((storage.storage_items[0] as Dictionary).get("id", "")) == "item.helmet_leather",
		"slot=%s head=%s" % [str(storage.storage_items[0]), str(head_after)])
	# 快照记录储物内容与门状态
	storage.storage_items[0] = {"id": "item.stone", "name": "石块", "quantity": 3, "max_stack": 99}
	var snap: Dictionary = _main._collect_entities_snapshot()
	var saved_storage: bool = false
	var saved_door_open: bool = false
	for ent in snap.get("buildings", []):
		if not (ent is Dictionary):
			continue
		if str((ent as Dictionary).get("id", "")) == "building.chest":
			var st = (ent as Dictionary).get("storage", null)
			if st is Array and (st as Array).size() > 0 and (st as Array)[0] is Dictionary \
					and str(((st as Array)[0] as Dictionary).get("id", "")) == "item.stone":
				saved_storage = true
		if str((ent as Dictionary).get("id", "")) == "building.door":
			saved_door_open = (ent as Dictionary).has("open")
	_check("storage contents and door state snapshotted", saved_storage and saved_door_open, "")
	# 关闭装备面板后关闭储物箱（连带背包）并恢复操作
	_main._toggle_equipment_pair()
	await get_tree().process_frame
	_main._close_storage()
	_check("storage closes inventory and restores input", not _main._is_storage_open()
		and not inv_ui.is_open() and inv_ui._storage_panel != null and not inv_ui._storage_panel.visible
		and _player.input_enabled, "")
	# ⑦ 可放置物回收：空储物箱才能被采集 → 拆成可拾取物品小块 → 拾取入包 → 从背包重新放置
	storage.storage_items[0] = {"id": "item.stone", "name": "石块", "quantity": 3, "max_stack": 99}
	storage.storage_items[1] = {"id": "item.wood", "name": "木材", "quantity": 2, "max_stack": 99}
	var stone_before: int = _player.get_item_count("item.stone")
	var wood_before_reclaim: int = _player.get_item_count("item.wood")
	var full_err: String = storage.hit_by_tool([{"attack_type": "harvest"}], 5.0, _player)
	_check("non-empty storage chest cannot be reclaimed", full_err == I18nManager.t("game.interact.storage_not_empty")
		and is_instance_valid(storage) and not storage.is_queued_for_deletion() and not storage._reclaimed,
		full_err)
	# 清空储物箱后才允许采集回收
	for i in storage.storage_items.size():
		storage.storage_items[i] = null
	var reclaim_err: String = storage.hit_by_tool([{"attack_type": "harvest"}], 5.0, _player)
	var chest_pickup: ItemPickup = null
	for node in get_tree().get_nodes_in_group("item_pickups"):
		if not (node is ItemPickup):
			continue
		if str((node as ItemPickup).item_data.get("id", "")) == "building.chest":
			chest_pickup = node as ItemPickup
	_check("harvest reclaims empty storage chest into pickup block", reclaim_err == ""
		and storage.is_queued_for_deletion() and chest_pickup != null
		and int(chest_pickup.item_data.get("quantity", 0)) == 1,
		"err=%s chest=%s" % [reclaim_err, str(chest_pickup.item_data) if chest_pickup != null else "none"])
	await get_tree().process_frame
	if chest_pickup != null:
		_main._pickup_item(chest_pickup)
	_check("pickup block enters backpack", _player.get_item_count("building.chest") == 1
		and _player.get_item_count("item.stone") == stone_before
		and _player.get_item_count("item.wood") == wood_before_reclaim,
		"chest=%d stone=%d wood=%d" % [_player.get_item_count("building.chest"),
			_player.get_item_count("item.stone"), _player.get_item_count("item.wood")])
	# 放回背包的储物箱可重新放置为储物建筑
	var chest_item_slot: int = -1
	for i in _player.inv.inventory.size():
		var slot = _player.inv.inventory[i]
		if slot is Dictionary and str((slot as Dictionary).get("id", "")) == "building.chest":
			chest_item_slot = i
			break
	if chest_item_slot >= 0:
		var chest_item: Dictionary = _player.inv.inventory[chest_item_slot]
		_player.inv.inventory[chest_item_slot] = null
		for i in _player.inv.hotbar.size():
			if _player.inv.hotbar[i] == null:
				_player.inv.hotbar[i] = chest_item
				_player.inv.hotbar_index = i
				break
		_player.inv.changed()
		_player.hotbar_changed.emit(_player.inv.hotbar_index)
	await get_tree().process_frame
	_check("reclaimed chest becomes placeable hotbar item", _main._held_place_active
		and _main._held_place_kind == "item" and str(_main._held_place_item.get("id", "")) == "building.chest",
		"active=%s id=%s" % [_main._held_place_active, str(_main._held_place_item.get("id", ""))])
	var re_pos: Vector3 = _find_free_ground()
	if re_pos != Vector3.ZERO:
		_main._held_place_pos = re_pos
		_main._held_place_valid = true
		_main._place_held_placeable()
		await get_tree().process_frame
	var replaced: BuildingProp = null
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if node is BuildingProp and not node.is_queued_for_deletion() \
				and str((node as BuildingProp).building_data.get("id", "")) == "building.chest":
			replaced = node as BuildingProp
			break
	_check("reclaimed chest places back into world", replaced != null
		and _player.get_item_count("building.chest") == 0
		and replaced.is_storage() and replaced.storage_items.size() == int(storage_data.get("storage_slots", 0)),
		"pos=%s replaced=%s count=%d active=%s" % [str(re_pos), str(replaced), _player.get_item_count("building.chest"),
			str(_main._held_place_active)])
	# 移除测试用重新放置的箱子，避免其可互动范围干扰后续房屋互动测试
	if replaced != null:
		if _main.map_grid != null:
			_main.map_grid.free_cells(_main.building_cells_for(replaced.global_position,
				replaced.building_data, replaced.rotation.y))
		replaced.queue_free()
		await get_tree().process_frame
	# ⑧ 火把/篝火同样支持采集攻击拆回物品小块
	var torch_item: Dictionary = DataRegistry.get_item("item.torch").duplicate(true)
	torch_item["quantity"] = 1
	var torch_prop: PlacedItemProp = PlacedItemProp.new()
	torch_prop.setup(torch_item)
	torch_prop.destroyed.connect(_main._on_placed_item_destroyed)
	_main.add_child(torch_prop)
	torch_prop.global_position = Vector3(base_pos.x + 2.5, tw.get_height(base_pos.x + 2.5, base_pos.z), base_pos.z)
	await get_tree().process_frame
	var torch_before: int = _player.get_item_count("item.torch")
	var torch_err: String = torch_prop.hit_by_tool([{"attack_type": "harvest"}], 2.0, _player)
	var torch_pickup: ItemPickup = null
	for node in get_tree().get_nodes_in_group("item_pickups"):
		if node is ItemPickup and str((node as ItemPickup).item_data.get("id", "")) == "item.torch":
			torch_pickup = node as ItemPickup
	if torch_pickup != null:
		_main._pickup_item(torch_pickup)
	_check("harvest reclaims placed torch into pickup", torch_err == ""
		and torch_prop.is_queued_for_deletion() and torch_pickup != null
		and _player.get_item_count("item.torch") == torch_before + 1,
		"err=%s" % torch_err)
	var fire: CampfireProp = CampfireProp.new()
	fire.destroyed.connect(_main._on_building_destroyed)
	_main.add_child(fire)
	fire.global_position = Vector3(base_pos.x + 3.5, tw.get_height(base_pos.x + 3.5, base_pos.z), base_pos.z)
	await get_tree().process_frame
	var fire_reject: String = fire.hit_by_tool([{"attack_type": "slash"}], 5.0, _player)
	_check("non-gathering attack does not reclaim campfire", fire_reject != ""
		and is_equal_approx(fire.hp, 50.0) and is_instance_valid(fire), fire_reject)
	var fire_err: String = fire.hit_by_tool([{"attack_type": "chop"}], 5.0, _player)
	var fire_pickup: ItemPickup = null
	for node in get_tree().get_nodes_in_group("item_pickups"):
		if node is ItemPickup and str((node as ItemPickup).item_data.get("id", "")) == "building.campfire":
			fire_pickup = node as ItemPickup
	_check("harvest reclaims campfire into pickup", fire_err == ""
		and fire.is_queued_for_deletion() and fire_pickup != null, "err=%s" % fire_err)
	if fire_pickup != null:
		_main._pickup_item(fire_pickup)
	_check("campfire item enters backpack", _player.get_item_count("building.campfire") == 1, "")
	# ⑨ 可进入房屋：墙体碰撞（单位不可穿墙）+ 门 F 开关/开启可进入 + 室内第三人称隐藏屋顶
	var house_data: Dictionary = DataRegistry.get_data("buildings", "building.house").duplicate(true)
	var house_spot: Vector3 = _find_house_spot(base_pos, house_data)
	_check("enterable house data and free spot", house_data.has("interior") and house_spot != Vector3.ZERO,
		"spot=%s" % str(house_spot))
	if house_spot == Vector3.ZERO:
		return
	var house: BuildingProp = BuildingProp.new()
	house.setup(house_data)
	house.collision_layer = 4		# 测试隔离：仅与测试探针碰撞，排除地形三角形干扰
	house.destroyed.connect(_main._on_building_destroyed)
	_main.add_child(house)
	house.global_position = Vector3(house_spot.x, tw.get_height(house_spot.x, house_spot.z), house_spot.z)
	await get_tree().physics_frame
	await get_tree().process_frame
	var cfg: Dictionary = house._interior_cfg()
	var hw: float = float(cfg.get("width", 5.0))
	var hd: float = float(cfg.get("depth", 4.6))
	var collider_count: int = 0
	for ch in house.get_children():
		if ch is CollisionShape3D:
			collider_count += 1
	_check("house builds wall/door colliders", house.is_enterable() and house.has_usable_door()
		and house._door_col != null and house._door_pivot != null and house._roof_nodes.size() >= 1
		and collider_count >= 6,
		"colliders=%d roofs=%d pivot=%s" % [collider_count, house._roof_nodes.size(), str(house._door_pivot)])
	# 单位（胶囊 CharacterBody）撞后墙：应被墙挡在室外
	var probe: CharacterBody3D = CharacterBody3D.new()
	probe.collision_layer = 2
	probe.collision_mask = 4
	var pcol: CollisionShape3D = CollisionShape3D.new()
	var pshape: CapsuleShape3D = CapsuleShape3D.new()
	pshape.radius = 0.3
	pshape.height = 1.7
	pcol.shape = pshape
	pcol.position = Vector3(0, 0.85, 0)
	probe.add_child(pcol)
	_main.add_child(probe)
	probe.global_position = house.to_global(Vector3(0.0, 0.0, hd * 0.5 + 0.8))
	await get_tree().physics_frame
	probe.move_and_collide(Vector3(0.0, 0.0, -2.0))
	var back_after: Vector3 = house.to_local(probe.global_position)
	_check("unit cannot walk through house wall", back_after.z > hd * 0.5 - 0.4,
		"local_after=%s" % str(back_after))
	# 关门时门洞由门碰撞阻挡
	probe.global_position = house.to_global(Vector3(0.0, 0.0, -(hd * 0.5 + 0.8)))
	await get_tree().physics_frame
	probe.move_and_collide(Vector3(0.0, 0.0, 2.0))
	var door_closed_after: Vector3 = house.to_local(probe.global_position)
	_check("closed house door blocks unit", door_closed_after.z < -(hd * 0.5 - 0.4),
		"local_after=%s" % str(door_closed_after))
	# 门前 F 提示：打开/关门
	var door_front_pos: Vector3 = house.to_global(Vector3(0.0, 0.0, -(hd * 0.5 + 0.9)))
	door_front_pos.y = tw.get_height(door_front_pos.x, door_front_pos.z) + 0.15
	_player.global_position = door_front_pos
	_player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	_face_interact(house)
	_main._update_interaction(0.2)
	_check("house door prompt says open", _main._interaction_target == house
		and _main._interact_prompt.visible
		and _main._interact_prompt.text.contains(I18nManager.t("game.interact.door_open")),
		"text=%s target=%s house=%s pos=%s" % [_main._interact_prompt.text if _main._interact_prompt != null else "no prompt",
			str(_main._interaction_target), str(house), str(_player.global_position)])
	# 黄色光边只覆盖门本体，不描整栋房屋
	var outline_door_only: bool = _main._outline_color_kind == "interact" and _main._outline_target == house \
		and house._door_pivot != null and not _main._outline_meshes.is_empty()
	for oe in _main._outline_meshes:
		var om = oe.get("mesh", null)
		if om == null or not (om is Node) or not house._door_pivot.is_ancestor_of(om as Node):
			outline_door_only = false
	_check("house interact highlight only covers door", outline_door_only,
		"meshes=%d pivot=%s" % [_main._outline_meshes.size(), str(house._door_pivot)])
	# 第一人称 F 提示：水平锚定目标（门/建筑位置），仅高度落到视角区域，不整段跟随角色视角
	_player.is_first_person = true
	_player._apply_camera_mode()
	var fp_look_dir: Vector3 = house.get_interact_world_position() - _player.global_position
	_player._cam_yaw = atan2(-fp_look_dir.x, -fp_look_dir.z)
	_player._update_camera_rig()
	_main._update_interaction(0.2)
	var fp_cam: Camera3D = _player.get_camera()
	var fp_anchor: Vector3 = house.get_interact_world_position()
	var fp_prompt_pos: Vector3 = _main._interact_prompt.global_position
	var fp_prompt_local: Vector3 = fp_cam.global_transform.affine_inverse() * fp_prompt_pos
	_check("first-person F prompt inside view and horizontally anchored on door", fp_cam != null and _main._interact_prompt.visible
		and fp_prompt_local.z < -0.3 and fp_prompt_local.z > -3.0 and absf(fp_prompt_local.y) < 0.8
		and absf(fp_prompt_pos.x - fp_anchor.x) < 0.01 and absf(fp_prompt_pos.z - fp_anchor.z) < 0.01,
		"local=%s pos=%s anchor=%s" % [str(fp_prompt_local), str(fp_prompt_pos), str(fp_anchor)])
	_player._cam_yaw += 0.45
	_player._update_camera_rig()
	_main._update_interaction(0.2)
	var fp_prompt_rot: Vector3 = _main._interact_prompt.global_position
	_check("first-person F prompt xz stays anchored when view turns", absf(fp_prompt_rot.x - fp_anchor.x) < 0.01
		and absf(fp_prompt_rot.z - fp_anchor.z) < 0.01,
		"pos=%s anchor=%s" % [str(fp_prompt_rot), str(fp_anchor)])
	_player._cam_yaw += PI
	_player._update_camera_rig()
	_main._update_interaction(0.2)
	_check("first-person interaction requires target within view angle", _main._interaction_target == null
		and not _main._interact_prompt.visible,
		"target=%s vis=%s" % [str(_main._interaction_target), str(_main._interact_prompt.visible)])
	_player._cam_yaw -= PI + 0.45
	_player._update_camera_rig()
	_player.is_first_person = false
	_player._apply_camera_mode()
	_face_interact(house)
	_main._update_interaction(0.2)
	var house_open_ok: bool = _main._perform_interaction()
	_check("F opens house door (collision off, hinge turned)", house_open_ok and house.is_open
		and house._door_col != null and house._door_col.disabled
		and house._door_pivot != null and not is_zero_approx(house._door_pivot.rotation.y)
		and is_zero_approx(house._model.rotation.y),
		"open=%s rot=%.2f" % [house.is_open, house._door_pivot.rotation.y if house._door_pivot != null else 0.0])
	_main._update_interaction(0.2)
	_check("open house door prompt says close", _main._interact_prompt.visible
		and _main._interact_prompt.text.contains(I18nManager.t("game.interact.door_close")),
		_main._interact_prompt.text)
	# 打开后单位可穿过门洞进入室内
	probe.global_position = house.to_global(Vector3(0.0, 0.0, -(hd * 0.5 + 0.8)))
	await get_tree().physics_frame
	probe.move_and_collide(Vector3(0.0, 0.0, 2.0))
	var door_open_after: Vector3 = house.to_local(probe.global_position)
	_check("open house door lets unit enter", door_open_after.z > -(hd * 0.5 - 0.4),
		"local_after=%s" % str(door_open_after))
	# F 再次关闭
	var house_close_ok: bool = _main._perform_interaction()
	_check("F closes house door again", house_close_ok and not house.is_open
		and house._door_col != null and not house._door_col.disabled
		and house._door_pivot != null and is_zero_approx(house._door_pivot.rotation.y),
		"open=%s" % house.is_open)
	_main._perform_interaction()	# 再打开，便于后续测试/快照
	# 室内第三人称隐藏屋顶；第一人称/离开室外恢复
	var roof_node: Node3D = house._roof_nodes[0] as Node3D
	_player.is_first_person = false
	_player.global_position = house.to_global(Vector3(0.0, 0.9, 0.0))
	_player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	house._interior_timer = 0.0
	await get_tree().process_frame
	await get_tree().process_frame
	_check("third-person roof hidden while player inside house", roof_node != null and not roof_node.visible,
		"visible=%s" % str(roof_node.visible if roof_node != null else true))
	_player.is_first_person = true
	house._interior_timer = 0.0
	await get_tree().process_frame
	await get_tree().process_frame
	_check("first-person keeps roof visible inside house", roof_node != null and roof_node.visible,
		"visible=%s" % str(roof_node.visible if roof_node != null else false))
	_player.is_first_person = false
	house._interior_timer = 0.0
	await get_tree().process_frame
	_check("roof hidden again when third-person inside", roof_node != null and not roof_node.visible, "")
	_player.global_position = house.to_global(Vector3(0.0, 0.9, hd * 0.5 + 3.0))
	_player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	house._interior_timer = 0.0
	await get_tree().process_frame
	await get_tree().process_frame
	_check("roof restored after leaving house", roof_node != null and roof_node.visible,
		"visible=%s" % str(roof_node.visible if roof_node != null else false))
	# 门状态进入建筑快照
	var house_snap: Dictionary = _main._collect_entities_snapshot()
	var saved_house_open: bool = false
	for ent in house_snap.get("buildings", []):
		if ent is Dictionary and str((ent as Dictionary).get("id", "")) == "building.house" \
				and bool((ent as Dictionary).get("open", false)):
			saved_house_open = true
	_check("house door open state snapshotted", saved_house_open, "")
	# ⑨b 新房屋（牛棚/厨房/庇护所/变异畜栏/变异粮仓）：墙体碰撞、门可开关、屋顶碰撞、可攀爬翻上屋顶
	var new_house_ids: Array = ["building.barn", "building.kitchen", "building.shelter", "building.mutant_pen", "building.mutant_granary"]
	var nh_bad: Array = []
	var nh_spawned: Array = []
	var nh_offset: float = 0.0
	for nh_id in new_house_ids:
		var nh_data_v = DataRegistry.get_data("buildings", str(nh_id))
		if not (nh_data_v is Dictionary) or (nh_data_v as Dictionary).is_empty():
			nh_bad.append(str(nh_id) + ":missing")
			continue
		var nh_data: Dictionary = (nh_data_v as Dictionary).duplicate(true)
		var nh_cfg: Dictionary = nh_data.get("interior", {}) if nh_data.get("interior", {}) is Dictionary else {}
		var nh_pos: Vector3 = house.global_position + Vector3(20.0 + nh_offset, 0.0, 14.0)
		nh_offset += 12.0
		nh_pos.y = tw.get_height(nh_pos.x, nh_pos.z)
		var nh: BuildingProp = BuildingProp.new()
		nh.setup(nh_data)
		nh.collision_layer = 4
		_main.add_child(nh)
		nh.global_position = nh_pos
		await get_tree().physics_frame
		await get_tree().process_frame
		var nh_cols: int = 0
		for ch in nh.get_children():
			if ch is CollisionShape3D and not (ch as CollisionShape3D).disabled:
				nh_cols += 1
		var nh_door_ok: bool = nh.has_usable_door() and nh._door_col != null and nh._door_pivot != null
		var nh_door_closed: bool = nh._door_col != null and not nh._door_col.disabled
		nh.toggle_door()
		var nh_door_opened: bool = nh._door_col != null and nh._door_col.disabled and nh._door_pivot != null and not is_zero_approx(nh._door_pivot.rotation.y)
		nh.toggle_door()
		var nh_probe: CharacterBody3D = CharacterBody3D.new()
		nh_probe.collision_layer = 2
		nh_probe.collision_mask = 4
		var nh_pcol: CollisionShape3D = CollisionShape3D.new()
		var nh_pshape: CapsuleShape3D = CapsuleShape3D.new()
		nh_pshape.radius = 0.3
		nh_pshape.height = 1.7
		nh_pcol.shape = nh_pshape
		nh_pcol.position = Vector3(0, 0.85, 0)
		nh_probe.add_child(nh_pcol)
		_main.add_child(nh_probe)
		nh_probe.global_position = nh.to_global(Vector3(0.0, 12.0, 0.0))
		await get_tree().physics_frame
		nh_probe.move_and_collide(Vector3(0.0, -24.0, 0.0))
		var nh_roof_local: Vector3 = nh.to_local(nh_probe.global_position)
		var nh_h: float = float(nh_cfg.get("height", 2.8))
		var nh_base: float = float(nh_cfg.get("base_height", 0.08))
		var nh_roof_h: float = float(nh_cfg.get("roof_height", 1.0))
		var nh_stand_roof: bool = nh_roof_local.y > nh_base + nh_h - 0.1 and nh_roof_local.y < nh_base + nh_h + nh_roof_h + 1.5
		nh_probe.global_position = nh.to_global(Vector3(0.0, 0.1, 0.0))
		await get_tree().physics_frame
		nh_probe.move_and_collide(Vector3(0.0, 12.0, 0.0))
		var nh_inside_after: Vector3 = nh.to_local(nh_probe.global_position)
		var nh_roof_blocks: bool = nh_inside_after.y < nh_base + nh_h + nh_roof_h + 0.2
		var nh_climb_ok: bool = _player._is_climbable(nh) and is_equal_approx(nh.get_climb_top_y(), nh.global_position.y + nh_base + nh_h) \
			and nh.get_roof_surface_y_at(nh.to_global(Vector3(0.0, 0.0, 0.0))) > nh.global_position.y + nh_base + nh_h
		if not (nh.is_enterable() and bool(nh_data.get("climbable", false)) and nh_cols >= 6 and nh_door_ok
				and nh_door_closed and nh_door_opened and nh_stand_roof and nh_roof_blocks and nh_climb_ok):
			nh_bad.append("%s:cols=%d door=%s closed=%s open=%s roofStand=%s(%.2f) block=%s climb=%s" % [
				str(nh_id), nh_cols, str(nh_door_ok), str(nh_door_closed), str(nh_door_opened),
				str(nh_stand_roof), nh_roof_local.y, str(nh_roof_blocks), str(nh_climb_ok)])
		nh_spawned.append(nh)
		nh_probe.queue_free()
	_check("new house buildings have wall/door/roof collision and climb support", nh_bad.is_empty(), str(nh_bad))
	if nh_spawned.size() > 2:
		var roof_house: BuildingProp = nh_spawned[2] as BuildingProp
		var rh_cfg: Dictionary = roof_house._interior_cfg()
		var rh_w: float = float(rh_cfg.get("width", 4.0))
		var rh_h: float = float(rh_cfg.get("height", 2.6))
		var rh_base: float = float(rh_cfg.get("base_height", 0.08))
		_player.is_first_person = false
		_player._stop_climbing()
		_player._climb_collider = roof_house
		_player._climb_surface_normal = Vector3(1.0, 0.0, 0.0)
		_player._climb_top_y = roof_house.get_climb_top_y()
		_player.is_climbing = true
		_player.global_position = roof_house.to_global(Vector3(rh_w * 0.5 + 0.32, rh_base + rh_h - 0.2, 0.0))
		_player._climb_exit_to_top()
		var rh_local: Vector3 = roof_house.to_local(_player.global_position)
		_check("climbing house wall exits onto roof surface", not _player.is_climbing and absf(rh_local.x) < rh_w * 0.5
			and rh_local.y > rh_base + rh_h,
			"local=%s roof_y=%.2f" % [str(rh_local), roof_house.get_roof_surface_y_at(_player.global_position)])
	# ⑨c 制作站建筑：面朝显示 F 制作，F 打开仅该站配方；背面/第一人称转开不触发
	var wb_data_v = DataRegistry.get_data("buildings", "building.workbench")
	if wb_data_v is Dictionary and not (wb_data_v as Dictionary).is_empty():
		var wb_data: Dictionary = (wb_data_v as Dictionary).duplicate(true)
		var wb_spot: Vector3 = _find_house_spot(base_pos, wb_data)
		var wb: BuildingProp = BuildingProp.new()
		wb.setup(wb_data)
		_main.add_child(wb)
		wb.global_position = Vector3(wb_spot.x, tw.get_height(wb_spot.x, wb_spot.z), wb_spot.z)
		await get_tree().physics_frame
		var wb_front: Vector3 = wb.global_position + Vector3(0.0, 0.0, 1.4)
		wb_front.y = tw.get_height(wb_front.x, wb_front.z) + 0.15
		_player.is_first_person = false
		_player._apply_camera_mode()
		_player.global_position = wb_front
		_player.velocity = Vector3.ZERO
		await get_tree().physics_frame
		_face_interact(wb)
		_main._update_interaction(0.2)
		_check("crafting station shows F craft prompt when faced", wb_spot != Vector3.ZERO
			and _main._interaction_target == wb and _main._interact_prompt.visible
			and _main._interact_prompt.text.contains(I18nManager.t("game.interact.craft")),
			"spot=%s target=%s text=%s" % [str(wb_spot), str(_main._interaction_target),
				_main._interact_prompt.text if _main._interact_prompt != null else "no prompt"])
		_player.rotation.y += PI
		_main._update_interaction(0.2)
		_check("interaction target drops when player faces away", _main._interaction_target == null
			and not _main._interact_prompt.visible,
			"target=%s" % str(_main._interaction_target))
		_face_interact(wb)
		var wb_interact: bool = _main._perform_interaction()
		var station_recipes = _main.crafting_ui._recipes
		var wrong_recipe: Array = []
		var has_other_recipe: bool = false
		for rv in station_recipes:
			if rv is Dictionary and str((rv as Dictionary).get("recipe_type", "")) != "recipe_type.workbench":
				wrong_recipe.append(str((rv as Dictionary).get("id", "?")))
			if rv is Dictionary and str((rv as Dictionary).get("id", "")) == "recipe.arrow":
				has_other_recipe = true
		_check("F on station opens crafting filtered to station recipes only", wb_interact
			and _main.crafting_ui.is_open() and _main.inventory_ui.is_open()
			and station_recipes.size() > 0 and wrong_recipe.is_empty() and not has_other_recipe
			and _main.crafting_ui._station_only_types == ["recipe_type.workbench"],
			"open=%s recipes=%d wrong=%s other=%s" % [str(wb_interact), station_recipes.size(),
				str(wrong_recipe.slice(0, 4)), str(has_other_recipe)])
		_main._close_all_panels()
		_player.input_enabled = true
		# 第一人称：面向能看到工作台才触发，转身背对不触发
		_player.is_first_person = true
		_player._apply_camera_mode()
		var wb_dir: Vector3 = _main._target_interact_focus_pos(wb) - _player.global_position
		_player._cam_yaw = atan2(-wb_dir.x, -wb_dir.z)
		_player._update_camera_rig()
		_main._update_interaction(0.2)
		var fp_station_ok: bool = _main._interaction_target == wb and _main._interact_prompt.visible
		_player._cam_yaw += PI
		_player._update_camera_rig()
		_main._update_interaction(0.2)
		var fp_station_off: bool = _main._interaction_target == null and not _main._interact_prompt.visible
		_check("first-person station interaction requires facing it in view", fp_station_ok and fp_station_off,
			"front=%s back=%s" % [str(fp_station_ok), str(fp_station_off)])
		_player.is_first_person = false
		_player._apply_camera_mode()
		if is_instance_valid(wb):
			wb.queue_free()
	for nh_v in nh_spawned:
		if is_instance_valid(nh_v):
			(nh_v as Node).queue_free()
	probe.queue_free()


func _face_interact(node: Node3D) -> void:
	## 测试辅助：第三人称角色面朝互动目标（真实游戏由鼠标朝向控制）
	var dir: Vector3 = _main._target_interact_focus_pos(node) - _player.global_position
	dir.y = 0.0
	if dir.length_squared() > 0.0001:
		_player.rotation.y = atan2(-dir.x, -dir.z)
		_player._cam_yaw = _player.rotation.y


func _find_house_spot(origin: Vector3, data: Dictionary) -> Vector3:
	var inter_cfg: Dictionary = data.get("interior", {}) if data.get("interior", {}) is Dictionary else {}
	var hd: float = float(inter_cfg.get("depth", 4.6))
	for radius in range(6, 90, 2):
		for ai in 24:
			var ang: float = TAU * float(ai) / 24.0
			var x: float = floorf(origin.x + cos(ang) * float(radius)) + 0.5
			var z: float = floorf(origin.z + sin(ang) * float(radius)) + 0.5
			if not _main.terrain_world.is_inside_bounds(x, z):
				continue
			var h: float = _main.terrain_world.get_height(x, z)
			if h < TerrainWorld.SEA_LEVEL + 0.5:
				continue
			var pos: Vector3 = Vector3(x, h, z)
			if not _main._can_place_at(pos, data, 0.0):
				continue
			# 门前 4.5m 内不要有其他可互动对象，避免最近目标串扰
			var door_pos: Vector3 = pos + Vector3(0.0, 0.0, -(hd * 0.5))
			var blocked: bool = false
			for node in get_tree().get_nodes_in_group("interactables"):
				if node is Node3D and (node as Node3D).global_position.distance_to(door_pos) < 4.5:
					blocked = true
					break
			if not blocked:
				return pos
	return Vector3.ZERO


func _find_free_ground() -> Vector3:
	var origin: Vector3 = _player.global_position
	for radius in range(3, 14):
		for angle_deg in range(0, 360, 20):
			var angle: float = deg_to_rad(float(angle_deg))
			var x: float = floorf(origin.x + cos(angle) * float(radius)) + 0.5
			var z: float = floorf(origin.z + sin(angle) * float(radius)) + 0.5
			var pos: Vector3 = Vector3(x, _main.terrain_world.get_height(x, z), z)
			if _main._can_place_at(pos, {"size": [1, 1]}, 0.0):
				return pos
	return Vector3.ZERO


func _mouse_button(button: int, pressed: bool, pos: Vector2) -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = pos
	return ev


func _mouse_motion(pos: Vector2) -> InputEventMouseMotion:
	var ev: InputEventMouseMotion = InputEventMouseMotion.new()
	ev.position = pos
	ev.relative = Vector2(12, 0)
	return ev

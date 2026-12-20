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
	# ⑦ 可放置物回收：采集攻击拆成可拾取物品小块 → 拾取入包 → 从背包重新放置
	storage.storage_items[1] = {"id": "item.wood", "name": "木材", "quantity": 2, "max_stack": 99}
	var stone_before: int = _player.get_item_count("item.stone")
	var wood_before_reclaim: int = _player.get_item_count("item.wood")
	var reclaim_err: String = storage.hit_by_tool([{"attack_type": "harvest"}], 5.0, _player)
	var chest_pickup: ItemPickup = null
	var stone_pickup: ItemPickup = null
	var wood_pickup: ItemPickup = null
	for node in get_tree().get_nodes_in_group("item_pickups"):
		if not (node is ItemPickup):
			continue
		var pid: String = str((node as ItemPickup).item_data.get("id", ""))
		if pid == "building.chest":
			chest_pickup = node as ItemPickup
		elif pid == "item.stone":
			stone_pickup = node as ItemPickup
		elif pid == "item.wood":
			wood_pickup = node as ItemPickup
	_check("harvest reclaims storage chest into pickup blocks", reclaim_err == ""
		and storage.is_queued_for_deletion() and chest_pickup != null
		and int(chest_pickup.item_data.get("quantity", 0)) == 1,
		"err=%s chest=%s" % [reclaim_err, str(chest_pickup.item_data) if chest_pickup != null else "none"])
	_check("storage contents drop as pickup blocks", stone_pickup != null and wood_pickup != null
		and int(stone_pickup.item_data.get("quantity", 0)) == 3
		and int(wood_pickup.item_data.get("quantity", 0)) == 2, "")
	await get_tree().process_frame
	if chest_pickup != null:
		_main._pickup_item(chest_pickup)
	if stone_pickup != null:
		_main._pickup_item(stone_pickup)
	if wood_pickup != null:
		_main._pickup_item(wood_pickup)
	_check("pickup blocks enter backpack", _player.get_item_count("building.chest") == 1
		and _player.get_item_count("item.stone") == stone_before + 3
		and _player.get_item_count("item.wood") == wood_before_reclaim + 2,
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
		if node is BuildingProp and str((node as BuildingProp).building_data.get("id", "")) == "building.chest" \
				and node != storage:
			replaced = node as BuildingProp
			break
	_check("reclaimed chest places back into world", replaced != null
		and _player.get_item_count("building.chest") == 0
		and replaced.is_storage() and replaced.storage_items.size() == int(storage_data.get("storage_slots", 0)),
		"pos=%s" % str(re_pos))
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

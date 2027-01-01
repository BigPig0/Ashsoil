extends Node
## 临时校验脚本（用后删除）：Phase 5 后期——背包数据/UI/制作/死亡掉落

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
	var inv: InventoryData = player.inv

	# ① 背包数据语义（用独立测试物品，与初始物资无关）
	var idx: int = inv.store_item({"id": "test.t_wood", "name": "测试木", "category": "misc", "max_stack": 99}, 10)
	_check("store_item", idx >= 0 and inv.count_item("test.t_wood") == 10, "idx=%d" % idx)
	inv.store_item({"id": "test.t_wood", "name": "测试木", "category": "misc", "max_stack": 99}, 5)
	_check("stacking", inv.count_item("test.t_wood") == 15, "count=%d" % inv.count_item("test.t_wood"))
	_check("consume across stacks", inv.consume_item("test.t_wood", 12) and inv.count_item("test.t_wood") == 3, "count=%d" % inv.count_item("test.t_wood"))
	_check("over-consume rejected", not inv.consume_item("test.t_wood", 10), "")

	# ② 槽位操作：拾起/放下/交换（直接构造槽 2 内容）
	inv.inventory[2] = {"id": "test.t_wood", "name": "测试木", "category": "misc", "max_stack": 99, "quantity": 3}
	var held: Dictionary = inv.pickup_slot(2, false)
	_check("pickup whole stack", not held.is_empty() and int(held.get("quantity", 0)) == 3, str(held.get("quantity", 0)))
	var free_slot: int = inv.inventory.size() - 1
	var back: Dictionary = inv.place_slot(held, free_slot, false)
	_check("place into empty", back.is_empty() and int(inv.inventory[free_slot].get("quantity", 0)) == 3, "")
	inv.swap_slots(1, 2, false, false)
	_check("swap slots", inv.inventory[2] is Dictionary and inv.inventory[1] == null, "")

	# ③ 整理：分类优先级压缩前段
	inv.store_item({"id": "test.fish", "name": "鱼", "category": "food", "max_stack": 99}, 2)
	inv.store_item({"id": "test.axe", "name": "斧", "category": "tool", "max_stack": 1}, 1)
	inv.sort_inventory()
	var slots: Array = []
	for slot in inv.inventory:
		if slot is Dictionary:
			slots.append(slot)
	_check("sort compresses", slots.size() > 0 and inv.inventory[0] is Dictionary and inv.inventory[slots.size() - 1] is Dictionary and inv.inventory[slots.size()] == null, "used=%d" % slots.size())

	# ④ 背包 UI：开关/刷新不报错
	_main.inventory_ui.open()
	_check("inventory ui opens", _main.inventory_ui.is_open(), "")
	_main.inventory_ui.refresh()
	_main.inventory_ui.close()
	_check("inventory ui closes", not _main.inventory_ui.is_open(), "")

	# ⑤ 制作：工作台 + 材料齐 → 产物入包
	var wb_data: Dictionary = DataRegistry.get_data("buildings", "building.workbench")
	var wb: BuildingProp = BuildingProp.new()
	wb.setup(wb_data)
	_main.add_child(wb)
	wb.global_position = player.global_position + Vector3(2, 0, 0)
	player.add_item("item.wood", 5)
	player.add_item("item.feather", 5)
	var arrow_before: int = player.get_item_count("item.arrow")
	_main.crafting_ui.open()
	_main.crafting_ui._on_craft_pressed(DataRegistry.get_data("recipes", "recipe.arrow"))
	var arrow_after: int = player.get_item_count("item.arrow")
	_check("craft consumes and outputs", arrow_after == arrow_before + 5, "%d→%d" % [arrow_before, arrow_after])
	_main.crafting_ui.close()

	# ⑥ 死亡掉落：物品散落为拾取物，背包清空，复活回出生点
	player.add_item("item.wood", 2)
	var pickup_count_before: int = get_tree().get_nodes_in_group("item_pickups").size()
	_main._on_player_died()
	var non_skills_cleared: bool = inv.count_item("test.t_wood") == 0 and inv.count_item("test.fish") == 0
	var skills_kept: bool = false
	for slot in inv.hotbar:
		if slot is Dictionary and InventoryData.is_protected_item(slot):
			skills_kept = true
	await get_tree().process_frame
	var pickup_count_after: int = get_tree().get_nodes_in_group("item_pickups").size()
	_check("death drops items as pickups", pickup_count_after > pickup_count_before, "%d→%d" % [pickup_count_before, pickup_count_after])
	_check("non-skill inventory cleared on death, skills kept", non_skills_cleared and skills_kept, str(inv.get_save_snapshot()))
	_check("player respawned full hp", player.hp == player.max_hp, "hp=%.0f/%.0f" % [player.hp, player.max_hp])

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

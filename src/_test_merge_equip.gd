extends Node
## 拖拽合并/整理合并/装备拖取/弹药槽数量显示回归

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
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT merge_equip fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("player exists", false)
		return
	var inv = _player.inv

	# ① 背包拖拽同种物品 → 合并到上限，剩余留在手上
	for i in inv.inventory.size():
		inv.inventory[i] = null
	inv.inventory[0] = {"id": "item.wood", "name": "木材", "quantity": 80, "max_stack": 99}
	var held: Dictionary = {"id": "item.wood", "name": "木材", "quantity": 50, "max_stack": 99}
	var left: Dictionary = inv.place_slot(held, 0)
	_check("same item merges up to max", int(inv.inventory[0].get("quantity", 0)) == 99
		and int(left.get("quantity", 0)) == 31, "target=%d left=%d" % [
			int(inv.inventory[0].get("quantity", 0)), int(left.get("quantity", 0))])
	var full_left: Dictionary = inv.place_slot({"id": "item.wood", "name": "木材", "quantity": 5, "max_stack": 99}, 0)
	_check("full target keeps remaining on cursor", int(full_left.get("quantity", 0)) == 5
		and int(inv.inventory[0].get("quantity", 0)) == 99, str(full_left))

	# ② 不同物品仍为交换
	inv.inventory[1] = {"id": "item.stone", "name": "石块", "quantity": 7, "max_stack": 99}
	var swapped: Dictionary = inv.place_slot({"id": "item.wood", "name": "木材", "quantity": 3, "max_stack": 99}, 1)
	_check("different item swaps", str(inv.inventory[1].get("id", "")) == "item.wood"
		and str(swapped.get("id", "")) == "item.stone" and int(swapped.get("quantity", 0)) == 7,
		str(swapped))

	# ③ 整理按钮：同种物品先合并再排序（总数量不丢）
	for i in inv.inventory.size():
		inv.inventory[i] = null
	inv.inventory[0] = {"id": "item.wood", "name": "木材", "quantity": 60, "max_stack": 99, "category": ""}
	inv.inventory[1] = {"id": "item.stone", "name": "石块", "quantity": 10, "max_stack": 99, "category": ""}
	inv.inventory[2] = {"id": "item.wood", "name": "木材", "quantity": 70, "max_stack": 99, "category": ""}
	inv.inventory[3] = {"id": "item.wood", "name": "木材", "quantity": 5, "max_stack": 99, "category": ""}
	var wood_total: int = inv.count_item("item.wood")
	inv.sort_inventory()
	var stacks: Array = []
	for i in inv.inventory.size():
		if inv.inventory[i] is Dictionary:
			stacks.append(inv.inventory[i])
	_check("sort merges same stacks", inv.count_item("item.wood") == wood_total and stacks.size() == 3,
		"total=%d stacks=%d %s" % [inv.count_item("item.wood"), stacks.size(), str(stacks)])
	var any_merged: int = 0
	for st in stacks:
		if str((st as Dictionary).get("id", "")) == "item.wood" and int((st as Dictionary).get("quantity", 0)) == 99:
			any_merged += 1
	_check("merged stack reaches max", any_merged == 1, str(stacks))

	# ④ 装备槽拖取/合并（箭筒）
	_player.equipment["quiver"] = {"id": "item.arrow", "type": "ammo", "ammo_kind": "arrow",
		"name": "木箭", "quantity": 90, "max_stack": 99}
	var moved: int = _player.merge_into_equipment("quiver", {"id": "item.arrow", "type": "ammo", "quantity": 20})
	_check("merge into equipment stack", moved == 9
		and int(_player.equipment["quiver"].get("quantity", 0)) == 99, "moved=%d" % moved)
	var taken: Dictionary = _player.take_equipment_item("quiver")
	_check("take equipment item returns stack", str(taken.get("id", "")) == "item.arrow"
		and int(taken.get("quantity", 0)) == 99 and not _player.equipment.has("quiver"), str(taken.get("quantity", 0)))

	# ⑤ 装备面板弹药数量显示（箭筒 ×N）
	var arrows: Dictionary = {"id": "item.arrow_iron", "type": "ammo", "ammo_kind": "arrow",
		"name": "铁箭", "quantity": 32, "max_stack": 99}
	_player.equip_item_direct(arrows)
	_main.equipment_ui.refresh()
	var count_label: Label = _main.equipment_ui._slot_counts.get("quiver", null)
	_check("equipment ammo count shown", count_label != null and count_label.visible
		and count_label.text == "32", count_label.text if count_label != null else "null")
	var quiver_slot: Dictionary = _player.equipment.get("quiver", {})
	var count_after: int = int(quiver_slot.get("quantity", 0))
	var holder: Dictionary = {"id": "item.arrow_iron", "type": "ammo", "ammo_kind": "arrow", "quantity": 100}
	_player.merge_into_equipment("quiver", holder)
	_check("equipment merge capped at max stack", int(_player.equipment["quiver"].get("quantity", 0)) == 99
		and count_after == 32, str(count_after))
	_main.equipment_ui.refresh()
	_check("count label updates after merge", count_label != null and count_label.text == "99",
		count_label.text if count_label != null else "null")

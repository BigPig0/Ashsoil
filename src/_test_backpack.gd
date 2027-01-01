extends Node
## 背包属性/背包装备槽/天赋扩容 + 堆叠上限 + 耐久损坏回归（2027-01-01）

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
	SaveSystem.use_test_storage("backpack_test")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT backpack fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	_player = _main.player
	_check("player ready", _player != null, "")
	if _player == null:
		return

	# ---- 角色创建：背包属性 30~60 随机，不占点数池 ----
	var creation: CharacterCreationUI3D = CharacterCreationUI3D.new()
	add_child(creation)
	creation.open()
	await get_tree().process_frame
	var bp_ok: bool = true
	var sum_ok: bool = true
	for attempt in 8:
		creation._attr_rand_btn.pressed.emit()
		var bpv: int = int(creation._attributes.get("backpack", -1))
		if bpv < 30 or bpv > 60:
			bp_ok = false
		var s: int = 0
		for k in creation._attributes.keys():
			if str(k) != "backpack":
				s += int(creation._attributes[k])
		if s != 30:
			sum_ok = false
	_check("creation backpack attr rolls 30-60 and pool sum stays 30", bp_ok and sum_ok, str(creation._attributes))
	var attr_defs: Array = creation._extra_random_attrs()
	_check("backpack attr is creation random mode", attr_defs.size() == 1 and str((attr_defs[0] as Dictionary).get("id", "")) == "attr.backpack", str(attr_defs))
	creation.queue_free()

	# ---- 堆叠上限默认值/配置值 ----
	var inv_t: InventoryData = InventoryData.new()
	_check("wood configured max_stack 20", inv_t.get_max_stack({"id": "item.wood"}) == 20, str(inv_t.get_max_stack({"id": "item.wood"})))
	_check("copper ore configured max_stack 20", inv_t.get_max_stack({"id": "item.copper_ore"}) == 20, "")
	_check("stone configured max_stack 20", inv_t.get_max_stack({"id": "item.stone"}) == 20, "")
	_check("tool configured max_stack 1", inv_t.get_max_stack({"id": "tool.axe.wood"}) == 1, str(inv_t.get_max_stack({"id": "tool.axe.wood"})))
	_check("unconfigured weapon defaults 1", inv_t.get_max_stack({"id": "test.mystery_blade", "type": "weapon"}) == 1, "")
	_check("unconfigured material defaults 99", inv_t.get_max_stack({"id": "test.mystery_dust", "type": "material"}) == 99, "")
	_check("explicit max_stack overrides default", inv_t.get_max_stack({"id": "item.wood", "max_stack": 7}) == 7, "")
	_check("campfire/workbench building max_stack 5",
		int((DataRegistry.get_data("buildings", "building.campfire") as Dictionary).get("max_stack", 0)) == 5
		and int((DataRegistry.get_data("buildings", "building.workbench") as Dictionary).get("max_stack", 0)) == 5, "")
	inv_t.store_item({"id": "item.wood", "name": "木材"}, 25)
	var wood_slots: Array = []
	for slot in inv_t.inventory:
		if slot is Dictionary and str(slot.get("id", "")) == "item.wood":
			wood_slots.append(int(slot.get("quantity", 0)))
	_check("wood stacks split at 20", wood_slots == [20, 5], str(wood_slots))
	inv_t.store_item({"id": "tool.axe.wood", "name": "木斧"}, 1)
	inv_t.store_item({"id": "tool.axe.wood", "name": "木斧"}, 1)
	var tool_stacks: Array = []
	for slot in inv_t.inventory:
		if slot is Dictionary and str(slot.get("id", "")) == "tool.axe.wood":
			tool_stacks.append(int(slot.get("quantity", 0)))
	_check("tools never stack", tool_stacks == [1, 1], str(tool_stacks))

	# ---- 背包属性 → 可用格子数；背包装备槽 + 天赋 + 被动扩容 ----
	for i in _player.inv.inventory.size():
		_player.inv.inventory[i] = null
	for i in _player.inv.hotbar.size():
		_player.inv.hotbar[i] = null
	_player._skill_buffs.clear()
	_player.ability_skills.clear()
	_player.refresh_skill_passives()
	_player.talents.clear()
	_player._recalc_talent_bonus()
	_player.attributes["backpack"] = 40
	_player.refresh_inventory_capacity()
	_check("inventory capacity follows backpack attribute", _player.inv.inventory.size() == 40, "size=%d" % _player.inv.inventory.size())
	_check("equipment panel has backpack slot", EquipmentUI3D.SLOT_ORDER.has("backpack")
		and _main.equipment_ui.get_slot_controls().has("backpack"), str(EquipmentUI3D.SLOT_ORDER))
	var bp_item: Dictionary = (DataRegistry.get_item("item.backpack_leather") as Dictionary).duplicate(true)
	bp_item["quantity"] = 1
	_check("backpack slot item equips", _player._slot_for_item(bp_item) == "backpack" and _player.equip_item_direct(bp_item), "")
	_check("equipped backpack adds slots", _player.get_inventory_capacity() == 55 and _player.inv.inventory.size() == 55,
		"cap=%d size=%d" % [_player.get_inventory_capacity(), _player.inv.inventory.size()])
	var pack_talent: Dictionary = DataRegistry.get_talent("talent.core.pack_mule")
	_check("backpack talent exists", not pack_talent.is_empty() and _player.learn_talent(pack_talent), str(pack_talent.get("id", "")))
	_check("talent adds backpack slots", _player.get_inventory_capacity() == 65 and _player.inv.inventory.size() == 65,
		"cap=%d" % _player.get_inventory_capacity())
	_main.inventory_ui.open()
	_main.inventory_ui.refresh()
	_check("inventory UI grows with capacity", _main.inventory_ui._cells.size() == 65, "cells=%d" % _main.inventory_ui._cells.size())
	_player.ability_skills.append("ability.spatial.dimensional_pocket")
	_player.refresh_skill_passives()
	_check("passive dimensional pocket adds slots", _player.get_inventory_capacity() == 75, "cap=%d" % _player.get_inventory_capacity())
	_player.ability_skills.clear()
	_player.refresh_skill_passives()
	_player.unequip_slot("backpack")
	_check("unequip backpack removes slots", _player.get_inventory_capacity() == 50 and _player.inv.inventory.size() == 50,
		"cap=%d size=%d" % [_player.get_inventory_capacity(), _player.inv.inventory.size()])
	_main.inventory_ui.refresh()
	_check("inventory UI shrinks with capacity", _main.inventory_ui._cells.size() == 50, "cells=%d" % _main.inventory_ui._cells.size())
	_player.talents.clear()
	_player._recalc_talent_bonus()
	_main.inventory_ui.close()
	await get_tree().process_frame

	# ---- 叠加物品 tooltip 显示第一个物品的具体属性 ----
	_player.inv.hotbar[0] = {"id": "tool.axe.abyss", "quantity": 2, "durability": 120, "max_durability": 600}
	_player.inv.inventory[0] = {"id": "tool.axe.abyss", "quantity": 2, "durability": 120, "max_durability": 600}
	_main._refresh_skill_hud()
	var hb_tip: String = (_main._hotbar_cells[0] as Button).tooltip_text
	_check("stacked hotbar tooltip shows first item's stats", hb_tip.contains("×2") and hb_tip.contains("120/600") and hb_tip.contains("伤害"), hb_tip)
	_main.inventory_ui.open()
	_main.inventory_ui.refresh()
	var inv_tip: String = (_main.inventory_ui._cells[0] as Button).tooltip_text
	_check("stacked inventory tooltip shows first item's stats", inv_tip.contains("×2") and inv_tip.contains("120/600") and inv_tip.contains("20%"), inv_tip)

	# ---- 耐久归零：不消失，显示损坏，不可修理 ----
	_player.inv.inventory[0] = null
	_player.inv.hotbar[0] = {"id": "tool.axe.abyss", "quantity": 2, "durability": 1, "max_durability": 600}
	_player.inv.hotbar_index = 0
	_player.equipment.erase("right_hand")
	_player._consume_durability()
	var kept = _player.inv.hotbar[0]
	_check("broken stacked hotbar item stays", kept is Dictionary and str((kept as Dictionary).get("id", "")) == "tool.axe.abyss"
		and int((kept as Dictionary).get("durability", -1)) == 0 and int((kept as Dictionary).get("quantity", 0)) == 2, str(kept))
	_main._refresh_skill_hud()
	var broken_tip: String = (_main._hotbar_cells[0] as Button).tooltip_text
	_check("broken item tooltip shows broken state", broken_tip.contains("已损坏"), broken_tip)
	_player.add_item("item.adamant_bar", 1)
	var has_repair: bool = false
	for option in _player.get_repair_options():
		if str((option as Dictionary).get("item_id", "")) == "tool.axe.abyss":
			has_repair = true
	_check("broken tool cannot be repaired", not has_repair and not _player.repair_item({
		"location": "hotbar", "index": 0, "repair_material": "item.adamant_bar", "repair_material_count": 1, "repair_amount": 150,
	}), "")

	# ---- 枪械无限耐久显示；堆叠冲锋枪不因耐久/使用消失 ----
	_player.inv.hotbar[0] = {"id": "tool.gun.smg", "quantity": 3}
	_player.inv.hotbar_index = 0
	_player.equipment.erase("right_hand")
	_main._refresh_skill_hud()
	var gun_tip: String = (_main._hotbar_cells[0] as Button).tooltip_text
	_check("gun tooltip skips infinite durability as before", gun_tip.contains("伤害") and not gun_tip.contains("耐久"), gun_tip)
	_check("gun tooltip keeps attributes without durability line", ItemTooltip.build({"id": "tool.gun.smg"}, [], true).contains("伤害")
		and not ItemTooltip.build({"id": "tool.gun.smg"}, [], true).contains("耐久"), "")
	_player._consume_durability()
	var gun_slot = _player.inv.hotbar[0]
	_check("stacked gun stays intact after use/durability", gun_slot is Dictionary
		and int((gun_slot as Dictionary).get("quantity", 0)) == 3 and str((gun_slot as Dictionary).get("id", "")) == "tool.gun.smg", str(gun_slot))

	# ---- 子弹高速小模型；箭矢新模型 + 飞行重力下坠 ----
	var svc_parent: Node = _player.get_parent()
	var gun_ctx: Dictionary = {
		"damage": 18.0, "tool": (DataRegistry.get_data("tools", "tool.gun.smg") as Dictionary).duplicate(true),
		"attack_range": 20.0, "damage_type": "physical",
	}
	_player._fire_forward_projectile(gun_ctx)
	await get_tree().physics_frame
	var bullet_proj: Projectile3D = null
	for node in get_tree().get_nodes_in_group("projectiles3d"):
		if node is Projectile3D and (node as Projectile3D).mesh_shape == "bullet":
			bullet_proj = node as Projectile3D
			break
	_check("bullet projectile uses fast 3D speed", bullet_proj != null and bullet_proj.speed >= 30.0,
		"speed=%.1f" % (bullet_proj.speed if bullet_proj != null else -1.0))
	if bullet_proj != null:
		var bsize: Vector3 = _visual_aabb_size(bullet_proj)
		_check("bullet model small relative to character", maxf(bsize.x, maxf(bsize.y, bsize.z)) <= 0.22,
			"size=%.2f,%.2f,%.2f" % [bsize.x, bsize.y, bsize.z])
		bullet_proj.queue_free()
	await get_tree().physics_frame
	var bow_ctx: Dictionary = {
		"damage": 10.0, "tool": (DataRegistry.get_data("tools", "tool.bow.wood") as Dictionary).duplicate(true),
		"attack_range": 8.0, "damage_type": "physical",
	}
	_player._fire_forward_projectile(bow_ctx)
	await get_tree().physics_frame
	var arrow_proj: Projectile3D = null
	for node in get_tree().get_nodes_in_group("projectiles3d"):
		if node is Projectile3D and (node as Projectile3D).mesh_shape == "arrow":
			arrow_proj = node as Projectile3D
			break
	_check("arrow projectile uses new arrow model + gravity", arrow_proj != null and arrow_proj.gravity > 0.0,
		"gravity=%.2f" % (arrow_proj.gravity if arrow_proj != null else -1.0))
	if arrow_proj != null:
		var asize: Vector3 = _visual_aabb_size(arrow_proj)
		_check("arrow model is slender and long", asize.z >= 0.55 and maxf(asize.x, asize.y) <= 0.18,
			"size=%.2f,%.2f,%.2f" % [asize.x, asize.y, asize.z])
		arrow_proj.set_physics_process(false)
		arrow_proj.global_position = _player.global_position + Vector3(0, 30, 0)
		arrow_proj._velocity = Vector3(0, 0, -10.0)
		var y0: float = arrow_proj.global_position.y
		for i in 3:
			arrow_proj._physics_process(0.1)
		_check("arrow drops under gravity in flight", arrow_proj.global_position.y < y0 - 0.05 and arrow_proj._velocity.y < -0.1,
			"dy=%.2f vy=%.2f" % [arrow_proj.global_position.y - y0, arrow_proj._velocity.y])
		arrow_proj.queue_free()
	_main.inventory_ui.close()


func _visual_aabb_size(root: Node3D) -> Vector3:
	## 计算投射物根节点下所有网格在根局部空间的包围盒尺寸
	var min_v: Vector3 = Vector3(1e9, 1e9, 1e9)
	var max_v: Vector3 = Vector3(-1e9, -1e9, -1e9)
	var found: bool = false
	var inv_root: Transform3D = root.global_transform.affine_inverse()
	var stack: Array = []
	for c in root.get_children():
		stack.append(c)
	while not stack.is_empty():
		var cur = stack.pop_back()
		if cur is MeshInstance3D:
			var mi: MeshInstance3D = cur as MeshInstance3D
			if mi.mesh != null:
				var aabb: AABB = mi.mesh.get_aabb()
				var xf: Transform3D = inv_root * mi.global_transform
				for corner in [Vector3(aabb.position.x, aabb.position.y, aabb.position.z),
						Vector3(aabb.end.x, aabb.position.y, aabb.position.z),
						Vector3(aabb.position.x, aabb.end.y, aabb.position.z),
						Vector3(aabb.end.x, aabb.end.y, aabb.position.z),
						Vector3(aabb.position.x, aabb.position.y, aabb.end.z),
						Vector3(aabb.end.x, aabb.position.y, aabb.end.z),
						Vector3(aabb.position.x, aabb.end.y, aabb.end.z),
						Vector3(aabb.end.x, aabb.end.y, aabb.end.z)]:
					var p: Vector3 = xf * corner
					min_v = Vector3(minf(min_v.x, p.x), minf(min_v.y, p.y), minf(min_v.z, p.z))
					max_v = Vector3(maxf(max_v.x, p.x), maxf(max_v.y, p.y), maxf(max_v.z, p.z))
					found = true
		for ch in (cur as Node).get_children():
			stack.append(ch)
	if not found:
		return Vector3.ZERO
	return max_v - min_v

extends Node
## 临时校验脚本（用后删除）：UI 移植——天赋/角色数据/天气 HUD/面板互斥/存档含天赋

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


func _make_left_down() -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	return ev


func _make_left_up() -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = false
	return ev


func _make_right_down() -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = true
	return ev


func _run_checks() -> void:
	var player: Player3D = _main.player

	# ① 天气/季节/温度 HUD 文本（TimeSystem 数据驱动）
	var weather_text: String = _main._weather_label.text
	_check("weather hud populated", weather_text.contains("·") and weather_text.contains("°C"), weather_text)
	# 布局对齐 2D：HP 文本在左上、小地图、按钮列
	_check("hp text 2d format", _main._hp_text.text.contains("HP"), _main._hp_text.text)
	_check("minimap exists", _main.get_node_or_null("HUD/MiniMap") != null, "")
	_check("left buttons exist", _main.get_node_or_null("HUD/LeftButtons") != null and _main.get_node_or_null("HUD/LeftButtons").get_child_count() == 3, "")
	_check("right buttons exist", _main.get_node_or_null("HUD/RightButtons") != null and _main.get_node_or_null("HUD/RightButtons").get_child_count() == 3, "")
	# 战斗反馈：damage_number 事件生成世界伤害飘字
	var fx: Node3D = _main.get_node_or_null("CombatFX")
	var fx_before: int = fx.get_child_count() if fx != null else -1
	EventBus.emit("damage_number", {
		"amount": 17,
		"position": player.global_position + Vector3(0, 2.0, 0),
		"kind": "flesh",
		"from_player": false,
	})
	_check("damage number spawned", fx != null and fx.get_child_count() == fx_before + 1,
		"children=%d" % (fx.get_child_count() if fx != null else -1))
	# 手持装备模型：右手工具挂到 CharacterModel 手部枢轴
	var axe_data = DataRegistry.get_data("tools", "tool.axe.stone")
	player.equipment["right_hand"] = axe_data
	player._apply_equipment_visuals()
	_check("held tool model attached", player._held_right != null)
	player.equipment.erase("right_hand")
	player._apply_equipment_visuals()
	_check("held tool model cleared", player._held_right == null)
	# 开局天赋已随机授予（≥2）
	_check("starter talents granted", player.talents.size() >= 2, "count=%d" % player.talents.size())

	# ② 天赋学习：attr_boosts 加成生效（差值断言，选一个未习得的天赋）
	var str_before: int = player.get_display_attribute("strength")
	var learn_target: Dictionary = {}
	for t in DataRegistry.get_all("talents"):
		if t is Dictionary and not player.has_talent(str(t.get("id", ""))):
			learn_target = t
			break
	var learn_ok: bool = player.learn_talent(learn_target)
	var expect_str: int = str_before
	for boost in learn_target.get("attr_boosts", []):
		if str((boost as Dictionary).get("attr", "")) == "strength":
			expect_str += int((boost as Dictionary).get("value", 0))
	_check("learn new talent applies boost", learn_ok and player.get_display_attribute("strength") == expect_str, "str %d→%d (expect %d)" % [str_before, player.get_display_attribute("strength"), expect_str])
	_check("duplicate learn rejected", not player.learn_talent(learn_target), "")
	var ironclad: Dictionary = DataRegistry.get_talent("talent.core.ironclad")
	player.learn_talent(ironclad)
	var toughness: Dictionary = DataRegistry.get_talent("talent.core.toughness")
	player.learn_talent(toughness)
	_check("max_health bonus applied", player.max_hp == Player3D.PLAYER_MAX_HP + 15.0, "max=%.0f" % player.max_hp)
	_check("defense bonus applied", player.get_display_attribute("defense") == 15, "def=%d" % player.get_display_attribute("defense"))

	# ③ 护盾技能减伤（钢铁皮肤，异能 effects: armor）
	var iron_skill: Dictionary = _main._get_skill_data("ability.body.iron_skin")
	player.energy = Player3D.ENERGY_MAX
	player.cast_skill_at(iron_skill, player.global_position)
	var hp0: float = player.hp
	player.take_damage(20.0)
	_check("shield halves damage", absf((hp0 - player.hp) - 10.0) < 0.5, "lost=%.0f" % (hp0 - player.hp))

	# ③b Buff/Debuff 图标列表（策划 §8.1 左上）：图标随 buff 增减、tooltip 剩余时间、到期移除
	_main._refresh_buff_icons(0.0)
	_check("buff row exists", _main._buff_row != null, "")
	_check("buff icon for shield", _main._buff_icons.has("buff.shield"), str(_main._buff_icons.keys()))
	var shield_icon: PanelContainer = _main._buff_icons.get("buff.shield", null)
	_check("buff tooltip shows remaining", shield_icon != null and shield_icon.tooltip_text.contains("剩余"), shield_icon.tooltip_text if shield_icon != null else "")
	player._warm_tea_bonus = 5.0
	player._warm_tea_duration = 300.0
	player._warm_tea_timer = 300.0
	player._active_set_buff = {"id": "buff.armor_set.iron", "name": "铁壁", "description": "4 件套：受击后 1 秒内受到的下次伤害 -20%", "effect": "guard", "duration": 1.0, "icon_color": "#c8b08a"}
	_main._refresh_buff_icons(0.0)
	_check("buff icon for warm tea", _main._buff_icons.has("buff.warm_tea"), str(_main._buff_icons.keys()))
	_check("buff icon for armor set", _main._buff_icons.has("buff.armor_set.iron"), "")
	_check("buff icon count", _main._buff_icons.size() == 3, "count=%d" % _main._buff_icons.size())
	_check("buff row visible", _main._buff_row.visible, "")
	var warm_icon: PanelContainer = _main._buff_icons.get("buff.warm_tea", null)
	_check("buff icon short label", warm_icon != null and (warm_icon.get_child(0) as Label).text == "暖", "")
	var warm_corner: Label = warm_icon.get_node_or_null("Corner") as Label
	_check("buff icon countdown minutes", warm_corner != null and warm_corner.text == "5m", warm_corner.text if warm_corner != null else "")
	player._warm_tea_timer = 5.0
	_main._refresh_buff_icons(0.0)
	_check("buff icon countdown updates", warm_corner != null and warm_corner.text == "5s", warm_corner.text if warm_corner != null else "")
	var set_icon: PanelContainer = _main._buff_icons.get("buff.armor_set.iron", null)
	_check("permanent buff no countdown", set_icon != null and set_icon.get_node_or_null("Corner") == null, "")
	# 到期自动移除：暖茶计时归零后下一帧刷新即消失
	player._warm_tea_timer = 0.05
	for i in 20:
		await get_tree().physics_frame
	_main._refresh_buff_icons(0.0)
	_check("buff icon expires with timer", not _main._buff_icons.has("buff.warm_tea"), str(_main._buff_icons.keys()))
	# 清空全部增益 → 图标行隐藏
	player._shield_timer = 0.0
	player._active_set_buff = {}
	_main._refresh_buff_icons(0.0)
	_check("buff icons cleared", _main._buff_icons.is_empty() and not _main._buff_row.visible, "count=%d" % _main._buff_icons.size())

	# ③c Debuff 通用容器（buffs JSON 负向状态）：施加/图标/负向标记/移除/到期
	_check("debuff data resolvable", DataRegistry.get_buff("buff.bleeding") is Dictionary, "")
	_check("unknown debuff rejected", not player.apply_debuff("buff.not_exist"), "")
	_check("debuff applied", player.apply_debuff("buff.bleeding") and player.has_debuff("buff.bleeding"), "")
	_main._refresh_buff_icons(0.0)
	_check("debuff icon shown", _main._buff_icons.has("buff.bleeding"), str(_main._buff_icons.keys()))
	var debuff_icon: PanelContainer = _main._buff_icons.get("buff.bleeding", null)
	_check("debuff tooltip countdown", debuff_icon != null and debuff_icon.tooltip_text.contains("流血") and debuff_icon.tooltip_text.contains("剩余"), debuff_icon.tooltip_text if debuff_icon != null else "")
	var debuff_corner: Label = debuff_icon.get_node_or_null("Corner") as Label
	_check("debuff countdown label", debuff_corner != null and debuff_corner.text == "10s", debuff_corner.text if debuff_corner != null else "")
	var debuff_entry: Dictionary = {}
	for b in player.get_active_buffs():
		if str((b as Dictionary).get("id", "")) == "buff.bleeding":
			debuff_entry = b
	_check("debuff entry marked negative", bool(debuff_entry.get("negative", false)), str(debuff_entry))
	_check("debuff duration from data", is_equal_approx(float(debuff_entry.get("remaining", 0.0)), 10.0), str(debuff_entry.get("remaining", 0.0)))
	player.remove_debuff("buff.bleeding")
	_main._refresh_buff_icons(0.0)
	_check("debuff removed", not player.has_debuff("buff.bleeding") and not _main._buff_icons.has("buff.bleeding"), "")
	# 到期自动移除（短时长注入）
	player.apply_debuff("buff.bleeding", 0.05)
	for i in 20:
		await get_tree().physics_frame
	_main._refresh_buff_icons(0.0)
	_check("debuff expires with timer", not player.has_debuff("buff.bleeding") and _main._buff_icons.is_empty(), str(_main._buff_icons.keys()))

	# ③d 环境负面效果（worldgen.environment.default）：严寒失温 / 酷热中暑 + 减速 + DoT 结算
	_check("environment config resolvable", DataRegistry.get_data("worldgen", "worldgen.environment.default") is Dictionary, "")
	player.clear_debuffs()
	player.weather_speed_mult = 1.0
	var base_mult: float = player.get_move_speed_multiplier()
	player.environment_temperature = -20.0
	player._apply_temperature_damage(0.1)
	_main._refresh_buff_icons(0.0)
	_check("cold debuff applied", player.has_debuff("buff.cold") and _main._buff_icons.has("buff.cold"), str(_main._buff_icons.keys()))
	_check("cold debuff slows movement", absf(player.get_move_speed_multiplier() - base_mult * 0.9) < 0.001, "%.3f vs %.3f" % [player.get_move_speed_multiplier(), base_mult * 0.9])
	player.environment_temperature = 60.0
	player._apply_temperature_damage(0.1)
	_main._refresh_buff_icons(0.0)
	_check("heat debuff applied", player.has_debuff("buff.heatstroke") and _main._buff_icons.has("buff.heatstroke"), str(_main._buff_icons.keys()))
	player.clear_debuffs()
	# DoT：中毒每秒 -1 生命（buffs JSON effects.hp_regen）
	var hp_before_tick: float = player.hp
	player.apply_debuff("buff.poison")
	player._update_debuffs(1.01)
	_check("debuff dot ticks hp loss", is_equal_approx(hp_before_tick - player.hp, 1.0), "hp %.1f→%.1f" % [hp_before_tick, player.hp])
	player.clear_debuffs()
	_main._refresh_buff_icons(0.0)

	# ④ 天赋面板：展示型（开局随机 + 学习的都显示，格子无学习按钮）
	_main.talent_ui.open()
	_check("talent ui opens", _main.talent_ui.is_open(), "")
	_check("talent title shows count", _main.talent_ui._title_label.text == "天赋 (%d)" % player.talents.size(), _main.talent_ui._title_label.text)
	var learn_btns: int = 0
	for node in _main.talent_ui._grid.get_children():
		if node is Button and (node as Button).text == "学习":
			learn_btns += 1
	_check("no learn buttons in talent panel", learn_btns == 0, "learn_btns=%d" % learn_btns)
	_main.talent_ui.close()
	_check("talent ui closes", not _main.talent_ui.is_open(), "")

	# ⑤ 角色数据面板：文本包含属性与已学天赋
	_main.character_ui.open()
	_main.character_ui.refresh()
	var char_text: String = _main.character_ui._attr_label.text
	_check("character panel shows attrs", char_text.contains("力量") and char_text.contains("护甲"), "")
	_check("character panel shows talents", _main.character_ui._talent_label.text.contains("大力") or _main.character_ui._talent_label.text.contains("、"), _main.character_ui._talent_label.text)
	_main.character_ui.close()

	# ⑤b 背包/快捷栏新 UI：正方形格子、10 列对齐、无重复快捷栏、图标跟随、跨栏拖放
	var inv_ui: InventoryUI3D = _main.inventory_ui
	inv_ui.open()
	await get_tree().process_frame
	_check("inventory has tabs", inv_ui._tab_buttons.size() == 5, "tabs=%d" % inv_ui._tab_buttons.size())
	_check("inventory grid 10 columns", inv_ui._grid.columns == 10, "cols=%d" % inv_ui._grid.columns)
	var hotbar_slot: Button = _main._hotbar_cells[0] as Button
	_check("hotbar slots square", hotbar_slot.custom_minimum_size == Vector2(64, 64), str(hotbar_slot.custom_minimum_size))
	_check("grid cell matches hotbar", (inv_ui._cells[0] as Button).custom_minimum_size == hotbar_slot.custom_minimum_size, "")
	_check("hotbar registered for drag", inv_ui._hotbar_cells.size() == 10, "count=%d" % inv_ui._hotbar_cells.size())
	# 命中测试 + 列对齐（真实鼠标拖放依赖这两点）
	var grid_rect: Rect2 = (inv_ui._cells[0] as Control).get_global_rect()
	var hb_rect: Rect2 = (hotbar_slot as Control).get_global_rect()
	var grid_hit: Dictionary = inv_ui._slot_at(grid_rect.get_center())
	_check("hit test grid slot", int(grid_hit.get("index", -1)) == 0 and not bool(grid_hit.get("hotbar", true)), str(grid_hit))
	var hb_hit: Dictionary = inv_ui._slot_at(hb_rect.get_center())
	_check("hit test hotbar slot", int(hb_hit.get("index", -1)) == 0 and bool(hb_hit.get("hotbar", false)), str(hb_hit))
	_check("grid column aligned with hotbar", is_equal_approx(grid_rect.position.x, hb_rect.position.x), "grid=%.1f hotbar=%.1f" % [grid_rect.position.x, hb_rect.position.x])
	# 找空格放入测试物品 ×3
	var slot_a: int = -1
	var slot_b: int = -1
	for i in player.inv.inventory.size():
		if player.inv.inventory[i] == null:
			if slot_a == -1:
				slot_a = i
			elif slot_b == -1:
				slot_b = i
				break
	player.inv.inventory[slot_a] = {"id": "test.t_item", "name": "测试物", "category": "misc", "max_stack": 99, "quantity": 3}
	player.inv.changed()
	inv_ui.refresh()
	var icon_view: ItemIconView = inv_ui._cells[slot_a].get_node("Icon") as ItemIconView
	_check("cell shows procedural icon", icon_view.item_id == "test.t_item", icon_view.item_id)
	# 左键拖拽：slot_a（×3）拾起 → 清空 → 拖到底部快捷栏（bug 修复回归）
	inv_ui._on_cell_gui_input(_make_left_down(), slot_a, false)
	_check("left drag picks whole stack", not inv_ui._held_item.is_empty() and int(inv_ui._held_item.get("quantity", 0)) == 3, "held=%s" % str(inv_ui._held_item.get("quantity", 0)))
	_check("drag ghost follows cursor", inv_ui._ghost.visible, "")
	_check("source slot cleared on pickup", player.inv.inventory[slot_a] == null, "")
	var hb_idx: int = 9
	inv_ui._on_cell_gui_input(_make_left_up(), hb_idx, true)
	_check("drop into hotbar works", player.inv.hotbar[hb_idx] is Dictionary and int(player.inv.hotbar[hb_idx].get("quantity", 0)) == 3 and inv_ui._held_item.is_empty(), str(player.inv.hotbar[hb_idx]))
	var hb_icon: ItemIconView = (inv_ui._hotbar_cells[hb_idx] as Button).get_node("Icon") as ItemIconView
	_check("hotbar icon updated", hb_icon.item_id == "test.t_item" and hb_icon.visible, hb_icon.item_id)
	_check("drag ghost hidden after drop", not inv_ui._ghost.visible, "")
	# 从快捷栏拖回背包
	inv_ui._on_cell_gui_input(_make_left_down(), hb_idx, true)
	inv_ui._on_cell_gui_input(_make_left_up(), slot_b, false)
	_check("hotbar to grid drop works", player.inv.hotbar[hb_idx] == null and int(player.inv.inventory[slot_b].get("quantity", 0)) == 3, "")
	# 右键单选：右键拾 1 → 手持 1，格余 2
	inv_ui._on_cell_gui_input(_make_right_down(), slot_b, false)
	_check("right click picks one", int(inv_ui._held_item.get("quantity", 0)) == 1 and int(player.inv.inventory[slot_b].get("quantity", 0)) == 2, "")
	# 右键放回：持 1 放回同类格 → 格 3、手清空
	inv_ui._on_cell_right(slot_b, false)
	_check("right click deposits one", int(player.inv.inventory[slot_b].get("quantity", 0)) == 3 and inv_ui._held_item.is_empty(), "")
	# 分页过滤：武器页下非武器格灰化
	inv_ui._current_tab = "weapon"
	inv_ui.refresh()
	_check("tab filter greys non-weapon", (inv_ui._cells[slot_b].modulate.a < 0.9), str(inv_ui._cells[slot_b].modulate))
	inv_ui._current_tab = "all"
	inv_ui.refresh()
	inv_ui.close()

	# ⑥ 面板互斥：走真实键位流程（_input → _close_all_panels）
	_main.inventory_ui.open()
	var ev: InputEventKey = InputEventKey.new()
	ev.physical_keycode = KEY_J
	ev.keycode = KEY_J
	ev.pressed = true
	Input.parse_input_event(ev)
	await get_tree().process_frame
	_check("panels mutually exclusive", _main.talent_ui.is_open() and not _main.inventory_ui.is_open(), "")
	_main.talent_ui.close()

	# ⑦ 存档含天赋：F5 保存 → 修改 → 读档恢复
	player.talents.clear()
	player._recalc_talent_bonus()
	player.learn_talent(DataRegistry.get_talent("talent.core.strong"))
	player.learn_talent(DataRegistry.get_talent("talent.core.toughness"))
	_main._save_game()
	player.talents.clear()
	player._recalc_talent_bonus()
	_main._load_game()
	_check("talents persist via save", player.has_talent("talent.core.strong") and player.has_talent("talent.core.toughness"), "count=%d" % player.talents.size())
	_check("max_hp restored from talents", player.max_hp == Player3D.PLAYER_MAX_HP + 15.0, "max=%.0f" % player.max_hp)

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

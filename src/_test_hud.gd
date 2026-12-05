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

	# ⑤b 背包 2D 化：分页/图标/拖拽/右键单选（用独立测试物品控制数量，不受初始物资堆叠影响）
	var inv_ui: InventoryUI3D = _main.inventory_ui
	inv_ui.open()
	_check("inventory has tabs", inv_ui._tab_buttons.size() == 5, "tabs=%d" % inv_ui._tab_buttons.size())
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
	var icon_rect: TextureRect = inv_ui._cells[slot_a].get_node("Icon") as TextureRect
	_check("cell shows icon", icon_rect.texture != null, "")
	# 左键拖拽：slot_a（×3）拾起 → 清空 → 放到 slot_b → 恢复
	inv_ui._on_cell_gui_input(_make_left_down(), slot_a, false)
	_check("left drag picks whole stack", not inv_ui._held_item.is_empty() and int(inv_ui._held_item.get("quantity", 0)) == 3, "held=%s" % str(inv_ui._held_item.get("quantity", 0)))
	_check("source slot cleared on pickup", player.inv.inventory[slot_a] == null, "")
	inv_ui._on_cell_gui_input(_make_left_up(), slot_b, false)
	_check("drop restores stack", int(player.inv.inventory[slot_b].get("quantity", 0)) == 3 and inv_ui._held_item.is_empty(), "")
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

extends Node

# 背包过滤重构 headless 集成测试（方案A 原位 + 方案C 一键整理）
# 运行：godot --headless --path src res://_test_filter.tscn
# 任一断言失败退出码 1

var _pass: int = 0
var _fail: int = 0

func _ready() -> void:
	await get_tree().process_frame
	_test_inplace_identity()
	_test_filter_visibility()
	_test_drag_under_filter()
	_test_sort()
	await get_tree().process_frame
	print("RESULT: %d PASS, %d FAIL" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("  [FAIL] ", msg)

func _make_player() -> Player:
	var p: Player = Player.new()
	p.inventory = []
	p.inventory.resize(100)
	p.hotbar = []
	p.hotbar.resize(10)
	return p

func _item(id: String) -> Dictionary:
	if id.begins_with("skill."):
		return DataRegistry.get_skill(id).duplicate(true)
	if id.begins_with("tool."):
		return DataRegistry.get_data("tools", id).duplicate(true)
	return DataRegistry.get_item(id).duplicate(true)

func _deploy(ui: InventoryUI, p: Player) -> void:
	# 部署 武器(0)/技能(1)/工具(2)/食物(3)/材料(4)，其余留空
	p.inventory[0] = _item("tool.sword.iron");    p.inventory[0]["quantity"] = 1
	p.inventory[1] = _item("skill.core.harvest"); p.inventory[1]["quantity"] = 1
	p.inventory[2] = _item("tool.axe.stone");     p.inventory[2]["quantity"] = 1
	p.inventory[3] = _item("item.fruit");         p.inventory[3]["quantity"] = 5
	p.inventory[4] = _item("item.wood");          p.inventory[4]["quantity"] = 9

func _test_inplace_identity() -> void:
	print("[方案A 原位恒等]")
	var ui: InventoryUI = InventoryUI.new()
	add_child(ui)
	var p: Player = _make_player()
	ui._player = p
	_deploy(ui, p)
	# 任意 tab 下 _inv_index 恒等（cell→cell），位置不跳变
	for tab in ["all", "weapon", "skill", "tool", "food"]:
		ui._current_filter = tab
		for c in range(10):
			_check(ui._inv_index(10 + c) == c, "tab=%s cell=%d 恒等 → %d" % [tab, c, ui._inv_index(10 + c)])
	# 快捷栏恒为 -1
	_check(ui._inv_index(3) == -1, "快捷栏 es -1")
	ui.free()

func _test_filter_visibility() -> void:
	print("[过滤可见性]")
	var ui: InventoryUI = InventoryUI.new()
	add_child(ui)
	var p: Player = _make_player()
	ui._player = p
	_deploy(ui, p)
	ui._current_filter = "weapon"
	_check(ui._item_matches_filter(p.inventory[0]), "武器命中")
	_check(not ui._item_matches_filter(p.inventory[1]), "技能未命中")
	_check(not ui._is_filtered_visible(p.inventory[1]), "技能灰化")
	_check(ui._is_filtered_visible(p.inventory[0]), "武器高亮")
	ui._current_filter = "skill"
	_check(ui._item_matches_filter(p.inventory[1]), "技能命中")
	ui._current_filter = "tool"
	_check(ui._item_matches_filter(p.inventory[2]), "工具命中")
	ui._current_filter = "food"
	_check(ui._item_matches_filter(p.inventory[3]), "食物命中")
	ui._current_filter = "all"
	for c in range(5):
		_check(ui._is_filtered_visible(p.inventory[c]), "全部 tab cell %d 高亮" % c)
	# 材料仅「全部」显示
	ui._current_filter = "weapon"
	_check(not ui._item_matches_filter(p.inventory[4]), "材料在任何过滤 tab 不命中")
	ui._current_filter = "all"
	_check(ui._is_filtered_visible(p.inventory[4]), "材料在全部 tab 显示")
	ui.free()

func _test_drag_under_filter() -> void:
	print("[过滤 tab 下拖拽（位置稳定）]")
	var ui: InventoryUI = InventoryUI.new()
	add_child(ui)
	var p: Player = _make_player()
	ui._player = p
	_deploy(ui, p)
	ui._current_filter = "skill"
	ui._refresh_display()
	# 在技能 tab 下整组拾起技能（其真实索引=1，不应因过滤而偏移）
	var idx: int = 10 + 1
	var item = ui._get_item_at(idx)
	_check(String(item.get("id", "")) == "skill.core.harvest", "过滤 tab 下 get_item_at 仍指回真实格1")
	ui._pickup_all(idx)
	_check(p.inventory[1] == null, "拾起后真实格1已空")
	# 放回原位
	ui._return_to_source()
	_check(String(p.inventory[1].get("id", "")) == "skill.core.harvest", "放回原位格1")
	ui.free()

func _test_sort() -> void:
	print("[方案C 一键整理]")
	var ui: InventoryUI = InventoryUI.new()
	add_child(ui)
	var p: Player = _make_player()
	ui._player = p
	# 乱序 + 空格：武器放格5、工具放格0、食物放格2、技能放格7、材料放格1
	p.inventory[5] = _item("tool.sword.iron"); p.inventory[5]["quantity"] = 1  # weapon
	p.inventory[0] = _item("tool.axe.stone");  p.inventory[0]["quantity"] = 1  # tool
	p.inventory[2] = _item("item.fruit");      p.inventory[2]["quantity"] = 5  # food
	p.inventory[7] = _item("skill.core.harvest"); p.inventory[7]["quantity"] = 1 # skill
	p.inventory[1] = _item("item.wood");       p.inventory[1]["quantity"] = 9  # material
	ui._on_sort_pressed()
	# 排序顺序：weapon(0) → skill(1) → tool(2) → food(3) → 其他(4)
	_check(String(p.inventory[0].get("id", "")) == "tool.sword.iron", "格0 = 武器")
	_check(String(p.inventory[1].get("id", "")) == "skill.core.harvest", "格1 = 技能")
	_check(String(p.inventory[2].get("id", "")) == "tool.axe.stone", "格2 = 工具")
	_check(String(p.inventory[3].get("id", "")) == "item.fruit", "格3 = 食物")
	_check(String(p.inventory[4].get("id", "")) == "item.wood", "格4 = 材料")
	_check(p.inventory[5] == null and p.inventory[7] == null, "其余格子清空")
	_check(str(p.inventory[3].get("quantity", 0)) == "5", "数量保留")
	ui.free()

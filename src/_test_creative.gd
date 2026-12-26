extends Node
## 创造模式回归（§12.4）：世界标记、无伤害、瞬移、免费制作/建造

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
	for i in 3:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT creative fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# 直接注入世界元数据（不写存档）
	GameManager.current_world_meta = {"creative_mode": true, "difficulty": 1}
	_check("creative flag readable", GameManager.is_creative())
	_main = Main3D.new()
	add_child(_main)
	for i in 6:
		await get_tree().process_frame
	var player: Player3D = _main.player
	_check("player enters creative mode", player.creative_mode)
	# 无伤害
	var hp_before: float = player.hp
	player.take_damage(30.0)
	_check("creative player takes no damage", is_equal_approx(player.hp, hp_before),
		"%.0f→%.0f" % [hp_before, player.hp])
	# 瞬移
	var target: Vector3 = Vector3(40, 0, 40)
	target.y = _main.terrain_world.get_height(target.x, target.z)
	player.teleport_to(target)
	_check("creative teleport", player.global_position.distance_to(target) < 0.6,
		"dist=%.2f" % player.global_position.distance_to(target))
	# 创造模式：制作面板直接显示全部配方（不依赖附近制作站）；建造面板直接显示全部建筑
	_main.crafting_ui.open()
	var all_recipe_count: int = _main.crafting_ui._recipes.size()
	var has_workbench_recipe: bool = false
	for rv in _main.crafting_ui._recipes:
		if rv is Dictionary and str((rv as Dictionary).get("result", {}).get("id", "")) == "tool.sword.abyss":
			has_workbench_recipe = true
	_check("creative crafting panel shows all recipes without nearby stations", all_recipe_count >= 420 and has_workbench_recipe,
		"recipes=%d workbench_recipe=%s" % [all_recipe_count, str(has_workbench_recipe)])
	# 制造面板过滤页签：面板固定居中（左右边距相同），页签过多自动换行不撑宽
	await get_tree().process_frame
	await get_tree().process_frame
	var craft_ui: CraftingUI3D = _main.crafting_ui
	var vp_w: float = craft_ui.get_viewport().get_visible_rect().size.x
	var panel_rect: Rect2 = craft_ui._panel.get_global_rect()
	_check("creative crafting panel fixed centered width", craft_ui._tab_row is HFlowContainer
		and absf(panel_rect.position.x - (vp_w - panel_rect.end.x)) <= 1.0
		and absf(panel_rect.size.x - 1240.0) <= 1.0,
		"rect=%s vp_w=%.0f" % [str(panel_rect), vp_w])
	for fi in 24:
		craft_ui._recipes.append({"recipe_type": "recipe_type.fake_%d" % fi, "result": {"id": "item.fake"}})
	craft_ui._build_tabs()
	for i in 3:
		await get_tree().process_frame
	var tab_rows: Dictionary = {}
	for key in craft_ui._tab_buttons:
		var tab_btn: Button = craft_ui._tab_buttons[key] as Button
		tab_rows[int(round(tab_btn.get_global_rect().position.y))] = true
	var wrapped_rect: Rect2 = craft_ui._panel.get_global_rect()
	_check("crafting filter tabs wrap when too many", craft_ui._tab_row is HFlowContainer and tab_rows.size() >= 2,
		"rows=%d tabs=%d" % [tab_rows.size(), craft_ui._tab_buttons.size()])
	_check("wrapped crafting filter tabs keep panel centered fixed",
		absf(wrapped_rect.position.x - (vp_w - wrapped_rect.end.x)) <= 1.0
		and absf(wrapped_rect.size.x - 1240.0) <= 1.0,
		"rect=%s vp_w=%.0f" % [str(wrapped_rect), vp_w])
	craft_ui.refresh()
	_main._close_all_panels()
	_main._set_build_mode(true)
	await get_tree().process_frame
	var all_building_count: int = DataRegistry.get_all("buildings").size()
	var build_cell_count: int = _main._build_buttons_box.get_child_count()
	_check("creative build panel shows all buildings", build_cell_count == all_building_count and build_cell_count >= 79
		and _main._build_tab == "all",
		"buildings=%d cells=%d tab=%s" % [all_building_count, build_cell_count, _main._build_tab])
	_main._set_build_mode(false)
	# 免费制作（无材料也成功）
	var recipe = DataRegistry.get_recipe("recipe.abyss_shard")
	_check("recipe loaded", recipe is Dictionary)
	if recipe is Dictionary:
		var before: int = player.inv.count_item("item.abyss_crystal")
		_main.crafting_ui._on_craft_pressed(recipe)
		var after: int = player.inv.count_item("item.abyss_crystal")
		_check("creative craft skips materials", after == before + 1, "%d→%d" % [before, after])
	# 免费建造（无材料）
	var building = DataRegistry.get_data("buildings", "building.campfire")
	_check("campfire building loaded", building is Dictionary)
	if building is Dictionary:
		var placed_before: int = get_tree().get_nodes_in_group("buildings3d").size()
		var pos: Vector3 = player.global_position + Vector3(2, 0, 0)
		var ok: bool = _main.try_place_building(building, pos)
		var placed_after: int = get_tree().get_nodes_in_group("buildings3d").size()
		_check("creative build skips materials", ok and placed_after >= placed_before,
			"%d→%d" % [placed_before, placed_after])
	# 调试面板开关：关闭后恢复常规消耗
	_check("debug panel has creative toggle", _main._creative_check != null)
	_main._set_creative_mode(false)
	_check("toggle off clears creative flag", not GameManager.is_creative() and not player.creative_mode)
	_check("toggle syncs checkbox", _main._creative_check != null and not _main._creative_check.button_pressed)
	player.add_item("item.wood", 2)
	var wood_before: int = player.get_item_count("item.wood")
	var consumed: bool = player.consume_item("item.wood", 1)
	_check("non-creative consumes item", consumed and player.get_item_count("item.wood") == wood_before - 1,
		"%d→%d" % [wood_before, player.get_item_count("item.wood")])
	# 创意模式：手持工具不掉耐久、状态条不衰减、能量回满、物品不消耗
	_main._set_creative_mode(true)
	_check("toggle on sets creative flag", GameManager.is_creative() and player.creative_mode)
	_check("toggle on refills energy", is_equal_approx(player.energy, Player3D.ENERGY_MAX),
		"energy=%.0f" % player.energy)
	var tool_data = DataRegistry.get_data("tools", "tool.pickaxe.stone")
	var tool_item: Dictionary = {}
	if tool_data is Dictionary:
		tool_item = (tool_data as Dictionary).duplicate(true)
		tool_item["id"] = "tool.pickaxe.stone"
		tool_item["quantity"] = 1
		tool_item["durability"] = 50
		player.inv.hotbar[0] = tool_item
		player.inv.hotbar_index = 0
		player._consume_durability()
		_check("creative keeps tool durability", int(tool_item.get("durability", 0)) == 50,
			"durability=%d" % int(tool_item.get("durability", -1)))
	var wood_free: int = player.get_item_count("item.wood")
	_check("creative consume_item is free", player.consume_item("item.wood", 1)
		and player.get_item_count("item.wood") == wood_free, "%d→%d" % [wood_free, player.get_item_count("item.wood")])
	_check("creative has_materials always true", player.has_materials([{"id": "item.missing_xyz", "count": 99}]))
	player.hunger = 40.0
	player.thirst = 40.0
	player._update_status(60.0)
	_check("creative keeps status bars", is_equal_approx(player.hunger, 100.0) and is_equal_approx(player.thirst, 100.0),
		"hunger=%.0f thirst=%.0f" % [player.hunger, player.thirst])
	# 关闭后耐久/状态恢复消耗，且受击重新生效
	_main._set_creative_mode(false)
	if not tool_item.is_empty():
		player._consume_durability()
		_check("non-creative consumes durability", int(tool_item.get("durability", 0)) == 49,
			"durability=%d" % int(tool_item.get("durability", -1)))
	player.hunger = 40.0
	player._update_status(60.0)
	_check("non-creative drains hunger", player.hunger < 40.0, "hunger=%.1f" % player.hunger)
	# 非创造模式恢复伤害
	player.creative_mode = false
	var hp2: float = player.hp
	player.take_damage(10.0)
	_check("non-creative takes damage", player.hp < hp2, "%.0f→%.0f" % [hp2, player.hp])

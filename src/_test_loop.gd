extends Node
## 临时校验脚本（用后删除）：Phase 5 核心循环——采集→建造→耕作→收获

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
	var world: TerrainWorld = _main.terrain_world

	# ① 采集：装备石斧 → 攻击 2m 外的树 → 走近砍倒 → 木头入包
	var tree_data: Dictionary = DataRegistry.get_data("objects", "object.tree.oak")
	var wood_before: int = player.get_item_count("item.wood")
	var pos: Vector3 = player.global_position + Vector3(2.0, 0, 0)
	var tree: WorldProp = WorldProp.new()
	tree.setup_object(tree_data, WorldProp.Kind.TREE)
	tree.prop_destroyed.connect(_main._on_prop_destroyed)
	_main.add_child(tree)
	tree.global_position = Vector3(pos.x, world.get_height(pos.x, pos.z), pos.z)
	# 装备石斧（V4.0 工具门控：空手不能砍树）
	var axe_slot: int = -1
	for i in player.inv.inventory.size():
		if player.inv.inventory[i] is Dictionary and str(player.inv.inventory[i].get("id", "")) == "tool.axe.stone":
			var item: Dictionary = player.inv.pickup_slot(i, false)
			player.inv.place_slot(item, 5, true)
			axe_slot = 5
			break
	_check("axe equipped", axe_slot == 5, "")
	player.inv.hotbar_index = axe_slot
	player.set_attack_target(tree)
	# 传送到树旁（悬崖地形下自动寻路可能被崖壁阻挡）
	var tree_pos: Vector3 = tree.global_position
	player.global_position = tree_pos + Vector3(1.2, 0.3, 0)
	player.velocity = Vector3.ZERO
	var destroyed: bool = false
	for i in 1200:
		await get_tree().physics_frame
		if not is_instance_valid(tree) or tree.destroyed:
			destroyed = true
			break
	_check("chop tree destroyed", destroyed, "hp=%.0f" % (tree.hp if is_instance_valid(tree) else 0.0))
	await get_tree().process_frame
	var wood_after: int = player.get_item_count("item.wood")
	_check("wood gained from tree", wood_after > wood_before, "%d→%d" % [wood_before, wood_after])

	# ② 建造：篝火（数据 material_cost 校验 + 扣除 + 实体化）
	player.add_item("item.wood", 8)
	player.add_item("item.stone", 3)
	var wood_p: int = player.get_item_count("item.wood")
	var fire_data: Dictionary = DataRegistry.get_data("buildings", "building.campfire")
	var fire_pos: Vector3 = player.global_position + Vector3(1.5, 0, 1.5)
	var ok_place: bool = _main.try_place_building(fire_data, fire_pos)
	_check("campfire placed", ok_place and get_tree().get_nodes_in_group("buildings3d").size() > 0, "")
	_check("materials deducted", player.get_item_count("item.wood") == wood_p - 8, "%d→%d" % [wood_p, player.get_item_count("item.wood")])

	# ③ 材料不足拒绝
	var poor: Dictionary = {"id": "test.expensive", "name": "测试", "material_cost": [{"id": "item.wood", "count": 999}], "max_placed": 99}
	_check("insufficient materials rejected", not _main.try_place_building(poor, player.global_position), "")

	# ④ 耕作：开垦 → 播种 → 加速生长 → 收获入包
	var plot: WorldProp = _main.create_farm_plot(player.global_position + Vector3(-1.5, 0, 1.5))
	_check("farm plot created", is_instance_valid(plot) and plot.kind == WorldProp.Kind.PLOT, "")
	var seeds_before: int = player.get_item_count("item.carrot_seed")
	var planted: bool = _main.try_plant_seed(plot, "item.carrot_seed")
	_check("seed planted", planted and plot.kind == WorldProp.Kind.CROP and plot.is_planted, "")
	_check("seed consumed", player.get_item_count("item.carrot_seed") == seeds_before - 1, "")
	_check("crop not mature yet", not plot.is_mature, "")
	# 加速时间流（生长也随 game_time_scale）
	GameManager.game_time_scale = 80.0
	for i in 900:
		await get_tree().physics_frame
		if plot.is_mature:
			break
	_check("crop matured over time", plot.is_mature, "progress=%.0f/%.0f" % [plot.growth_progress, plot.growth_time])
	var carrot_before: int = player.get_item_count("item.carrot")
	_main._harvest_crop(plot)
	var carrot_after: int = player.get_item_count("item.carrot")
	_check("harvest yields carrot", carrot_after > carrot_before, "%d→%d" % [carrot_before, carrot_after])
	_check("plot reusable after harvest", plot.kind == WorldProp.Kind.PLOT and not plot.is_planted, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

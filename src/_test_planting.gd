extends Node
## 回归测试：手持放置物/种子虚影与放置种植、植物分阶段掉落、橡树种子闭环、制作/建造去重

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("planting")
	SaveSystem.save_character({
		"char_id": "char_plant_test", "name": "种植测试", "created_at": 1,
		"appearance": {}, "attributes": {}, "skills": [],
	})
	SaveSystem.save_world_meta("world_plant_test", {
		"world_name": "种植测试世界", "seed": 7, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character("char_plant_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_plant_test")
	GameManager.current_world_meta["world_id"] = "world_plant_test"
	GameManager.current_world_meta["creative_mode"] = true
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	await _run_checks()


func _set_hotbar_item(slot: int, item_id: String, quantity: int) -> void:
	var data: Dictionary = DataRegistry.get_item(item_id)
	var item: Dictionary = data.duplicate(true) if data is Dictionary else {"id": item_id, "name": item_id}
	item["quantity"] = quantity
	_main.player.inv.hotbar[slot] = item
	_main.player.inv.hotbar_index = slot
	_main.player.hotbar_changed.emit(slot)


func _find_free_ground() -> Vector3:
	var player: Player3D = _main.player
	var origin: Vector3 = player.global_position
	for radius in range(3, 14):
		for angle_deg in range(0, 360, 20):
			var angle: float = deg_to_rad(float(angle_deg))
			var x: float = floorf(origin.x + cos(angle) * float(radius)) + 0.5
			var z: float = floorf(origin.z + sin(angle) * float(radius)) + 0.5
			var pos: Vector3 = Vector3(x, _main.terrain_world.get_height(x, z), z)
			if _main._can_place_at(pos, {"size": [1, 1]}, 0.0):
				return pos
	return Vector3.ZERO


func _run_checks() -> void:
	var player: Player3D = _main.player
	for group in ["world_props", "buildings3d", "npc3d", "placed_items3d"]:
		for node in get_tree().get_nodes_in_group(group):
			node.queue_free()
	await get_tree().process_frame

	# ① 数据：橡树种子 / 橡树植物阶段 / 原橡树掉落
	var oak_seed = DataRegistry.get_item("item.oak_seed")
	_check("oak seed item exists", oak_seed is Dictionary, "")
	var oak_plant = DataRegistry.get_data("plants", "plant.tree.oak")
	_check("oak plant exists", oak_plant is Dictionary, "")
	_check("oak has 3 stages", oak_plant is Dictionary and (oak_plant.get("stage_defs", []) as Array).size() == 3,
		"stages=%d" % ((oak_plant.get("stage_defs", []) as Array).size() if oak_plant is Dictionary else -1))
	var stage_defs: Array = oak_plant.get("stage_defs", []) if oak_plant is Dictionary else []
	var stage1_drops: Array = (stage_defs[1] as Dictionary).get("drops", []) if stage_defs.size() > 1 else []
	var stage2_drops: Array = (stage_defs[2] as Dictionary).get("drops", []) if stage_defs.size() > 2 else []
	_check("stage1 yields wood", _drops_has(stage1_drops, "item.wood"), str(stage1_drops))
	_check("stage2 yields oak seed", _drops_has(stage2_drops, "item.oak_seed"), str(stage2_drops))
	var oak_object = DataRegistry.get_data("objects", "object.tree.oak")
	var oak_drops: Array = []
	if oak_object is Dictionary:
		for it in oak_object.get("interactions", []):
			if it is Dictionary:
				oak_drops += (it as Dictionary).get("drops", [])
	_check("wild oak drops oak seed", _drops_has(oak_drops, "item.oak_seed"), str(oak_drops))
	_check("seed lookup built", _main._plant_by_seed.has("item.oak_seed"), "")

	# ② 制作面板去重：不再出现产出建筑的配方
	_main._toggle_crafting_pair()
	await get_tree().process_frame
	var building_recipes: int = 0
	for recipe in _main.crafting_ui._recipes:
		var result_v = (recipe as Dictionary).get("result", {})
		var result_id: String = str((result_v as Dictionary).get("id", "")) if result_v is Dictionary else ""
		if result_id.begins_with("building."):
			building_recipes += 1
	_check("craft list deduped buildings", building_recipes == 0, "dup=%d total=%d" % [building_recipes, _main.crafting_ui._recipes.size()])
	_main._close_all_panels()

	# ③ 手持火把：虚影 + 左键放置
	_set_hotbar_item(0, "item.torch", 2)
	await get_tree().process_frame
	_check("torch ghost active", _main._held_place_active and _main._held_place_kind == "item", _main._held_place_kind)
	var free_pos: Vector3 = _find_free_ground()
	_main._held_place_pos = free_pos
	_main._held_place_valid = true
	_main._place_held_placeable()
	await get_tree().process_frame
	var placed_count: int = get_tree().get_nodes_in_group("placed_items3d").size()
	_check("torch placed", placed_count == 1 and player.get_item_count("item.torch") == 2, "placed=%d torch=%d" % [placed_count, player.get_item_count("item.torch")])
	_main._hide_held_place_ghost()

	# ④ 手持橡树种子：幼苗虚影 + 种到地面
	_set_hotbar_item(1, "item.oak_seed", 2)
	await get_tree().process_frame
	_check("seed ghost active", _main._held_place_active and _main._held_place_kind == "seed", _main._held_place_kind)
	var plant_pos: Vector3 = _find_free_ground()
	_main._held_place_pos = plant_pos
	_main._held_place_target_plot = null
	_main._held_place_valid = true
	_main._place_held_placeable()
	await get_tree().process_frame
	var tree_crop: WorldProp = null
	for node in get_tree().get_nodes_in_group("world_props"):
		if node is WorldProp and (node as WorldProp).kind == WorldProp.Kind.CROP \
				and str((node as WorldProp).plant_data.get("id", "")) == "plant.tree.oak":
			tree_crop = node
			break
	_check("oak planted on ground", tree_crop != null and not tree_crop.planted_in_plot and player.get_item_count("item.oak_seed") == 2, "")
	if tree_crop != null:
		_check("newly planted seed is ungerminated", not tree_crop.germinated and not tree_crop.can_harvest(), "")
		tree_crop.germinated = true
		_check("sapling stage no drops", tree_crop.current_stage() == 0 and not tree_crop.can_harvest(), "stage=%d" % tree_crop.current_stage())
		# 推进到幼树阶段（35%~75%）
		tree_crop.growth_progress = tree_crop.growth_time * 0.5
		_check("young tree stage drops", tree_crop.current_stage() == 1 and tree_crop.can_harvest() and _drops_has(tree_crop.current_stage_drops(), "item.wood"), str(tree_crop.current_stage_drops()))
		# 推进到成熟阶段（>75%）
		tree_crop.growth_progress = tree_crop.growth_time * 0.9
		tree_crop.is_mature = true
		_check("mature stage drops oak seed", tree_crop.current_stage() == 2 and _drops_has(tree_crop.current_stage_drops(), "item.oak_seed"), str(tree_crop.current_stage_drops()))
		var wood_before: int = player.get_item_count("item.wood")
		var seeds_before: int = player.get_item_count("item.oak_seed")
		_main._harvest_crop(tree_crop)
		await get_tree().process_frame
		var seed_gain: int = player.get_item_count("item.oak_seed") - seeds_before
		_check("harvest mature tree yields wood + 0-4 seeds", player.get_item_count("item.wood") > wood_before
			and seed_gain >= 0 and seed_gain <= 4, "wood+%d seed+%d" % [player.get_item_count("item.wood") - wood_before, seed_gain])
		_check("planted tree removed after harvest", not is_instance_valid(tree_crop) or tree_crop.is_queued_for_deletion(), "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _drops_has(drops: Array, item_id: String) -> bool:
	for drop in drops:
		if drop is Dictionary and str((drop as Dictionary).get("id", "")) == item_id and float((drop as Dictionary).get("chance", 1.0)) > 0.0:
			return true
	return false

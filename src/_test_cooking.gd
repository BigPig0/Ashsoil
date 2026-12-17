extends Node
## P1 烹饪与炉灶回归：数据、篝火单食材烹饪、打断返还、炉灶范围制作

var _main: Main3D = null
var _player: Player3D = null
var _fire: CampfireProp = null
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
	print("RESULT cooking fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _select_item(item_id: String, quantity: int = 5) -> void:
	_player.inv.hotbar[0] = {"id": item_id, "quantity": quantity, "max_stack": 99}
	_player.inv.hotbar_index = 0


func _run_checks() -> void:
	# ① 物品/配方/建筑数据
	var data_bad: Array = []
	for iid in ["item.cooked_meat", "item.grilled_fish", "item.fish_small", "item.mushroom_soup", "item.warm_tea"]:
		if DataRegistry.get_item(str(iid)).is_empty():
			data_bad.append(str(iid))
	_check("cooking items exist", data_bad.is_empty(), str(data_bad))
	var recipe_bad: Array = []
	var expect_types: Dictionary = {
		"recipe.cooked_meat": "recipe_type.campfire",
		"recipe.grilled_fish": "recipe_type.campfire",
		"recipe.mushroom_soup": "recipe_type.cooking",
		"recipe.warm_tea": "recipe_type.cooking",
	}
	for rid in expect_types.keys():
		var recipe = DataRegistry.get_recipe(str(rid))
		if not (recipe is Dictionary) or str((recipe as Dictionary).get("recipe_type", "")) != str(expect_types[rid]):
			recipe_bad.append(str(rid))
	_check("cooking recipes and types", recipe_bad.is_empty(), str(recipe_bad))
	var stove = DataRegistry.get_data("buildings", "building.stove")
	var stove_ok: bool = stove is Dictionary and (stove as Dictionary).get("recipe_unlock", []).has("recipe_type.cooking")
	_check("stove building unlocks stove recipes", stove_ok)

	# ② 实例化主场景
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("Main3D player exists", false)
		return
	_fire = CampfireProp.new()
	_main.add_child(_fire)
	_fire.global_position = _player.global_position + Vector3(2, 0, 0)

	# ③ 篝火烹饪：生肉 → 熟肉（4s 简化为直接推进计时）
	_select_item("item.raw_meat", 5)
	var before_meat: int = _player.get_item_count("item.raw_meat")
	var started: bool = _main._try_start_campfire_cook(_fire)
	var after_start: int = _player.get_item_count("item.raw_meat")
	_check("campfire starts cooking raw meat", started and after_start == before_meat - 1, "%d→%d" % [before_meat, after_start])
	_main._cooking_timer = 0.0
	_main._update_campfire_cooking(0.016)
	_check("cooking produces cooked meat", _player.get_item_count("item.cooked_meat") >= 1,
		"cooked=%d" % _player.get_item_count("item.cooked_meat"))
	_check("cooking state cleared", _main._cooking_recipe.is_empty())

	# ④ 打断返还：开始后离开篝火
	_select_item("item.raw_meat", 5)
	var before_interrupt: int = _player.get_item_count("item.raw_meat")
	_main._try_start_campfire_cook(_fire)
	_player.global_position += Vector3(20, 0, 0)
	_main._update_campfire_cooking(0.016)
	var after_interrupt: int = _player.get_item_count("item.raw_meat")
	_check("leaving campfire refunds material", after_interrupt == before_interrupt,
		"%d→%d" % [before_interrupt, after_interrupt])
	_player.global_position -= Vector3(20, 0, 0)

	# ⑤ 炉灶范围：靠近解锁 stove + campfire，远离只剩随身制作
	var stove_data: Dictionary = DataRegistry.get_data("buildings", "building.stove")
	var stove_prop: BuildingProp = BuildingProp.new()
	stove_prop.setup(stove_data)
	_main.add_child(stove_prop)
	stove_prop.global_position = _player.global_position + Vector3(2.5, 0, 0)
	var near_types: Array = _main._get_nearby_station_types()
	_check("stove unlocks cooking recipes", near_types.has("recipe_type.cooking"), str(near_types))
	_check("stove inherits campfire recipes", near_types.has("recipe_type.campfire"), str(near_types))
	stove_prop.global_position = _player.global_position + Vector3(30, 0, 0)
	var far_types: Array = _main._get_nearby_station_types()
	_check("far from stove hides cooking recipes", not far_types.has("recipe_type.cooking"), str(far_types))

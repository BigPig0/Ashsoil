extends Node
## P1 生存循环回归：本体食物数据、植物采集对象、绷带配方、数据驱动食用、采空重生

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
	print("RESULT survival_loop fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 食物/材料数据（内容体系 §8.1）
	var berry = DataRegistry.get_item("item.berry")
	var bandage = DataRegistry.get_item("item.bandage")
	var herb = DataRegistry.get_item("item.heal_herb")
	var frost = DataRegistry.get_item("item.frost_herb")
	var food_bad: Array = []
	if not (berry is Dictionary) or int(((berry as Dictionary).get("food", {}) as Dictionary).get("hunger", 0)) != 8:
		food_bad.append("berry")
	if not (bandage is Dictionary) or int(((bandage as Dictionary).get("food", {}) as Dictionary).get("hp", 0)) != 30:
		food_bad.append("bandage")
	if not (herb is Dictionary):
		food_bad.append("heal_herb")
	if not (frost is Dictionary):
		food_bad.append("frost_herb")
	_check("food/herb items exist", food_bad.is_empty(), str(food_bad))

	# ② 采集对象 drops 引用有效物品
	var plant_expect: Dictionary = {
		"object.fiber_bush": "item.fiber",
		"object.raspberry_bush": "item.berry",
		"object.mushroom": "item.mushroom",
		"object.heal_herb": "item.heal_herb",
		"object.frost_herb": "item.frost_herb",
	}
	var plant_bad: Array = []
	for obj_id in plant_expect.keys():
		var obj = DataRegistry.get_data("objects", str(obj_id))
		if not (obj is Dictionary):
			plant_bad.append("missing:" + str(obj_id))
			continue
		var interactions: Array = (obj as Dictionary).get("interactions", [])
		var found: bool = false
		for interaction in interactions:
			for drop in (interaction as Dictionary).get("drops", []):
				if str((drop as Dictionary).get("id", "")) == str(plant_expect[obj_id]):
					found = true
		if not found:
			plant_bad.append(str(obj_id))
	_check("plant drops map to items", plant_bad.is_empty(), str(plant_bad))

	# ③ 绷带配方
	var recipe = DataRegistry.get_recipe("recipe.bandage")
	var recipe_bad: Array = []
	if not (recipe is Dictionary):
		recipe_bad.append("missing")
	else:
		var result: Dictionary = (recipe as Dictionary).get("result", {})
		if str(result.get("id", "")) != "item.bandage":
			recipe_bad.append("result")
		if str((recipe as Dictionary).get("recipe_type", "")) != "recipe_type.basic":
			recipe_bad.append("type")
	_check("bandage recipe", recipe_bad.is_empty(), str(recipe_bad))

	# ④ worldgen plants 配置
	var wg_v = DataRegistry.get_data("worldgen", "worldgen.scatter.default")
	var plants: Array = []
	if wg_v is Dictionary:
		var raw = (wg_v as Dictionary).get("plants", [])
		if raw is Array:
			plants = raw
	_check("worldgen plants config", plants.size() >= 5, str(plants.size()))

	# ⑤ 实例化主场景：植物实际生成 + 数据驱动食用 + 采空重生
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	var player: Player3D = _main.player
	if player == null:
		_check("Main3D player exists", false)
		return
	var herb_props: Array = []
	for prop in get_tree().get_nodes_in_group("world_props"):
		if prop is WorldProp and (prop as WorldProp).kind == WorldProp.Kind.HERB:
			herb_props.append(prop)
	_check("herb props scattered", herb_props.size() >= 20, str(herb_props.size()))

	# 数据驱动食用：浆果 +8 饱食
	player.hunger = 50.0
	player.consume_food(berry as Dictionary)
	_check("berry restores data-driven hunger", is_equal_approx(player.hunger, 58.0), "hunger=%.1f" % player.hunger)
	# 绷带 +30 HP
	player.hp = 40.0
	player.consume_food(bandage as Dictionary)
	_check("bandage restores data-driven hp", is_equal_approx(player.hp, 70.0), "hp=%.1f" % player.hp)

	# 徒手可采草/灌木（harvest），但不能砍树
	var sample_herb: WorldProp = null
	for prop in herb_props:
		# 只选既有回归植物（新地域可采物 cactus/seashell 不在本用例物品统计内）
		if not plant_expect.has(str(prop.object_data.get("id", ""))):
			continue
		# 优先选带保底掉落（chance≥1.0）的采集物，避免概率性空掉落造成断言抖动
		for it in prop.object_data.get("interactions", []):
			if not (it is Dictionary):
				continue
			for dr in (it as Dictionary).get("drops", []):
				if dr is Dictionary and float(dr.get("chance", 1.0)) >= 1.0:
					sample_herb = prop
					break
			if sample_herb != null:
				break
		if sample_herb != null:
			break
	if sample_herb == null:
		sample_herb = herb_props[0]
	var ctx: Dictionary = player._attack_context(sample_herb)
	var ctx_types: Array = ctx.get("attack_types", [])
	_check("bare hand can harvest herb", bool(ctx.get("ok", false)) and not ctx_types.is_empty() and str((ctx_types[0] as Dictionary).get("attack_type", "")) == "harvest", str(ctx.get("reason", "")))
	var tree_data = DataRegistry.get_data("objects", "object.tree.oak")
	var tree_prop: WorldProp = WorldProp.new()
	tree_prop.setup_object(tree_data as Dictionary, WorldProp.Kind.TREE)
	add_child(tree_prop)
	var tree_ctx: Dictionary = player._attack_context(tree_prop)
	_check("bare hand cannot chop tree", not bool(tree_ctx.get("ok", false)), str(tree_ctx.get("reason", "")))
	tree_prop.queue_free()

	# 采集一株草药：掉落入包 + 采空隐藏 + 进入重生队列
	var before_count: int = player.inv.count_item("item.heal_herb") + player.inv.count_item("item.fiber") \
		+ player.inv.count_item("item.berry") + player.inv.count_item("item.mushroom") + player.inv.count_item("item.frost_herb")
	sample_herb.hit_by_tool([{"attack_type": "harvest"}], 5.0, player)
	await get_tree().process_frame
	print("DBG herb id=", str(sample_herb.object_data.get("id")), " drops=", str(sample_herb.get_drops()),
		" destroyed=", sample_herb.destroyed, " inv_fiber=", player.inv.count_item("item.fiber"))
	var after_count: int = player.inv.count_item("item.heal_herb") + player.inv.count_item("item.fiber") \
		+ player.inv.count_item("item.berry") + player.inv.count_item("item.mushroom") + player.inv.count_item("item.frost_herb")
	_check("harvest drops into inventory", after_count > before_count, "%d→%d" % [before_count, after_count])
	_check("harvested herb hidden and queued", sample_herb.is_harvested() and _main._herb_respawn_queue.size() >= 1,
		"harvested=%s queue=%d" % [sample_herb.is_harvested(), _main._herb_respawn_queue.size()])
	# 到达重生日 → 恢复
	for entry in _main._herb_respawn_queue:
		entry["day"] = 0
	_main._update_herb_respawns()
	_check("herb respawn restores interaction", not sample_herb.is_harvested() and _main._herb_respawn_queue.is_empty(),
		"harvested=%s queue=%d" % [sample_herb.is_harvested(), _main._herb_respawn_queue.size()])

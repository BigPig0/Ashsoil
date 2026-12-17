extends Node
## P1 生存循环·野生动物回归：数据、行为（被动/中立/胆小）、掉落、生成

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
	print("RESULT wildlife fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _make_animal(data: Dictionary, pos: Vector3) -> NPC3D:
	var npc: NPC3D = NPC3D.new()
	npc.setup(data, _main.terrain_world, _player)
	_main.add_child(npc)
	npc.global_position = pos
	return npc


func _run_checks() -> void:
	# ① 动物数据：5 种本体野生动物，wild=true，drops 可解析
	var creature_ids: Array = ["creature.rabbit", "creature.deer", "creature.boar", "creature.bird", "creature.bat"]
	var data_bad: Array = []
	for cid in creature_ids:
		var data = DataRegistry.get_data("creatures", str(cid))
		if not (data is Dictionary) or not bool((data as Dictionary).get("wild", false)):
			data_bad.append(str(cid))
	_check("5 wild creatures exist", data_bad.is_empty(), str(data_bad))
	var drop_bad: Array = []
	for cid in creature_ids:
		var data: Dictionary = DataRegistry.get_data("creatures", str(cid))
		for drop in (data.get("drops", []) as Array):
			var iid: String = str((drop as Dictionary).get("id", ""))
			if DataRegistry.get_item(iid).is_empty():
				drop_bad.append(iid)
	_check("creature drops resolve to items", drop_bad.is_empty(), str(drop_bad))
	var item_bad: Array = []
	for iid in ["item.raw_meat", "item.leather", "item.bone", "item.feather"]:
		if DataRegistry.get_item(str(iid)).is_empty():
			item_bad.append(str(iid))
	_check("hunting material items exist", item_bad.is_empty(), str(item_bad))

	# ② 皮甲配方使用兽皮（内容体系 §6.2）
	var recipe_bad: Array = []
	for rid in ["recipe.helmet_leather", "recipe.chest_leather", "recipe.legs_leather", "recipe.boots_leather"]:
		var recipe = DataRegistry.get_recipe(str(rid))
		var has_leather: bool = false
		if recipe is Dictionary:
			for material in (recipe as Dictionary).get("materials", []):
				if str((material as Dictionary).get("id", "")) == "item.leather":
					has_leather = true
		if not has_leather:
			recipe_bad.append(str(rid))
	_check("leather armor recipes use leather", recipe_bad.is_empty(), str(recipe_bad))

	# ③ 实例化主场景，验证行为与生成
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("Main3D player exists", false)
		return
	var rabbit_data: Dictionary = DataRegistry.get_data("creatures", "creature.rabbit")
	var boar_data: Dictionary = DataRegistry.get_data("creatures", "creature.boar")
	var bird_data: Dictionary = DataRegistry.get_data("creatures", "creature.bird")
	var near: Vector3 = _player.global_position + Vector3(4, 0, 0)

	# 被动：玩家靠近 → 逃跑
	var rabbit: NPC3D = _make_animal(rabbit_data, near)
	rabbit.state = NPC3D.AIState.IDLE
	rabbit._run_fsm(0.016)
	_check("passive flees when player near", rabbit.state == NPC3D.AIState.FLEE, str(rabbit.state))
	# 被动：受击 → 逃跑（不反击）
	rabbit.take_damage(1.0, _player)
	_check("passive flees when hit", rabbit.state == NPC3D.AIState.FLEE, str(rabbit.state))
	# 中立：靠近不主动攻击
	var boar: NPC3D = _make_animal(boar_data, near)
	boar.state = NPC3D.AIState.IDLE
	boar._run_fsm(0.016)
	_check("neutral not aggro before provoked", boar.state != NPC3D.AIState.CHASE, str(boar.state))
	# 中立：受击 → 反击
	boar.take_damage(1.0, _player)
	_check("neutral retaliates when hit", boar.state == NPC3D.AIState.CHASE, str(boar.state))
	# 胆小：受击 → 逃跑
	var bird: NPC3D = _make_animal(bird_data, near)
	bird.take_damage(1.0, _player)
	_check("skittish flees when hit", bird.state == NPC3D.AIState.FLEE, str(bird.state))

	# ④ 死亡掉落：生肉必定掉落为地面拾取物
	var before_pickups: int = 0
	for node in _main.get_children():
		if node is ItemPickup and str((node as ItemPickup).item_data.get("id", "")) == "item.raw_meat":
			before_pickups += 1
	var victim: NPC3D = _make_animal(rabbit_data, near)
	victim.take_damage(999.0, _player)
	await get_tree().process_frame
	var after_pickups: int = 0
	for node in _main.get_children():
		if node is ItemPickup and str((node as ItemPickup).item_data.get("id", "")) == "item.raw_meat":
			after_pickups += 1
	_check("animal drops raw meat pickup", after_pickups > before_pickups, "%d→%d" % [before_pickups, after_pickups])

	# ⑤ SpawnSystem 动物池生成（直接触发一次）
	var before_animals: int = get_tree().get_nodes_in_group("creature3d").size()
	_main.spawn_system._spawn_animal()
	var after_animals: int = get_tree().get_nodes_in_group("creature3d").size()
	_check("spawn system spawns wild animal", after_animals == before_animals + 1, "%d→%d" % [before_animals, after_animals])

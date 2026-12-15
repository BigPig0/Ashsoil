extends Node
## V4.0 首夜生存回归：丧尸夜间限定 + 日照死亡、非丧尸白天短仇恨、受击仇恨追击、木枪/木篱笆数据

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
	print("RESULT night_danger fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 丧尸数据：全部夜间刷新 + 携带日照伤害
	var zombie_ids: Array = [
		"enemy.zombie.normal", "enemy.zombie.runner", "enemy.zombie.spitter",
		"enemy.zombie.burster", "enemy.zombie.giant", "enemy.zombie.alpha",
		"enemy.zombie.armored", "enemy.zombie.crawler", "enemy.zombie.fatty",
		"enemy.zombie.screamer", "enemy.zombie.player",
	]
	var bad_zombies: Array = []
	for zid in zombie_ids:
		var data = DataRegistry.get_data("enemies", str(zid))
		if not (data is Dictionary):
			bad_zombies.append("missing:" + str(zid))
			continue
		var spawn_v = (data as Dictionary).get("spawn", {})
		var spawn_time: String = str((spawn_v as Dictionary).get("time", "any")) if spawn_v is Dictionary else "any"
		if spawn_time != "night":
			bad_zombies.append("time:" + str(zid))
		if float((data as Dictionary).get("sunlight_damage", 0.0)) <= 0.0:
			bad_zombies.append("sun:" + str(zid))
	_check("zombies night-only + sunlight damage", bad_zombies.is_empty(), str(bad_zombies))

	# ② 木枪与木篱笆数据
	var spear = DataRegistry.get_data("tools", "tool.spear.wood")
	var spear_recipe = DataRegistry.get_recipe("recipe.spear.wood")
	_check("wood spear tool + recipe", spear is Dictionary and spear_recipe is Dictionary
		and str((spear_recipe as Dictionary).get("result", {}).get("id", "")) == "tool.spear.wood")
	var fence = DataRegistry.get_data("buildings", "building.fence_wood")
	_check("wood fence building blocks movement", fence is Dictionary
		and bool((fence as Dictionary).get("blocks_movement", false))
		and int((fence as Dictionary).get("hp", 0)) > 0)

	# ③ 实例化主场景（关闭自动刷怪，手动驱动）
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	if _main.player == null or _main.time_system == null or _main.spawn_system == null:
		_check("Main3D systems ready", false)
		return
	_main.spawn_system.set_process(false)
	var cycle: float = GameManager.get_cycle_duration_seconds()

	# 白天：敌人池（丧尸）为空；夜晚：可抽取
	GameManager.game_time = 0.35 * cycle
	_check("daytime setup", _main.time_system.is_daytime())
	_check("no zombie spawn data by day", _main.spawn_system._pick_enemy_data().is_empty())
	GameManager.game_time = 0.80 * cycle
	_check("night setup", not _main.time_system.is_daytime())
	_check("zombie spawn data by night", not _main.spawn_system._pick_enemy_data().is_empty())

	# ④ 白天短主动距离；受击拉仇恨后仍追击
	GameManager.game_time = 0.35 * cycle
	var rat_data: Dictionary = DataRegistry.get_data("creatures", "creature.rat_giant")
	var rat: NPC3D = NPC3D.new()
	rat.setup(rat_data, _main.terrain_world, _main.player)
	rat.time_system = _main.time_system
	_main.add_child(rat)
	rat.global_position = _main.player.global_position + Vector3(8, 0, 0)
	rat.state = NPC3D.AIState.IDLE
	rat._run_fsm(0.016)
	_check("daytime aggro range is short", rat.state != NPC3D.AIState.CHASE, str(rat.state))
	rat.take_damage(1.0, _main.player)
	_check("damaged pulls hate", rat.state == NPC3D.AIState.CHASE and rat._hate_timer > 0.0, str(rat.state))
	rat._run_fsm(0.016)
	_check("hate pursues despite daytime", rat.state == NPC3D.AIState.CHASE, str(rat.state))

	# ⑤ 白天日照把丧尸烧死（放到高空排除树荫遮挡）
	var zombie_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	var zombie: NPC3D = NPC3D.new()
	zombie.setup(zombie_data, _main.terrain_world, _main.player)
	zombie.time_system = _main.time_system
	_main.add_child(zombie)
	zombie.global_position = _main.player.global_position + Vector3(0, 30, 0)
	var hp_before: float = zombie.hp
	for i in 8:
		zombie._update_sunlight(0.6)
	_check("sunlight damages zombie", zombie.hp < hp_before, "%.1f→%.1f" % [hp_before, zombie.hp])
	_check("sunlight kills zombie", zombie.is_dead(), str(zombie.state))

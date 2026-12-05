extends Node
## 临时校验脚本（用后删除）：暂停菜单 + 槽位存读档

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

	# ① 打开暂停菜单：世界暂停
	_main.pause_menu.open()
	_check("pause opens and pauses tree", _main.pause_menu.is_open() and get_tree().paused, "")
	# 暂停时玩家冻结（velocity 不更新、位置不动）
	var pos_frozen: Vector3 = player.global_position
	await get_tree().physics_frame
	_check("world frozen while paused", player.global_position.distance_to(pos_frozen) < 0.001, "")

	# ② 保存到槽位 2 → 文件存在
	_main.pause_menu.save_to_slot.call(2)
	var saved: Dictionary = SaveSystem.load_world_state_slot(_main._world_id(), 2)
	_check("save to slot 2", not saved.is_empty() and int(saved.get("day", 0)) >= 1, "day=%s" % str(saved.get("day")))

	# ③ 修改状态 → 读槽位 2 恢复
	player.hp = 50.0
	player.global_position = player.global_position + Vector3(30, 0, 0)
	_main._load_game(2)
	_check("load slot 2 restores hp", is_equal_approx(player.hp, float(saved.get("player", {}).get("hp", 100))), "hp=%.0f" % player.hp)
	_check("load slot 2 restores position", absf(player.global_position.x - float((saved.get("player", {}).get("position", [0, 0, 0]) as Array)[0])) < 1.0, str(player.global_position))

	# ④ 关闭暂停菜单：世界恢复
	_main.pause_menu.close()
	_check("pause closes and unpauses", not _main.pause_menu.is_open() and not get_tree().paused, "")

	# ⑤ 空槽读取返回空（容错）
	var empty: Dictionary = SaveSystem.load_world_state_slot(_main._world_id(), 5)
	_check("empty slot tolerable", empty.is_empty(), "")

	# ⑥ 槽位摘要：槽 2 有内容、槽 3 为空
	_main.pause_menu.open()
	var info2: String = _main.pause_menu._slot_info(2)
	var info3: String = _main.pause_menu._slot_info(3)
	_check("slot info populated", info2.contains("第"), info2)
	_check("empty slot info", info3 == "空", info3)
	_main.pause_menu.close()

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

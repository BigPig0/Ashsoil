extends Node
## 暂停菜单回归：暂停/恢复 + 泰拉瑞亚式自动保存（世界态 / 人物背包跟随）

var _main: Main3D = null
var _fails: int = 0
const WORLD_ID: String = "world_pause_test"
const CHAR_ID: String = "char_pause_test"


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("pause_test")
	SaveSystem.save_character({
		"char_id": CHAR_ID,
		"name": "测试角色",
		"created_at": 1,
		"appearance": {},
		"attributes": {},
		"skills": [],
	})
	SaveSystem.save_world_meta(WORLD_ID, {
		"world_name": "测试世界",
		"seed": 20261210,
		"created_at": 1,
		"last_played_at": 1,
		"game_day": 1,
		"difficulty": 1,
		"world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character(CHAR_ID)
	GameManager.current_world_meta = SaveSystem.load_world_meta(WORLD_ID)
	GameManager.current_world_meta["world_id"] = WORLD_ID
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_run_checks()


func _run_checks() -> void:
	var player: Player3D = _main.player

	# ① 第一人称打开暂停菜单：世界暂停且释放鼠标
	player.is_first_person = true
	player._apply_camera_mode()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_main.pause_menu.open()
	player.input_enabled = false
	_check("pause opens and pauses tree", _main.pause_menu.is_open() and get_tree().paused, "")
	_check("pause releases captured mouse", Input.mouse_mode != Input.MOUSE_MODE_CAPTURED,
		"mode=%d" % Input.mouse_mode)
	var pos_frozen: Vector3 = player.global_position
	await get_tree().physics_frame
	_check("world frozen while paused", player.global_position.distance_to(pos_frozen) < 0.001, "")

	# ② 暂停菜单不再有槽位存读档控件
	_check("pause menu has no save slots", not _main.pause_menu.has_method("_refresh_slots"), "")

	# ③ 关闭暂停菜单：世界恢复
	_main.pause_menu.close()
	player.input_enabled = true
	player.is_first_person = false
	player._apply_camera_mode()
	_check("pause closes and unpauses", not _main.pause_menu.is_open() and not get_tree().paused, "")

	# ④ 自动保存：世界态写盘 + 世界元信息刷新
	player.hp = 77.0
	var before_items: int = player.inv.inventory.size()
	_main._save_world_live()
	var live: Dictionary = SaveSystem.load_world_live(WORLD_ID)
	_check("world live saved", not live.is_empty() and live.has("terrain"), "")
	var meta: Dictionary = SaveSystem.load_world_meta(WORLD_ID)
	_check("world meta touched", int(meta.get("last_played_at", 0)) > 1 and int(meta.get("game_day", 0)) >= 1, "")

	# ⑤ 人物态：背包/装备/生命写回角色文件（背包跟随人物）
	_main._save_current_character_world_state()
	var char_saved: Dictionary = SaveSystem.load_character(CHAR_ID)
	_check("character runtime saved", char_saved.has("inventory") and char_saved.has("talents"), "")
	_check("character hp saved", is_equal_approx(float(char_saved.get("hp", 0.0)), 77.0), "hp=%s" % str(char_saved.get("hp")))
	var world_char: Dictionary = SaveSystem.load_world_character(WORLD_ID, CHAR_ID)
	_check("world character position saved", not world_char.is_empty() and world_char.has("position"), "")

	# ⑥ 重新进入：从角色文件恢复背包/生命
	player.hp = 10.0
	player.inv.restore_from_snapshot({})
	GameManager.current_character = SaveSystem.load_character(CHAR_ID)
	_main._load_current_character_world_state()
	_check("reenter restores hp", is_equal_approx(player.hp, 77.0), "hp=%.0f" % player.hp)
	_check("reenter restores inventory", player.inv.inventory.size() == before_items, "%d→%d" % [before_items, player.inv.inventory.size()])

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

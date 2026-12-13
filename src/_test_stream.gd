extends Node
## 临时校验脚本（用后删除）：区块流式加载跟随——玩家远征 150m，区块自动生成、不坠虚空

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

	# ① follow target 已绑定
	_check("follow target bound", world._follow_target == player, "")

	# ② 初始区块存在
	_check("initial chunks", world._chunks.size() >= 9, "count=%d" % world._chunks.size())

	# ③ 瞬移 150m 外（模拟走到初始可见区外），等待流式加载追上
	var far_pos: Vector3 = Vector3(150, 0, 150)
	var h: float = world.get_height(far_pos.x, far_pos.z)
	player.global_position = Vector3(far_pos.x, h + 0.2, far_pos.z)
	player.velocity = Vector3.ZERO
	var loaded_far: bool = false
	for i in 600:
		await get_tree().physics_frame
		if world.get_chunk(world._chunk_coords_at(far_pos.x, far_pos.z)) != null and player.is_on_floor():
			loaded_far = true
			break
	_check("far chunk loads on travel", world.get_chunk(world._chunk_coords_at(far_pos.x, far_pos.z)) != null,
		"pos=%s" % str(far_pos))
	# 该处地表高度有效（非虚空）
	var far_height: float = world.get_height(far_pos.x, far_pos.z)
	_check("far terrain height valid", far_height > 1.0 and far_height < 30.0, "h=%.2f" % far_height)

	# ④ 玩家站在新区块上有地板（不掉落）
	await get_tree().physics_frame
	await get_tree().physics_frame
	var y_after: float = player.global_position.y
	_check("player not falling into void", y_after > 0.0 and y_after < 40.0, "y=%.2f" % y_after)

	# ⑤ 继续行走 30 秒模拟长距离远征：始终有地板、无穿落
	var walked_ok: bool = true
	var input_direction: Vector2 = Vector2(0, -1)
	for i in 1200:
		Input.action_press("move_up")
		await get_tree().physics_frame
		if i % 300 == 0 and player.global_position.y < -5.0:
			walked_ok = false
	Input.action_release("move_up")
	await get_tree().process_frame
	_check("long expedition stays on ground", walked_ok and player.global_position.y > -5.0, "y=%.2f" % player.global_position.y)

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

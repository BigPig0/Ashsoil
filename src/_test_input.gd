extends Node
## 临时校验脚本（用后删除）：注入真实按键/鼠标事件验证 Tab 编辑模式进出与视角切换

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
	# 等待世界构建完成
	for i in 10:
		await get_tree().process_frame
	_run_checks()


func _inject_key(physical_keycode: int) -> void:
	var down: InputEventKey = InputEventKey.new()
	down.physical_keycode = physical_keycode as Key
	down.pressed = true
	Input.parse_input_event(down)
	var up: InputEventKey = InputEventKey.new()
	up.physical_keycode = physical_keycode as Key
	up.pressed = false
	Input.parse_input_event(up)
	await get_tree().process_frame


func _inject_mouse_motion(relative: Vector2) -> void:
	var ev: InputEventMouseMotion = InputEventMouseMotion.new()
	ev.relative = relative
	Input.parse_input_event(ev)
	await get_tree().process_frame


func _run_checks() -> void:
	var player: Player3D = _main.player
	print("DBG initial mouse_mode=", Input.mouse_mode, " (1=captured)")
	print("DBG player yaw before=", player.rotation.y)

	# ① Tab 进入编辑模式
	await _inject_key(KEY_TAB)
	_check("tab enters edit mode", _main.edit_mode == true, "")
	print("DBG after tab: mouse_mode=", Input.mouse_mode, " player_input=", player.input_enabled)

	# ② Tab 再按退出编辑模式（此前被控件焦点吃掉的回归点）
	await _inject_key(KEY_TAB)
	_check("tab exits edit mode", _main.edit_mode == false, "")

	# ③ 鼠标捕获状态恢复（headless 无法真实捕获，真机验证）
	if DisplayServer.get_name() == "headless":
		print("SKIP  mouse recaptured after exit（headless 不支持鼠标捕获，需真机验证）")
	else:
		_check("mouse recaptured after exit", Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "mode=%d" % Input.mouse_mode)

	# ④ 鼠标视角：注入鼠标移动，yaw 应变化（依赖捕获态，headless 跳过）
	if DisplayServer.get_name() == "headless":
		print("SKIP  mouse motion rotates yaw（headless 无捕获态）")
	else:
		var yaw_before: float = player.rotation.y
		await _inject_mouse_motion(Vector2(30, 0))
		_check("mouse motion rotates yaw", not is_equal_approx(player.rotation.y, yaw_before), "%.3f→%.3f" % [yaw_before, player.rotation.y])

	# ⑤ V 切第三人称
	await _inject_key(KEY_V)
	_check("v toggles third person", player.is_third_person == true, "")

	# ⑥ 编辑模式下注入鼠标移动不应转动视角（headless 无捕获态，此处仅验证 input_enabled 门控）
	await _inject_key(KEY_TAB)
	var yaw_edit: float = player.rotation.y
	var yaw6: float = yaw_edit
	await _inject_mouse_motion(Vector2(40, 0))
	_check("no rotation in edit mode", is_equal_approx(player.rotation.y, yaw6), "")
	await _inject_key(KEY_TAB)
	_check("tab exits again", _main.edit_mode == false, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)

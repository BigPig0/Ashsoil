extends Node
## 临时校验脚本（用后删除）：点击移动 / 方向键视角 / V 切相机 / Tab 编辑模式（注入真实事件）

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


func _inject_key(physical_keycode: int, pressed: bool = true) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.physical_keycode = physical_keycode as Key
	ev.keycode = physical_keycode as Key	# 内置 ui_* 动作按 keycode 匹配，注入须两者都带
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _inject_click(screen_pos: Vector2) -> void:
	var down: InputEventMouseButton = InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = screen_pos
	Input.parse_input_event(down)
	var up: InputEventMouseButton = InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = screen_pos
	Input.parse_input_event(up)


func _run_checks() -> void:
	var player: Player3D = _main.player

	# ① 点击地面 → 产生移动指令并实际位移（先切到空快捷栏格，避开起始技能的施法路由）
	_inject_key(KEY_9, true)
	_inject_key(KEY_9, false)
	await get_tree().process_frame
	var pos_before: Vector3 = player.global_position
	_inject_click(Vector2(960, 540))
	await get_tree().process_frame
	_check("click issues move target", player.has_move_target(), "")
	for i in 40:
		await get_tree().physics_frame
	var moved: float = (player.global_position - pos_before).length()
	_check("player moved after click", moved > 1.0, "moved=%.2f" % moved)

	# ② 方向键旋转相机（按住左箭头注入）
	var pivot_before: Vector3 = _main.player.get_node("CamPivot").rotation
	_inject_key(KEY_LEFT, true)
	await get_tree().process_frame
	await get_tree().process_frame
	print("DBG ui_left strength=", Input.get_action_strength("ui_left"), " cam_yaw=", player._cam_yaw)
	_inject_key(KEY_LEFT, false)
	await get_tree().process_frame
	var pivot_after: Vector3 = _main.player.get_node("CamPivot").rotation
	_check("arrow rotates camera yaw", not is_equal_approx(pivot_before.y, pivot_after.y), "%.3f→%.3f" % [pivot_before.y, pivot_after.y])

	# ③ V 切换第一人称（仅相机位置）
	_inject_key(KEY_V)
	await get_tree().process_frame
	_check("v toggles first person", player.is_first_person == true, "")
	var cam: Camera3D = player.get_camera()
	_check("fp camera at eye", cam.position.length() < 0.5, str(cam.position))
	_inject_key(KEY_V)
	await get_tree().process_frame
	_check("v toggles back third person", player.is_first_person == false, "")

	# ④ Tab 进出编辑模式 + 编辑模式下点击不发移动指令
	await _inject_tab()
	_check("tab enters edit mode", _main.edit_mode == true, "")
	var pos_in_edit: Vector3 = player.global_position
	_inject_click(Vector2(960, 300))
	await get_tree().process_frame
	_check("no move command in edit mode", not player.has_move_target() and player.global_position.distance_to(pos_in_edit) < 0.5, "")
	await _inject_tab()
	_check("tab exits edit mode", _main.edit_mode == false, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _inject_tab() -> void:
	_inject_key(KEY_TAB, true)
	await get_tree().process_frame
	_inject_key(KEY_TAB, false)
	await get_tree().process_frame

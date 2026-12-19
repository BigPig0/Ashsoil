extends Node
## §10.4 控制自定义回归：按键重绑定 / 冲突清理 / 持久化 / 恢复默认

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
	_run_checks()
	print("RESULT keybindings fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	ControlsManager.reset_all()

	# ① 所有可重绑定动作均存在于 InputMap
	var missing: Array = []
	for action in ControlsManager.get_all_actions():
		if not InputMap.has_action(action):
			missing.append(action)
	_check("all actions exist in InputMap", missing.is_empty(), str(missing))

	# ② 默认键位快照（WASD）
	_check("default move_up = W", ControlsManager.get_binding_text("move_up") == "W", ControlsManager.get_binding_text("move_up"))
	_check("default interact = 鼠标右键", ControlsManager.get_binding_text("interact") == "鼠标右键", ControlsManager.get_binding_text("interact"))
	_check("default interact_key = F", ControlsManager.get_binding_text("interact_key") == "F", ControlsManager.get_binding_text("interact_key"))

	# ③ 重绑定：move_up → T
	var t_key: InputEventKey = InputEventKey.new()
	t_key.physical_keycode = KEY_T
	t_key.pressed = true
	_check("rebind move_up -> T", ControlsManager.rebind("move_up", t_key))
	_check("binding text updated", ControlsManager.get_binding_text("move_up") == "T", ControlsManager.get_binding_text("move_up"))
	var up_codes: Array = []
	for event in InputMap.action_get_events("move_up"):
		if event is InputEventKey:
			up_codes.append((event as InputEventKey).physical_keycode)
	_check("InputMap updated", up_codes == [KEY_T], str(up_codes))

	# ④ 冲突清理：move_down 也绑 T 时，move_up 不再保留 T
	_check("rebind move_down -> T", ControlsManager.rebind("move_down", t_key))
	var up_has_t: bool = false
	for event in InputMap.action_get_events("move_up"):
		if event is InputEventKey and int((event as InputEventKey).physical_keycode) == KEY_T:
			up_has_t = true
	_check("conflict removed from move_up", not up_has_t)
	_check("move_down binding = T", ControlsManager.get_binding_text("move_down") == "T", ControlsManager.get_binding_text("move_down"))

	# ⑤ 持久化：settings.json controls 段包含覆盖项
	var settings: Dictionary = _read_settings()
	var controls = settings.get("controls", {})
	_check("controls persisted", controls is Dictionary and (controls as Dictionary).has("move_down"),
		str((controls as Dictionary).keys() if controls is Dictionary else controls))

	# ⑤b 音量保存不得覆盖 controls 段（共用 settings.json）
	AudioManager.set_volume(AudioManager.Channel.MASTER, 0.75)
	settings = _read_settings()
	controls = settings.get("controls", {})
	_check("audio save keeps controls", controls is Dictionary and (controls as Dictionary).has("move_down"),
		str((controls as Dictionary).keys() if controls is Dictionary else controls))
	AudioManager.set_volume(AudioManager.Channel.MASTER, 1.0)

	# ⑥ 重启恢复：手工改回默认后 apply_saved_bindings 应重新应用覆盖
	InputMap.action_erase_events("move_left")
	var a_key: InputEventKey = InputEventKey.new()
	a_key.physical_keycode = KEY_A
	InputMap.action_add_event("move_left", a_key)
	var h_key: InputEventKey = InputEventKey.new()
	h_key.physical_keycode = KEY_H
	h_key.pressed = true
	ControlsManager.rebind("move_left", h_key)
	# 模拟重启：把内存键位改回默认，再读档应用
	InputMap.action_erase_events("move_left")
	InputMap.action_add_event("move_left", a_key)
	ControlsManager.apply_saved_bindings()
	_check("saved binding re-applied", ControlsManager.get_binding_text("move_left") == "H", ControlsManager.get_binding_text("move_left"))

	# ⑦ 鼠标键重绑定
	var middle_mouse: InputEventMouseButton = InputEventMouseButton.new()
	middle_mouse.button_index = MOUSE_BUTTON_MIDDLE
	middle_mouse.pressed = true
	_check("rebind attack -> 鼠标中键", ControlsManager.rebind("attack", middle_mouse))
	_check("mouse binding text", ControlsManager.get_binding_text("attack") == "鼠标中键", ControlsManager.get_binding_text("attack"))

	# ⑧ Esc 不可绑定（保留给暂停/关闭面板）
	var esc_key: InputEventKey = InputEventKey.new()
	esc_key.physical_keycode = KEY_ESCAPE
	esc_key.pressed = true
	_check("Esc rejected", not ControlsManager.rebind("jump", esc_key))

	# ⑨ 恢复默认：键位回默认且 controls 段清除
	ControlsManager.reset_all()
	_check("reset move_up = W", ControlsManager.get_binding_text("move_up") == "W", ControlsManager.get_binding_text("move_up"))
	_check("reset move_left = A", ControlsManager.get_binding_text("move_left") == "A", ControlsManager.get_binding_text("move_left"))
	settings = _read_settings()
	_check("controls section cleared", not settings.has("controls"))


func _read_settings() -> Dictionary:
	if not FileAccess.file_exists(ControlsManager.SETTINGS_PATH):
		return {}
	var file := FileAccess.open(ControlsManager.SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}

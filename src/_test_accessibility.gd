extends Node
## 无障碍回归（§10.3）：色盲滤镜、字体大小、设置持久化、失焦自动暂停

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
	print("RESULT accessibility fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	var mgr: AccessibilityManager = AccessibilityManager
	_check("accessibility manager ready", mgr != null and mgr._overlay_rect != null)
	if mgr == null or mgr._overlay_rect == null:
		return
	# 色盲滤镜
	mgr.set_colorblind_mode(1)
	_check("colorblind overlay visible", mgr._overlay_rect.visible
		and int(mgr._overlay_mat.get_shader_parameter("mode")) == 1)
	mgr.set_colorblind_mode(3)
	_check("full colorblind mode applied", int(mgr._overlay_mat.get_shader_parameter("mode")) == 3)
	mgr.set_colorblind_mode(0)
	_check("colorblind off hides overlay", not mgr._overlay_rect.visible)
	# 字体大小
	mgr.set_font_size(20)
	_check("font size applied globally", ThemeDB.fallback_font_size == 20, str(ThemeDB.fallback_font_size))
	# 设置持久化
	mgr.set_screenshake_enabled(false)
	mgr.set_hold_to_act(false)
	mgr.set_auto_pause(false)
	var saved: Dictionary = mgr._read_settings().get("accessibility", {})
	_check("accessibility settings persisted",
		int(saved.get("colorblind_mode", -1)) == 0 and int(saved.get("font_size", -1)) == 20
		and not bool(saved.get("screenshake", true)) and not bool(saved.get("hold_to_act", true))
		and not bool(saved.get("auto_pause", true)), str(saved))
	# 失焦自动暂停（开启后窗口失焦 → 打开暂停菜单）
	mgr.set_auto_pause(true)
	var main: Main3D = Main3D.new()
	add_child(main)
	for i in 6:
		await get_tree().process_frame
	_check("pause menu exists", main.pause_menu != null)
	if main.pause_menu != null:
		main._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
		_check("focus loss auto pauses", main.pause_menu.is_open() and get_tree().paused,
			"open=%s paused=%s" % [str(main.pause_menu.is_open()), str(get_tree().paused)])
		# 暂停菜单 → 设置面板（与主菜单共用）
		main.pause_menu._open_settings()
		_check("pause menu opens settings", main.pause_menu._settings_panel.visible
			and not main.pause_menu._panel.visible)
		main.pause_menu._close_settings()
		_check("settings returns to pause menu", not main.pause_menu._settings_panel.visible
			and main.pause_menu._panel.visible)
		main.pause_menu.close()
		_check("pause menu closes", not get_tree().paused)
	# 恢复默认，避免影响其他运行
	mgr.set_colorblind_mode(0)
	mgr.set_font_size(16)
	mgr.set_screenshake_enabled(true)
	mgr.set_hold_to_act(true)
	mgr.set_auto_pause(true)

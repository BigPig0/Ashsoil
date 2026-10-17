extends Control
class_name PauseMenu
## 暂停菜单（Esc 唤起）
## 策划案 §8.1 / §11.2：游戏内 Esc 菜单 + 存档入口
##
## 功能按钮：
##   - 继续游戏：恢复游戏（resume_game）
##   - 保存游戏：调用 GameManager.save_game() 持久化玩家与世界数据
##   - 返回主菜单：保存当前进度后调用 GameManager.return_to_main_menu()
##   - 退出到桌面：保存当前进度后 get_tree().quit()
##
## 显示规则：
##   - 默认 visible=false
##   - 监听 EventBus "toggle_pause_menu" 事件切换显示
##   - 显示时调用 GameManager.pause_game()，隐藏时 resume_game()
##   - 鼠标穿透关闭，避免误操作

signal save_completed(success: bool)

var _panel: Panel
var _title_label: Label
var _continue_btn: Button
var _save_btn: Button
var _main_menu_btn: Button
var _quit_btn: Button
var _status_label: Label  # 存档结果提示
var _save_slots_ui: SaveSlotsUI  # 槽位选择子界面

func _ready() -> void:
	## 初始化
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_build_save_slots_ui()
	# 监听 Esc 切换事件（Player._handle_input 发出）
	EventBus.subscribe("toggle_pause_menu", _on_toggle_pause_menu)

# ============================================================
# UI 构建
# ============================================================
func _build_ui() -> void:
	## 半透明背景遮罩
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.5)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	## 中央面板
	_panel = Panel.new()
	_panel.custom_minimum_size = Vector2(360, 380)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.position = -_panel.custom_minimum_size / 2.0
	add_child(_panel)

	## 标题
	_title_label = Label.new()
	_title_label.text = "暂停"
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.add_theme_font_size_override("font_size", 24)
	_title_label.position = Vector2(0, 24)
	_title_label.size = Vector2(360, 36)
	_panel.add_child(_title_label)

	## 按钮容器
	var vbox := VBoxContainer.new()
	vbox.position = Vector2(60, 80)
	vbox.custom_minimum_size = Vector2(240, 0)
	vbox.add_theme_constant_override("separation", 12)
	_panel.add_child(vbox)

	_continue_btn = _make_button("继续游戏")
	_continue_btn.pressed.connect(_on_continue_pressed)
	vbox.add_child(_continue_btn)

	_save_btn = _make_button("保存游戏")
	_save_btn.pressed.connect(_on_save_pressed)
	vbox.add_child(_save_btn)

	_main_menu_btn = _make_button("返回主菜单")
	_main_menu_btn.pressed.connect(_on_main_menu_pressed)
	vbox.add_child(_main_menu_btn)

	_quit_btn = _make_button("退出到桌面")
	_quit_btn.pressed.connect(_on_quit_pressed)
	vbox.add_child(_quit_btn)

	## 状态提示标签
	_status_label = Label.new()
	_status_label.text = ""
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.position = Vector2(0, 330)
	_status_label.size = Vector2(360, 24)
	_status_label.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9, 0.8))
	_panel.add_child(_status_label)

func _make_button(text: String) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(240, 36)
	return btn

## 构建槽位选择子界面（默认隐藏）
func _build_save_slots_ui() -> void:
	_save_slots_ui = SaveSlotsUI.new()
	_save_slots_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_save_slots_ui.back_pressed.connect(_on_save_slots_closed)
	_save_slots_ui.save_completed.connect(_on_save_slots_save_done)
	add_child(_save_slots_ui)

## 槽位 UI 保存完成回调：更新主面板状态标签
var _last_save_slot: int = -1
func _on_save_slots_save_done(slot: int, success: bool) -> void:
	_last_save_slot = slot
	if success:
		_status_label.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5, 0.9))
		_status_label.text = "已保存到槽位 %d" % slot
		save_completed.emit(true)
	else:
		_status_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.5, 0.9))
		_status_label.text = "槽位 %d 保存失败" % slot
		save_completed.emit(false)

# ============================================================
# 显示/隐藏
# ============================================================
func _on_toggle_pause_menu(_data: Variant) -> void:
	## 切换显示状态
	if visible:
		hide_menu()
	else:
		show_menu()

func show_menu() -> void:
	visible = true
	_status_label.text = ""
	GameManager.pause_game()
	AudioManager.play_ui("menu_open")
	# 让按钮获得焦点，方便键盘 Enter 操作
	_continue_btn.grab_focus()

func hide_menu() -> void:
	visible = false
	GameManager.resume_game()
	AudioManager.play_ui("menu_close")

# ============================================================
# 按钮回调
# ============================================================
func _on_continue_pressed() -> void:
	hide_menu()

func _on_save_pressed() -> void:
	## 弹出槽位选择界面，让玩家选择保存到哪个槽位
	var world_id: String = String(GameManager.current_world_meta.get("world_id", ""))
	if world_id.is_empty():
		_status_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.5, 0.9))
		_status_label.text = "当前无活跃世界"
		return
	# 暂停面板自身按钮暂不可用（避免重复点击）
	_set_buttons_disabled(true)
	_save_slots_ui.show_for_save(world_id)

## 槽位选择 UI 关闭回调
func _on_save_slots_closed() -> void:
	_set_buttons_disabled(false)

## 批量启用/禁用主面板按钮（槽位 UI 显示时禁用，避免误触）
func _set_buttons_disabled(disabled: bool) -> void:
	_continue_btn.disabled = disabled
	_save_btn.disabled = disabled
	_main_menu_btn.disabled = disabled
	_quit_btn.disabled = disabled

func _on_main_menu_pressed() -> void:
	## 返回主菜单（先保存到自动槽位）
	## 策划案 §11.2：退出存档写入 slot 0
	var ok: bool = GameManager.save_game(SaveSystem.AUTO_SLOT)
	if not ok:
		push_error("PauseMenu: 保存失败，仍返回主菜单")
	GameManager.return_to_main_menu()

func _on_quit_pressed() -> void:
	## 退出到桌面（先保存到自动槽位）
	## 策划案 §11.2：退出存档写入 slot 0
	var ok: bool = GameManager.save_game(SaveSystem.AUTO_SLOT)
	if not ok:
		push_error("PauseMenu: 保存失败，仍退出游戏")
	get_tree().quit()

# ============================================================
# 输入处理
# ============================================================
func _input(event: InputEvent) -> void:
	## 显示状态下接管 Esc 切换（Player._process 在 PAUSED 状态会 return，无法触发 toggle）
	## 同时支持 Enter 触发当前焦点按钮
	if not visible:
		return
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if not key_event.pressed or key_event.echo:
			return
		match key_event.keycode:
			KEY_ESCAPE:
				hide_menu()
				get_viewport().set_input_as_handled()
			KEY_ENTER:
				var focus: Control = get_viewport().gui_get_focus_owner()
				if focus and focus is Button:
					(focus as Button).pressed.emit()
					get_viewport().set_input_as_handled()

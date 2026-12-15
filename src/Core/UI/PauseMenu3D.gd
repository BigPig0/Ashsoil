extends CanvasLayer
class_name PauseMenu3D
## 3D 暂停菜单：Esc 打开，暂停世界；继续 / 设置 / 返回主菜单
##
## 存档为泰拉瑞亚式自动保存（返回主菜单前持久化世界态与人物态），无独立存/读档入口。
## process_mode = WHEN_PAUSED：世界暂停时本面板仍可交互

signal closed

## 回调由 Main3D 注入：保存并返回主菜单
var return_to_menu: Callable = Callable()

var _panel: PanelContainer = null
var _settings_panel: SettingsPanel = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	_build_pause_panel()
	# 设置面板（与主菜单共用 SettingsPanel；暂停时仍可交互）
	_settings_panel = SettingsPanel.new()
	_settings_panel.name = "SettingsPanel"
	_settings_panel.back_pressed.connect(_close_settings)
	_settings_panel.closed.connect(_close_settings)
	add_child(_settings_panel)
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _build_pause_panel() -> void:
	_panel = PanelContainer.new()
	_panel.name = "PausePanel"
	_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	# 屏幕中央
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	_panel.add_child(vbox)
	var title: Label = UITheme3D.title_label(I18nManager.t("ui.pause.title"), 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)
	var resume_btn: Button = UITheme3D.primary_button(I18nManager.t("ui.pause.resume_esc"), Vector2(280, 44))
	resume_btn.focus_mode = Control.FOCUS_NONE
	resume_btn.pressed.connect(close)
	vbox.add_child(resume_btn)
	var settings_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.pause.settings_accessibility"), Vector2(280, 36))
	settings_btn.focus_mode = Control.FOCUS_NONE
	settings_btn.pressed.connect(_open_settings)
	vbox.add_child(settings_btn)
	var menu_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.pause.main_menu"), Vector2(280, 36))
	menu_btn.focus_mode = Control.FOCUS_NONE
	menu_btn.pressed.connect(_on_return_menu)
	vbox.add_child(menu_btn)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：重建暂停主面板文案（设置面板自行重建），保留当前可见状态
	var was_visible: bool = _panel.visible
	remove_child(_panel)
	_panel.queue_free()
	_build_pause_panel()
	_panel.visible = was_visible


func _open_settings() -> void:
	## 暂停菜单 → 设置：隐藏暂停主面板，显示设置
	_panel.visible = false
	_settings_panel.show_panel()


func _close_settings() -> void:
	## 设置返回/Esc：恢复暂停主面板（世界保持暂停）
	_settings_panel.hide_panel()
	_panel.visible = true


func open() -> void:
	visible = true
	get_tree().paused = true
	# 暂停时世界停止 process，必须在此主动释放第一人称捕获的鼠标，否则弹窗无光标
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_panel.visible = true
	if _settings_panel != null:
		_settings_panel.hide_panel()


func _input(event: InputEvent) -> void:
	## 暂停时本面板可运行（WHEN_PAUSED）：Esc 关闭恢复世界
	## 设置页打开时由 SettingsPanel 自行处理 Esc（返回暂停主面板）
	if _settings_panel != null and _settings_panel.visible:
		return
	if visible and event.is_action_pressed("pause"):
		close()
		get_viewport().set_input_as_handled()


func close() -> void:
	visible = false
	if _settings_panel != null:
		_settings_panel.visible = false
	get_tree().paused = false
	closed.emit()


func is_open() -> bool:
	return visible


func _on_return_menu() -> void:
	get_tree().paused = false
	if return_to_menu.is_valid():
		return_to_menu.call()

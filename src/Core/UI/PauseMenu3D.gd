extends CanvasLayer
class_name PauseMenu3D
## 3D 暂停菜单（移植 2D PauseMenu）：Esc 打开，暂停世界；1 自动 + 5 手动槽位存/读；返回主菜单
##
## process_mode = WHEN_PAUSED：世界暂停时本面板仍可交互

signal closed

var player: Player3D = null
var world_id: String = ""
## 回调由 Main3D 注入：保存/读取指定槽位
var save_to_slot: Callable = Callable()
var load_from_slot: Callable = Callable()
var return_to_menu: Callable = Callable()

var _panel: PanelContainer = null
var _slot_rows: VBoxContainer = null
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
	# 存档槽位（0=自动 只读，1~5 手动）
	var slots_title: Label = UITheme3D.label(I18nManager.t("ui.pause.slots"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	vbox.add_child(slots_title)
	_slot_rows = VBoxContainer.new()
	_slot_rows.add_theme_constant_override("separation", 4)
	vbox.add_child(_slot_rows)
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
	if was_visible:
		_refresh_slots()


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
	_panel.visible = true
	if _settings_panel != null:
		_settings_panel.hide_panel()
	_refresh_slots()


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


func _refresh_slots() -> void:
	for child in _slot_rows.get_children():
		child.queue_free()
	# 自动存档（槽 0，只读）
	_add_slot_row(0, true)
	for slot in range(1, 6):
		_add_slot_row(slot, false)


func _add_slot_row(slot: int, is_auto: bool) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_slot_rows.add_child(row)
	var info: String = _slot_info(slot)
	var label: Label = Label.new()
	label.custom_minimum_size = Vector2(240, 0)
	if is_auto:
		label.text = I18nManager.t("ui.pause.slot.auto", {"info": info})
	else:
		label.text = I18nManager.t("ui.pause.slot.manual", {"slot": slot, "info": info})
	label.add_theme_font_size_override("font_size", 13)
	row.add_child(label)
	var save_btn: Button = Button.new()
	save_btn.text = I18nManager.t("ui.pause.save")
	save_btn.disabled = is_auto
	save_btn.focus_mode = Control.FOCUS_NONE
	save_btn.custom_minimum_size = Vector2(70, 26)
	if not is_auto:
		save_btn.pressed.connect(_on_save_slot.bind(slot))
	row.add_child(save_btn)
	var load_btn: Button = Button.new()
	load_btn.text = I18nManager.t("ui.pause.read")
	load_btn.disabled = is_auto and info == I18nManager.t("ui.pause.slot.empty")
	load_btn.focus_mode = Control.FOCUS_NONE
	load_btn.custom_minimum_size = Vector2(70, 26)
	load_btn.pressed.connect(_on_load_slot.bind(slot))
	row.add_child(load_btn)


func _slot_info(slot: int) -> String:
	## 槽位摘要：世界名 + 天数 + 保存时间；空返回"空"
	var state: Dictionary = SaveSystem.load_world_state_slot(world_id, slot)
	if state.is_empty():
		return I18nManager.t("ui.pause.slot.empty")
	var day: String = str(state.get("day", "?"))
	var world_name: String = str(state.get("world_name", I18nManager.t("ui.pause.slot.unknown_world")))
	var path: String = SaveSystem.get_slot_dir(world_id, slot).path_join("world.dat")
	var time_text: String = "?"
	if FileAccess.file_exists(path):
		var modified: int = FileAccess.get_modified_time(path)
		time_text = Time.get_datetime_string_from_unix_time(modified).replace("T", " ")
	return I18nManager.t("ui.pause.slot.info", {"world": world_name, "day": day, "time": time_text})


func _on_save_slot(slot: int) -> void:
	if save_to_slot.is_valid():
		save_to_slot.call(slot)
	_refresh_slots()


func _on_load_slot(slot: int) -> void:
	if load_from_slot.is_valid():
		load_from_slot.call(slot)
	close()


func _on_return_menu() -> void:
	get_tree().paused = false
	if return_to_menu.is_valid():
		return_to_menu.call()

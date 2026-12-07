extends Control
class_name SettingsPanel
## 设置面板（主菜单"设置"按钮）
## 实现策划案 §8.1 / §10.3 / §10.4
##
## 功能分类：
##   - 音频：主音量 / BGM / SFX / 环境音 / UI 音量滑块（持久化到 user://settings.json）
##   - 视频：全屏切换 / VSync / 帧率上限
##   - 无障碍：色盲模式 / 字体大小 / 屏幕震动 / 持续按下 / 自动暂停
##   - 控制：按键重映射（暂留 TODO）
##
## 接入方式：MainMenu._on_settings_pressed 调用 show_panel()

signal back_pressed
signal closed

# ============================================================
# State
# ============================================================
var _tab_container: TabContainer
var _audio_panel: Control
var _video_panel: Control
var _accessibility_panel: Control
var _control_panel: Control

# 音量滑块
var _volume_sliders: Dictionary = {}  # { Channel: HSlider }

# 视频选项
var _fullscreen_check: CheckBox
var _vsync_check: CheckBox
var _fps_option: OptionButton

# 无障碍选项
var _colorblind_option: OptionButton
var _font_size_slider: HSlider
var _screenshake_check: CheckBox
var _hold_to_act_check: CheckBox
var _auto_pause_check: CheckBox

## 控制自定义：{ action: Button }
var _binding_buttons: Dictionary = {}
var _capturing_action: String = ""
var _capturing_button: Button = null

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	visible = false
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()

# ============================================================
# UI 构建
# ============================================================
func _build_ui() -> void:
	## 半透明背景
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0, 0, 0, 0.7)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	## 中央容器
	var container: Panel = Panel.new()
	container.custom_minimum_size = Vector2(640, 480)
	container.set_anchors_preset(Control.PRESET_CENTER)
	container.position = -container.custom_minimum_size / 2.0
	add_child(container)

	## 标题
	var title: Label = Label.new()
	title.text = "设置"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	title.position = Vector2(0, 16)
	title.size = Vector2(640, 36)
	container.add_child(title)

	## TabContainer
	_tab_container = TabContainer.new()
	_tab_container.position = Vector2(20, 60)
	_tab_container.size = Vector2(600, 360)
	container.add_child(_tab_container)

	## 返回按钮
	var back_btn: Button = Button.new()
	back_btn.text = "返回"
	back_btn.position = Vector2(540, 430)
	back_btn.custom_minimum_size = Vector2(80, 32)
	back_btn.pressed.connect(_on_back_pressed)
	container.add_child(back_btn)

	_build_audio_tab()
	_build_video_tab()
	_build_accessibility_tab()
	_build_control_tab()

# ============================================================
# 音频 Tab
# ============================================================
func _build_audio_tab() -> void:
	_audio_panel = Control.new()
	_audio_panel.name = "音频"
	_tab_container.add_child(_audio_panel)

	var labels: Array = ["主音量", "BGM", "音效", "环境音", "UI"]
	var channels: Array = [
		AudioManager.Channel.MASTER,
		AudioManager.Channel.BGM,
		AudioManager.Channel.SFX,
		AudioManager.Channel.AMBIENT,
		AudioManager.Channel.UI
	]
	for i in range(labels.size()):
		var y: float = 20 + i * 50
		var label: Label = Label.new()
		label.text = labels[i]
		label.position = Vector2(20, y + 6)
		label.size = Vector2(120, 24)
		_audio_panel.add_child(label)

		var slider: HSlider = HSlider.new()
		slider.position = Vector2(150, y + 8)
		slider.size = Vector2(380, 20)
		slider.min_value = 0.0
		slider.max_value = 1.0
		slider.step = 0.05
		slider.value = AudioManager.get_volume(channels[i])
		var channel: int = channels[i]
		slider.value_changed.connect(func(_v: float, value: float): AudioManager.set_volume(channel, value))
		_audio_panel.add_child(slider)
		_volume_sliders[channel] = slider

		var value_label: Label = Label.new()
		value_label.position = Vector2(540, y + 6)
		value_label.size = Vector2(40, 24)
		value_label.text = "%d%%" % int(slider.value * 100)
		value_label.name = "VolLabel_%d" % i
		slider.value_changed.connect(func(_v: float, value: float): value_label.text = "%d%%" % int(value * 100))
		_audio_panel.add_child(value_label)

	## 测试音效按钮
	var test_btn: Button = Button.new()
	test_btn.text = "测试音效"
	test_btn.position = Vector2(20, 270)
	test_btn.custom_minimum_size = Vector2(120, 32)
	test_btn.pressed.connect(func(): AudioManager.play_ui("test"))
	_audio_panel.add_child(test_btn)

# ============================================================
# 视频 Tab
# ============================================================
func _build_video_tab() -> void:
	_video_panel = Control.new()
	_video_panel.name = "视频"
	_tab_container.add_child(_video_panel)

	# 全屏切换
	_fullscreen_check = CheckBox.new()
	_fullscreen_check.text = "全屏模式"
	_fullscreen_check.position = Vector2(20, 20)
	_fullscreen_check.size = Vector2(200, 30)
	_fullscreen_check.button_pressed = (DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN)
	_fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	_video_panel.add_child(_fullscreen_check)

	# VSync
	_vsync_check = CheckBox.new()
	_vsync_check.text = "垂直同步"
	_vsync_check.position = Vector2(20, 60)
	_vsync_check.size = Vector2(200, 30)
	_vsync_check.button_pressed = (DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED)
	_vsync_check.toggled.connect(_on_vsync_toggled)
	_video_panel.add_child(_vsync_check)

	# 帧率上限
	var fps_label: Label = Label.new()
	fps_label.text = "帧率上限"
	fps_label.position = Vector2(20, 100)
	fps_label.size = Vector2(120, 24)
	_video_panel.add_child(fps_label)

	_fps_option = OptionButton.new()
	_fps_option.position = Vector2(150, 100)
	_fps_option.size = Vector2(120, 30)
	for fps in [30, 60, 120, 144, 240]:
		_fps_option.add_item("%d FPS" % fps)
	_fps_option.select(1)  # 默认 60
	_fps_option.item_selected.connect(_on_fps_selected)
	_video_panel.add_child(_fps_option)

# ============================================================
# 无障碍 Tab
# ============================================================
func _build_accessibility_tab() -> void:
	_accessibility_panel = Control.new()
	_accessibility_panel.name = "无障碍"
	_tab_container.add_child(_accessibility_panel)

	# 色盲模式（§10.3）
	var cb_label: Label = Label.new()
	cb_label.text = "色盲模式"
	cb_label.position = Vector2(20, 20)
	cb_label.size = Vector2(120, 24)
	_accessibility_panel.add_child(cb_label)

	_colorblind_option = OptionButton.new()
	_colorblind_option.position = Vector2(150, 20)
	_colorblind_option.size = Vector2(200, 30)
	for mode in ["关闭", "红绿色盲", "蓝黄色盲", "全色盲"]:
		_colorblind_option.add_item(mode)
	_colorblind_option.select(AccessibilityManager.get_colorblind_mode())
	_colorblind_option.item_selected.connect(_on_colorblind_selected)
	_accessibility_panel.add_child(_colorblind_option)

	# 字体大小
	var font_label: Label = Label.new()
	font_label.text = "UI 字体大小"
	font_label.position = Vector2(20, 70)
	font_label.size = Vector2(120, 24)
	_accessibility_panel.add_child(font_label)

	_font_size_slider = HSlider.new()
	_font_size_slider.position = Vector2(150, 72)
	_font_size_slider.size = Vector2(300, 20)
	_font_size_slider.min_value = 12
	_font_size_slider.max_value = 24
	_font_size_slider.step = 1
	_font_size_slider.value = AccessibilityManager.get_font_size()
	_font_size_slider.value_changed.connect(_on_font_size_changed)
	_accessibility_panel.add_child(_font_size_slider)

	# 屏幕震动（§10.3：可关闭）
	_screenshake_check = CheckBox.new()
	_screenshake_check.text = "启用屏幕震动"
	_screenshake_check.position = Vector2(20, 110)
	_screenshake_check.size = Vector2(200, 30)
	_screenshake_check.button_pressed = AccessibilityManager.is_screenshake_enabled()
	_screenshake_check.toggled.connect(_on_screenshake_toggled)
	_accessibility_panel.add_child(_screenshake_check)

	# 持续按下替代连按（§10.3）
	_hold_to_act_check = CheckBox.new()
	_hold_to_act_check.text = "持续按下替代连按"
	_hold_to_act_check.position = Vector2(20, 150)
	_hold_to_act_check.size = Vector2(280, 30)
	_hold_to_act_check.button_pressed = AccessibilityManager.is_hold_to_act()
	_hold_to_act_check.toggled.connect(_on_hold_to_act_toggled)
	_accessibility_panel.add_child(_hold_to_act_check)

	# 自动暂停（窗口失焦时，§10.3）
	_auto_pause_check = CheckBox.new()
	_auto_pause_check.text = "失焦自动暂停"
	_auto_pause_check.position = Vector2(20, 190)
	_auto_pause_check.size = Vector2(280, 30)
	_auto_pause_check.button_pressed = AccessibilityManager.is_auto_pause()
	_auto_pause_check.toggled.connect(_on_auto_pause_toggled)
	_accessibility_panel.add_child(_auto_pause_check)

	# 提示
	var hint: Label = Label.new()
	hint.text = "色盲滤镜与字体大小即时生效；失焦自动暂停在游戏中生效"
	hint.position = Vector2(20, 240)
	hint.size = Vector2(500, 24)
	hint.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	_accessibility_panel.add_child(hint)

# ============================================================
# 控制 Tab
# ============================================================
func _build_control_tab() -> void:
	_control_panel = Control.new()
	_control_panel.name = "控制"
	_tab_container.add_child(_control_panel)

	# §10.4 按键重绑定：分组列表（滚动）+ 恢复默认
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.position = Vector2(20, 12)
	scroll.size = Vector2(560, 286)
	_control_panel.add_child(scroll)

	var list: VBoxContainer = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)

	_binding_buttons.clear()
	for group in ControlsManager.ACTION_GROUPS:
		var group_label: Label = UITheme3D.label(String(group.get("name", "")), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
		list.add_child(group_label)
		for action_v in group.get("actions", []):
			var action: String = String(action_v)
			var row: HBoxContainer = HBoxContainer.new()
			row.add_theme_constant_override("separation", 12)

			var name_label: Label = UITheme3D.label(String(ControlsManager.ACTION_LABELS.get(action, action)), UITheme3D.FONT_BODY)
			name_label.custom_minimum_size = Vector2(170, 28)
			row.add_child(name_label)

			var binding_btn: Button = UITheme3D.ghost_button(ControlsManager.get_binding_text(action), Vector2(150, 30))
			binding_btn.pressed.connect(_start_capture.bind(action, binding_btn))
			row.add_child(binding_btn)
			_binding_buttons[action] = binding_btn
			list.add_child(row)

	var reset_btn: Button = UITheme3D.ghost_button("恢复默认键位", Vector2(170, 32))
	reset_btn.position = Vector2(20, 306)
	reset_btn.pressed.connect(func() -> void:
		ControlsManager.reset_all()
		_refresh_binding_buttons())
	_control_panel.add_child(reset_btn)

	var hint: Label = UITheme3D.label("点击键位按钮后按下新键；Esc 取消", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	hint.position = Vector2(210, 312)
	_control_panel.add_child(hint)


func _start_capture(action: String, button: Button) -> void:
	## 进入按键捕获：按钮显示提示，下一次键盘/鼠标按键即绑定
	if _capturing_action != "":
		_refresh_binding_buttons()
	_capturing_action = action
	_capturing_button = button
	button.text = "按下按键…"


func _finish_capture(action: String, event: InputEvent) -> void:
	_capturing_action = ""
	_capturing_button = null
	if ControlsManager.rebind(action, event):
		AudioManager.play_ui("menu_open")
	_refresh_binding_buttons()


func _cancel_capture() -> void:
	_capturing_action = ""
	_capturing_button = null
	_refresh_binding_buttons()


func _refresh_binding_buttons() -> void:
	for action in _binding_buttons:
		var button: Button = _binding_buttons[action]
		if is_instance_valid(button):
			button.text = ControlsManager.get_binding_text(String(action))

# ============================================================
# Public API
# ============================================================
func show_panel() -> void:
	visible = true
	_refresh_binding_buttons()
	AudioManager.play_ui("menu_open")

func hide_panel() -> void:
	_cancel_capture()
	visible = false
	AudioManager.play_ui("menu_close")

# ============================================================
# 回调
# ============================================================
func _on_back_pressed() -> void:
	hide_panel()
	back_pressed.emit()

func _on_fullscreen_toggled(pressed: bool) -> void:
	if pressed:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	_save_video_settings()

func _on_vsync_toggled(pressed: bool) -> void:
	if pressed:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	else:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_save_video_settings()

func _on_fps_selected(index: int) -> void:
	var fps_values: Array = [30, 60, 120, 144, 240]
	var fps: int = fps_values[index]
	Engine.max_fps = fps
	_save_video_settings()

func _on_colorblind_selected(index: int) -> void:
	## 色盲滤镜即时生效（全屏颜色矩阵覆盖）
	AccessibilityManager.set_colorblind_mode(index)

func _on_font_size_changed(value: float) -> void:
	## 全局默认字号即时生效
	AccessibilityManager.set_font_size(int(value))

func _on_screenshake_toggled(pressed: bool) -> void:
	AccessibilityManager.set_screenshake_enabled(pressed)

func _on_hold_to_act_toggled(pressed: bool) -> void:
	AccessibilityManager.set_hold_to_act(pressed)

func _on_auto_pause_toggled(pressed: bool) -> void:
	AccessibilityManager.set_auto_pause(pressed)

# ============================================================
# 设置持久化（视频/无障碍，与 AudioManager 共用 settings.json）
# ============================================================
func _save_video_settings() -> void:
	var settings: Dictionary = _read_settings()
	if not settings.has("video"):
		settings["video"] = {}
	settings["video"] = {
		"fullscreen": _fullscreen_check.button_pressed,
		"vsync": _vsync_check.button_pressed,
		"fps": Engine.max_fps
	}
	_write_settings(settings)

func _read_settings() -> Dictionary:
	var path: String = "user://settings.json"
	if not FileAccess.file_exists(path):
		return {}
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		return {}
	return parsed

func _write_settings(settings: Dictionary) -> void:
	var path: String = "user://settings.json"
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(settings, "\t"))
	file.close()

# ============================================================
# 输入处理（Esc 返回）
# ============================================================
func _input(event: InputEvent) -> void:
	if not visible:
		return
	# 按键捕获优先：Esc 取消，其它按键/鼠标键完成绑定
	if _capturing_action != "":
		if event is InputEventKey:
			var key_event: InputEventKey = event as InputEventKey
			if key_event.pressed and not key_event.echo:
				if int(key_event.keycode) == KEY_ESCAPE or int(key_event.physical_keycode) == KEY_ESCAPE:
					_cancel_capture()
				else:
					_finish_capture(_capturing_action, key_event)
				get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton:
			var mouse_event: InputEventMouseButton = event as InputEventMouseButton
			if mouse_event.pressed:
				_finish_capture(_capturing_action, mouse_event)
				get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE:
			hide_panel()
			closed.emit()
			get_viewport().set_input_as_handled()

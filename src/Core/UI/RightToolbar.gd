extends Control
class_name RightToolbar
## 右侧操作栏（红警2 风格）
## 竖条按钮列表，紧靠屏幕右侧居中显示
## 本体提供 3 个按钮：建造 / 制造 / 科研
##
## 可重载设计：
##   1. MOD 可通过 EventBus.emit("register_toolbar_button", {...}) 注册新按钮
##   2. MOD 可通过 EventBus.emit("unregister_toolbar_button", {"id": "xxx"}) 注销按钮
##   3. 本体按钮可通过 override_toolbar_button 事件覆盖 label/callback
##
## 按钮点击行为：EventBus.emit("toggle_side_panel", {"id": button_id})

const BTN_SIZE: int = 56
const BTN_GAP: int = 6
const TOOLBAR_WIDTH: int = 72
const TOOLBAR_MARGIN_RIGHT: int = 4  # 距屏幕右侧边距

var _container: PanelContainer
var _vbox: VBoxContainer
var _buttons: Dictionary = {}  # { button_id: {button, label, icon, callback, builtin} }

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_create_container()
	# 注册本体三个按钮（builtin=true，不可被 MOD 注销）
	_register_builtin_button("building", "建造", Callable(self, "_on_builtin_clicked").bind("building"))
	_register_builtin_button("crafting", "制造", Callable(self, "_on_builtin_clicked").bind("crafting"))
	_register_builtin_button("research", "科研", Callable(self, "_on_builtin_clicked").bind("research"))
	# 订阅 MOD 注册/注销事件
	EventBus.subscribe("register_toolbar_button", _on_register_button)
	EventBus.subscribe("unregister_toolbar_button", _on_unregister_button)
	EventBus.subscribe("override_toolbar_button", _on_override_button)
	_layout()

# ============================================================
# 容器与布局
# ============================================================
func _create_container() -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	_container = PanelContainer.new()
	_container.name = "RightToolbar"
	_container.size = Vector2(TOOLBAR_WIDTH, BTN_SIZE * 3 + BTN_GAP * 2 + 8)
	_container.position = Vector2(
		vp.x - TOOLBAR_WIDTH - TOOLBAR_MARGIN_RIGHT,
		(vp.y - _container.size.y) / 2.0
	)
	_container.mouse_filter = Control.MOUSE_FILTER_STOP
	# 样式
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.15, 0.9)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.4, 0.4, 0.5)
	_container.add_theme_stylebox_override("panel", style)
	add_child(_container)

	_vbox = VBoxContainer.new()
	_vbox.name = "ButtonList"
	_vbox.mouse_filter = Control.MOUSE_FILTER_PASS
	_vbox.add_theme_constant_override("separation", BTN_GAP)
	_vbox.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_container.add_child(_vbox)

func _layout() -> void:
	# 根据 _buttons 数量重设容器大小
	var n: int = _buttons.size()
	var new_h: int = n * BTN_SIZE + (n - 1) * BTN_GAP + 8
	_container.size = Vector2(TOOLBAR_WIDTH, new_h)
	var vp: Vector2 = get_viewport().get_visible_rect().size
	_container.position = Vector2(
		vp.x - TOOLBAR_WIDTH - TOOLBAR_MARGIN_RIGHT,
		(vp.y - new_h) / 2.0
	)

# ============================================================
# 本体按钮注册
# ============================================================
func _register_builtin_button(btn_id: String, label: String, callback: Callable) -> void:
	var btn: Button = Button.new()
	btn.name = "Btn_" + btn_id
	btn.text = label
	btn.custom_minimum_size = Vector2(TOOLBAR_WIDTH - 12, BTN_SIZE)
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.85, 0.3))
	btn.pressed.connect(callback)
	_vbox.add_child(btn)
	_buttons[btn_id] = {
		"button": btn,
		"label": label,
		"icon": null,
		"callback": callback,
		"builtin": true
	}

func _on_builtin_clicked(panel_id: String) -> void:
	EventBus.emit("toggle_side_panel", {"id": panel_id})

# ============================================================
# MOD 注册/注销/覆盖接口
# ============================================================
func _on_register_button(data: Variant) -> void:
	if not data is Dictionary:
		return
	var btn_id: String = data.get("id", "")
	if btn_id.is_empty():
		return
	if _buttons.has(btn_id):
		push_warning("[RightToolbar] 按钮 ID '%s' 已存在，跳过注册" % btn_id)
		return
	var label: String = data.get("label", btn_id)
	var icon_path: String = data.get("icon", "")
	var icon: Texture2D = null
	if not icon_path.is_empty():
		icon = AssetsPaths.load_texture(icon_path)
	var callback: Callable = data.get("callback", Callable())
	var btn: Button = Button.new()
	btn.name = "Btn_" + btn_id
	btn.text = label
	btn.custom_minimum_size = Vector2(TOOLBAR_WIDTH - 12, BTN_SIZE)
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.85, 0.3))
	if icon != null:
		btn.icon = icon
		btn.add_theme_constant_override("icon_max_width", BTN_SIZE - 8)
	if callback.is_valid():
		btn.pressed.connect(callback)
	_vbox.add_child(btn)
	_buttons[btn_id] = {
		"button": btn,
		"label": label,
		"icon": icon,
		"callback": callback,
		"builtin": false
	}
	_layout()

func _on_unregister_button(data: Variant) -> void:
	if not data is Dictionary:
		return
	var btn_id: String = data.get("id", "")
	if btn_id.is_empty():
		return
	if not _buttons.has(btn_id):
		return
	var entry: Dictionary = _buttons[btn_id]
	if entry.get("builtin", false):
		push_warning("[RightToolbar] 本体按钮 '%s' 不可注销" % btn_id)
		return
	var btn: Button = entry.get("button", null)
	if btn != null:
		btn.queue_free()
	_buttons.erase(btn_id)
	_layout()

func _on_override_button(data: Variant) -> void:
	## 覆盖已有按钮的 label/icon/callback
	if not data is Dictionary:
		return
	var btn_id: String = data.get("id", "")
	if btn_id.is_empty() or not _buttons.has(btn_id):
		return
	var entry: Dictionary = _buttons[btn_id]
	var btn: Button = entry.get("button", null)
	if btn == null:
		return
	if data.has("label"):
		btn.text = data["label"]
		entry["label"] = data["label"]
	if data.has("icon"):
		var icon_path: String = data["icon"]
		if not icon_path.is_empty():
			var icon: Texture2D = AssetsPaths.load_texture(icon_path)
			btn.icon = icon
			btn.add_theme_constant_override("icon_max_width", BTN_SIZE - 8)
			entry["icon"] = icon
	if data.has("callback"):
		var old_cb: Callable = entry.get("callback", Callable())
		if old_cb.is_valid():
			if btn.pressed.is_connected(old_cb):
				btn.pressed.disconnect(old_cb)
		var new_cb: Callable = data["callback"]
		if new_cb.is_valid():
			btn.pressed.connect(new_cb)
			entry["callback"] = new_cb

# ============================================================
# 公开 API（供 MOD 脚本直接调用）
# ============================================================
func add_button(btn_id: String, label: String, icon: Texture2D, callback: Callable) -> void:
	## MOD 可直接调用此方法注册新按钮
	var data: Dictionary = {
		"id": btn_id,
		"label": label,
		"icon": "",
		"callback": callback
	}
	if icon != null:
		# icon 已加载，直接传入路径绕过 load
		_on_register_button_with_icon(data, icon)
	else:
		_on_register_button(data)

func _on_register_button_with_icon(data: Dictionary, icon: Texture2D) -> void:
	var btn_id: String = data.get("id", "")
	if btn_id.is_empty() or _buttons.has(btn_id):
		return
	var label: String = data.get("label", btn_id)
	var callback: Callable = data.get("callback", Callable())
	var btn: Button = Button.new()
	btn.name = "Btn_" + btn_id
	btn.text = label
	btn.icon = icon
	btn.add_theme_constant_override("icon_max_width", BTN_SIZE - 8)
	btn.custom_minimum_size = Vector2(TOOLBAR_WIDTH - 12, BTN_SIZE)
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.85, 0.3))
	if callback.is_valid():
		btn.pressed.connect(callback)
	_vbox.add_child(btn)
	_buttons[btn_id] = {
		"button": btn,
		"label": label,
		"icon": icon,
		"callback": callback,
		"builtin": false
	}
	_layout()

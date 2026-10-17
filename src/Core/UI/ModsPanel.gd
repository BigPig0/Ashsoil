extends Control
class_name ModsPanel
## MOD 管理面板（主菜单"MOD 管理"按钮）
## 实现策划案 §2.15.11
##
## 布局：
##   - 左：已安装 MOD 列表（名称 + 版本 + 启用开关 + 已加载状态）
##   - 右：选中 MOD 的详情（ID / 描述 / 作者 / 依赖关系 + 冲突警告）
##   - 底部：返回按钮 + 提示文字"启用/禁用下次启动生效"
##
## 接入方式：MainMenu._on_mods_pressed 调用 show_panel()

signal back_pressed

# ============================================================
# State
# ============================================================
var _mod_list_container: VBoxContainer = null
var _detail_panel: Panel = null
var _detail_labels: Dictionary = {}  # { field: Label }
var _selected_mod_id: String = ""
var _mod_checkboxes: Dictionary = {}  # { mod_id: CheckBox }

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
	# 半透明背景
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.05, 0.05, 0.08, 0.95)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	# 标题
	var title: Label = Label.new()
	title.text = "MOD 管理"
	title.add_theme_font_size_override("font_size", 28)
	title.position = Vector2(40, 30)
	title.size = Vector2(400, 40)
	add_child(title)

	var subtitle: Label = Label.new()
	subtitle.text = "启用/禁用将在下次启动游戏时生效"
	subtitle.add_theme_font_size_override("font_size", 14)
	subtitle.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8))
	subtitle.position = Vector2(40, 75)
	subtitle.size = Vector2(600, 20)
	add_child(subtitle)

	# 左侧 MOD 列表（ScrollContainer）
	var list_scroll: ScrollContainer = ScrollContainer.new()
	list_scroll.position = Vector2(40, 110)
	list_scroll.size = Vector2(500, 580)
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(list_scroll)

	_mod_list_container = VBoxContainer.new()
	_mod_list_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mod_list_container.add_theme_constant_override("separation", 4)
	list_scroll.add_child(_mod_list_container)

	# 右侧详情面板
	_detail_panel = Panel.new()
	_detail_panel.position = Vector2(560, 110)
	_detail_panel.size = Vector2(1320, 580)
	add_child(_detail_panel)

	var detail_title: Label = Label.new()
	detail_title.text = "MOD 详情"
	detail_title.add_theme_font_size_override("font_size", 20)
	detail_title.position = Vector2(20, 15)
	detail_title.size = Vector2(400, 30)
	_detail_panel.add_child(detail_title)

	var fields: Array[String] = [
		"id", "name", "version", "author", "api_version", "load_priority",
		"entry_point", "loaded", "dependencies", "conflicts", "description"
	]
	var y_offset: int = 60
	for field in fields:
		var label: Label = Label.new()
		label.text = ""
		label.add_theme_font_size_override("font_size", 14)
		label.position = Vector2(20, y_offset)
		label.size = Vector2(1280, 24)
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_detail_panel.add_child(label)
		_detail_labels[field] = label
		y_offset += 30

	# 底部按钮
	var back_btn: Button = Button.new()
	back_btn.text = "返回"
	back_btn.position = Vector2(40, 700)
	back_btn.size = Vector2(120, 40)
	back_btn.add_theme_font_size_override("font_size", 16)
	back_btn.pressed.connect(_on_back_pressed)
	add_child(back_btn)

	var reload_btn: Button = Button.new()
	reload_btn.text = "刷新列表"
	reload_btn.position = Vector2(180, 700)
	reload_btn.size = Vector2(120, 40)
	reload_btn.add_theme_font_size_override("font_size", 16)
	reload_btn.pressed.connect(_refresh_list)
	add_child(reload_btn)

# ============================================================
# Public API
# ============================================================
func show_panel() -> void:
	_refresh_list()
	visible = true

func hide_panel() -> void:
	visible = false

# ============================================================
# 内部逻辑
# ============================================================
func _refresh_list() -> void:
	# 清空列表
	for child in _mod_list_container.get_children():
		child.queue_free()
	_mod_checkboxes.clear()

	# 添加本体（core）作为只读项
	_add_core_entry()

	# 获取所有 MOD 并按 load_priority 排序
	var mods: Array = ModManager.get_all_mods()
	for mod_info in mods:
		_add_mod_entry(mod_info)

	# 默认选中第一个 MOD
	if _selected_mod_id.is_empty() and mods.size() > 0:
		_select_mod(mods[0].id)

func _add_core_entry() -> void:
	## 本体 core 作为只读条目（不可禁用）
	var row: HBoxContainer = HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)

	var name_label: Label = Label.new()
	name_label.text = "Ashsoil: Awakening Land (本体)"
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_color_override("font_color", Color(0.9, 0.85, 0.5))
	row.add_child(name_label)

	var version_label: Label = Label.new()
	version_label.text = "v1.0"
	version_label.add_theme_font_size_override("font_size", 13)
	version_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	row.add_child(version_label)

	var core_check: CheckBox = CheckBox.new()
	core_check.text = "本体"
	core_check.disabled = true
	core_check.button_pressed = true
	row.add_child(core_check)

	_mod_list_container.add_child(row)

func _add_mod_entry(mod_info) -> void:
	## 添加 MOD 条目
	var row: HBoxContainer = HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)

	# 选中事件
	var btn: Button = Button.new()
	btn.text = "▶"
	btn.custom_minimum_size = Vector2(30, 30)
	btn.add_theme_font_size_override("font_size", 12)
	btn.pressed.connect(_select_mod.bind(mod_info.id))
	row.add_child(btn)

	var name_label: Label = Label.new()
	name_label.text = "%s" % [mod_info.name]
	name_label.add_theme_font_size_override("font_size", 14)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)

	var version_label: Label = Label.new()
	version_label.text = "v%s" % [mod_info.version]
	version_label.add_theme_font_size_override("font_size", 12)
	version_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	row.add_child(version_label)

	# 加载状态指示
	var status_label: Label = Label.new()
	if mod_info.loaded:
		status_label.text = "[已加载]"
		status_label.add_theme_color_override("font_color", Color(0.5, 0.9, 0.5))
	else:
		status_label.text = "[未加载]"
		status_label.add_theme_color_override("font_color", Color(0.8, 0.6, 0.3))
	status_label.add_theme_font_size_override("font_size", 12)
	row.add_child(status_label)

	# 启用开关
	var check: CheckBox = CheckBox.new()
	check.text = "启用"
	check.button_pressed = ModManager.is_mod_enabled(mod_info.id)
	check.toggled.connect(_on_mod_toggled.bind(mod_info.id))
	row.add_child(check)
	_mod_checkboxes[mod_info.id] = check

	_mod_list_container.add_child(row)

func _select_mod(mod_id: String) -> void:
	_selected_mod_id = mod_id
	_update_detail()

func _update_detail() -> void:
	## 更新右侧详情面板
	if _selected_mod_id.is_empty():
		return

	var info = ModManager.get_mod_info(_selected_mod_id)
	if info == null:
		# 选中了本体
		if _selected_mod_id == "core":
			_set_label("id", "ID: core")
			_set_label("name", "名称: Ashsoil: Awakening Land (本体)")
			_set_label("version", "版本: 1.0")
			_set_label("author", "作者: Ashsoil Team")
			_set_label("api_version", "API 版本: 1.0")
			_set_label("load_priority", "加载优先级: -∞ (最先加载)")
			_set_label("entry_point", "入口脚本: (无)")
			_set_label("loaded", "状态: 已加载")
			_set_label("dependencies", "依赖: (无)")
			_set_label("conflicts", "冲突: 无")
			_set_label("description", "描述: 游戏本体，所有核心系统的容器")
		return

	_set_label("id", "ID: %s" % info.id)
	_set_label("name", "名称: %s" % info.name)
	_set_label("version", "版本: %s" % info.version)
	var author: String = String(info.manifest.get("author", "未知"))
	_set_label("author", "作者: %s" % author)
	_set_label("api_version", "API 版本: %s" % (info.api_version if not info.api_version.is_empty() else "(未声明)"))
	_set_label("load_priority", "加载优先级: %d" % info.load_priority)
	_set_label("entry_point", "入口脚本: %s" % (info.entry_point if not info.entry_point.is_empty() else "(无)"))
	_set_label("loaded", "状态: %s" % ("已加载" if info.loaded else "未加载"))

	# 依赖关系
	var dep_ids: Array[String] = info.get_dependency_ids()
	var dep_check: Dictionary = ModManager.check_dependencies_satisfied(info.id)
	if dep_ids.is_empty():
		_set_label("dependencies", "依赖: (无)")
	else:
		var dep_text: String = "依赖:\n"
		for dep_id in dep_ids:
			var status: String = "✓ 已加载" if dep_check.get("loaded", []).has(dep_id) else "✗ 缺失"
			dep_text += "  - %s: %s\n" % [dep_id, status]
		if not bool(dep_check.get("satisfied", true)):
			dep_text += "⚠ 依赖未满足，MOD 无法加载"
		_set_label("dependencies", dep_text)

	# 冲突检测
	var conflicts: Array = ModManager.get_mod_conflicts(info.id)
	if conflicts.is_empty():
		_set_label("conflicts", "冲突: 无")
	else:
		var conflict_text: String = "冲突:\n"
		for c in conflicts:
			conflict_text += "  ⚠ [%s] 与 %s: %s\n" % [c.get("type", ""), c.get("with", ""), c.get("detail", "")]
		_set_label("conflicts", conflict_text)

	# 描述
	var description: String = String(info.manifest.get("description", "(无描述)"))
	_set_label("description", "描述: %s" % description)

func _set_label(field: String, text: String) -> void:
	if _detail_labels.has(field):
		_detail_labels[field].text = text

# ============================================================
# 事件处理
# ============================================================
func _on_mod_toggled(toggled: bool, mod_id: String) -> void:
	## MOD 启用/禁用切换
	ModManager.set_mod_enabled(mod_id, toggled)
	print("[ModsPanel] MOD '%s' 已%s（下次启动生效）" % [mod_id, "启用" if toggled else "禁用"])
	# 更新详情面板（如果当前选中的就是这个 MOD）
	if _selected_mod_id == mod_id:
		_update_detail()

func _on_back_pressed() -> void:
	hide_panel()
	back_pressed.emit()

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
var _mod_editor: ModEditorUI3D = null

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	visible = false
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：重建面板并恢复选中项
	var was_visible: bool = visible
	var prev_selected: String = _selected_mod_id
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_detail_labels.clear()
	_mod_checkboxes.clear()
	_mod_editor = null
	_build_ui()
	_refresh_list()
	if not prev_selected.is_empty():
		_select_mod(prev_selected)
	visible = was_visible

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
	title.text = I18nManager.t("ui.mods.title")
	title.add_theme_font_size_override("font_size", 28)
	title.position = Vector2(40, 30)
	title.size = Vector2(400, 40)
	add_child(title)

	var subtitle: Label = Label.new()
	subtitle.text = I18nManager.t("ui.mods.subtitle")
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
	detail_title.text = I18nManager.t("ui.mods.detail_title")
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
	back_btn.text = I18nManager.t("ui.common.back")
	back_btn.position = Vector2(40, 700)
	back_btn.size = Vector2(120, 40)
	back_btn.add_theme_font_size_override("font_size", 16)
	back_btn.pressed.connect(_on_back_pressed)
	add_child(back_btn)

	var reload_btn: Button = Button.new()
	reload_btn.text = I18nManager.t("ui.mods.reload")
	reload_btn.position = Vector2(180, 700)
	reload_btn.size = Vector2(120, 40)
	reload_btn.add_theme_font_size_override("font_size", 16)
	reload_btn.pressed.connect(_refresh_list)
	add_child(reload_btn)

	# 游戏内 MOD 编辑器覆盖层（core 与各 MOD 独立读写）
	_mod_editor = ModEditorUI3D.new()
	_mod_editor.name = "ModEditor"
	_mod_editor.set_anchors_preset(Control.PRESET_FULL_RECT)
	_mod_editor.visible = false
	_mod_editor.closed.connect(_on_mod_editor_closed)
	add_child(_mod_editor)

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
	name_label.text = I18nManager.t("ui.mods.core_name")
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
	core_check.text = I18nManager.t("ui.mods.core_check")
	core_check.disabled = true
	core_check.button_pressed = true
	row.add_child(core_check)

	var core_edit: Button = UITheme3D.ghost_button(I18nManager.t("ui.mods.edit"), Vector2(52, 28))
	core_edit.focus_mode = Control.FOCUS_NONE
	core_edit.pressed.connect(_open_editor.bind("core"))
	row.add_child(core_edit)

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
	name_label.clip_text = true
	row.add_child(name_label)

	var version_label: Label = Label.new()
	version_label.text = "v%s" % [mod_info.version]
	version_label.add_theme_font_size_override("font_size", 12)
	version_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	row.add_child(version_label)

	# 加载状态指示
	var status_label: Label = Label.new()
	if mod_info.loaded:
		status_label.text = I18nManager.t("ui.mods.loaded_tag")
		status_label.add_theme_color_override("font_color", Color(0.5, 0.9, 0.5))
	else:
		status_label.text = I18nManager.t("ui.mods.not_loaded_tag")
		status_label.add_theme_color_override("font_color", Color(0.8, 0.6, 0.3))
	status_label.add_theme_font_size_override("font_size", 12)
	row.add_child(status_label)

	# 启用开关
	var check: CheckBox = CheckBox.new()
	check.text = I18nManager.t("ui.mods.enable")
	check.button_pressed = ModManager.is_mod_enabled(mod_info.id)
	check.toggled.connect(_on_mod_toggled.bind(mod_info.id))
	row.add_child(check)
	_mod_checkboxes[mod_info.id] = check

	var edit_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.mods.edit"), Vector2(52, 28))
	edit_btn.focus_mode = Control.FOCUS_NONE
	edit_btn.pressed.connect(_open_editor.bind(str(mod_info.id)))
	row.add_child(edit_btn)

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
			_set_label("id", I18nManager.t("ui.mods.field.id", {"value": "core"}))
			_set_label("name", I18nManager.t("ui.mods.field.name", {"value": I18nManager.t("ui.mods.core_name")}))
			_set_label("version", I18nManager.t("ui.mods.field.version", {"value": "1.0"}))
			_set_label("author", I18nManager.t("ui.mods.field.author", {"value": "Ashsoil Team"}))
			_set_label("api_version", I18nManager.t("ui.mods.field.api_version", {"value": "1.0"}))
			_set_label("load_priority", I18nManager.t("ui.mods.field.load_priority", {"value": I18nManager.t("ui.mods.core_priority")}))
			_set_label("entry_point", I18nManager.t("ui.mods.field.entry_point", {"value": I18nManager.t("ui.mods.none")}))
			_set_label("loaded", I18nManager.t("ui.mods.field.loaded", {"value": I18nManager.t("ui.mods.status_loaded")}))
			_set_label("dependencies", I18nManager.t("ui.mods.field.dependencies", {"value": I18nManager.t("ui.mods.none")}))
			_set_label("conflicts", I18nManager.t("ui.mods.field.conflicts", {"value": I18nManager.t("ui.mods.no_conflicts")}))
			_set_label("description", I18nManager.t("ui.mods.field.description", {"value": I18nManager.t("ui.mods.core_description")}))
		return

	_set_label("id", I18nManager.t("ui.mods.field.id", {"value": info.id}))
	_set_label("name", I18nManager.t("ui.mods.field.name", {"value": info.name}))
	_set_label("version", I18nManager.t("ui.mods.field.version", {"value": info.version}))
	var author: String = String(info.manifest.get("author", I18nManager.t("ui.mods.unknown")))
	_set_label("author", I18nManager.t("ui.mods.field.author", {"value": author}))
	_set_label("api_version", I18nManager.t("ui.mods.field.api_version", {
		"value": info.api_version if not info.api_version.is_empty() else I18nManager.t("ui.mods.undeclared"),
	}))
	_set_label("load_priority", I18nManager.t("ui.mods.field.load_priority", {"value": info.load_priority}))
	_set_label("entry_point", I18nManager.t("ui.mods.field.entry_point", {
		"value": info.entry_point if not info.entry_point.is_empty() else I18nManager.t("ui.mods.none"),
	}))
	_set_label("loaded", I18nManager.t("ui.mods.field.loaded", {
		"value": I18nManager.t("ui.mods.status_loaded") if info.loaded else I18nManager.t("ui.mods.status_not_loaded"),
	}))

	# 依赖关系
	var dep_ids: Array[String] = info.get_dependency_ids()
	var dep_check: Dictionary = ModManager.check_dependencies_satisfied(info.id)
	if dep_ids.is_empty():
		_set_label("dependencies", I18nManager.t("ui.mods.field.dependencies", {"value": I18nManager.t("ui.mods.none")}))
	else:
		var dep_text: String = I18nManager.t("ui.mods.dependencies_header")
		for dep_id in dep_ids:
			var status: String = I18nManager.t("ui.mods.dep_loaded") if dep_check.get("loaded", []).has(dep_id) else I18nManager.t("ui.mods.dep_missing")
			dep_text += I18nManager.t("ui.mods.dep_line", {"id": dep_id, "status": status})
		if not bool(dep_check.get("satisfied", true)):
			dep_text += I18nManager.t("ui.mods.dep_unsatisfied")
		_set_label("dependencies", dep_text)

	# 冲突检测
	var conflicts: Array = ModManager.get_mod_conflicts(info.id)
	if conflicts.is_empty():
		_set_label("conflicts", I18nManager.t("ui.mods.field.conflicts", {"value": I18nManager.t("ui.mods.no_conflicts")}))
	else:
		var conflict_text: String = I18nManager.t("ui.mods.conflicts_header")
		for c in conflicts:
			conflict_text += I18nManager.t("ui.mods.conflict_line", {
				"type": str(c.get("type", "")), "with": str(c.get("with", "")), "detail": str(c.get("detail", "")),
			})
		_set_label("conflicts", conflict_text)

	# 描述
	var description: String = String(info.manifest.get("description", I18nManager.t("ui.mods.no_description")))
	_set_label("description", I18nManager.t("ui.mods.field.description", {"value": description}))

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

func _open_editor(source_id: String) -> void:
	if _mod_editor == null:
		return
	_mod_editor.open_source(source_id)


func _on_mod_editor_closed() -> void:
	_refresh_list()


func _on_back_pressed() -> void:
	hide_panel()
	back_pressed.emit()

extends Control
class_name CharacterSelectionUI
## 角色选择界面（策划案 §8.3.1）
##
## 列出已保存角色，玩家可选中已有角色或新建角色。
## 选中并继续 → 进入世界选择/创建界面
## 新建角色 → 切换到 CharacterCreationUI

# ============================================================
# Signals
# ============================================================
signal continue_pressed(char_data: Dictionary)
signal create_new_pressed
signal back_pressed

# ============================================================
# State
# ============================================================
var _characters: Array[Dictionary] = []
var _selected_index: int = -1

# UI 节点
var _char_list: ItemList
var _preview_model: CharacterModel = null
var _preview_subviewport: SubViewport = null
var _preview_svp_container: SubViewportContainer = null
var _preview_dragging: bool = false
var _name_label: Label
var _created_label: Label
var _last_world_label: Label
var _play_time_label: Label
var _attr_labels: Dictionary = {}  # { attr_key: Label }（与创建页一致：力量/敏捷/速度）
var _skill_name_label: Label
var _skill_desc_label: Label

# 属性显示名（与 CharacterCreationUI 一致）
const ATTR_NAME_KEYS: Dictionary = {
	"strength": "ui.char_create.attr.strength",
	"agility": "ui.char_create.attr.agility",
	"speed": "ui.char_create.attr.speed"
}

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_build_ui()
	_refresh_character_list()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：重建界面并恢复选中角色
	var was_visible: bool = visible
	var prev_selected: int = _selected_index
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_attr_labels.clear()
	_build_ui()
	_refresh_character_list()
	if prev_selected >= 0 and prev_selected < _char_list.item_count:
		_char_list.select(prev_selected)
		_on_character_selected(prev_selected)
	visible = was_visible

func _build_ui() -> void:
	# 背景（程序化渐变 + 余烬，与主菜单同语言）
	add_child(UITheme3D.menu_background(true))

	# 标题（顶部居中）
	var title_box: VBoxContainer = VBoxContainer.new()
	title_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	title_box.grow_vertical = Control.GROW_DIRECTION_END
	title_box.position.y = 26
	title_box.add_theme_constant_override("separation", 2)
	add_child(title_box)
	var title: Label = UITheme3D.title_label(I18nManager.t("ui.char_select.title"), UITheme3D.FONT_H1)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_box.add_child(title)
	var subtitle: Label = UITheme3D.label(I18nManager.t("ui.char_select.subtitle"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_box.add_child(subtitle)

	# 三栏布局（锚点铺满，随窗口缩放）
	var layout: HBoxContainer = HBoxContainer.new()
	layout.name = "Layout"
	layout.set_anchors_preset(Control.PRESET_FULL_RECT)
	layout.offset_left = 60.0
	layout.offset_right = -60.0
	layout.offset_top = 104.0
	layout.offset_bottom = -124.0
	layout.add_theme_constant_override("separation", 20)
	add_child(layout)

	# 左：角色列表（画框 + 主题化列表）
	var list_frame: PanelContainer = PanelContainer.new()
	list_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	layout.add_child(list_frame)
	_char_list = ItemList.new()
	UITheme3D.style_item_list(_char_list)
	_char_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_char_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_char_list.custom_minimum_size = Vector2(320, 0)
	_char_list.item_selected.connect(_on_character_selected)
	list_frame.add_child(_char_list)

	# 中：角色 3D 预览（鼠标拖动转向，通用交互）
	var preview_container: Control = Control.new()
	preview_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.add_child(preview_container)

	var preview_frame: PanelContainer = PanelContainer.new()
	preview_frame.set_anchors_preset(Control.PRESET_CENTER)
	preview_frame.grow_horizontal = Control.GROW_DIRECTION_BOTH
	preview_frame.grow_vertical = Control.GROW_DIRECTION_BOTH
	preview_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	preview_container.add_child(preview_frame)
	var preview_svp_container: SubViewportContainer = SubViewportContainer.new()
	preview_svp_container.custom_minimum_size = Vector2(320, 500)
	preview_svp_container.size = Vector2(320, 500)
	preview_svp_container.stretch = true
	preview_frame.add_child(preview_svp_container)
	_preview_subviewport = SubViewport.new()
	_preview_subviewport.size = Vector2(320, 500)
	_preview_subviewport.own_world_3d = true
	preview_svp_container.add_child(_preview_subviewport)
	var preview_world: Node3D = Node3D.new()
	_preview_subviewport.add_child(preview_world)
	_preview_model = CharacterModel.new()
	preview_world.add_child(_preview_model)
	var light: DirectionalLight3D = DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 30, 0)
	light.light_energy = 1.1
	preview_world.add_child(light)
	var cam: Camera3D = Camera3D.new()
	cam.look_at_from_position(Vector3(0, 1.4, 2.4), Vector3(0, 1.0, 0))
	cam.fov = 45
	preview_world.add_child(cam)
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.12, 0.13, 0.16)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.8, 0.8, 0.85)
	e.ambient_light_energy = 0.7
	env.environment = e
	preview_world.add_child(env)
	# 鼠标拖动转向（通用交互：按住左键水平拖）
	preview_svp_container.gui_input.connect(_on_preview_drag)
	var drag_hint: Label = UITheme3D.label(I18nManager.t("ui.char_select.drag_hint"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	drag_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	drag_hint.grow_horizontal = Control.GROW_DIRECTION_BOTH
	drag_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	drag_hint.position.y = -20
	drag_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_container.add_child(drag_hint)

	# 右：信息栏（画框内）
	var info_frame: PanelContainer = PanelContainer.new()
	info_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	layout.add_child(info_frame)
	var info_panel: VBoxContainer = VBoxContainer.new()
	info_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_panel.custom_minimum_size = Vector2(300, 0)
	info_panel.add_theme_constant_override("separation", 12)
	info_frame.add_child(info_panel)

	info_panel.add_child(UITheme3D.label(I18nManager.t("ui.char_select.info"), UITheme3D.FONT_H2, UITheme3D.ACCENT))
	_name_label = _make_label(I18nManager.t("ui.char_select.name", {"value": "-"}), UITheme3D.FONT_BODY)
	info_panel.add_child(_name_label)
	_created_label = _make_label(I18nManager.t("ui.char_select.created", {"value": "-"}), UITheme3D.FONT_SMALL)
	info_panel.add_child(_created_label)
	_last_world_label = _make_label(I18nManager.t("ui.char_select.last_world", {"value": "-"}), UITheme3D.FONT_SMALL)
	info_panel.add_child(_last_world_label)
	_play_time_label = _make_label(I18nManager.t("ui.char_select.play_time", {"value": "-"}), UITheme3D.FONT_SMALL)
	info_panel.add_child(_play_time_label)

	# 角色属性（与创建角色页一致：力量/敏捷/速度）
	info_panel.add_child(_make_separator())
	info_panel.add_child(UITheme3D.label(I18nManager.t("ui.char_select.attributes"), UITheme3D.FONT_BODY, UITheme3D.ACCENT))
	for attr_key in ATTR_NAME_KEYS:
		var attr_label: Label = _make_label(I18nManager.t("ui.char_select.attr_value", {
			"label": I18nManager.t(String(ATTR_NAME_KEYS[attr_key])), "value": "-",
		}), UITheme3D.FONT_BODY)
		_attr_labels[attr_key] = attr_label
		info_panel.add_child(attr_label)

	# 先天（与创建角色页一致：具体天赋/技能/物品/工具，显示名称 + 类型）
	info_panel.add_child(_make_separator())
	info_panel.add_child(UITheme3D.label(I18nManager.t("ui.char_select.innate"), UITheme3D.FONT_BODY, UITheme3D.ACCENT))
	_skill_name_label = _make_label("-", UITheme3D.FONT_BODY)
	info_panel.add_child(_skill_name_label)
	_skill_desc_label = _make_label("", UITheme3D.FONT_SMALL)
	_skill_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_skill_desc_label.add_theme_color_override("font_color", Color(0.78, 0.78, 0.85))
	info_panel.add_child(_skill_desc_label)

	# 底部按钮（锚点居中：返回 | 新建 | 删除 | 选中并继续[主按钮]）
	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.name = "BottomBar"
	bottom_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bottom_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom_bar.position.y = -28
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_bar.add_theme_constant_override("separation", 24)
	add_child(bottom_bar)

	_add_button(bottom_bar, I18nManager.t("ui.common.back"), _on_back_pressed, UITheme3D.ghost_button(I18nManager.t("ui.common.back"), Vector2(130, 44)))
	_add_button(bottom_bar, I18nManager.t("ui.char_select.create"), _on_create_new_pressed, UITheme3D.ghost_button(I18nManager.t("ui.char_select.create"), Vector2(150, 44)))
	_add_button(bottom_bar, I18nManager.t("ui.char_select.delete"), _on_delete_pressed, UITheme3D.danger_button(I18nManager.t("ui.char_select.delete"), Vector2(150, 44)))
	_add_button(bottom_bar, I18nManager.t("ui.char_select.continue"), _on_continue_pressed, UITheme3D.primary_button(I18nManager.t("ui.char_select.continue"), Vector2(200, 44)))
	if visible:
		_char_list.grab_focus.call_deferred()

func _add_button(parent: Control, text: String, callback: Callable, styled: Button) -> Button:
	styled.text = text
	styled.pressed.connect(callback)
	parent.add_child(styled)
	return styled

func _make_label(text: String, font_size: int) -> Label:
	var label: Label = UITheme3D.label(text, font_size)
	return label

func _make_separator() -> HSeparator:
	var sep: HSeparator = HSeparator.new()
	sep.add_theme_constant_override("separation", 4)
	sep.modulate = Color(1, 1, 1, 0.25)
	return sep

# ============================================================
# Data
# ============================================================
func _refresh_character_list() -> void:
	_char_list.clear()
	_characters = SaveSystem.list_characters()
	if _characters.is_empty():
		_char_list.add_item(I18nManager.t("ui.char_select.empty"))
		_char_list.set_item_disabled(0, true)
		return
	for char_data in _characters:
		var name_val: Variant = char_data.get("name", I18nManager.t("ui.char_select.unnamed"))
		var name: String = String(name_val) if name_val != null else I18nManager.t("ui.char_select.unnamed")
		var created: int = int(char_data.get("created_at", 0) if char_data.get("created_at") != null else 0)
		var created_str: String = Time.get_datetime_string_from_unix_time(created, true) if created > 0 else I18nManager.t("ui.char_select.unknown")
		_char_list.add_item(I18nManager.t("ui.char_select.item", {"name": name, "date": created_str}))
	_selected_index = -1

func _on_character_selected(index: int) -> void:
	if index < 0 or index >= _characters.size():
		return
	_selected_index = index
	var char_data: Dictionary = _characters[index]
	# 更新预览（3D 模型，恢复该角色存档外观）
	_preview_model.visible = true
	_preview_model.rotation.y = 0.0
	var appearance_val: Variant = char_data.get("appearance", {})
	if appearance_val != null and appearance_val is Dictionary and not (appearance_val as Dictionary).is_empty():
		_preview_model.import_2d_appearance(appearance_val as Dictionary)
	# 更新信息
	var name_val: Variant = char_data.get("name", "-")
	_name_label.text = I18nManager.t("ui.char_select.name", {"value": String(name_val) if name_val != null else "-"})
	var created_val: Variant = char_data.get("created_at", 0)
	var created: int = int(created_val) if created_val != null else 0
	_created_label.text = I18nManager.t("ui.char_select.created", {
		"value": Time.get_datetime_string_from_unix_time(created, true) if created > 0 else "-",
	})
	var last_world_val: Variant = char_data.get("last_played_world", "")
	var last_world: String = ""
	if last_world_val != null:
		last_world = String(last_world_val)
		if last_world == "null":
			last_world = ""
	_last_world_label.text = I18nManager.t("ui.char_select.last_world", {"value": last_world if not last_world.is_empty() else "-"})
	var play_time_val: Variant = char_data.get("play_time", 0)
	var play_time: float = float(play_time_val) if play_time_val != null else 0.0
	_play_time_label.text = I18nManager.t("ui.char_select.play_time", {
		"value": I18nManager.t("ui.char_select.play_hours", {"value": "%.1f" % (play_time / 3600.0)}),
	})

	# 角色属性（与创建角色页一致）
	var attributes: Dictionary = char_data.get("attributes", {}) if char_data.get("attributes", null) is Dictionary else {}
	for attr_key in _attr_labels:
		var attr_label: Label = _attr_labels[attr_key]
		if attr_label:
			var value: int = int(attributes.get(attr_key, 10))
			attr_label.text = I18nManager.t("ui.char_select.attr_value", {
				"label": I18nManager.t(String(ATTR_NAME_KEYS.get(attr_key, attr_key))), "value": value,
			})

	# 先天（与创建角色页一致：具体天赋/技能/物品/工具，显示名称 + 类型）
	var skills: Array = char_data.get("skills", []) if char_data.get("skills", null) is Array else []
	if skills.is_empty():
		_skill_name_label.text = "-"
		_skill_desc_label.text = ""
	else:
		# 汇总展示所有先天条目（可能多条），附类型徽标；名称/描述缺失从 registry 补全
		var name_parts: PackedStringArray = []
		var desc_parts: PackedStringArray = []
		for entry in skills:
			if not (entry is Dictionary):
				continue
			var skill: Dictionary = entry
			var skill_id: String = String(skill.get("id", ""))
			var skill_name: String = I18nManager.data_display_name(skill)
			var skill_desc: String = I18nManager.data_text(skill, "description")
			var inbound_cat: String = String(skill.get("category", ""))
			# 旧存档无 category：按 skills→talents→items→tools 判定
			if inbound_cat == "" and not skill_id.is_empty():
				if DataRegistry.get_data("skills", skill_id) is Dictionary:
					inbound_cat = "skill"
				elif DataRegistry.get_data("talents", skill_id) is Dictionary:
					inbound_cat = "talent"
				elif DataRegistry.get_data("items", skill_id) is Dictionary:
					inbound_cat = "item"
				elif DataRegistry.get_data("tools", skill_id) is Dictionary:
					inbound_cat = "tool"
			# 类型名按类别翻译（Congenital.TYPE_LABELS 保留为数据侧中文，避免影响数据/测试）
			var type_key: String = "ui.char_select.type.%s" % inbound_cat
			var type_label: String = I18nManager.t(type_key)
			if type_label == type_key:
				type_label = I18nManager.t("ui.char_select.type_fallback")
			if (skill_name.is_empty() or skill_desc.is_empty()) and not skill_id.is_empty():
				var skill_data: Dictionary = {}
				match inbound_cat:
					"skill":
						skill_data = DataRegistry.get_data("skills", skill_id)
					"talent":
						skill_data = DataRegistry.get_data("talents", skill_id)
					"tool":
						skill_data = DataRegistry.get_data("tools", skill_id)
					"item", _:
						skill_data = DataRegistry.get_data("items", skill_id)
				if not skill_data.is_empty():
					if skill_name.is_empty():
						skill_name = I18nManager.data_display_name(skill_data, "ui.char_select.unknown_name")
					if skill_desc.is_empty():
						skill_desc = I18nManager.data_text(skill_data, "description")
			var qty: int = int(skill.get("quantity", 1))
			name_parts.append(I18nManager.t("ui.char_select.innate_line", {"type": type_label, "name": skill_name if not skill_name.is_empty() else skill_id}))
			if qty > 1:
				name_parts[name_parts.size() - 1] += I18nManager.t("ui.char_select.qty_suffix", {"count": qty})
			if not skill_desc.is_empty():
				desc_parts.append(skill_desc)
		_skill_name_label.text = I18nManager.t("game.list_separator").join(name_parts) if not name_parts.is_empty() else "-"
		_skill_desc_label.text = "\n".join(desc_parts)

# ============================================================
# Button Handlers
# ============================================================
func _on_continue_pressed() -> void:
	if _selected_index < 0 or _selected_index >= _characters.size():
		return
	var char_data: Dictionary = _characters[_selected_index]
	GameManager.select_character(char_data)
	continue_pressed.emit(char_data)

func _on_create_new_pressed() -> void:
	create_new_pressed.emit()

func _on_delete_pressed() -> void:
	## 删除选中的角色（先弹确认框）
	if _selected_index < 0 or _selected_index >= _characters.size():
		return
	var char_data: Dictionary = _characters[_selected_index]
	var char_id: String = String(char_data.get("char_id", ""))
	var char_name: String = String(char_data.get("name", I18nManager.t("ui.char_select.unnamed")))
	if char_id == "":
		return
	# 简单确认（用 AcceptDialog）
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.title = I18nManager.t("ui.char_select.delete_title")
	dialog.dialog_text = I18nManager.t("ui.char_select.delete_confirm", {"name": char_name})
	dialog.confirmed.connect(func(): _do_delete_character(char_id))
	add_child(dialog)
	dialog.popup_centered()

func _do_delete_character(char_id: String) -> void:
	## 实际执行删除
	var ok: bool = SaveSystem.delete_character(char_id)
	if ok:
		_refresh_character_list()
		# 清空预览与信息
		_name_label.text = I18nManager.t("ui.char_select.name", {"value": "-"})
		_created_label.text = I18nManager.t("ui.char_select.created", {"value": "-"})
		_last_world_label.text = I18nManager.t("ui.char_select.last_world", {"value": "-"})
		_play_time_label.text = I18nManager.t("ui.char_select.play_time", {"value": "-"})
		for attr_key in _attr_labels:
			var attr_label: Label = _attr_labels[attr_key]
			if attr_label:
				attr_label.text = I18nManager.t("ui.char_select.attr_value", {
					"label": I18nManager.t(String(ATTR_NAME_KEYS.get(attr_key, attr_key))), "value": "-",
				})
		_skill_name_label.text = "-"
		_skill_desc_label.text = ""
		if _preview_model != null:
			_preview_model.visible = false
	_selected_index = -1

func _on_back_pressed() -> void:
	back_pressed.emit()

# ============================================================
# Preview Drag（鼠标拖动转向，通用交互）
# ============================================================
func _on_preview_drag(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_preview_dragging = event.pressed
	elif event is InputEventMouseMotion and _preview_dragging:
		_preview_model.rotation.y -= event.relative.x * 0.01
	_preview_svp_container.accept_event()

# ============================================================
# Public API
# ============================================================
func refresh() -> void:
	_refresh_character_list()

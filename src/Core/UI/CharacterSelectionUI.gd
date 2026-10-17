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
var _preview_visual: SkeletonCharacter
var _name_label: Label
var _created_label: Label
var _last_world_label: Label
var _play_time_label: Label
var _attr_labels: Dictionary = {}  # { attr_key: Label }（与创建页一致：力量/敏捷/速度）
var _skill_name_label: Label
var _skill_desc_label: Label
var _preview_direction: int = 0  # 0=down, 1=left, 2=up, 3=right
var _direction_buttons: Array = []  # 4 个方向按钮（与创建页一致）

# 属性显示名（与 CharacterCreationUI 一致）
const ATTR_NAMES: Dictionary = {
	"strength": "力量",
	"agility": "敏捷",
	"speed": "速度"
}

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_build_ui()
	_refresh_character_list()

func _build_ui() -> void:
	# 背景
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.08, 0.08, 0.12, 0.95)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	# 标题
	var title: Label = _make_label("选择角色", 28)
	title.position = Vector2(0, 20)
	title.size = Vector2(get_viewport().get_visible_rect().size.x, 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(title)

	# 三栏布局
	var layout: HBoxContainer = HBoxContainer.new()
	layout.position = Vector2(50, 80)
	layout.size = Vector2(get_viewport().get_visible_rect().size.x - 100, 580)
	layout.add_theme_constant_override("separation", 20)
	add_child(layout)

	# 左：角色列表
	_char_list = ItemList.new()
	_char_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_char_list.custom_minimum_size = Vector2(300, 0)
	_char_list.item_selected.connect(_on_character_selected)
	layout.add_child(_char_list)

	# 中：角色预览 + 方向切换
	var preview_container: Control = Control.new()
	preview_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_container.custom_minimum_size = Vector2(300, 0)
	layout.add_child(preview_container)

	_preview_visual = SkeletonCharacter.new()
	_preview_visual.position = Vector2(150, 300)
	_preview_visual.scale = Vector2(2.5, 2.5)
	preview_container.add_child(_preview_visual)

	# 四方向切换按钮（与创建角色页一致）
	var dir_row: HBoxContainer = HBoxContainer.new()
	dir_row.position = Vector2(105, 470)
	dir_row.alignment = BoxContainer.ALIGNMENT_CENTER
	dir_row.add_theme_constant_override("separation", 12)
	preview_container.add_child(dir_row)
	var dir_labels: Array = ["↓", "←", "↑", "→"]
	var dir_tips: Array = ["正面", "左侧", "背面", "右侧"]
	for i in range(4):
		var dir_btn: Button = Button.new()
		dir_btn.text = dir_labels[i]
		dir_btn.tooltip_text = dir_tips[i]
		dir_btn.toggle_mode = true
		dir_btn.custom_minimum_size = Vector2(56, 40)
		dir_btn.pressed.connect(_on_direction_pressed.bind(i))
		dir_row.add_child(dir_btn)
		_direction_buttons.append(dir_btn)
	_set_direction(_preview_direction)

	# 右：信息显示
	var info_panel: VBoxContainer = VBoxContainer.new()
	info_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_panel.custom_minimum_size = Vector2(280, 0)
	info_panel.add_theme_constant_override("separation", 15)
	layout.add_child(info_panel)

	info_panel.add_child(_make_label("角色信息", 22))
	_name_label = _make_label("名称: -", 16)
	info_panel.add_child(_name_label)
	_created_label = _make_label("创建时间: -", 14)
	info_panel.add_child(_created_label)
	_last_world_label = _make_label("上次游玩世界: -", 14)
	info_panel.add_child(_last_world_label)
	_play_time_label = _make_label("游玩时长: -", 14)
	info_panel.add_child(_play_time_label)

	# 角色属性（与创建角色页一致：力量/敏捷/速度）
	info_panel.add_child(_make_separator())
	info_panel.add_child(_make_label("角色属性", 18))
	for attr_key in ATTR_NAMES:
		var attr_label: Label = _make_label("%s: -" % ATTR_NAMES[attr_key], 16)
		_attr_labels[attr_key] = attr_label
		info_panel.add_child(attr_label)

	# 先天（与创建角色页一致：具体天赋/技能/物品/工具，显示名称 + 类型）
	info_panel.add_child(_make_separator())
	info_panel.add_child(_make_label("先天", 18))
	_skill_name_label = _make_label("-", 16)
	info_panel.add_child(_skill_name_label)
	_skill_desc_label = _make_label("", 14)
	_skill_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_skill_desc_label.add_theme_color_override("font_color", Color(0.78, 0.78, 0.85))
	info_panel.add_child(_skill_desc_label)

	# 底部按钮
	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.position = Vector2(50, 680)
	bottom_bar.size = Vector2(get_viewport().get_visible_rect().size.x - 100, 50)
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_bar.add_theme_constant_override("separation", 30)
	add_child(bottom_bar)

	_add_button(bottom_bar, "返回", _on_back_pressed)
	_add_button(bottom_bar, "新建角色", _on_create_new_pressed)
	_add_button(bottom_bar, "删除角色", _on_delete_pressed)
	_add_button(bottom_bar, "选中并继续", _on_continue_pressed)

func _add_button(parent: Control, text: String, callback: Callable) -> Button:
	var btn: Button = Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(160, 40)
	btn.pressed.connect(callback)
	parent.add_child(btn)
	return btn

func _make_label(text: String, font_size: int) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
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
		_char_list.add_item("（暂无角色，请新建）")
		_char_list.set_item_disabled(0, true)
		return
	for char_data in _characters:
		var name_val: Variant = char_data.get("name", "未命名")
		var name: String = String(name_val) if name_val != null else "未命名"
		var created: int = int(char_data.get("created_at", 0) if char_data.get("created_at") != null else 0)
		var created_str: String = Time.get_datetime_string_from_unix_time(created, true) if created > 0 else "未知"
		_char_list.add_item("%s\n  创建于 %s" % [name, created_str])
	_selected_index = -1

func _on_character_selected(index: int) -> void:
	if index < 0 or index >= _characters.size():
		return
	_selected_index = index
	var char_data: Dictionary = _characters[index]
	# 更新预览（重置为正面，避免切换角色时残留上一朝向）
	_preview_visual.visible = true
	_set_direction(0)
	var appearance_val: Variant = char_data.get("appearance", {})
	if appearance_val != null and appearance_val is Dictionary and not (appearance_val as Dictionary).is_empty():
		_preview_visual.import_appearance(appearance_val as Dictionary)
	# 更新信息
	var name_val: Variant = char_data.get("name", "-")
	_name_label.text = "名称: %s" % (String(name_val) if name_val != null else "-")
	var created_val: Variant = char_data.get("created_at", 0)
	var created: int = int(created_val) if created_val != null else 0
	_created_label.text = "创建时间: %s" % (Time.get_datetime_string_from_unix_time(created, true) if created > 0 else "-")
	var last_world_val: Variant = char_data.get("last_played_world", "")
	var last_world: String = ""
	if last_world_val != null:
		last_world = String(last_world_val)
		if last_world == "null":
			last_world = ""
	_last_world_label.text = "上次游玩世界: %s" % (last_world if not last_world.is_empty() else "-")
	var play_time_val: Variant = char_data.get("play_time", 0)
	var play_time: float = float(play_time_val) if play_time_val != null else 0.0
	_play_time_label.text = "游玩时长: %.1f 小时" % (play_time / 3600.0)

	# 角色属性（与创建角色页一致）
	var attributes: Dictionary = char_data.get("attributes", {}) if char_data.get("attributes", null) is Dictionary else {}
	for attr_key in _attr_labels:
		var attr_label: Label = _attr_labels[attr_key]
		if attr_label:
			var value: int = int(attributes.get(attr_key, 10))
			attr_label.text = "%s: %d" % [String(ATTR_NAMES.get(attr_key, attr_key)), value]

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
			var skill_name: String = String(skill.get("name", ""))
			var skill_desc: String = String(skill.get("description", ""))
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
			var type_label: String = String(Congenital.TYPE_LABELS.get(inbound_cat, "物品"))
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
						skill_name = String(skill_data.get("name", "未知"))
					if skill_desc.is_empty():
						skill_desc = String(skill_data.get("description", ""))
			var qty: int = int(skill.get("quantity", 1))
			name_parts.append("[%s] %s" % [type_label, skill_name if not skill_name.is_empty() else skill_id])
			if qty > 1:
				name_parts[name_parts.size() - 1] += " × %d" % qty
			if not skill_desc.is_empty():
				desc_parts.append(skill_desc)
		_skill_name_label.text = "、".join(name_parts) if not name_parts.is_empty() else "-"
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
	var char_name: String = String(char_data.get("name", "未命名"))
	if char_id == "":
		return
	# 简单确认（用 AcceptDialog）
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.title = "确认删除"
	dialog.dialog_text = "确定要删除角色 \"%s\" 吗？\n该操作不可撤销。" % char_name
	dialog.confirmed.connect(func(): _do_delete_character(char_id))
	add_child(dialog)
	dialog.popup_centered()

func _do_delete_character(char_id: String) -> void:
	## 实际执行删除
	var ok: bool = SaveSystem.delete_character(char_id)
	if ok:
		_refresh_character_list()
		# 清空预览与信息
		_name_label.text = "名称: -"
		_created_label.text = "创建时间: -"
		_last_world_label.text = "上次游玩世界: -"
		_play_time_label.text = "游玩时长: -"
		for attr_key in _attr_labels:
			var attr_label: Label = _attr_labels[attr_key]
			if attr_label:
				attr_label.text = "%s: -" % String(ATTR_NAMES.get(attr_key, attr_key))
		_skill_name_label.text = "-"
		_skill_desc_label.text = ""
		_preview_visual.visible = false
	_selected_index = -1

func _on_back_pressed() -> void:
	back_pressed.emit()

# ============================================================
# Direction Preview（与创建角色页一致）
# ============================================================
func _on_direction_pressed(index: int) -> void:
	_set_direction(index)

func _set_direction(index: int) -> void:
	_preview_direction = index
	match index:
		1: _preview_visual.set_direction(Vector2(-1, 0))
		2: _preview_visual.set_direction(Vector2(0, -1))
		3: _preview_visual.set_direction(Vector2(1, 0))
		_: _preview_visual.set_direction(Vector2(0, 1))
	for i in range(_direction_buttons.size()):
		_direction_buttons[i].button_pressed = (i == index)

# ============================================================
# Public API
# ============================================================
func refresh() -> void:
	_refresh_character_list()

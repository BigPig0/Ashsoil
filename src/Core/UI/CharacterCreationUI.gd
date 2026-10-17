extends Control
class_name CharacterCreationUI
## 角色创建界面（策划案 §8.3）
##
## 布局（三栏）:
##   左栏: 角色属性（每行一项）+ 先天（从候选池随机展示的具体天赋/技能/物品/工具，选 1 项），底部骰子随机按钮
##   中栏: 角色预览（实时渲染 SkeletonCharacter）+ 四方向切换按钮 + 名字输入 + 确认/取消
##   右栏: 所有部件从上到下排列（肤色 → 脸型 → 发型 → 眉毛 → 眼睛 → 鼻子 → 嘴巴 → 上衣 → 裤子 → 鞋子），
##         带颜色的部件后跟颜色预览 + 调色按钮，点击弹出颜色选择框；底部骰子随机外观按钮

# ============================================================
# Signals
# ============================================================
signal confirmed(appearance: Dictionary, name: String, attributes: Dictionary, skills: Array)
signal cancelled

# ============================================================
# Constants
# ============================================================

# 右侧部件区段顺序（从上到下）
const RIGHT_SECTIONS: Array[String] = [
	"skin", "head", "hairstyle", "eyebrows", "eyes", "nose", "mouth",
	"upper_body", "lower_body", "shoes"
]

# 区段显示名
const SECTION_NAMES: Dictionary = {
	"skin": "肤色",
	"head": "脸型",
	"hairstyle": "发型",
	"eyebrows": "眉毛",
	"eyes": "眼睛",
	"nose": "鼻子",
	"mouth": "嘴巴",
	"upper_body": "上衣",
	"lower_body": "裤子",
	"shoes": "鞋子"
}

# 区段对应的颜色键（"" = 无颜色选择）
const SECTION_COLOR_KEYS: Dictionary = {
	"skin": "skin_color",
	"head": "",
	"hairstyle": "hair_color",
	"eyebrows": "",
	"eyes": "",
	"nose": "",
	"mouth": "",
	"upper_body": "upper_color",
	"lower_body": "lower_color",
	"shoes": "shoe_color"
}

const CATEGORY_OPTIONS: Dictionary = {
	"hairstyle": 5,
	"head": 5,
	"eyebrows": 5,
	"eyes": 5,
	"nose": 5,
	"mouth": 5,
	"upper_body": 5,
	"lower_body": 5,
	"shoes": 5
}

# 部件样式名称（tooltip 回退用，正式名以 character_parts 配置为准）
const STYLE_NAMES: Dictionary = {
	"hairstyle": ["短发", "长发", "马尾", "卷发", "平头"],
	"head": ["圆脸", "方脸", "尖脸", "椭圆脸", "瓜子脸"],
	"eyebrows": ["平眉", "柳眉", "粗眉", "剑眉", "挑眉"],
	"eyes": ["圆眼", "杏眼", "单眼皮", "双眼皮", "凤眼"],
	"nose": ["默认", "挺鼻", "圆鼻", "鹰钩鼻", "蒜头鼻"],
	"mouth": ["默认", "微笑", "抿嘴", "厚唇", "嘟嘴"],
	"upper_body": ["T恤", "衬衫", "背心", "外套", "夹克"],
	"lower_body": ["长裤", "短裤", "裙裤", "工装裤", "短裙"],
	"shoes": ["运动鞋", "靴子", "皮鞋", "布鞋", "拖鞋"]
}

# 每个分类的格子尺寸（像素），小部件小，大部件大
# HFlowContainer 按固定格子尺寸自动换行，无需指定列数
# 字段: cell = Vector2(宽, 高), scale = 部件缩放
const CATEGORY_CELL_SIZE: Dictionary = {
	"hairstyle": {"cell": Vector2(56, 40), "scale": 2.0},
	"head":      {"cell": Vector2(56, 56), "scale": 2.5},
	"eyebrows":  {"cell": Vector2(56, 28), "scale": 3.0},
	"eyes":      {"cell": Vector2(56, 28), "scale": 3.0},
	"nose":      {"cell": Vector2(48, 40), "scale": 4.0},
	"mouth":     {"cell": Vector2(56, 28), "scale": 3.0},
	"upper_body": {"cell": Vector2(80, 80), "scale": 2.5},
	"lower_body": {"cell": Vector2(72, 80), "scale": 2.5},
	"shoes":     {"cell": Vector2(60, 40), "scale": 2.5}
}

# 占位颜色（无配色键部件的缩略图染色回退）
const PART_DEFAULT_COLORS: Dictionary = {
	"hairstyle": Color(0.15, 0.1, 0.05),
	"head": Color(0.95, 0.8, 0.7),
	"eyebrows": Color(0.2, 0.15, 0.1),
	"eyes": Color(0.55, 0.68, 0.85),
	"nose": Color(0.85, 0.7, 0.6),
	"mouth": Color(0.5, 0.2, 0.2),
	"upper_body": Color(0.3, 0.4, 0.6),
	"lower_body": Color(0.2, 0.2, 0.3),
	"shoes": Color(0.1, 0.1, 0.1)
}

# ============================================================
# 配置读取辅助（character_parts 数据类别）
# ============================================================

func _get_part_config(category: String) -> Dictionary:
	## 读取某部件在 character_parts 配置中的数据（id 为纯逻辑 id，映射收敛到 CharacterParts）
	var config_id: String = String(CharacterParts.PART_CONFIG_ID.get(category, category))
	var data = DataRegistry.get_data("character_parts", config_id)
	return data if (data != null and not data.is_empty()) else {}

func _get_part_styles(category: String) -> Array:
	## 返回某部件的样式数组（[{name, region}]），无配置时返回空
	var config: Dictionary = _get_part_config(category)
	if config.is_empty():
		return []
	return config.get("styles", [])

func _get_part_style_count(category: String) -> int:
	## 返回某部件实际可选样式数（配置按基础名去重，回退硬编码 CATEGORY_OPTIONS）
	var styles: Array = _get_part_styles(category)
	var n := CharacterParts.style_count_for_styles(styles)
	if n > 0:
		return n
	return int(CATEGORY_OPTIONS.get(category, 0))

func _get_part_style_name(category: String, index: int) -> String:
	## 返回某部件第 index 种样式的显示名（去掉方向后缀），无则返回空
	var styles: Array = _get_part_styles(category)
	var base_names: Array = CharacterParts.get_style_base_names(styles)
	if index < 0 or index >= base_names.size():
		return ""
	return String(base_names[index])

func _section_has_style(section: String) -> bool:
	## 区段是否有样式图标网格（肤色只有颜色，无样式；其余部件均有）
	return section != "skin"

# ============================================================
# 随机属性键（基础属性，均可由 MOD 扩展）
# ============================================================
const ATTR_KEYS: Array[String] = [
	"strength", "agility", "speed"
]

# 随机名字池（姓 + 名，鬼谷八荒式随机命名）
const SURNAMES: Array[String] = [
	"李", "王", "张", "林", "陈", "赵", "沈", "韩", "秦", "顾", "陆", "苏", "叶", "白", "萧", "楚"
]
const GIVEN_NAMES: Array[String] = [
	"云", "尘", "风", "月", "霜", "雪", "渊", "峰", "澜", "澈", "戈", "刃", "荒", "烬", "烬", "焰",
	"曦", "尧", "衍", "灼", "临", "战", "朔", "铭", "澈", "野", "孤", "枭", "烬", "岚", "阙", "擎"
]

# ============================================================
# State
# ============================================================
var _preview_visual: SkeletonCharacter
var _preview_direction: int = 0  # 0=down, 1=left, 2=up, 3=right
var _directions: Array[String] = ["down", "left", "up", "right"]

# 角色初始属性（鬼谷式资质：创建时随机生成，键见 ATTR_KEYS）
var _attributes: Dictionary = {}
# 角色先天（从候选池中选择的具体天赋/技能/物品/工具）：
# [{ "category": String, "id": String, "name": String, "quantity": int, "seed": int, ... }]
var _skills: Array = []

# 先天候选（当前随机展示的 offer）与选中状态
var _innate_offers: Array = []    # 当前展示的具体先天候选（Congenital.resolve_entry 结果）
var _innate_selected: int = -1    # 当前选中的候选下标（-1 = 未选）
var _innate_buttons: Array = []   # 每个候选的可选按钮
var _innate_offers_box: VBoxContainer
var _innate_selection_label: Label

# UI 节点引用
var _direction_buttons: Array = []  # 4 个方向按钮
var _option_grids: Dictionary = {}  # section -> HFlowContainer
var _option_cells: Dictionary = {}  # section -> Array[Panel]
var _thumb_materials: Dictionary = {}  # 颜色键 -> Array[ShaderMaterial]（缩略图染色，调色时实时刷新）
var _color_previews: Dictionary = {}  # color_key -> ColorRect
var _color_picker_popup: PopupPanel
var _color_picker: ColorPicker
var _color_picker_target: String = ""  # 当前正在调色的 appearance 颜色键
var _confirm_button: Button
var _random_attrs_button: Button
var _random_skin_button: Button
var _random_name_button: Button
var _name_input: LineEdit
var _attr_labels: Dictionary = {}  # { attr_key: Label }

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_build_ui()
	# 默认随机：随机名字 + 随机属性 + 随机皮肤（各自可单独重新随机）；先天默认随机展示候选供选择
	_randomize_name()
	_randomize_attributes()
	_roll_innates()
	_preview_visual.randomize_appearance()
	_refresh_all_grids()
	_refresh_color_previews()
	_set_direction(_preview_direction)

func _build_ui() -> void:
	## 构建界面三栏布局
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size

	# 全屏黑色背景
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.08, 0.08, 0.12, 0.95)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	# 标题
	var title: Label = _create_label("创建角色", 28)
	title.position = Vector2(0, 20)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.size = Vector2(viewport_size.x, 40)
	add_child(title)

	# 三栏布局
	var layout: HBoxContainer = HBoxContainer.new()
	layout.position = Vector2(40, 84)
	layout.size = Vector2(viewport_size.x - 80, viewport_size.y - 84)
	layout.add_theme_constant_override("separation", 24)
	add_child(layout)

	# 左栏：属性 + 技能（固定宽度，不拉伸）
	var left: VBoxContainer = VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	left.custom_minimum_size = Vector2(260, 0)
	left.add_theme_constant_override("separation", 10)
	layout.add_child(left)
	_build_left_panel(left)

	# 中栏：预览 + 方向 + 名字 + 确认/取消（吸收剩余宽度，内容居中对齐）
	var center: VBoxContainer = VBoxContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.custom_minimum_size = Vector2(430, 0)
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_theme_constant_override("separation", 16)
	layout.add_child(center)
	_build_center_panel(center)

	# 右栏：所有部件（固定宽度，避免过宽留白）
	var right_scroll: ScrollContainer = ScrollContainer.new()
	right_scroll.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_scroll.custom_minimum_size = Vector2(480, 0)
	layout.add_child(right_scroll)
	var right: VBoxContainer = VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	right_scroll.add_child(right)
	_build_right_panel(right)

	# 颜色选择弹窗
	_build_color_picker()

func _build_left_panel(left: VBoxContainer) -> void:
	## 左栏：角色属性（每行一项）+ 先天候选 + 紧邻下方的属性/先天共用随机按钮
	left.add_child(_create_label("角色属性", 20))

	for attr_key in ATTR_KEYS:
		var label: Label = _create_label("", 17)
		_attr_labels[attr_key] = label
		left.add_child(label)

	left.add_child(_create_separator())

	left.add_child(_create_label("先天（选 1 项开局拥有）", 18))

	_innate_selection_label = _create_label("", 14)
	_innate_selection_label.add_theme_color_override("font_color", Color(0.78, 0.78, 0.85))
	left.add_child(_innate_selection_label)

	# 先天候选可选项（下拉展示 offer_count 个具体条目）
	var offers_box: VBoxContainer = VBoxContainer.new()
	offers_box.name = "InnateOffers"
	offers_box.add_theme_constant_override("separation", 6)
	left.add_child(offers_box)
	_innate_offers_box = offers_box

	# 属性 + 先天共用同一随机按钮，紧挨在属性/先天内容下方（不压到底部）
	_random_attrs_button = Button.new()
	_random_attrs_button.text = "🎲 随机属性与先天"
	_random_attrs_button.custom_minimum_size = Vector2(0, 46)
	_random_attrs_button.pressed.connect(_on_random_attrs_pressed)
	left.add_child(_random_attrs_button)

func _build_center_panel(center: VBoxContainer) -> void:
	## 中栏：角色预览 + 四方向按钮 + 名字输入 + 确认/取消
	# 预览区（固定宽度，随中栏居中）
	var preview_area: Control = Control.new()
	preview_area.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	preview_area.custom_minimum_size = Vector2(430, 380)
	center.add_child(preview_area)

	_preview_visual = SkeletonCharacter.new()
	_preview_visual.position = Vector2(215, 340)  # 底部中心，留出脚部空间
	_preview_visual.scale = Vector2(2.5, 2.5)  # 预览放大
	preview_area.add_child(_preview_visual)

	# 四方向切换按钮
	var dir_row: HBoxContainer = HBoxContainer.new()
	dir_row.alignment = BoxContainer.ALIGNMENT_CENTER
	dir_row.add_theme_constant_override("separation", 12)
	center.add_child(dir_row)
	var dir_labels: Array = ["↓", "←", "↑", "→"]
	var dir_tips: Array = ["正面", "左侧", "背面", "右侧"]
	for i in range(4):
		var dir_btn: Button = Button.new()
		dir_btn.text = dir_labels[i]
		dir_btn.tooltip_text = dir_tips[i]
		dir_btn.toggle_mode = true
		dir_btn.custom_minimum_size = Vector2(64, 44)
		dir_btn.pressed.connect(_on_direction_pressed.bind(i))
		dir_row.add_child(dir_btn)
		_direction_buttons.append(dir_btn)

	# 名字输入 + 随机名字（骰子）
	var name_row: HBoxContainer = HBoxContainer.new()
	name_row.alignment = BoxContainer.ALIGNMENT_CENTER
	name_row.add_theme_constant_override("separation", 10)
	center.add_child(name_row)

	_name_input = LineEdit.new()
	_name_input.custom_minimum_size = Vector2(230, 44)
	_name_input.max_length = 12
	_name_input.placeholder_text = "输入角色名字"
	_name_input.text_changed.connect(_on_name_changed)
	name_row.add_child(_name_input)

	_random_name_button = Button.new()
	_random_name_button.text = "🎲"
	_random_name_button.tooltip_text = "随机名字"
	_random_name_button.custom_minimum_size = Vector2(52, 44)
	_random_name_button.pressed.connect(_on_random_name_pressed)
	name_row.add_child(_random_name_button)

	# 占位，把确认/取消压到底部
	var spacer: Control = Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_child(spacer)

	# 确认 / 取消（明显一些）
	var cc_row: HBoxContainer = HBoxContainer.new()
	cc_row.alignment = BoxContainer.ALIGNMENT_CENTER
	cc_row.add_theme_constant_override("separation", 28)
	center.add_child(cc_row)

	_confirm_button = Button.new()
	_confirm_button.text = "确认创建"
	_confirm_button.custom_minimum_size = Vector2(180, 56)
	_confirm_button.disabled = true  # 默认禁用，名称非空后激活
	_confirm_button.pressed.connect(_on_confirm_pressed)
	cc_row.add_child(_confirm_button)

	var cancel_button: Button = Button.new()
	cancel_button.text = "取消"
	cancel_button.custom_minimum_size = Vector2(120, 56)
	cancel_button.pressed.connect(_on_cancel_pressed)
	cc_row.add_child(cancel_button)

func _build_right_panel(right: VBoxContainer) -> void:
	## 右栏：所有部件从上到下排列
	for section in RIGHT_SECTIONS:
		var sec_box: VBoxContainer = VBoxContainer.new()
		sec_box.add_theme_constant_override("separation", 6)
		right.add_child(sec_box)

		# 部件名（+ 颜色预览 + 调色按钮）
		var header: HBoxContainer = HBoxContainer.new()
		header.add_theme_constant_override("separation", 8)
		sec_box.add_child(header)

		header.add_child(_create_label(SECTION_NAMES[section], 18))

		var color_key: String = String(SECTION_COLOR_KEYS.get(section, ""))
		if not color_key.is_empty():
			var swatch: Panel = _create_color_swatch(color_key, _preview_visual.get_appearance(color_key), Vector2(28, 28))
			header.add_child(swatch)

			var color_btn: Button = Button.new()
			color_btn.text = "调色"
			color_btn.tooltip_text = "选择颜色"
			color_btn.custom_minimum_size = Vector2(58, 32)
			color_btn.pressed.connect(_on_color_button_pressed.bind(color_key))
			header.add_child(color_btn)

		# 图标流式布局（尽可能排满一行，放不下自动换行）
		if _section_has_style(section):
			var grid: HFlowContainer = HFlowContainer.new()
			grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_theme_constant_override("h_separation", 6)
			grid.add_theme_constant_override("v_separation", 6)
			sec_box.add_child(grid)
			_option_grids[section] = grid
			_option_cells[section] = []

	# 底部随机外观按钮（骰子）
	_random_skin_button = Button.new()
	_random_skin_button.text = "🎲 随机外观"
	_random_skin_button.custom_minimum_size = Vector2(0, 46)
	_random_skin_button.pressed.connect(_on_random_skin_pressed)
	right.add_child(_random_skin_button)

func _build_color_picker() -> void:
	## 颜色选择弹窗（PopupPanel + ColorPicker）
	_color_picker_popup = PopupPanel.new()
	_color_picker_popup.title = "选择颜色"
	_color_picker = ColorPicker.new()
	_color_picker.custom_minimum_size = Vector2(460, 340)
	_color_picker.color_changed.connect(_on_color_picker_changed)
	_color_picker_popup.add_child(_color_picker)
	add_child(_color_picker_popup)

func _create_label(text: String, font_size: int) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	return label

func _create_separator() -> HSeparator:
	return HSeparator.new()

func _create_color_swatch(color_key: String, color: Color, size: Vector2) -> Panel:
	## 创建带边框的颜色预览块，内部 ColorRect 存到 _color_previews 供后续刷新
	var frame: Panel = Panel.new()
	frame.custom_minimum_size = size
	frame.size = size
	var border: StyleBoxFlat = StyleBoxFlat.new()
	border.bg_color = Color(0, 0, 0, 0)
	border.border_color = Color(1, 1, 1, 0.6)
	border.set_border_width_all(1)
	frame.add_theme_stylebox_override("panel", border)

	var swatch: ColorRect = ColorRect.new()
	swatch.set_anchors_preset(Control.PRESET_FULL_RECT)
	swatch.offset_left = 1
	swatch.offset_top = 1
	swatch.offset_right = -1
	swatch.offset_bottom = -1
	swatch.color = color
	swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(swatch)

	_color_previews[color_key] = swatch
	return frame

# ============================================================
# Option Grid (Style Thumbnails)
# ============================================================
func _refresh_all_grids() -> void:
	## 重建所有部件的样式网格
	for section in RIGHT_SECTIONS:
		if _section_has_style(section):
			_refresh_grid(section)

func _refresh_grid(category: String) -> void:
	## 重建某部件的选项网格：每个格子显示该样式的图形预览，点击选中
	var grid: HFlowContainer = _option_grids.get(category)
	if grid == null:
		return
	for child in grid.get_children():
		child.queue_free()
	_option_cells[category] = []
	# 清空该分类的缩略图材质缓存（旧节点释放后重建）
	var color_key: String = String(SECTION_COLOR_KEYS.get(category, ""))
	if not color_key.is_empty():
		_thumb_materials[color_key] = []

	var cell_config: Dictionary = CATEGORY_CELL_SIZE.get(category, {"cell": Vector2(60, 60), "scale": 2.0})

	# 样式数量以 character_parts 配置为准（回退硬编码 CATEGORY_OPTIONS）
	var option_count: int = _get_part_style_count(category)
	if option_count <= 0:
		option_count = int(CATEGORY_OPTIONS.get(category, 0))
	var current_value: int = int(_preview_visual.get_appearance(category))

	for i in range(option_count):
		var cell: Panel = _create_option_cell(category, i, cell_config)
		grid.add_child(cell)
		_option_cells[category].append(cell)
		if i == current_value:
			_apply_cell_selected_style(cell)

func _create_option_cell(category: String, style_index: int, cell_config: Dictionary) -> Panel:
	## 创建单个样式格子：Panel 边框 + 部件图形预览
	var cell_size: Vector2 = cell_config.get("cell", Vector2(60, 60))
	var preview_scale: float = float(cell_config.get("scale", 2.0))

	# Panel 容器（背景 + 边框）
	var panel: Panel = Panel.new()
	panel.custom_minimum_size = cell_size
	panel.size = cell_size
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.gui_input.connect(_on_option_cell_input.bind(category, style_index))

	# 默认 StyleBox（未选中）
	panel.add_theme_stylebox_override("panel", _make_cell_stylebox(false))

	# 部件图形预览容器（居中显示）
	var preview: Control = Control.new()
	preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(preview)

	# 直接在该控件内绘制部件 ColorRect
	_build_part_thumbnail(preview, category, style_index, preview_scale, cell_size)

	# hover tooltip 显示样式名称（优先配置，回退硬编码）
	var tooltip_name: String = _get_part_style_name(category, style_index)
	if tooltip_name.is_empty():
		var style_names_fb: Array = STYLE_NAMES.get(category, [])
		if style_index < style_names_fb.size():
			tooltip_name = String(style_names_fb[style_index])
	if not tooltip_name.is_empty():
		panel.tooltip_text = tooltip_name

	return panel

func _build_part_thumbnail(parent: Control, category: String, style_index: int, scale: float, cell_size: Vector2) -> void:
	## 在格子内绘制部件样式的缩略图：图集 region 渲染（front 帧 + 调色板染色）。
	## 配置缺失时留空格子（tooltip 仍显示样式名）
	_build_part_thumbnail_sprite(parent, category, style_index, cell_size)

func _build_part_thumbnail_sprite(parent: Control, category: String, style_index: int, cell_size: Vector2) -> bool:
	## 尝试用图集渲染缩略图（AtlasTexture + TextureRect，取正面朝向，居中显示），成功返回 true
	var styles: Array = _get_part_styles(category)
	var style: Dictionary = CharacterParts.select_style_entry(styles, style_index, "front")
	if style.is_empty():
		return false
	var region_arr: Array = style.get("region", [])
	if region_arr.size() < 4:
		return false
	var config: Dictionary = _get_part_config(category)
	var atlas_path: String = String(config.get("atlas_path", ""))
	if atlas_path.is_empty():
		return false
	var abs_path: String = PathResolver.resolve_core(atlas_path)
	var texture: Texture2D = AssetsPaths.load_texture(abs_path)
	if texture == null:
		return false

	var region: Rect2 = Rect2(region_arr[0], region_arr[1], region_arr[2], region_arr[3])
	# 用 AtlasTexture + TextureRect 渲染图集局部（Control 内，保持宽高比居中缩放）
	var atlas := AtlasTexture.new()
	atlas.atlas = texture
	atlas.region = region
	var texrect := TextureRect.new()
	texrect.texture = atlas
	texrect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texrect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texrect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texrect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	texrect.set_anchors_preset(Control.PRESET_FULL_RECT)
	texrect.offset_left = 4
	texrect.offset_top = 4
	texrect.offset_right = -4
	texrect.offset_bottom = -4
	# 缩略图与角色渲染共用调色板染色 shader（当前配色实时联动）
	var color_key: String = String(SECTION_COLOR_KEYS.get(category, ""))
	var tint: Color = _preview_visual.get_appearance(color_key) if not color_key.is_empty() \
		else PART_DEFAULT_COLORS.get(category, Color.WHITE)
	var mat := ShaderMaterial.new()
	mat.shader = SkeletonCharacter.PART_TINT_SHADER
	mat.set_shader_parameter("tint", tint)
	texrect.material = mat
	if not color_key.is_empty():
		if not _thumb_materials.has(color_key):
			_thumb_materials[color_key] = []
		_thumb_materials[color_key].append(mat)
	parent.add_child(texrect)
	return true

func _make_cell_stylebox(selected: bool) -> StyleBox:
	## 生成格子的 StyleBox（选中=金色描边，未选中=灰色描边）
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.15, 0.15, 0.2, 1.0)
	if selected:
		style.border_color = Color(1.0, 0.85, 0.3)
		style.border_width_left = 2
		style.border_width_right = 2
		style.border_width_top = 2
		style.border_width_bottom = 2
	else:
		style.border_color = Color(0.4, 0.4, 0.45)
		style.border_width_left = 1
		style.border_width_right = 1
		style.border_width_top = 1
		style.border_width_bottom = 1
	style.content_margin_left = 2
	style.content_margin_right = 2
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	return style

func _apply_cell_selected_style(cell: Panel) -> void:
	cell.add_theme_stylebox_override("panel", _make_cell_stylebox(true))

func _apply_cell_unselected_style(cell: Panel) -> void:
	cell.add_theme_stylebox_override("panel", _make_cell_stylebox(false))

func _on_option_cell_input(event: InputEvent, category: String, style_index: int) -> void:
	## 点击格子：选中该样式 + 更新中央预览 + 切换描边
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_select_option(category, style_index)

func _select_option(category: String, style_index: int) -> void:
	## 选中某个样式：更新预览 + 更新该分类格子描边
	_preview_visual.set_appearance(category, style_index)
	var cells: Array = _option_cells.get(category, [])
	for i in range(cells.size()):
		var cell: Panel = cells[i]
		if i == style_index:
			_apply_cell_selected_style(cell)
		else:
			_apply_cell_unselected_style(cell)

# ============================================================
# Color Picker
# ============================================================
func _on_color_button_pressed(color_key: String) -> void:
	## 点击调色按钮：弹出颜色选择框
	_color_picker_target = color_key
	_color_picker.color = _preview_visual.get_appearance(color_key)
	_color_picker_popup.popup_centered()

func _on_color_picker_changed(color: Color) -> void:
	## 颜色实时预览：中央角色 + 该颜色的所有部件缩略图同步刷新
	if _color_picker_target.is_empty():
		return
	_preview_visual.set_appearance(_color_picker_target, color)
	if _color_previews.has(_color_picker_target):
		_color_previews[_color_picker_target].color = color
	for mat in _thumb_materials.get(_color_picker_target, []):
		mat.set_shader_parameter("tint", color)

func _refresh_color_previews() -> void:
	## 用当前外观颜色刷新所有颜色预览块
	for color_key in _color_previews:
		var swatch: ColorRect = _color_previews[color_key]
		swatch.color = _preview_visual.get_appearance(color_key)

# ============================================================
# Buttons
# ============================================================
func _on_random_attrs_pressed() -> void:
	## 随机属性 + 先天候选（共用同一按钮）
	_randomize_attributes()
	_roll_innates()

func _on_random_skin_pressed() -> void:
	## 随机皮肤（仅外观，不改属性/技能/名字）
	_preview_visual.randomize_appearance()
	_refresh_all_grids()
	_refresh_color_previews()

func _on_random_name_pressed() -> void:
	## 随机生成名字
	_randomize_name()
	_update_confirm_button_state()

func _randomize_name() -> void:
	## 基于姓氏 + 名字池随机生成角色名
	var surname: String = SURNAMES[randi() % SURNAMES.size()]
	var given_name: String = GIVEN_NAMES[randi() % GIVEN_NAMES.size()]
	_name_input.text = surname + given_name

func _roll_innates() -> void:
	## 随机展示先天候选（offer_count 具体条目），并重置选中
	var cfg: Dictionary = Congenital.get_config()
	var pick: int = int(cfg.get("pick_count", 1))
	_innate_offers = Congenital.roll_offers()
	_innate_selected = -1
	_refresh_innate_buttons()
	if _innate_offers.is_empty():
		_innate_selection_label.text = "（无可用先天候选）"
	else:
		_innate_selection_label.text = "已展示 %d 项，请选择 %d 项" % [_innate_offers.size(), pick]
	_sync_skills_from_selection()

func _on_innate_offer_pressed(index: int) -> void:
	## 选中一个先天候选（单选；再次点击取消）
	var cfg: Dictionary = Congenital.get_config()
	var pick: int = int(cfg.get("pick_count", 1))
	if index < 0 or index >= _innate_offers.size():
		return
	if _innate_selected == index:
		_innate_selected = -1
	elif pick <= 1:
		_innate_selected = index
	else:
		_innate_selected = index  # 多选时此处简化为单选最近一次
	_refresh_innate_buttons()
	_sync_skills_from_selection()

func _refresh_innate_buttons() -> void:
	## 重建先天候选按钮列表
	for btn in _innate_buttons:
		if is_instance_valid(btn) and btn.get_parent() != null:
			btn.queue_free()
	_innate_buttons.clear()
	if not _innate_offers_box:
		return
	for i in range(_innate_offers.size()):
		var offer: Dictionary = _innate_offers[i]
		var btn: Button = Button.new()
		btn.text = "[%s] %s" % [String(offer.get("type_label", "物品")), String(offer.get("name", "?"))]
		var qty: int = int(offer.get("quantity", 1))
		if qty > 1:
			btn.text += " × %d" % qty
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var b_i: int = i
		btn.pressed.connect(_on_innate_offer_pressed.bind(b_i))
		if _innate_selected == i:
			btn.toggle_mode = false
			btn.button_pressed = true
		# 描述放 tooltip
		var desc: String = String(offer.get("description", ""))
		if not desc.is_empty():
			btn.tooltip_text = desc
		_innate_offers_box.add_child(btn)
		_innate_buttons.append(btn)

func _sync_skills_from_selection() -> void:
	## 将当前选中的先天候选同步到 _skills（供创建存档）
	var cfg: Dictionary = Congenital.get_config()
	if _innate_selected < 0 or _innate_selected >= _innate_offers.size():
		_skills = []
		return
	var offer: Dictionary = _innate_offers[_innate_selected]
	# 技能/天赋生成 ±15% 随机数值种子
	var seed: int = 0
	if String(offer.get("category", "")) in ["skill", "talent"]:
		seed = randi() % 30 - 15  # -15 ~ 15
	_skills = [{
		"category": String(offer.get("category", "item")),
		"id": String(offer.get("id", "")),
		"name": String(offer.get("name", "")),
		"description": String(offer.get("description", "")),
		"quantity": int(offer.get("quantity", 1)),
		"seed": seed,
	}]
	_innate_selection_label.text = "已选先天: %s" % String(_skills[0]["name"])

## B2: 角色创建时随机生成初始属性（力量/敏捷/速度）
## 数据驱动：从 status_attrs JSON 读取每项属性的 min_value/max_value
## 算法：先各取下限，再随机分配点数池（budget），每项不超过上限
## 保证：总和 = 下限×3 + budget，且每项落在 [min, max] 内
func _randomize_attributes() -> void:
	var attr_keys: Array[String] = ["strength", "agility", "speed"]
	# 读取数据驱动边界（回退：min=8, max=14, budget=6）
	var min_val: int = 8
	var max_val: int = 14
	var budget: int = 6
	var bounds: Dictionary = {}
	for key in ["strength", "agility", "speed"]:
		var attr_data = DataRegistry.get_status_attr("attr." + key)
		var lo: int = min_val
		var hi: int = max_val
		if attr_data != null and not attr_data.is_empty():
			lo = int(attr_data.get("min_value", min_val))
			hi = int(attr_data.get("max_value", max_val))
		bounds[key] = {"min": lo, "max": hi}
	# 先各取下限
	_attributes.clear()
	for key in attr_keys:
		_attributes[key] = int(bounds[key]["min"])
	# 随机分配剩余点数（每步随机选一项，不超过上限）
	var remaining: int = budget
	var guard: int = 0
	while remaining > 0 and guard < 200:
		guard += 1
		var key: String = attr_keys[randi() % attr_keys.size()]
		if int(_attributes[key]) < int(bounds[key]["max"]):
			_attributes[key] = int(_attributes[key]) + 1
			remaining -= 1
	_refresh_attribute_labels()

## 刷新属性标签显示
func _refresh_attribute_labels() -> void:
	var names: Dictionary = {
		"strength": "力量",
		"agility": "敏捷",
		"speed": "速度"
	}
	for key in _attr_labels:
		var label: Label = _attr_labels[key]
		if label:
			var display_key: String = String(key)
			var name: String = String(names.get(display_key, display_key))
			var value: int = int(_attributes.get(display_key, 10))
			label.text = "%s: %d" % [name, value]

func _on_direction_pressed(index: int) -> void:
	_set_direction(index)

func _set_direction(index: int) -> void:
	_preview_direction = index
	match _directions[index]:
		"left": _preview_visual.set_direction(Vector2(-1, 0))
		"up": _preview_visual.set_direction(Vector2(0, -1))
		"right": _preview_visual.set_direction(Vector2(1, 0))
		_: _preview_visual.set_direction(Vector2(0, 1))
	for i in range(_direction_buttons.size()):
		_direction_buttons[i].button_pressed = (i == index)

func _on_name_changed(_new_text: String) -> void:
	_update_confirm_button_state()

func _update_confirm_button_state() -> void:
	if _confirm_button:
		_confirm_button.disabled = _name_input.text.strip_edges().is_empty()

func _on_confirm_pressed() -> void:
	var name: String = _name_input.text.strip_edges()
	if name.is_empty():
		return
	var data: Dictionary = _preview_visual.export_appearance()
	confirmed.emit(data, name, _attributes.duplicate(true), _skills.duplicate(true))
	queue_free()

func _on_cancel_pressed() -> void:
	cancelled.emit()
	queue_free()

# ============================================================
# Public API
# ============================================================
func get_appearance() -> Dictionary:
	return _preview_visual.export_appearance()

func set_appearance(data: Dictionary) -> void:
	_preview_visual.import_appearance(data)
extends CanvasLayer
class_name CharacterCreationUI3D
## 3D 原生角色创建（V4.0）：SubViewport 实时 3D 预览 + 捏脸/服装定制 + 属性点数池 + 先天候选
##
## 确认数据 = 游戏实际使用数据：appearance（颜色 + 样式索引 + 身高/体型）→ CharacterModel；
## attributes → 属性；skills（先天）→ 开局发放。样式选项由 DataRegistry 的 customization 类别驱动。
## 布局：每个分类 = 标题 + 图标平铺网格（点击选中），颜色选择分散进对应分类，肤色单独一行。

signal confirmed(appearance: Dictionary, char_name: String, attributes: Dictionary, skills: Array, basic_talents: Dictionary)
signal cancelled

const HAIRSTYLE_NAME_KEYS: Array[String] = [
	"ui.char_create.hair.none", "ui.char_create.hair.short", "ui.char_create.hair.medium",
	"ui.char_create.hair.long", "ui.char_create.hair.fluffy", "ui.char_create.hair.ponytail",
	"ui.char_create.hair.undercut", "ui.char_create.hair.slick", "ui.char_create.hair.mullet",
	"ui.char_create.hair.crop", "ui.char_create.hair.longstraight", "ui.char_create.hair.twintails",
	"ui.char_create.hair.bun", "ui.char_create.hair.bob", "ui.char_create.hair.sidepony",
	"ui.char_create.hair.wavy", "ui.char_create.hair.highpony", "ui.char_create.hair.bangsbob",
	"ui.char_create.hair.braid", "ui.char_create.hair.curly",
]
## 定制 kind → appearance 键
const STYLE_APPEARANCE_KEYS: Dictionary = {
	"torso": "torso_style",
	"hair": "hairstyle",
	"face": "face_style",
	"eyes": "eye_style",
	"brows": "brow_style",
	"nose": "nose_style",
	"mouth": "mouth_style",
	"outfit_top": "outfit_top",
	"outfit_bottom": "outfit_bottom",
	"outfit_shoes": "outfit_shoes",
}
## 定制 kind → 表单标签 i18n 键
const STYLE_LABEL_KEYS: Dictionary = {
	"torso": "ui.char_create.torso",
	"hair": "ui.char_create.hairstyle",
	"face": "ui.char_create.face",
	"eyes": "ui.char_create.eyes",
	"brows": "ui.char_create.brows",
	"nose": "ui.char_create.nose",
	"mouth": "ui.char_create.mouth",
	"outfit_top": "ui.char_create.outfit_top",
	"outfit_bottom": "ui.char_create.outfit_bottom",
	"outfit_shoes": "ui.char_create.outfit_shoes",
}
## 定制 kind → 分类内颜色键（空 = 该分类无颜色）
const STYLE_COLOR_KEYS: Dictionary = {
	"hair": "hair_color",
	"eyes": "eye_color",
	"outfit_top": "upper_color",
	"outfit_bottom": "lower_color",
	"outfit_shoes": "shoe_color",
}
const COLOR_NAME_KEYS: Dictionary = {
	"skin_color": "ui.char_create.color.skin", "hair_color": "ui.char_create.color.hair",
	"eye_color": "ui.char_create.color.eye",
	"upper_color": "ui.char_create.color.upper", "lower_color": "ui.char_create.color.lower",
	"shoe_color": "ui.char_create.color.shoes",
}
## 属性显示名（创建页三项：力量/敏捷/速度）
const ATTR_NAME_KEYS: Dictionary = {
	"strength": "ui.char_create.attr.strength",
	"agility": "ui.char_create.attr.agility",
	"speed": "ui.char_create.attr.speed"
}
const DEFAULT_COLORS: Dictionary = {
	"skin_color": Color(0.95, 0.75, 0.65), "hair_color": Color(0.15, 0.1, 0.05),
	"eye_color": Color(0.55, 0.68, 0.85),
	"upper_color": Color(0.3, 0.4, 0.6), "lower_color": Color(0.2, 0.2, 0.3),
	"shoe_color": Color(0.1, 0.1, 0.1),
}
const TILE_SIZE: Vector2 = Vector2(62, 62)

var _preview_model: CharacterModel = null
var _preview_pivot: Node3D = null		## 拖动旋转用枢轴（默认正面）
var _preview_dragging: bool = false
var _preview_subviewport: SubViewport = null
var _name_input: LineEdit = null
var _style_sections: Dictionary = {}		## kind → 分类容器
var _style_header_labels: Dictionary = {}	## kind → 分类标题 Label
var _style_selected_labels: Dictionary = {}	## kind → 当前选中样式名 Label
var _style_tiles: Dictionary = {}			## kind → { style:int → Button }
var _style_tile_icons: Dictionary = {}		## kind → Array[Control]（换色重绘）
var _style_tile_labels: Dictionary = {}		## kind → Array[Label]（语言切换刷新）
var _style_name_keys: Dictionary = {}		## kind → [i18n key...]
var _style_values: Dictionary = {}			## kind → [style int...]
var _style_entries: Dictionary = {}			## kind → { style:int → 数据条目 }
var _selected_style: Dictionary = {}		## kind → 当前 style int
var _syncing_styles: bool = false
var _color_buttons: Dictionary = {}			## color key → ColorPickerButton
var _height_slider: HSlider = null
var _weight_slider: HSlider = null
var _height_value_label: Label = null
var _weight_value_label: Label = null
var _attr_labels: Dictionary = {}
var _attributes: Dictionary = {"strength": 8, "agility": 8, "speed": 8}
var _basic_talents: Dictionary = {}			## 基础天赋（奔跑/游泳/攀爬，创建时独立随机）
var _basic_talent_title_label: Label = null
var _basic_talent_label: Label = null
var _offers: Array = []
var _offer_buttons: Dictionary = {}
var _selected_innate: Dictionary = {}

## i18n：静态文字控件引用（语言切换时刷新）
var _title_label: Label = null
var _subtitle_label: Label = null
var _name_row: HBoxContainer = null
var _skin_label: Label = null
var _height_row: HBoxContainer = null
var _weight_row: HBoxContainer = null
var _attr_title_label: Label = null
var _attr_rand_btn: Button = null
var _appearance_rand_btn: Button = null
var _innate_grid: GridContainer = null
var _attr_name_labels: Dictionary = {}
var _innate_title_label: Label = null
var _cancel_btn: Button = null
var _confirm_btn: Button = null


func _ready() -> void:
	layer = 3
	var root: Control = Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	# 背景暗幕 + 余烬（程序化）
	root.add_child(UITheme3D.menu_background(true))
	# 顶部标题块
	var header: VBoxContainer = VBoxContainer.new()
	header.set_anchors_preset(Control.PRESET_TOP_LEFT)
	header.position = Vector2(40, 22)
	header.add_theme_constant_override("separation", 2)
	root.add_child(header)
	_title_label = UITheme3D.title_label(I18nManager.t("ui.char_create.title"), UITheme3D.FONT_H1)
	header.add_child(_title_label)
	_subtitle_label = UITheme3D.label(I18nManager.t("ui.char_create.subtitle"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	header.add_child(_subtitle_label)
	_build_preview(root)
	_build_controls(root)
	_build_bottom(root)
	_apply_all_to_preview()
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：刷新静态控件文案（保留姓名/样式/染色/体型/属性/先天选择）
	if _title_label != null:
		_title_label.text = I18nManager.t("ui.char_create.title")
	if _subtitle_label != null:
		_subtitle_label.text = I18nManager.t("ui.char_create.subtitle")
	if _name_input != null:
		_name_input.placeholder_text = I18nManager.t("ui.char_create.name_placeholder")
	if _name_row != null:
		(_name_row.get_child(0) as Label).text = I18nManager.t("ui.char_create.name")
	for kind in _style_sections:
		var header_label: Label = _style_header_labels.get(kind, null)
		if header_label != null:
			header_label.text = I18nManager.t(String(STYLE_LABEL_KEYS.get(kind, "")))
		var labels: Array = _style_tile_labels.get(kind, [])
		var values: Array = _style_values.get(kind, [])
		var keys: Array = _style_name_keys.get(kind, [])
		for i in mini(labels.size(), mini(values.size(), keys.size())):
			var text: String = I18nManager.t(str(keys[i]))
			(labels[i] as Label).text = text
			var tile: Button = _style_tiles.get(kind, {}).get(int(values[i]), null)
			if tile != null:
				tile.tooltip_text = text
		_refresh_selected_label(kind)
	if _skin_label != null:
		_skin_label.text = I18nManager.t("ui.char_create.color.skin")
	if _height_row != null:
		(_height_row.get_child(0) as Label).text = I18nManager.t("ui.char_create.height")
	if _weight_row != null:
		(_weight_row.get_child(0) as Label).text = I18nManager.t("ui.char_create.weight")
	for key in _color_buttons:
		(_color_buttons[key] as ColorPickerButton).tooltip_text = I18nManager.t(String(COLOR_NAME_KEYS.get(key, "")))
	if _appearance_rand_btn != null:
		_appearance_rand_btn.text = I18nManager.t("ui.char_create.random_appearance")
	if _attr_title_label != null:
		_attr_title_label.text = I18nManager.t("ui.char_create.attr_title")
	if _attr_rand_btn != null:
		_attr_rand_btn.text = I18nManager.t("ui.char_create.random_attributes")
	if _basic_talent_title_label != null:
		_basic_talent_title_label.text = I18nManager.t("ui.char_create.basic_talents_title")
	_refresh_basic_talent_label()
	for key in _attr_name_labels:
		var attr_data: Dictionary = _get_attr_cfg(String(key))
		(_attr_name_labels[key] as Label).text = I18nManager.data_display_name(attr_data, "ui.char_create.attr." + String(key)) if not attr_data.is_empty() else I18nManager.t(String(ATTR_NAME_KEYS.get(key, key)))
	if _innate_title_label != null:
		_innate_title_label.text = I18nManager.t("ui.char_create.innate_title")
	for i in _offer_buttons.keys():
		if int(i) >= 0 and int(i) < _offers.size():
			var offer: Dictionary = _offers[int(i)]
			var btn: Button = _offer_buttons[i] as Button
			if btn != null:
				btn.text = "[%s] %s" % [str(offer.get("category", "")), str(offer.get("name", "?"))]
				btn.tooltip_text = str(offer.get("description", ""))
	if _cancel_btn != null:
		_cancel_btn.text = I18nManager.t("ui.char_create.back")
	if _confirm_btn != null:
		_confirm_btn.text = I18nManager.t("ui.char_create.confirm")


# ---------- 3D 预览 ----------

func _build_preview(root: Control) -> void:
	# 预览画框（左列，顶部对齐标题下方）
	var frame: PanelContainer = PanelContainer.new()
	frame.name = "PreviewFrame"
	frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	frame.set_anchors_preset(Control.PRESET_TOP_LEFT)
	frame.position = Vector2(445, 100)
	root.add_child(frame)
	var container: SubViewportContainer = SubViewportContainer.new()
	container.custom_minimum_size = Vector2(430, 640)
	container.size = Vector2(430, 640)
	# 鼠标拖动旋转预览（默认正面，不再自动旋转）
	container.mouse_filter = Control.MOUSE_FILTER_STOP
	container.mouse_default_cursor_shape = Control.CURSOR_DRAG
	container.gui_input.connect(_on_preview_gui_input)
	frame.add_child(container)
	_preview_subviewport = SubViewport.new()
	_preview_subviewport.size = Vector2(420, 620)
	_preview_subviewport.own_world_3d = true
	container.add_child(_preview_subviewport)
	# 预览场景：角色模型 + 相机 + 光
	var world: Node3D = Node3D.new()
	_preview_subviewport.add_child(world)
	_preview_pivot = Node3D.new()
	_preview_pivot.name = "PreviewPivot"
	world.add_child(_preview_pivot)
	_preview_model = CharacterModel.new()
	_preview_pivot.add_child(_preview_model)
	_preview_model.set_customization_enabled(true)
	# Stylized Realism 三点棚拍光：暖主光 + 冷辅光 + 轮廓光（突出头肩剪影与材质层次）
	var key_light: DirectionalLight3D = DirectionalLight3D.new()
	key_light.name = "PreviewKey"
	key_light.rotation_degrees = Vector3(-48, 32, 0)
	key_light.light_energy = 1.35
	key_light.light_color = Color(1.0, 0.95, 0.88)
	key_light.shadow_enabled = true
	world.add_child(key_light)
	var fill_light: DirectionalLight3D = DirectionalLight3D.new()
	fill_light.name = "PreviewFill"
	fill_light.rotation_degrees = Vector3(-18, -58, 0)
	fill_light.light_energy = 0.5
	fill_light.light_color = Color(0.72, 0.82, 1.0)
	world.add_child(fill_light)
	var rim_light: DirectionalLight3D = DirectionalLight3D.new()
	rim_light.name = "PreviewRim"
	rim_light.rotation_degrees = Vector3(-24, 168, 0)
	rim_light.light_energy = 0.95
	rim_light.light_color = Color(1.0, 0.86, 0.66)
	world.add_child(rim_light)
	var cam: Camera3D = Camera3D.new()
	cam.fov = 38
	# 模型正面为 -Z：相机放在 -Z 侧看到正脸（略俯视 3/4 肖像取景）
	cam.look_at_from_position(Vector3(0, 1.38, -2.35), Vector3(0, 1.02, 0))
	world.add_child(cam)
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.10, 0.11, 0.14)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.78, 0.80, 0.86)
	e.ambient_light_energy = 0.7
	SmartMaterial.apply_environment(e)
	e.ambient_light_energy = 0.55
	env.environment = e
	world.add_child(env)


func _process(delta: float) -> void:
	## 创建预览待机呼吸/微动（Stylized Realism 高质感肖像）
	if _preview_model != null and visible:
		_preview_model.animate(delta, 0.0, false)


func _on_preview_gui_input(event: InputEvent) -> void:
	## 按住左键拖动 → 水平旋转预览；松手停止（默认正面朝向）
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_preview_dragging = event.pressed
		if _preview_pivot != null:
			_preview_pivot.rotation.y = fmod(_preview_pivot.rotation.y, TAU)
	elif event is InputEventMouseMotion and _preview_dragging and _preview_pivot != null:
		_preview_pivot.rotation.y += event.relative.x * 0.012


# ---------- 控件 ----------

func _build_controls(root: Control) -> void:
	# 右侧表单画框（滚动容器，容纳捏脸/服装/属性/先天全部行）
	var frame: PanelContainer = PanelContainer.new()
	frame.name = "FormFrame"
	frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	frame.set_anchors_preset(Control.PRESET_TOP_LEFT)
	frame.position = Vector2(915, 100)
	root.add_child(frame)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(600, 820)
	scroll.size = Vector2(600, 820)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	frame.add_child(scroll)
	var form: VBoxContainer = VBoxContainer.new()
	form.custom_minimum_size = Vector2(560, 0)
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_theme_constant_override("separation", 10)
	scroll.add_child(form)

	# 姓名
	_name_input = LineEdit.new()
	_name_input.placeholder_text = I18nManager.t("ui.char_create.name_placeholder")
	_name_input.max_length = 12
	UITheme3D.apply_line_edit(_name_input, Vector2(240, 34))
	var name_row: HBoxContainer = UITheme3D.form_row(I18nManager.t("ui.char_create.name"), _name_input)
	_name_row = name_row
	var name_rand: Button = UITheme3D.ghost_button("🎲", Vector2(44, 34))
	name_rand.focus_mode = Control.FOCUS_NONE
	name_rand.pressed.connect(_randomize_name)
	name_row.add_child(name_rand)
	form.add_child(name_row)
	# 身高 / 体型（有限调整）
	_height_row = _build_slider_row(form, "ui.char_create.height", "height", 0.94, 1.06, 0.01, 1.0)
	_weight_row = _build_slider_row(form, "ui.char_create.weight", "weight", 0.85, 1.15, 0.01, 1.0)
	# 肤色单独一行（其余颜色分散进各自分类）
	var skin_row: HBoxContainer = HBoxContainer.new()
	skin_row.add_theme_constant_override("separation", 12)
	_skin_label = _make_form_label(I18nManager.t("ui.char_create.color.skin"), 96.0)
	skin_row.add_child(_skin_label)
	skin_row.add_child(_make_color_picker("skin_color"))
	form.add_child(skin_row)
	form.add_child(_make_form_divider())
	# 捏脸：躯干 + 发型 + 五官（图标平铺）
	for kind in ["torso", "hair", "face", "eyes", "brows", "nose", "mouth"]:
		_build_kind_section(form, kind)
	form.add_child(_make_form_divider())
	# 默认服装：上衣 / 裤子 / 鞋子（含各自颜色）
	for kind in ["outfit_top", "outfit_bottom", "outfit_shoes"]:
		_build_kind_section(form, kind)
	form.add_child(_make_form_divider())
	# 随机外观
	var rand_row: HBoxContainer = HBoxContainer.new()
	rand_row.add_theme_constant_override("separation", 12)
	var rand_spacer: Control = Control.new()
	rand_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rand_row.add_child(rand_spacer)
	_appearance_rand_btn = UITheme3D.ghost_button(I18nManager.t("ui.char_create.random_appearance"), Vector2(150, 32))
	_appearance_rand_btn.focus_mode = Control.FOCUS_NONE
	_appearance_rand_btn.pressed.connect(_randomize_appearance_all)
	rand_row.add_child(_appearance_rand_btn)
	form.add_child(rand_row)
	form.add_child(_make_form_divider())
	# 属性（点数池，B2 语义移植）
	var attr_header: HBoxContainer = HBoxContainer.new()
	attr_header.add_theme_constant_override("separation", 12)
	var attr_title: Label = UITheme3D.label(I18nManager.t("ui.char_create.attr_title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_attr_title_label = attr_title
	attr_header.add_child(attr_title)
	var attr_spacer: Control = Control.new()
	attr_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	attr_header.add_child(attr_spacer)
	var attr_rand: Button = UITheme3D.ghost_button(I18nManager.t("ui.char_create.random_attributes"), Vector2(130, 32))
	_attr_rand_btn = attr_rand
	attr_rand.focus_mode = Control.FOCUS_NONE
	attr_rand.pressed.connect(_on_randomize_attr_pressed)
	attr_header.add_child(attr_rand)
	form.add_child(attr_header)
	for attr_cfg_v in _configured_attrs():
		var attr_cfg: Dictionary = attr_cfg_v
		var attr_short: String = str(attr_cfg.get("id", "")).trim_prefix("attr.")
		var attr_row: HBoxContainer = UITheme3D.form_row(I18nManager.data_display_name(attr_cfg, "ui.char_create.attr." + attr_short), UITheme3D.label("8", UITheme3D.FONT_BODY, UITheme3D.TEXT), 96.0)
		_attr_labels[attr_short] = attr_row.get_child(1) as Label
		_attr_name_labels[attr_short] = attr_row.get_child(0) as Label
		form.add_child(attr_row)
	# 基础天赋（奔跑/游泳/攀爬：随机拥有 + 随机倍率，不参与先天选择）
	var basic_title: Label = UITheme3D.label(I18nManager.t("ui.char_create.basic_talents_title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_basic_talent_title_label = basic_title
	form.add_child(basic_title)
	var basic_line: Label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT)
	_basic_talent_label = basic_line
	form.add_child(basic_line)
	form.add_child(_make_form_divider())
	# 先天候选（单选 1，数据驱动 cores/innate）
	var innate_title: Label = UITheme3D.label(I18nManager.t("ui.char_create.innate_title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_innate_title_label = innate_title
	form.add_child(innate_title)
	var innate_grid: GridContainer = GridContainer.new()
	innate_grid.columns = 3
	innate_grid.add_theme_constant_override("h_separation", 10)
	innate_grid.add_theme_constant_override("v_separation", 10)
	form.add_child(innate_grid)
	_innate_grid = innate_grid
	_roll_innate_offers()


func _make_color_picker(key: String) -> ColorPickerButton:
	var picker: ColorPickerButton = ColorPickerButton.new()
	picker.custom_minimum_size = Vector2(52, 30)
	picker.size = Vector2(52, 30)
	picker.color = DEFAULT_COLORS.get(key, Color.WHITE)
	picker.tooltip_text = I18nManager.t(String(COLOR_NAME_KEYS.get(key, "")))
	picker.color_changed.connect(func(c: Color) -> void:
		if _preview_model != null:
			_preview_model.set_appearance_all({key: c})
		_style_icon_redraw_all())
	_color_buttons[key] = picker
	return picker


func _build_kind_section(form: VBoxContainer, kind: String) -> void:
	_load_style_data(kind)
	var section: VBoxContainer = VBoxContainer.new()
	section.add_theme_constant_override("separation", 4)
	# 分类标题行：名称 + 当前选中名 + 颜色选择
	var header: HBoxContainer = HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	var title: Label = UITheme3D.label(I18nManager.t(String(STYLE_LABEL_KEYS.get(kind, ""))), UITheme3D.FONT_BODY, UITheme3D.ACCENT)
	header.add_child(title)
	_style_header_labels[kind] = title
	var selected_label: Label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	header.add_child(selected_label)
	_style_selected_labels[kind] = selected_label
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	var color_key: String = String(STYLE_COLOR_KEYS.get(kind, ""))
	if not color_key.is_empty():
		header.add_child(UITheme3D.label(I18nManager.t(String(COLOR_NAME_KEYS.get(color_key, ""))), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM))
		header.add_child(_make_color_picker(color_key))
	section.add_child(header)
	# 图标平铺（HFlowContainer：按可用宽度自动换行，不限制列数）
	var grid: HFlowContainer = HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	section.add_child(grid)
	var group: ButtonGroup = ButtonGroup.new()
	var values: Array = _style_values[kind]
	var keys: Array = _style_name_keys[kind]
	var tiles: Dictionary = {}
	var icons: Array = []
	var labels: Array = []
	for i in values.size():
		var style_value: int = int(values[i])
		var name_key: String = str(keys[i])
		var tile: Button = _make_style_tile(group, kind, style_value, name_key)
		grid.add_child(tile)
		tiles[style_value] = tile
		icons.append(tile.get_node("Icon"))
		labels.append(tile.get_node("Name"))
	_style_tiles[kind] = tiles
	_style_tile_icons[kind] = icons
	_style_tile_labels[kind] = labels
	form.add_child(section)
	_style_sections[kind] = section
	# 默认样式：发型=1（短发），其余=0
	var default_style: int = 1 if kind == "hair" else 0
	_select_style(kind, default_style, false)


func _make_style_tile(group: ButtonGroup, kind: String, style_value: int, name_key: String) -> Button:
	var btn: Button = Button.new()
	btn.name = "Style_%s_%d" % [kind, style_value]
	btn.custom_minimum_size = TILE_SIZE
	btn.size = TILE_SIZE
	btn.toggle_mode = true
	btn.button_group = group
	btn.focus_mode = Control.FOCUS_NONE
	btn.text = ""
	btn.tooltip_text = I18nManager.t(name_key)
	btn.add_theme_stylebox_override("normal", UITheme3D.slot_style(false))
	btn.add_theme_stylebox_override("hover", UITheme3D.slot_style(false, true))
	btn.add_theme_stylebox_override("pressed", UITheme3D.slot_style(true))
	btn.add_theme_stylebox_override("hover_pressed", UITheme3D.slot_style(true, true))
	btn.add_theme_stylebox_override("disabled", UITheme3D.slot_style(false))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	# 图标（程序化绘制）
	var icon: Control = Control.new()
	icon.name = "Icon"
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.offset_left = 2.0
	icon.offset_top = 2.0
	icon.offset_right = -2.0
	icon.offset_bottom = -14.0
	icon.draw.connect(_draw_style_icon.bind(icon, kind, style_value))
	icon.resized.connect(icon.queue_redraw)
	btn.add_child(icon)
	# 名称（小字，底部）
	var label: Label = Label.new()
	label.name = "Name"
	label.text = I18nManager.t(name_key)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 9)
	label.add_theme_color_override("font_color", UITheme3D.TEXT_DIM)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	label.offset_top = -13.0
	label.offset_bottom = 0.0
	btn.add_child(label)
	btn.pressed.connect(_on_style_tile_pressed.bind(kind, style_value))
	return btn


func _on_style_tile_pressed(kind: String, style_value: int) -> void:
	if _syncing_styles:
		return
	_apply_style(kind, style_value)


func _select_style(kind: String, style_value: int, update_preview: bool = true) -> void:
	## 程序化选中某样式（默认值/随机/测试）；同步按钮选中态
	var tiles: Dictionary = _style_tiles.get(kind, {})
	if not tiles.has(style_value):
		return
	_syncing_styles = true
	(tiles[style_value] as Button).button_pressed = true
	_syncing_styles = false
	_selected_style[kind] = style_value
	_refresh_selected_label(kind)
	if update_preview and _preview_model != null:
		_preview_model.set_appearance_all({String(STYLE_APPEARANCE_KEYS.get(kind, kind)): style_value})


func _apply_style(kind: String, style_value: int) -> void:
	_selected_style[kind] = style_value
	_refresh_selected_label(kind)
	if _preview_model != null:
		_preview_model.set_appearance_all({String(STYLE_APPEARANCE_KEYS.get(kind, kind)): style_value})


func _refresh_selected_label(kind: String) -> void:
	var label: Label = _style_selected_labels.get(kind, null)
	if label == null:
		return
	label.text = _style_display_name(kind, int(_selected_style.get(kind, 0)))


func _style_display_name(kind: String, style_value: int) -> String:
	var values: Array = _style_values.get(kind, [])
	var keys: Array = _style_name_keys.get(kind, [])
	var idx: int = values.find(style_value)
	if idx >= 0 and idx < keys.size():
		return I18nManager.t(str(keys[idx]))
	return str(style_value)


func _style_entry(kind: String, style_value: int) -> Dictionary:
	var map: Dictionary = _style_entries.get(kind, {})
	var entry_v: Variant = map.get(style_value, {})
	return entry_v if entry_v is Dictionary else {}


func _load_style_data(kind: String) -> void:
	var name_keys: Array = []
	var values: Array = []
	var entries: Dictionary = {}
	for entry_v in DataRegistry.get_all("customization"):
		if not (entry_v is Dictionary):
			continue
		var entry: Dictionary = entry_v
		if str(entry.get("kind", "")) != kind:
			continue
		var style_value: int = int(entry.get("style", 0))
		name_keys.append(str(entry.get("name_key", "")))
		values.append(style_value)
		entries[style_value] = entry
	if name_keys.is_empty():
		if kind == "hair":
			for i in HAIRSTYLE_NAME_KEYS.size():
				name_keys.append(HAIRSTYLE_NAME_KEYS[i])
				values.append(i)
		else:
			name_keys.append("ui.char_create." + kind + ".standard")
			values.append(0)
	# 按 style 升序（数据加载顺序可能跨文件）
	var order: Array = []
	for i in values.size():
		order.append(i)
	order.sort_custom(func(a, b) -> bool: return int(values[a]) < int(values[b]))
	var sorted_keys: Array = []
	var sorted_values: Array = []
	for i in order:
		sorted_keys.append(name_keys[i])
		sorted_values.append(values[i])
	_style_name_keys[kind] = sorted_keys
	_style_values[kind] = sorted_values
	_style_entries[kind] = entries


func _apply_all_to_preview() -> void:
	if _preview_model == null:
		return
	var delta: Dictionary = {}
	for kind in _selected_style:
		delta[String(STYLE_APPEARANCE_KEYS.get(kind, kind))] = int(_selected_style[kind])
	for key in _color_buttons:
		delta[key] = (_color_buttons[key] as ColorPickerButton).color
	if _height_slider != null:
		delta["height"] = float(_height_slider.value)
	if _weight_slider != null:
		delta["weight"] = float(_weight_slider.value)
	_preview_model.set_appearance_all(delta)


func _build_slider_row(form: VBoxContainer, label_key: String, appearance_key: String, min_value: float, max_value: float, step: float, default_value: float) -> HBoxContainer:
	var slider: HSlider = HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = default_value
	UITheme3D.apply_h_slider(slider, Vector2(220, 26))
	var value_label: Label = UITheme3D.label("%d%%" % int(round(default_value * 100.0)), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	value_label.custom_minimum_size = Vector2(54, 0)
	var row: HBoxContainer = UITheme3D.form_row(I18nManager.t(label_key), slider)
	row.add_child(value_label)
	slider.value_changed.connect(func(v: float) -> void:
		value_label.text = "%d%%" % int(round(v * 100.0))
		if _preview_model != null:
			_preview_model.set_appearance_all({appearance_key: v}))
	if appearance_key == "height":
		_height_slider = slider
		_height_value_label = value_label
	else:
		_weight_slider = slider
		_weight_value_label = value_label
	form.add_child(row)
	return row


func _make_form_label(text: String, width: float) -> Label:
	var l: Label = UITheme3D.label(text, UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	l.custom_minimum_size = Vector2(width, 0)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


func _make_form_divider() -> Control:
	var wrap: Control = Control.new()
	wrap.custom_minimum_size = Vector2(0, 4)
	var line: ColorRect = UITheme3D.divider(0.0, 1.0, Color(0.32, 0.28, 0.22, 0.8))
	line.set_anchors_preset(Control.PRESET_TOP_WIDE)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrap.add_child(line)
	return wrap


func _build_bottom(root: Control) -> void:
	# 底部操作条（屏幕居中：返回 + 确认创建主按钮）
	var bar: HBoxContainer = HBoxContainer.new()
	bar.name = "BottomBar"
	bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.position.y = -36
	bar.add_theme_constant_override("separation", 20)
	root.add_child(bar)
	var cancel: Button = UITheme3D.ghost_button(I18nManager.t("ui.char_create.back"), Vector2(140, 48))
	_cancel_btn = cancel
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.pressed.connect(func() -> void: cancelled.emit())
	bar.add_child(cancel)
	var confirm: Button = UITheme3D.primary_button(I18nManager.t("ui.char_create.confirm"), Vector2(220, 48))
	_confirm_btn = confirm
	confirm.focus_mode = Control.FOCUS_NONE
	confirm.pressed.connect(_on_confirm)
	bar.add_child(confirm)


# ---------- 图标平铺绘制（程序化） ----------

func _swatch(key: String, fallback: Color) -> Color:
	var picker_v: Variant = _color_buttons.get(key, null)
	if picker_v is ColorPickerButton:
		return (picker_v as ColorPickerButton).color
	return fallback


func _style_icon_redraw_all() -> void:
	for kind in _style_tile_icons:
		for icon_v in _style_tile_icons[kind]:
			if icon_v is Control:
				(icon_v as Control).queue_redraw()


func _draw_ellipse(ci: Control, center: Vector2, radii: Vector2, color: Color, rot: float = 0.0) -> void:
	ci.draw_set_transform(center, rot, radii)
	ci.draw_circle(Vector2.ZERO, 1.0, color, true, -1.0, true)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_style_icon(ci: Control, kind: String, style_value: int) -> void:
	var icon_size: Vector2 = ci.size
	if icon_size.x <= 2.0 or icon_size.y <= 2.0:
		return
	var center: Vector2 = Vector2(icon_size.x * 0.5, icon_size.y * 0.52)
	var skin: Color = _swatch("skin_color", DEFAULT_COLORS["skin_color"])
	var hair: Color = _swatch("hair_color", DEFAULT_COLORS["hair_color"])
	var eye: Color = _swatch("eye_color", DEFAULT_COLORS["eye_color"])
	var upper: Color = _swatch("upper_color", DEFAULT_COLORS["upper_color"])
	var lower: Color = _swatch("lower_color", DEFAULT_COLORS["lower_color"])
	var shoe: Color = _swatch("shoe_color", DEFAULT_COLORS["shoe_color"])
	match kind:
		"torso":
			_draw_torso_icon(ci, center, style_value, skin)
		"hair":
			_draw_hair_icon(ci, center, style_value, skin, hair)
		"face":
			_draw_face_icon(ci, center, style_value, skin, hair)
		"eyes":
			_draw_eyes_icon(ci, center, style_value, eye)
		"brows":
			_draw_brows_icon(ci, center, style_value, hair)
		"nose":
			_draw_nose_icon(ci, center, style_value, skin)
		"mouth":
			_draw_mouth_icon(ci, center, style_value, Color(0.70, 0.34, 0.30), hair)
		"outfit_top":
			_draw_top_icon(ci, center, style_value, upper)
		"outfit_bottom":
			_draw_bottom_icon(ci, center, style_value, lower)
		"outfit_shoes":
			_draw_shoes_icon(ci, center, style_value, shoe)


func _draw_torso_icon(ci: Control, c: Vector2, style_value: int, skin: Color) -> void:
	## 四体型卡通剪影：魁梧 / 精瘦 / 丰盈 / 纤细
	var ink: Color = skin.darkened(0.24)
	ci.draw_circle(c + Vector2(0, -14), 4.0, skin)
	match style_value:
		0:
			# 魁梧：宽肩厚胸粗腰
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-15, -8), c + Vector2(-13, -3), c + Vector2(-12, 6),
				c + Vector2(-11, 14), c + Vector2(11, 14), c + Vector2(12, 6),
				c + Vector2(13, -3), c + Vector2(15, -8), c + Vector2(8, -9),
				c + Vector2(-8, -9),
			]), skin)
			ci.draw_line(c + Vector2(-9, -3), c + Vector2(-1, -2), ink, 1.3, true)
			ci.draw_line(c + Vector2(9, -3), c + Vector2(1, -2), ink, 1.3, true)
			ci.draw_line(c + Vector2(0, -1), c + Vector2(0, 12), ink, 1.1, true)
			ci.draw_line(c + Vector2(-5, 9), c + Vector2(5, 9), ink, 1.0, true)
		1:
			# 精瘦：窄肩收腰细骨架
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-9, -10), c + Vector2(-8, -3), c + Vector2(-7, 5),
				c + Vector2(-8, 14), c + Vector2(8, 14), c + Vector2(7, 5),
				c + Vector2(8, -3), c + Vector2(9, -10), c + Vector2(4, -11),
				c + Vector2(-4, -11),
			]), skin)
			ci.draw_line(c + Vector2(-5, 1), c + Vector2(5, 1), ink, 1.0, true)
			ci.draw_line(c + Vector2(-5, 5), c + Vector2(5, 5), ink, 1.0, true)
			ci.draw_line(c + Vector2(-5, 9), c + Vector2(5, 9), ink, 1.0, true)
			ci.draw_line(c + Vector2(0, -8), c + Vector2(0, 12), ink, 0.9, true)
		2:
			# 丰盈：窄肩大胸收腰宽胯
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-9, -9), c + Vector2(-6, -10), c + Vector2(6, -10),
				c + Vector2(9, -9), c + Vector2(11, -2), c + Vector2(7, 4),
				c + Vector2(13, 11), c + Vector2(11, 15), c + Vector2(-11, 15),
				c + Vector2(-13, 11), c + Vector2(-7, 4), c + Vector2(-11, -2),
			]), skin)
			ci.draw_arc(c + Vector2(-5, -2), 4.5, 0.15, 2.6, 8, ink, 1.1, true)
			ci.draw_arc(c + Vector2(5, -2), 4.5, 0.55, 3.0, 8, ink, 1.1, true)
			ci.draw_line(c + Vector2(-4, 8), c + Vector2(-2, 13), ink, 0.9, true)
			ci.draw_line(c + Vector2(4, 8), c + Vector2(2, 13), ink, 0.9, true)
		3:
			# 纤细：小肩小胸细腰微胯
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-8, -10), c + Vector2(-7, -3), c + Vector2(-6, 4),
				c + Vector2(-9, 11), c + Vector2(-8, 14), c + Vector2(8, 14),
				c + Vector2(9, 11), c + Vector2(6, 4), c + Vector2(7, -3),
				c + Vector2(8, -10), c + Vector2(4, -11), c + Vector2(-4, -11),
			]), skin)
			ci.draw_line(c + Vector2(-4, -2), c + Vector2(-1, 0), ink, 0.9, true)
			ci.draw_line(c + Vector2(4, -2), c + Vector2(1, 0), ink, 0.9, true)
			ci.draw_line(c + Vector2(0, 2), c + Vector2(0, 13), ink, 0.8, true)


func _draw_hair_icon(ci: Control, c: Vector2, style_value: int, skin: Color, hair: Color) -> void:
	# 头 + 发型轮廓（0 光头；1-9 短/中发；10-19 长/束发）
	_draw_ellipse(ci, c + Vector2(0, 2), Vector2(11.0, 13.0), skin)
	if style_value == 0:
		return
	_draw_ellipse(ci, c + Vector2(0, -6), Vector2(11.5, 8.0), hair)
	match style_value:
		4, 19:
			for i in 4:
				var ang: float = -0.9 + i * 0.6
				_draw_ellipse(ci, c + Vector2(cos(ang) * 10.0, -7.0 + sin(ang) * 4.0), Vector2(3.6, 3.6), hair)
		5:
			_draw_ellipse(ci, c + Vector2(0, 9), Vector2(3.4, 7.0), hair)
		8:
			_draw_ellipse(ci, c + Vector2(0, 6), Vector2(4.2, 7.5), hair)
		11:
			_draw_ellipse(ci, c + Vector2(-8, 6), Vector2(3.0, 8.0), hair)
			_draw_ellipse(ci, c + Vector2(8, 6), Vector2(3.0, 8.0), hair)
		12:
			_draw_ellipse(ci, c + Vector2(0, -15), Vector2(4.6, 4.2), hair)
		14:
			_draw_ellipse(ci, c + Vector2(8, 6), Vector2(3.0, 8.0), hair)
		16:
			_draw_ellipse(ci, c + Vector2(0, -14), Vector2(3.2, 2.6), hair)
			_draw_ellipse(ci, c + Vector2(0, 9), Vector2(2.6, 6.5), hair)
		17:
			for i in 5:
				_draw_ellipse(ci, c + Vector2(-8.0 + i * 4.0, -8.0), Vector2(2.0, 2.6), hair.darkened(0.12))
		_:
			pass
	# 长/中发侧发
	if style_value in [2, 3, 10, 13, 15, 18]:
		_draw_ellipse(ci, c + Vector2(-11, 4), Vector2(3.2, 8.0), hair)
		_draw_ellipse(ci, c + Vector2(11, 4), Vector2(3.2, 8.0), hair)
	if style_value in [10, 15, 18]:
		_draw_ellipse(ci, c + Vector2(-10, 11), Vector2(2.4, 5.0), hair)
		_draw_ellipse(ci, c + Vector2(10, 11), Vector2(2.4, 5.0), hair)
	if style_value == 18:
		for i in 3:
			_draw_ellipse(ci, c + Vector2(0, 9 + i * 4), Vector2(2.8 - i * 0.4, 2.4), hair)
	# 6/7 向后梳的顶发纹理
	if style_value == 6 or style_value == 7:
		for i in 3:
			ci.draw_line(c + Vector2(-7.0 + i * 7.0, -9.0), c + Vector2(-5.0 + i * 7.0, 2.0), hair.darkened(0.16), 1.1, true)
	# 9 碎盖短刘海
	if style_value == 9:
		for i in 4:
			ci.draw_line(c + Vector2(-7.5 + i * 5.0, -4.0), c + Vector2(-8.5 + i * 5.0, 1.0), hair.darkened(0.16), 1.2, true)
	# 刘海压边
	ci.draw_line(c + Vector2(-8, -2), c + Vector2(8, -2), hair.darkened(0.18), 1.2, true)


func _draw_face_icon(ci: Control, c: Vector2, style_value: int, skin: Color, hair: Color) -> void:
	## 四脸型：0 英气方脸 / 1 冷峻瘦脸 / 2 甜美圆脸 / 3 清秀鹅蛋
	var ink: Color = skin.darkened(0.28)
	match style_value:
		0:
			_draw_ellipse(ci, c + Vector2(0, 2), Vector2(12, 13), skin)
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-10, 2), c + Vector2(10, 2), c + Vector2(10, 11),
				c + Vector2(7, 15), c + Vector2(-7, 15), c + Vector2(-10, 11),
			]), skin)
			ci.draw_line(c + Vector2(-5, 7), c + Vector2(5, 7), ink, 2.0, true)
		1:
			_draw_ellipse(ci, c + Vector2(0, 1), Vector2(9, 14), skin)
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-7, 3), c + Vector2(7, 3), c + Vector2(4, 14),
				c + Vector2(-4, 14),
			]), skin)
			ci.draw_line(c + Vector2(-7, 3), c + Vector2(-5, 9), ink, 1.2, true)
			ci.draw_line(c + Vector2(7, 3), c + Vector2(5, 9), ink, 1.2, true)
		2:
			_draw_ellipse(ci, c + Vector2(0, 3), Vector2(12, 12), skin)
			ci.draw_circle(c + Vector2(-7, 5), 1.6, Color(0.95, 0.55, 0.55, 0.45))
			ci.draw_circle(c + Vector2(7, 5), 1.6, Color(0.95, 0.55, 0.55, 0.45))
			ci.draw_line(c + Vector2(-3, 11), c + Vector2(3, 11), ink, 1.1, true)
		3:
			_draw_ellipse(ci, c + Vector2(0, 1), Vector2(10, 14.5), skin)
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-7, 5), c + Vector2(7, 5), c + Vector2(0, 16),
			]), skin)
			ci.draw_line(c + Vector2(-3, 12), c + Vector2(3, 12), ink, 1.1, true)
	# 发际/眼睛/嘴示意
	ci.draw_colored_polygon(PackedVector2Array([
		c + Vector2(-11, -4), c + Vector2(-8, -12), c + Vector2(0, -14),
		c + Vector2(8, -12), c + Vector2(11, -4), c + Vector2(4, -8),
		c + Vector2(-4, -8),
	]), hair)
	for sx in [-1.0, 1.0]:
		if style_value == 0:
			ci.draw_line(c + Vector2(sx * 5.5, -1), c + Vector2(sx * 2.4, 0.5), hair.darkened(0.15), 1.8, true)
			ci.draw_circle(c + Vector2(sx * 4.4, 2), 1.1, Color(0.13, 0.12, 0.11))
		elif style_value == 1:
			ci.draw_line(c + Vector2(sx * 5.2, 1.5), c + Vector2(sx * 2.2, -0.5), hair.darkened(0.15), 1.5, true)
			ci.draw_circle(c + Vector2(sx * 4.0, 3), 1.0, Color(0.13, 0.12, 0.11))
		elif style_value == 2:
			ci.draw_circle(c + Vector2(sx * 4.4, 2.5), 1.8, Color(0.95, 0.95, 0.93))
			ci.draw_circle(c + Vector2(sx * 4.4, 2.5), 1.2, Color(0.25, 0.36, 0.46))
			ci.draw_arc(c + Vector2(sx * 4.4, 2.5), 2.1, 3.4, 6.0, 6, hair, 0.9, true)
		else:
			ci.draw_line(c + Vector2(sx * 2.2, 2.5), c + Vector2(sx * 5.8, 1.2), hair, 1.5, true)
			ci.draw_circle(c + Vector2(sx * 4.0, 3.4), 1.0, Color(0.13, 0.12, 0.11))
	var mouth_col: Color = Color(0.62, 0.30, 0.28)
	if style_value <= 1:
		ci.draw_line(c + Vector2(-3.2, 10), c + Vector2(3.2, 10), mouth_col, 1.2, true)
	else:
		ci.draw_line(c + Vector2(-2.2, 10), c + Vector2(2.2, 9.4), mouth_col, 1.4, true)
		ci.draw_circle(c + Vector2(0, 11), 1.2, mouth_col)


func _draw_eyes_icon(ci: Control, c: Vector2, style_value: int, eye: Color) -> void:
	## 16 眼型：锐利/沉静/明亮圆眼/上挑猫眼/标准/鹰眼/细长/小眼/下垂/慵懒/圆润/杏眼/月牙/明亮/温柔/甜美
	var defs: Array = [
		[4.9, 1.8, 10.0, 0.70, 0, 1], [4.4, 2.5, 0.0, 0.70, 0, 0],
		[4.4, 4.0, -2.0, 0.82, 1, 0], [5.0, 2.9, 12.0, 0.72, 1, 1],
		[4.4, 2.6, 2.0, 0.72, 0, 0], [4.8, 2.0, 13.0, 0.66, 0, 1],
		[5.0, 1.4, 6.0, 0.64, 0, 0], [3.4, 1.9, 3.0, 0.70, 0, 0],
		[4.5, 2.6, -10.0, 0.68, 0, 0], [4.4, 1.8, -3.0, 0.64, 0, 0],
		[4.2, 3.6, 0.0, 0.78, 1, 0], [4.8, 2.5, 5.0, 0.74, 1, 0],
		[4.4, 1.7, 4.0, 0.62, 0, 0], [4.8, 3.1, 2.0, 0.82, 1, 0],
		[4.3, 2.9, -4.0, 0.76, 1, 0], [5.0, 3.4, 3.0, 0.80, 1, 1],
	]
	var d: Array = defs[clampi(style_value, 0, 15)]
	var ew: float = float(d[0])
	var eh: float = float(d[1])
	var tilt: float = deg_to_rad(float(d[2]))
	var ir_ratio: float = float(d[3])
	var sparkle: bool = int(d[4]) != 0
	var flick: bool = int(d[5]) != 0
	for sx in [-1.0, 1.0]:
		var ec: Vector2 = c + Vector2(sx * 5.9, 0.0)
		_draw_ellipse(ci, ec, Vector2(ew, eh), Color(0.96, 0.96, 0.94), tilt * sx)
		var ir: float = maxf(minf(eh * ir_ratio * 1.15, ew * 0.55), 1.25)
		ci.draw_circle(ec, ir, eye)
		ci.draw_circle(ec, maxf(ir * 0.46, 0.7), Color(0.05, 0.05, 0.06))
		if sparkle:
			ci.draw_circle(ec + Vector2(-ir * 0.36, -ir * 0.36), maxf(ir * 0.22, 0.6), Color(0.98, 0.98, 0.98))
		var top_a: Vector2 = ec + Vector2(-ew * 0.98, -eh * 0.30 - tilt * 4.5)
		var top_b: Vector2 = ec + Vector2(ew * 1.02, -eh * 0.42 + tilt * 4.5)
		ci.draw_line(top_a, top_b, Color(0.16, 0.14, 0.13), 1.5 if style_value != 10 else 1.1, true)
		if flick:
			ci.draw_line(top_b, top_b + Vector2(sx * 2.0, -1.3), Color(0.16, 0.14, 0.13), 1.2, true)
		if style_value == 12:
			ci.draw_arc(ec, maxf(eh, 1.5), 3.45, 5.98, 8, Color(0.20, 0.16, 0.14), 1.3, true)


func _draw_brows_icon(ci: Control, c: Vector2, style_value: int, hair: Color) -> void:
	## 16 眉型：剑/直/柔/弯/平/粗/浓/斜/冷峻/英气/柳/细/高挑/圆/月/自然
	var defs: Array = [
		[2.6, -3.4, -0.4, 2.8], [0.6, 0.0, -0.2, 2.4], [1.4, 0.8, -1.8, 1.8], [2.2, -0.4, -2.8, 1.4],
		[0.2, 0.2, 0.0, 1.9], [0.6, 0.2, -0.5, 3.2], [0.8, -0.2, -0.8, 3.6], [2.4, -3.0, -0.2, 2.6],
		[2.8, -3.6, 0.0, 2.8], [1.0, -1.6, -0.5, 2.6], [1.2, 1.8, -2.4, 1.2], [0.4, -0.8, -1.0, 1.0],
		[2.0, -0.8, -3.8, 1.3], [1.4, 0.8, -2.6, 1.8], [1.2, 1.0, -3.2, 1.4], [1.2, -0.4, -1.6, 2.0],
	]
	var d: Array = defs[clampi(style_value, 0, 15)]
	var inner_y: float = float(d[0])
	var outer_y: float = float(d[1])
	var arch: float = float(d[2])
	var thick: float = float(d[3])
	for sx in [-1.0, 1.0]:
		var p0: Vector2 = c + Vector2(sx * 2.0, inner_y)
		var p2: Vector2 = c + Vector2(sx * 9.3, outer_y)
		var ctrl: Vector2 = c + Vector2(sx * 5.6, (inner_y + outer_y) * 0.5 + arch)
		var pts: PackedVector2Array = PackedVector2Array()
		for i in 7:
			var t: float = float(i) / 6.0
			var q: Vector2 = p0.lerp(ctrl, t).lerp(ctrl.lerp(p2, t), t)
			pts.append(q)
		ci.draw_polyline(pts, hair, thick, true)


func _draw_nose_icon(ci: Control, c: Vector2, style_value: int, skin: Color) -> void:
	## 四鼻型：直鼻 / 鹰钩鼻 / 圆润鼻 / 小巧翘鼻（贴合面部的长鼻梁，不是球）
	var ink: Color = skin.darkened(0.28)
	var shade: Color = skin.darkened(0.10)
	match style_value:
		0:
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-1.6, -7), c + Vector2(1.2, -7), c + Vector2(2.0, 3),
				c + Vector2(3.4, 6), c + Vector2(0.0, 8), c + Vector2(-3.4, 6),
				c + Vector2(-1.8, 3),
			]), shade)
			ci.draw_line(c + Vector2(-1.0, -6), c + Vector2(-1.6, 3), ink, 1.2, true)
			ci.draw_arc(c + Vector2(0, 6), 3.4, 0.2, 2.9, 8, ink, 1.2, true)
		1:
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-1.8, -8), c + Vector2(1.4, -8), c + Vector2(3.6, -1),
				c + Vector2(2.6, 4), c + Vector2(4.2, 8), c + Vector2(0.0, 9),
				c + Vector2(-3.2, 6), c + Vector2(-1.4, 1),
			]), shade)
			ci.draw_line(c + Vector2(-1.0, -7), c + Vector2(2.2, -1), ink, 1.2, true)
			ci.draw_line(c + Vector2(2.2, -1), c + Vector2(1.0, 5), ink, 1.2, true)
			ci.draw_arc(c + Vector2(0.4, 6.6), 3.0, 0.1, 2.8, 8, ink, 1.2, true)
		2:
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-1.8, -4), c + Vector2(1.8, -4), c + Vector2(2.6, 3),
				c + Vector2(3.8, 6), c + Vector2(0.0, 9), c + Vector2(-3.8, 6),
				c + Vector2(-2.6, 3),
			]), shade)
			ci.draw_arc(c + Vector2(0, 6), 3.6, 0.2, 2.9, 8, ink, 1.2, true)
			ci.draw_circle(c + Vector2(-2.9, 6.6), 0.8, ink)
			ci.draw_circle(c + Vector2(2.9, 6.6), 0.8, ink)
		3:
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-1.4, -3), c + Vector2(1.2, -3), c + Vector2(1.8, 2),
				c + Vector2(3.0, 4.8), c + Vector2(0.0, 7.2), c + Vector2(-2.6, 5.0),
				c + Vector2(-1.6, 2),
			]), shade)
			ci.draw_arc(c + Vector2(0, 5.4), 2.6, 0.3, 2.8, 8, ink, 1.1, true)
			ci.draw_line(c + Vector2(-1.0, 4.8), c + Vector2(1.2, 3.8), ink, 0.9, true)


func _draw_mouth_icon(ci: Control, c: Vector2, style_value: int, lip: Color, hair: Color) -> void:
	## 16 嘴型（含坚毅短须/络腮胡笑/八字胡），按宽度/厚薄/嘴角弧度/胡须区分
	var defs: Array = [
		[6.2, 1.4, 2.0, 0.3, 0.4, 1], [7.6, 1.6, 2.4, 1.9, 0.2, 2],
		[6.2, 2.6, 3.4, 1.2, 1.2, 0], [4.2, 2.0, 2.7, 0.5, 0.8, 0],
		[5.6, 1.1, 1.5, 0.0, 0.1, 0], [6.2, 1.6, 2.1, 1.8, 0.4, 0],
		[3.6, 2.2, 2.4, 0.1, 0.2, 0], [5.8, 2.7, 3.5, 0.5, 0.2, 0],
		[8.0, 1.4, 1.9, 0.6, 0.2, 0], [5.8, 0.9, 1.3, 0.3, 0.2, 0],
		[5.6, 1.7, 2.1, 2.1, 0.8, 0], [5.6, 1.6, 2.0, -1.5, 0.3, 0],
		[6.0, 1.5, 2.1, 0.2, 0.2, 3], [5.2, 1.9, 2.4, 0.9, 0.6, 0],
		[4.8, 2.3, 2.7, 0.7, 1.6, 0], [5.8, 2.8, 3.3, 0.7, 0.8, 0],
	]
	var d: Array = defs[clampi(style_value, 0, 15)]
	var w: float = float(d[0])
	var uh: float = float(d[1])
	var lh: float = float(d[2])
	var smile: float = float(d[3])
	var bow: float = float(d[4])
	var beard: int = int(d[5])
	var dark: Color = lip.darkened(0.35)
	var corner_y: float = -smile * 2.2
	if beard == 1:
		ci.draw_line(c + Vector2(-w * 0.72, -uh - 2.0), c + Vector2(-1.2, -uh - 0.2), dark, 1.6, true)
		ci.draw_line(c + Vector2(1.2, -uh - 0.2), c + Vector2(w * 0.72, -uh - 2.0), dark, 1.6, true)
		ci.draw_colored_polygon(PackedVector2Array([
			c + Vector2(-w * 0.45, lh + 1.6), c + Vector2(w * 0.45, lh + 1.6),
			c + Vector2(w * 0.20, lh + 6.4), c + Vector2(0, lh + 7.6),
			c + Vector2(-w * 0.20, lh + 6.4),
		]), hair)
	elif beard == 2:
		ci.draw_colored_polygon(PackedVector2Array([
			c + Vector2(-w * 1.25, -1.0), c + Vector2(-w * 0.95, lh + 3.4),
			c + Vector2(-w * 0.40, lh + 7.0), c + Vector2(w * 0.40, lh + 7.0),
			c + Vector2(w * 0.95, lh + 3.4), c + Vector2(w * 1.25, -1.0),
			c + Vector2(w * 0.75, lh - 0.4), c + Vector2(0, lh + 1.6),
			c + Vector2(-w * 0.75, lh - 0.4),
		]), hair)
		ci.draw_line(c + Vector2(-w * 0.64, -uh - 1.4), c + Vector2(-1.4, -uh + 0.6), hair.darkened(0.12), 2.0, true)
		ci.draw_line(c + Vector2(1.4, -uh + 0.6), c + Vector2(w * 0.64, -uh - 1.4), hair.darkened(0.12), 2.0, true)
	elif beard == 3:
		ci.draw_line(c + Vector2(-w * 0.78, -uh - 1.2), c + Vector2(-2.2, -uh + 1.2), hair, 2.2, true)
		ci.draw_line(c + Vector2(2.2, -uh + 1.2), c + Vector2(w * 0.78, -uh - 1.2), hair, 2.2, true)
		ci.draw_circle(c + Vector2(-w * 0.80, -uh - 1.6), 1.0, hair)
		ci.draw_circle(c + Vector2(w * 0.80, -uh - 1.6), 1.0, hair)
	var line_y: float = 0.0
	# 上唇（含唇峰）
	_draw_ellipse(ci, c + Vector2(-w * 0.28, line_y - uh * 0.4), Vector2(w * 0.40, uh), lip.darkened(0.06))
	_draw_ellipse(ci, c + Vector2(w * 0.28, line_y - uh * 0.4), Vector2(w * 0.40, uh), lip.darkened(0.06))
	if bow > 0.9:
		_draw_ellipse(ci, c + Vector2(0, line_y - uh * 0.85), Vector2(w * 0.20, uh * 0.70), lip.darkened(0.02))
	# 下唇
	_draw_ellipse(ci, c + Vector2(0, line_y + lh * 0.62), Vector2(w * 0.78, lh), lip.lightened(0.08))
	# 唇缝/嘴角
	var pts: PackedVector2Array = PackedVector2Array([
		c + Vector2(-w * 0.86, line_y + corner_y),
		c + Vector2(-w * 0.40, line_y + corner_y * 0.25),
		c + Vector2(0, line_y + (0.4 if smile >= 0.0 else -0.4)),
		c + Vector2(w * 0.40, line_y + corner_y * 0.25),
		c + Vector2(w * 0.86, line_y + corner_y),
	])
	ci.draw_polyline(pts, dark, 1.1, true)


func _draw_top_icon(ci: Control, c: Vector2, style_value: int, upper: Color) -> void:
	var half_top: float = 7.0
	var half_bottom: float = 9.0
	if style_value == 2:
		half_top = 5.0
		half_bottom = 7.0
	var pts: PackedVector2Array = PackedVector2Array([
		c + Vector2(-half_top, -10.0), c + Vector2(half_top, -10.0),
		c + Vector2(half_bottom, 10.0), c + Vector2(-half_bottom, 10.0),
	])
	ci.draw_colored_polygon(pts, upper)
	# 领口
	ci.draw_line(c + Vector2(-3.0, -10.0), c + Vector2(0.0, -6.0), upper.darkened(0.25), 1.2, true)
	ci.draw_line(c + Vector2(3.0, -10.0), c + Vector2(0.0, -6.0), upper.darkened(0.25), 1.2, true)
	if style_value != 2:
		# 袖子
		var sleeve_len: float = 6.0 if style_value != 2 else 0.0
		ci.draw_rect(Rect2(c + Vector2(-half_top - 4.0, -10.0), Vector2(4.0, sleeve_len)), upper.darkened(0.08))
		ci.draw_rect(Rect2(c + Vector2(half_top, -10.0), Vector2(4.0, sleeve_len)), upper.darkened(0.08))
	if style_value == 1 or style_value == 3:
		ci.draw_line(c + Vector2(0.0, -9.0), c + Vector2(0.0, 9.0), upper.darkened(0.22), 1.0, true)


func _draw_bottom_icon(ci: Control, c: Vector2, style_value: int, lower: Color) -> void:
	if style_value == 2:
		# 裙裤：梯形裙摆
		ci.draw_colored_polygon(PackedVector2Array([
			c + Vector2(-7.0, -8.0), c + Vector2(7.0, -8.0),
			c + Vector2(10.0, 9.0), c + Vector2(-10.0, 9.0),
		]), lower)
		ci.draw_line(c + Vector2(-7.5, 2.0), c + Vector2(7.5, 2.0), lower.darkened(0.2), 1.0, true)
		return
	var leg_w: float = 5.0 if style_value != 1 else 6.0
	var leg_h: float = 17.0 if style_value != 1 else 10.0
	ci.draw_rect(Rect2(c + Vector2(-leg_w - 1.0, -9.0), Vector2(leg_w, leg_h)), lower)
	ci.draw_rect(Rect2(c + Vector2(1.0, -9.0), Vector2(leg_w, leg_h)), lower)
	if style_value == 3:
		# 工装口袋
		ci.draw_rect(Rect2(c + Vector2(-leg_w - 1.0, 1.0), Vector2(3.0, 3.0)), lower.darkened(0.25))
		ci.draw_rect(Rect2(c + Vector2(1.0, 1.0), Vector2(3.0, 3.0)), lower.darkened(0.25))


func _draw_shoes_icon(ci: Control, c: Vector2, style_value: int, shoe: Color) -> void:
	var boot: bool = style_value == 1 or style_value == 2
	var h: float = 12.0 if boot else 6.0
	for sx in [-1.0, 1.0]:
		var ox: float = sx * 5.0
		ci.draw_rect(Rect2(c + Vector2(ox - 4.0, 4.0 - h), Vector2(8.0, h)), shoe)
		# 鞋头
		ci.draw_rect(Rect2(c + Vector2(ox - 5.0, 4.0), Vector2(10.0, 3.0)), shoe.darkened(0.12))
	if style_value == 2:
		ci.draw_line(c + Vector2(-9.0, 1.0), c + Vector2(9.0, 1.0), Color(0.75, 0.75, 0.78), 1.2, true)
	if style_value == 3:
		for sx in [-1.0, 1.0]:
			ci.draw_line(c + Vector2(sx * 5.0 - 4.0, -2.0), c + Vector2(sx * 5.0 + 4.0, 0.0), shoe.lightened(0.25), 1.0, true)


# ---------- 随机 ----------

func _randomize_name() -> String:
	var surnames: Array[String] = ["林", "叶", "沈", "苏", "秦", "楚", "萧"]
	var names: Array[String] = ["沉舟", "照野", "听澜", "逐火", "折霜", "归尘", "引雷", "踏雪"]
	var generated: String = surnames[randi() % surnames.size()] + names[randi() % names.size()]
	_name_input.text = generated
	return generated


func _configured_attrs() -> Array:
	## 角色创建属性：仅纳入带 min/max 数值区间的整数 attr.*（异能系别/熟练度等非创建属性不算）
	var out: Array = []
	for cfg_v in DataRegistry.get_all("status_attrs"):
		if not (cfg_v is Dictionary):
			continue
		var cfg: Dictionary = cfg_v
		if not str(cfg.get("id", "")).begins_with("attr."):
			continue
		if str(cfg.get("type", "")) != "integer":
			continue
		if cfg.get("min_value") == null or cfg.get("max_value") == null:
			continue
		out.append(cfg)
	return out


func _get_attr_cfg(attr_short: String) -> Dictionary:
	return DataRegistry.get_data("status_attrs", "attr." + attr_short)


func _randomize_attributes() -> void:
	## B2 点数池算法（数据驱动：attr.* 的 min/max；预算 6 点从 min 起分配）
	var attr_cfgs: Array = _configured_attrs()
	var attr_keys: Array[String] = []
	var bounds: Dictionary = {}
	for attr_cfg_v in attr_cfgs:
		var cfg: Dictionary = attr_cfg_v
		var key: String = str(cfg.get("id", "")).trim_prefix("attr.")
		attr_keys.append(key)
		var lo: int = int(cfg.get("min_value", 8))
		var hi: int = int(cfg.get("max_value", 14))
		bounds[key] = {"min": lo, "max": hi}
	if attr_keys.is_empty():
		return
	_attributes.clear()
	for key in attr_keys:
		_attributes[key] = int(bounds[key]["min"])
	var remaining: int = 6
	var guard: int = 0
	while remaining > 0 and guard < 300:
		guard += 1
		var key: String = attr_keys[randi() % attr_keys.size()]
		if int(_attributes[key]) < int(bounds[key]["max"]):
			_attributes[key] = int(_attributes[key]) + 1
			remaining -= 1
	_refresh_attr_labels()
	_roll_basic_talents()


func _refresh_attr_labels() -> void:
	for key in _attributes:
		if _attr_labels.has(key):
			(_attr_labels[key] as Label).text = str(int(_attributes.get(key, 0)))


func _roll_basic_talents() -> void:
	## 基础天赋：随机拥有（75%）+ 随机速度/体力倍率，各自独立
	_basic_talents = BasicTalents.roll_all()
	_refresh_basic_talent_label()


func _refresh_basic_talent_label() -> void:
	if _basic_talent_label != null:
		_basic_talent_label.text = BasicTalents.summary_text(_basic_talents)


func _on_randomize_attr_pressed() -> void:
	## 随机属性：点数池与先天候选同时重掷
	_randomize_attributes()
	_roll_innate_offers()


func _roll_innate_offers() -> void:
	## 重掷先天候选池并重建按钮（清空旧选择）
	_offers = Congenital.roll_offers()
	_selected_innate = {}
	if _innate_grid == null:
		return
	for child in _innate_grid.get_children():
		child.queue_free()
	_offer_buttons.clear()
	for i in _offers.size():
		var offer: Dictionary = _offers[i]
		var btn: Button = UITheme3D.ghost_button("[%s] %s" % [str(offer.get("category", "")), str(offer.get("name", "?"))], Vector2(178, 40))
		btn.toggle_mode = true
		btn.clip_text = true
		btn.tooltip_text = str(offer.get("description", ""))
		btn.pressed.connect(_on_innate_pressed.bind(i))
		_innate_grid.add_child(btn)
		_offer_buttons[i] = btn


func _on_innate_pressed(index: int) -> void:
	## 先天候选单选（pick_count=1）
	_selected_innate = _offers[index]
	for i in _offer_buttons.keys():
		(_offer_buttons[i] as Button).button_pressed = (i == index)


func _randomize_appearance_all() -> void:
	## 随机外观：图标平铺随机选中 + 6 色 + 身高/体型，并同步预览
	var delta: Dictionary = {}
	for kind in _style_tiles:
		var tiles: Dictionary = _style_tiles[kind]
		var style_values: Array = tiles.keys()
		if style_values.is_empty():
			continue
		var picked: int = int(style_values[randi() % style_values.size()])
		_select_style(kind, picked, false)
		delta[String(STYLE_APPEARANCE_KEYS.get(kind, kind))] = picked
	for key in _color_buttons:
		var picker: ColorPickerButton = _color_buttons[key]
		picker.color = Color(randf(), randf(), randf()).lightened(0.2)
		delta[key] = picker.color
	var height_value: float = randf_range(0.94, 1.06)
	var weight_value: float = randf_range(0.85, 1.15)
	if _height_slider != null:
		_height_slider.value = height_value
		delta["height"] = height_value
	if _weight_slider != null:
		_weight_slider.value = weight_value
		delta["weight"] = weight_value
	if _preview_model != null:
		_preview_model.set_appearance_all(delta)
	_style_icon_redraw_all()


# ---------- 确认 ----------

func _on_confirm() -> void:
	var char_name: String = _name_input.text.strip_edges()
	if char_name.is_empty():
		char_name = _randomize_name()
	# appearance：颜色 #RRGGBB（兼容 2D 存档与 3D 导入）+ 样式 int + 身高/体型 float
	var appearance: Dictionary = {}
	for kind in _selected_style:
		appearance[String(STYLE_APPEARANCE_KEYS.get(kind, kind))] = int(_selected_style[kind])
	for key in _color_buttons:
		appearance[key] = "#" + (_color_buttons[key] as ColorPickerButton).color.to_html(false)
	if _height_slider != null:
		appearance["height"] = float(_height_slider.value)
	if _weight_slider != null:
		appearance["weight"] = float(_weight_slider.value)
	var skills: Array = []
	if not _selected_innate.is_empty():
		skills.append(_selected_innate)
	confirmed.emit(appearance, char_name, _attributes.duplicate(true), skills, _basic_talents.duplicate(true))


func open() -> void:
	visible = true
	if _preview_pivot != null:
		_preview_pivot.rotation.y = 0.0
	_preview_dragging = false
	_randomize_attributes()
	_roll_innate_offers()
	_randomize_name()

extends CanvasLayer
class_name CharacterCreationUI3D
## 3D 原生角色创建（V4.0）：SubViewport 实时 3D 预览 + 外观定制 + 属性点数池 + 先天候选
##
## 确认数据 = 游戏实际使用数据：appearance（#RRGGBB + 样式）→ CharacterModel；attributes → 属性；skills（先天）→ 开局发放
## 信号签名与 2D 版一致（MainMenu 直接换类复用）

signal confirmed(appearance: Dictionary, char_name: String, attributes: Dictionary, skills: Array)
signal cancelled

const HAIRSTYLE_NAME_KEYS: Array[String] = [
	"ui.char_create.hair.none", "ui.char_create.hair.short", "ui.char_create.hair.medium",
	"ui.char_create.hair.long", "ui.char_create.hair.fluffy",
]
const HAIRSTYLE_NAMES: Array[String] = ["光头", "短发", "中发", "长发", "蓬松"]
## 属性显示名（创建页三项：力量/敏捷/速度）
const ATTR_NAME_KEYS: Dictionary = {
	"strength": "ui.char_create.attr.strength",
	"agility": "ui.char_create.attr.agility",
	"speed": "ui.char_create.attr.speed"
}
const DEFAULT_COLORS: Dictionary = {
	"skin_color": Color(0.95, 0.75, 0.65), "hair_color": Color(0.15, 0.1, 0.05),
	"upper_color": Color(0.3, 0.4, 0.6), "lower_color": Color(0.2, 0.2, 0.3),
	"shoe_color": Color(0.1, 0.1, 0.1),
}

var _preview_model: CharacterModel = null
var _preview_subviewport: SubViewport = null
var _name_input: LineEdit = null
var _style_option: OptionButton = null
var _color_buttons: Dictionary = {}		## color key → ColorPickerButton
var _attr_labels: Dictionary = {}
var _attributes: Dictionary = {"strength": 8, "agility": 8, "speed": 8}
var _offers: Array = []
var _offer_buttons: Dictionary = {}
var _selected_innate: Dictionary = {}

## i18n：静态文字控件引用（语言切换时刷新）
var _title_label: Label = null
var _subtitle_label: Label = null
var _name_row: HBoxContainer = null
var _hairstyle_row: HBoxContainer = null
var _dye_label: Label = null
var _attr_title_label: Label = null
var _attr_rand_btn: Button = null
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
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：刷新静态控件文案（保留姓名/发型/染色/属性/先天选择）
	if _title_label != null:
		_title_label.text = I18nManager.t("ui.char_create.title")
	if _subtitle_label != null:
		_subtitle_label.text = I18nManager.t("ui.char_create.subtitle")
	if _name_input != null:
		_name_input.placeholder_text = I18nManager.t("ui.char_create.name_placeholder")
	if _name_row != null:
		(_name_row.get_child(0) as Label).text = I18nManager.t("ui.char_create.name")
	if _hairstyle_row != null:
		(_hairstyle_row.get_child(0) as Label).text = I18nManager.t("ui.char_create.hairstyle")
	if _style_option != null:
		for i in HAIRSTYLE_NAME_KEYS.size():
			if i < _style_option.item_count:
				_style_option.set_item_text(i, I18nManager.t(HAIRSTYLE_NAME_KEYS[i]))
	if _dye_label != null:
		_dye_label.text = I18nManager.t("ui.char_create.dye")
	var color_keys: Dictionary = {
		"skin_color": "ui.char_create.color.skin", "hair_color": "ui.char_create.color.hair",
		"upper_color": "ui.char_create.color.upper", "lower_color": "ui.char_create.color.lower",
		"shoe_color": "ui.char_create.color.shoes",
	}
	for key in _color_buttons:
		(_color_buttons[key] as ColorPickerButton).tooltip_text = I18nManager.t(String(color_keys.get(key, "")))
	if _attr_title_label != null:
		_attr_title_label.text = I18nManager.t("ui.char_create.attr_title")
	if _attr_rand_btn != null:
		_attr_rand_btn.text = I18nManager.t("ui.char_create.random_attributes")
	for key in _attr_name_labels:
		(_attr_name_labels[key] as Label).text = I18nManager.t(String(ATTR_NAME_KEYS.get(key, key)))
	if _innate_title_label != null:
		_innate_title_label.text = I18nManager.t("ui.char_create.innate_title")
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
	frame.add_child(container)
	_preview_subviewport = SubViewport.new()
	_preview_subviewport.size = Vector2(420, 620)
	_preview_subviewport.own_world_3d = true
	container.add_child(_preview_subviewport)
	# 预览场景：角色模型 + 相机 + 光
	var world: Node3D = Node3D.new()
	_preview_subviewport.add_child(world)
	_preview_model = CharacterModel.new()
	world.add_child(_preview_model)
	var light: DirectionalLight3D = DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 30, 0)
	light.light_energy = 1.1
	world.add_child(light)
	var cam: Camera3D = Camera3D.new()
	cam.position = Vector3(0, 1.3, 2.6)
	cam.fov = 45
	cam.look_at_from_position(Vector3(0, 1.4, 2.4), Vector3(0, 1.0, 0))
	world.add_child(cam)
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.12, 0.13, 0.16)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.8, 0.8, 0.85)
	e.ambient_light_energy = 0.7
	env.environment = e
	world.add_child(env)
	# 缓慢自转展示
	var spin: Timer = Timer.new()
	spin.wait_time = 0.05
	spin.timeout.connect(func() -> void:
		if _preview_model != null:
			_preview_model.rotation.y += 0.02)
	_preview_subviewport.add_child(spin)
	spin.start()


# ---------- 控件 ----------

func _build_controls(root: Control) -> void:
	# 右侧表单画框（竖排容器布局，所有行由 form_row 统一节奏）
	var frame: PanelContainer = PanelContainer.new()
	frame.name = "FormFrame"
	frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	frame.set_anchors_preset(Control.PRESET_TOP_LEFT)
	frame.position = Vector2(915, 100)
	root.add_child(frame)
	var form: VBoxContainer = VBoxContainer.new()
	form.custom_minimum_size = Vector2(560, 0)
	form.add_theme_constant_override("separation", 10)
	frame.add_child(form)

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
	# 发型
	_style_option = OptionButton.new()
	for style_key in HAIRSTYLE_NAME_KEYS:
		_style_option.add_item(I18nManager.t(style_key))
	_style_option.selected = 1
	_style_option.item_selected.connect(func(idx: int) -> void:
		_preview_model.set_appearance_all({"hairstyle": idx}))
	UITheme3D.apply_option_button(_style_option, Vector2(160, 34))
	var hairstyle_row: HBoxContainer = UITheme3D.form_row(I18nManager.t("ui.char_create.hairstyle"), _style_option)
	_hairstyle_row = hairstyle_row
	form.add_child(hairstyle_row)
	# 五色染色
	var color_name_keys: Dictionary = {
		"skin_color": "ui.char_create.color.skin", "hair_color": "ui.char_create.color.hair",
		"upper_color": "ui.char_create.color.upper", "lower_color": "ui.char_create.color.lower",
		"shoe_color": "ui.char_create.color.shoes",
	}
	var color_row: HBoxContainer = HBoxContainer.new()
	color_row.add_theme_constant_override("separation", 14)
	_dye_label = _make_form_label(I18nManager.t("ui.char_create.dye"), 96.0)
	color_row.add_child(_dye_label)
	for key in color_name_keys.keys():
		var picker: ColorPickerButton = ColorPickerButton.new()
		picker.custom_minimum_size = Vector2(52, 34)
		picker.size = Vector2(52, 34)
		picker.color = DEFAULT_COLORS[key]
		picker.color_changed.connect(func(c: Color) -> void:
			_preview_model.set_appearance_all({key: c}))
		picker.tooltip_text = I18nManager.t(String(color_name_keys[key]))
		color_row.add_child(picker)
		_color_buttons[key] = picker
	form.add_child(color_row)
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
	attr_rand.pressed.connect(_randomize_attributes)
	attr_header.add_child(attr_rand)
	form.add_child(attr_header)
	for pair in [["strength", "ui.char_create.attr.strength"], ["agility", "ui.char_create.attr.agility"], ["speed", "ui.char_create.attr.speed"]]:
		var attr_row: HBoxContainer = UITheme3D.form_row(I18nManager.t(String(pair[1])), UITheme3D.label("8", UITheme3D.FONT_BODY, UITheme3D.TEXT), 96.0)
		_attr_labels[pair[0]] = attr_row.get_child(1) as Label
		_attr_name_labels[pair[0]] = attr_row.get_child(0) as Label
		form.add_child(attr_row)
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
	_offers = Congenital.roll_offers()
	for i in _offers.size():
		var offer: Dictionary = _offers[i]
		var btn: Button = UITheme3D.ghost_button("[%s] %s" % [str(offer.get("category", "")), str(offer.get("name", "?"))], Vector2(178, 40))
		btn.toggle_mode = true
		btn.clip_text = true
		btn.tooltip_text = str(offer.get("description", ""))
		btn.pressed.connect(_on_innate_pressed.bind(i))
		innate_grid.add_child(btn)
		_offer_buttons[i] = btn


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


# ---------- 随机 ----------

func _randomize_name() -> String:
	var surnames: Array[String] = ["林", "叶", "沈", "苏", "秦", "楚", "萧"]
	var names: Array[String] = ["沉舟", "照野", "听澜", "逐火", "折霜", "归尘", "引雷", "踏雪"]
	var generated: String = surnames[randi() % surnames.size()] + names[randi() % names.size()]
	_name_input.text = generated
	return generated


func _randomize_attributes() -> void:
	## B2 点数池算法移植（数据驱动边界：min 8 / max 14 / budget 6）
	var attr_keys: Array[String] = ["strength", "agility", "speed"]
	var bounds: Dictionary = {}
	for key in attr_keys:
		var lo: int = 8
		var hi: int = 14
		var attr_data = DataRegistry.get_status_attr("attr." + key)
		if attr_data != null and not attr_data.is_empty():
			lo = int(attr_data.get("min_value", lo))
			hi = int(attr_data.get("max_value", hi))
		bounds[key] = {"min": lo, "max": hi}
	_attributes.clear()
	for key in attr_keys:
		_attributes[key] = int(bounds[key]["min"])
	var remaining: int = 6
	var guard: int = 0
	while remaining > 0 and guard < 200:
		guard += 1
		var key: String = attr_keys[randi() % attr_keys.size()]
		if int(_attributes[key]) < int(bounds[key]["max"]):
			_attributes[key] = int(_attributes[key]) + 1
			remaining -= 1
	for key in attr_keys:
		(_attr_labels[key] as Label).text = str(_attributes[key])


func _on_innate_pressed(index: int) -> void:
	## 先天候选单选（pick_count=1）
	_selected_innate = _offers[index]
	for i in _offer_buttons.keys():
		(_offer_buttons[i] as Button).button_pressed = (i == index)


func _randomize_appearance_all() -> void:
	_style_option.selected = randi() % HAIRSTYLE_NAMES.size()
	_preview_model.set_appearance_all({"hairstyle": _style_option.selected})
	for key in _color_buttons.keys():
		var picker: ColorPickerButton = _color_buttons[key]
		picker.color = Color(randf(), randf(), randf()).lightened(0.2)


# ---------- 确认 ----------

func _on_confirm() -> void:
	var char_name: String = _name_input.text.strip_edges()
	if char_name.is_empty():
		char_name = _randomize_name()
	# 生成随机外观（外观随机按钮在外观区，确认时兜底）
	# appearance：颜色 #RRGGBB（兼容 2D 存档与 3D 导入）+ 样式 int
	var appearance: Dictionary = {"hairstyle": _style_option.selected}
	for key in _color_buttons.keys():
		appearance[key] = "#" + (_color_buttons[key] as ColorPickerButton).color.to_html(false)
	var skills: Array = []
	if not _selected_innate.is_empty():
		skills.append(_selected_innate)
	confirmed.emit(appearance, char_name, _attributes.duplicate(true), skills)


func open() -> void:
	visible = true
	_randomize_attributes()
	_randomize_name()

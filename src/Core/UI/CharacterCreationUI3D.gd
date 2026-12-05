extends CanvasLayer
class_name CharacterCreationUI3D
## 3D 原生角色创建（V4.0）：SubViewport 实时 3D 预览 + 外观定制 + 属性点数池 + 先天候选
##
## 确认数据 = 游戏实际使用数据：appearance（#RRGGBB + 样式）→ CharacterModel；attributes → 属性；skills（先天）→ 开局发放
## 信号签名与 2D 版一致（MainMenu 直接换类复用）

signal confirmed(appearance: Dictionary, char_name: String, attributes: Dictionary, skills: Array)
signal cancelled

const HAIRSTYLE_NAMES: Array[String] = ["光头", "短发", "中发", "长发", "蓬松"]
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


func _ready() -> void:
	layer = 3
	var root: Control = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	# 背景暗幕
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.05, 0.05, 0.08, 0.95)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var title: Label = Label.new()
	title.text = "创建角色"
	title.position = Vector2(40, 24)
	title.add_theme_font_size_override("font_size", 28)
	root.add_child(title)
	_build_preview(root)
	_build_controls(root)
	_build_bottom(root)
	visible = false


# ---------- 3D 预览 ----------

func _build_preview(root: Control) -> void:
	var container: SubViewportContainer = SubViewportContainer.new()
	container.position = Vector2(40, 90)
	container.size = Vector2(420, 620)
	root.add_child(container)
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
	var panel_x: float = 520.0
	var y: float = 90.0
	# 姓名
	var name_label: Label = Label.new()
	name_label.text = "姓名"
	name_label.position = Vector2(panel_x, y)
	name_label.add_theme_font_size_override("font_size", 16)
	root.add_child(name_label)
	_name_input = LineEdit.new()
	_name_input.position = Vector2(panel_x + 70, y - 4)
	_name_input.size = Vector2(240, 32)
	_name_input.placeholder_text = "输入角色名"
	root.add_child(_name_input)
	var name_rand: Button = Button.new()
	name_rand.text = "🎲"
	name_rand.position = Vector2(panel_x + 320, y - 4)
	name_rand.focus_mode = Control.FOCUS_NONE
	name_rand.pressed.connect(_randomize_name)
	root.add_child(name_rand)
	y += 48
	# 发型
	var style_label: Label = Label.new()
	style_label.text = "发型"
	style_label.position = Vector2(panel_x, y)
	style_label.add_theme_font_size_override("font_size", 16)
	root.add_child(style_label)
	_style_option = OptionButton.new()
	_style_option.position = Vector2(panel_x + 70, y - 4)
	_style_option.size = Vector2(160, 32)
	for style_name in HAIRSTYLE_NAMES:
		_style_option.add_item(style_name)
	_style_option.selected = 1
	_style_option.item_selected.connect(func(idx: int) -> void:
		_preview_model.set_appearance_all({"hairstyle": idx}))
	root.add_child(_style_option)
	y += 48
	# 五色染色
	var color_names: Dictionary = {
		"skin_color": "皮肤", "hair_color": "发色", "upper_color": "上衣",
		"lower_color": "下装", "shoe_color": "鞋",
	}
	for key in color_names.keys():
		var label: Label = Label.new()
		label.text = color_names[key]
		label.position = Vector2(panel_x, y)
		label.add_theme_font_size_override("font_size", 16)
		root.add_child(label)
		var picker: ColorPickerButton = ColorPickerButton.new()
		picker.position = Vector2(panel_x + 70, y - 4)
		picker.size = Vector2(60, 32)
		picker.color = DEFAULT_COLORS[key]
		picker.color_changed.connect(func(c: Color) -> void:
			_preview_model.set_appearance_all({key: c}))
		root.add_child(picker)
		_color_buttons[key] = picker
		y += 42
	y += 8
	# 属性（点数池，B2 语义移植）
	var attr_title: Label = Label.new()
	attr_title.text = "属性（点数池随机）"
	attr_title.position = Vector2(panel_x, y)
	attr_title.add_theme_font_size_override("font_size", 16)
	root.add_child(attr_title)
	var attr_rand: Button = Button.new()
	attr_rand.text = "🎲 随机属性"
	attr_rand.position = Vector2(panel_x + 220, y - 6)
	attr_rand.focus_mode = Control.FOCUS_NONE
	attr_rand.pressed.connect(_randomize_attributes)
	root.add_child(attr_rand)
	y += 32
	for pair in [["strength", "力量"], ["agility", "敏捷"], ["speed", "速度"]]:
		var label: Label = Label.new()
		label.text = pair[1]
		label.position = Vector2(panel_x + 20, y)
		label.add_theme_font_size_override("font_size", 15)
		root.add_child(label)
		var value: Label = Label.new()
		value.position = Vector2(panel_x + 100, y)
		value.add_theme_font_size_override("font_size", 15)
		value.text = "8"
		root.add_child(value)
		_attr_labels[pair[0]] = value
		y += 26
	y += 10
	# 先天候选（单选 1，数据驱动 cores/innate）
	var innate_title: Label = Label.new()
	innate_title.text = "先天（可选 1 项开局拥有）"
	innate_title.position = Vector2(panel_x, y)
	innate_title.add_theme_font_size_override("font_size", 16)
	root.add_child(innate_title)
	y += 30
	_offers = Congenital.roll_offers()
	for i in _offers.size():
		var offer: Dictionary = _offers[i]
		var btn: Button = Button.new()
		btn.text = "[%s] %s" % [str(offer.get("category", "")), str(offer.get("name", "?"))]
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.position = Vector2(panel_x + 20 + (i % 3) * 180.0, y + float(i / 3) * 36.0)
		btn.size = Vector2(170, 30)
		btn.pressed.connect(_on_innate_pressed.bind(i))
		root.add_child(btn)
		_offer_buttons[i] = btn


func _build_bottom(root: Control) -> void:
	var confirm: Button = Button.new()
	confirm.text = "确认创建"
	confirm.position = Vector2(560, 700)
	confirm.size = Vector2(160, 44)
	confirm.focus_mode = Control.FOCUS_NONE
	confirm.pressed.connect(_on_confirm)
	root.add_child(confirm)
	var cancel: Button = Button.new()
	cancel.text = "取消"
	cancel.position = Vector2(740, 700)
	cancel.size = Vector2(120, 44)
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.pressed.connect(func() -> void: cancelled.emit())
	root.add_child(cancel)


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

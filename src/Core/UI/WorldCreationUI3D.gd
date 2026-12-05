extends CanvasLayer
class_name WorldCreationUI3D
## 3D 原生世界创建（V4.0）：字段与 2D 一致（名称/大小/种子/难度/死亡规则/昼夜周期/日出日落/过渡）
## 确认数据 = GameManager.create_new_world(config) 的 world_meta，游戏内全部消费（种子/昼夜/死亡规则/难度）

signal confirmed(world_meta: Dictionary)
signal cancelled

const SIZE_OPTIONS: Array[Vector2] = [
	Vector2(200, 200),  # 小
	Vector2(400, 400),  # 中
	Vector2(800, 800)   # 大
]
const SIZE_NAMES: Array[String] = ["小 (200×200)", "中 (400×400)", "大 (800×800)"]
const DIFFICULTY_NAMES: Array[String] = ["简单", "普通（推荐）", "困难", "噩梦"]
const DEATH_RULE_NAMES: Array[String] = ["全部掉落", "保留快捷栏", "全部保留"]
const DEATH_RULE_VALUES: Array[String] = ["all", "hotbar", "none"]

var _name_input: LineEdit = null
var _size_option: OptionButton = null
var _seed_input: LineEdit = null
var _difficulty_option: OptionButton = null
var _death_rule_option: OptionButton = null
var _cycle_input: SpinBox = null
var _sunrise_option: OptionButton = null
var _sunset_option: OptionButton = null


func _ready() -> void:
	layer = 3
	var root: Control = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.05, 0.05, 0.08, 0.95)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var title: Label = Label.new()
	title.text = "创建世界"
	title.position = Vector2(40, 24)
	title.add_theme_font_size_override("font_size", 28)
	root.add_child(title)

	var form_x: float = 60.0
	var y: float = 100.0
	# 世界名
	var name_label: Label = Label.new()
	name_label.text = "世界名"
	name_label.position = Vector2(form_x, y)
	root.add_child(name_label)
	_name_input = LineEdit.new()
	_name_input.position = Vector2(form_x + 120, y - 4)
	_name_input.size = Vector2(280, 32)
	_name_input.placeholder_text = "输入世界名"
	root.add_child(_name_input)
	y += 48
	# 世界大小
	var size_label: Label = Label.new()
	size_label.text = "世界大小"
	size_label.position = Vector2(form_x, y)
	root.add_child(size_label)
	_size_option = OptionButton.new()
	_size_option.position = Vector2(form_x + 120, y - 4)
	_size_option.size = Vector2(200, 32)
	for size_name in SIZE_NAMES:
		_size_option.add_item(size_name)
	_size_option.select(1)
	root.add_child(_size_option)
	y += 48
	# 种子
	var seed_label: Label = Label.new()
	seed_label.text = "种子"
	seed_label.position = Vector2(form_x, y)
	root.add_child(seed_label)
	_seed_input = LineEdit.new()
	_seed_input.position = Vector2(form_x + 120, y - 4)
	_seed_input.size = Vector2(280, 32)
	_seed_input.text = str(randi() % 999999)
	root.add_child(_seed_input)
	var seed_rand: Button = Button.new()
	seed_rand.text = "🎲 随机"
	seed_rand.position = Vector2(form_x + 410, y - 4)
	seed_rand.focus_mode = Control.FOCUS_NONE
	seed_rand.pressed.connect(func() -> void:
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.randomize()
		_seed_input.text = str(rng.randi() % 999999))
	root.add_child(seed_rand)
	y += 48
	# 难度
	var diff_label: Label = Label.new()
	diff_label.text = "难度"
	diff_label.position = Vector2(form_x, y)
	root.add_child(diff_label)
	_difficulty_option = OptionButton.new()
	_difficulty_option.position = Vector2(form_x + 120, y - 4)
	_difficulty_option.size = Vector2(200, 32)
	for diff_name in DIFFICULTY_NAMES:
		_difficulty_option.add_item(diff_name)
	_difficulty_option.select(1)
	root.add_child(_difficulty_option)
	y += 48
	# 死亡规则
	var death_label: Label = Label.new()
	death_label.text = "死亡掉落"
	death_label.position = Vector2(form_x, y)
	root.add_child(death_label)
	_death_rule_option = OptionButton.new()
	_death_rule_option.position = Vector2(form_x + 120, y - 4)
	_death_rule_option.size = Vector2(200, 32)
	for death_name in DEATH_RULE_NAMES:
		_death_rule_option.add_item(death_name)
	_death_rule_option.select(0)
	root.add_child(_death_rule_option)
	y += 48
	# 昼夜周期（现实秒/游戏一天）
	var cycle_label: Label = Label.new()
	cycle_label.text = "昼夜周期（秒）"
	cycle_label.position = Vector2(form_x, y)
	root.add_child(cycle_label)
	_cycle_input = SpinBox.new()
	_cycle_input.position = Vector2(form_x + 120, y - 4)
	_cycle_input.size = Vector2(200, 32)
	_cycle_input.min_value = 60.0
	_cycle_input.max_value = 3600.0
	_cycle_input.step = 60.0
	_cycle_input.value = 900.0
	root.add_child(_cycle_input)
	y += 48
	# 日出/日落
	var sunrise_label: Label = Label.new()
	sunrise_label.text = "日出"
	sunrise_label.position = Vector2(form_x, y)
	root.add_child(sunrise_label)
	_sunrise_option = OptionButton.new()
	_sunrise_option.position = Vector2(form_x + 120, y - 4)
	_sunrise_option.size = Vector2(120, 32)
	for hour in ["04:00", "05:00", "06:00", "07:00", "08:00"]:
		_sunrise_option.add_item(hour)
	_sunrise_option.select(2)
	root.add_child(_sunrise_option)
	var sunset_label: Label = Label.new()
	sunset_label.text = "日落"
	sunset_label.position = Vector2(form_x + 280, y)
	root.add_child(sunset_label)
	_sunset_option = OptionButton.new()
	_sunset_option.position = Vector2(form_x + 400, y - 4)
	_sunset_option.size = Vector2(120, 32)
	for hour in ["16:00", "17:00", "18:00", "19:00", "20:00"]:
		_sunset_option.add_item(hour)
	_sunset_option.select(2)
	root.add_child(_sunset_option)
	y += 70

	# 确认/取消
	var confirm: Button = Button.new()
	confirm.text = "确认创建"
	confirm.position = Vector2(form_x + 120, y)
	confirm.size = Vector2(160, 44)
	confirm.focus_mode = Control.FOCUS_NONE
	confirm.pressed.connect(_on_confirm)
	root.add_child(confirm)
	var cancel: Button = Button.new()
	cancel.text = "取消"
	cancel.position = Vector2(form_x + 300, y)
	cancel.size = Vector2(120, 44)
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.pressed.connect(func() -> void: cancelled.emit())
	root.add_child(cancel)
	visible = false


func open() -> void:
	visible = true
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_seed_input.text = str(rng.randi() % 999999)


func _on_confirm() -> void:
	var world_name: String = _name_input.text.strip_edges()
	if world_name.is_empty():
		world_name = "新世界"
	var config: Dictionary = {
		"world_name": world_name,
		"world_size": SIZE_OPTIONS[_size_option.selected],
		"seed_str": _seed_input.text.strip_edges(),
		"difficulty": _difficulty_option.selected,
		"death_rule": DEATH_RULE_VALUES[_death_rule_option.selected],
		"cycle_duration_seconds": float(_cycle_input.value),
		"sunrise_time": _sunrise_option.get_item_text(_sunrise_option.selected),
		"sunset_time": _sunset_option.get_item_text(_sunset_option.selected),
	}
	var world_meta: Dictionary = GameManager.create_new_world(config)
	confirmed.emit(world_meta)

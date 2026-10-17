extends Control
class_name WorldCreationUI
## 世界创建界面（策划案 §8.4.2）
##
## 字段: 世界名称 / 地图大小 / 种子 / 难度 / 死亡掉落 / 昼夜循环时长 / 日出时间 / 日落时间 / 过渡时间 / 启用 MOD
## 确认 → 调用 GameManager.create_new_world(config) → 返回世界选择

# ============================================================
# Signals
# ============================================================
signal confirmed(world_meta: Dictionary)
signal cancelled

# ============================================================
# State
# ============================================================
const SIZE_OPTIONS: Array[Vector2] = [
	Vector2(200, 200),  # 小
	Vector2(400, 400),  # 中
	Vector2(800, 800)   # 大
]
const SIZE_NAMES: Array[String] = ["小 (200×200)", "中 (400×400)", "大 (800×800)"]
const DIFFICULTY_NAMES: Array[String] = ["简单", "普通（推荐）", "困难", "噩梦"]
const DEATH_RULE_NAMES: Array[String] = ["全部掉落", "保留快捷栏", "全部保留"]

# UI 节点
var _name_input: LineEdit
var _size_option: OptionButton
var _seed_input: LineEdit
var _difficulty_option: OptionButton
var _death_rule_option: OptionButton
var _cycle_duration_input: SpinBox
var _sunrise_time_input: OptionButton
var _sunset_time_input: OptionButton
var _transition_time_input: OptionButton
var _mods_list: ItemList
var _confirm_button: Button

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_build_ui()

func _build_ui() -> void:
	# 背景
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.08, 0.08, 0.12, 0.95)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	# 标题
	var title: Label = _make_label("创建新世界", 28)
	title.position = Vector2(0, 20)
	title.size = Vector2(get_viewport().get_visible_rect().size.x, 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(title)

	# 主布局：左表单 + 右 MOD 列表
	var layout: HBoxContainer = HBoxContainer.new()
	layout.position = Vector2(50, 80)
	layout.size = Vector2(get_viewport().get_visible_rect().size.x - 100, 580)
	layout.add_theme_constant_override("separation", 30)
	add_child(layout)

	# 左：参数表单
	var form: VBoxContainer = VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.custom_minimum_size = Vector2(500, 0)
	form.add_theme_constant_override("separation", 12)
	layout.add_child(form)

	# 世界名称
	form.add_child(_make_label("世界名称:", 16))
	_name_input = LineEdit.new()
	_name_input.custom_minimum_size = Vector2(0, 35)
	_name_input.max_length = 24
	_name_input.placeholder_text = "输入世界名称"
	_name_input.text_changed.connect(_on_field_changed)
	form.add_child(_name_input)

	# 地图大小
	form.add_child(_make_label("地图大小:", 16))
	_size_option = OptionButton.new()
	for name in SIZE_NAMES:
		_size_option.add_item(name)
	_size_option.select(1)  # 默认中
	form.add_child(_size_option)

	# 种子
	form.add_child(_make_label("地图种子（留空随机）:", 16))
	var seed_row: HBoxContainer = HBoxContainer.new()
	seed_row.add_theme_constant_override("separation", 10)
	form.add_child(seed_row)
	_seed_input = LineEdit.new()
	_seed_input.custom_minimum_size = Vector2(300, 35)
	_seed_input.placeholder_text = "留空 = 随机生成"
	seed_row.add_child(_seed_input)
	var random_seed_btn: Button = Button.new()
	random_seed_btn.text = "随机种子"
	random_seed_btn.custom_minimum_size = Vector2(120, 35)
	random_seed_btn.pressed.connect(_on_random_seed)
	seed_row.add_child(random_seed_btn)

	# 难度
	form.add_child(_make_label("难度:", 16))
	_difficulty_option = OptionButton.new()
	for name in DIFFICULTY_NAMES:
		_difficulty_option.add_item(name)
	_difficulty_option.select(1)  # 默认普通
	form.add_child(_difficulty_option)

	# 死亡掉落
	form.add_child(_make_label("死亡掉落:", 16))
	_death_rule_option = OptionButton.new()
	for name in DEATH_RULE_NAMES:
		_death_rule_option.add_item(name)
	_death_rule_option.select(0)  # 默认全部掉落
	form.add_child(_death_rule_option)

	# 昼夜循环配置：循环总时长 / 日出时间 / 日落时间 / 过渡时间
	var time_row1: HBoxContainer = HBoxContainer.new()
	time_row1.add_theme_constant_override("separation", 20)
	form.add_child(time_row1)
	time_row1.add_child(_make_label("一天时长(现实秒):", 14))
	_cycle_duration_input = SpinBox.new()
	_cycle_duration_input.min_value = 60
	_cycle_duration_input.max_value = 7200
	_cycle_duration_input.value = 900  # 默认 15 分钟
	_cycle_duration_input.suffix = "秒"
	_cycle_duration_input.custom_minimum_size = Vector2(120, 30)
	time_row1.add_child(_cycle_duration_input)

	var time_row2: HBoxContainer = HBoxContainer.new()
	time_row2.add_theme_constant_override("separation", 20)
	form.add_child(time_row2)
	time_row2.add_child(_make_label("日出时间:", 14))
	_sunrise_time_input = _make_time_option(6, 0)  # 默认 06:00
	time_row2.add_child(_sunrise_time_input)
	time_row2.add_child(_make_label("日落时间:", 14))
	_sunset_time_input = _make_time_option(18, 0)  # 默认 18:00
	time_row2.add_child(_sunset_time_input)

	var time_row3: HBoxContainer = HBoxContainer.new()
	time_row3.add_theme_constant_override("separation", 20)
	form.add_child(time_row3)
	time_row3.add_child(_make_label("过渡时间:", 14))
	_transition_time_input = _make_transition_option(1, 0, 0)  # 默认 1h0m0s（游戏内时间）
	time_row3.add_child(_transition_time_input)

	# 右：MOD 启用列表
	var mods_panel: VBoxContainer = VBoxContainer.new()
	mods_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mods_panel.custom_minimum_size = Vector2(400, 0)
	mods_panel.add_theme_constant_override("separation", 10)
	layout.add_child(mods_panel)

	mods_panel.add_child(_make_label("启用 MOD:", 16))
	_mods_list = ItemList.new()
	_mods_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_mods_list.custom_minimum_size = Vector2(0, 400)
	_mods_list.select_mode = ItemList.SELECT_MULTI  # 允许多选
	mods_panel.add_child(_mods_list)
	_populate_mods_list()

	# 底部按钮
	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.position = Vector2(50, 680)
	bottom_bar.size = Vector2(get_viewport().get_visible_rect().size.x - 100, 50)
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_bar.add_theme_constant_override("separation", 30)
	add_child(bottom_bar)

	var cancel_btn: Button = Button.new()
	cancel_btn.text = "取消"
	cancel_btn.custom_minimum_size = Vector2(120, 40)
	cancel_btn.pressed.connect(_on_cancel_pressed)
	bottom_bar.add_child(cancel_btn)

	_confirm_button = Button.new()
	_confirm_button.text = "确认创建"
	_confirm_button.custom_minimum_size = Vector2(180, 40)
	_confirm_button.disabled = true
	_confirm_button.pressed.connect(_on_confirm_pressed)
	bottom_bar.add_child(_confirm_button)

func _make_label(text: String, font_size: int) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	return label

func _populate_mods_list() -> void:
	## 列出已加载的 MOD（含本体标记）
	# 本体不可禁用
	_mods_list.add_item("core (本体, 不可禁用)")
	_mods_list.set_item_disabled(0, true)
	_mods_list.select(0)
	# 已加载的 MOD
	var mods: Array = ModManager.get_loaded_mods()
	for mod_id in mods:
		var mod_info = ModManager.get_mod_info(mod_id)
		var display_name: String = mod_id
		if mod_info != null:
			display_name = mod_info.name
		_mods_list.add_item("%s - %s" % [mod_id, display_name])
		# 默认全部选中
		_mods_list.select(_mods_list.item_count - 1)

# ============================================================
# Button Handlers
# ============================================================
func _on_field_changed(_new_text: String) -> void:
	_update_confirm_state()

func _update_confirm_state() -> void:
	if _confirm_button:
		_confirm_button.disabled = _name_input.text.strip_edges().is_empty()

func _on_random_seed() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_seed_input.text = str(rng.randi() % 999999)

func _on_confirm_pressed() -> void:
	var name: String = _name_input.text.strip_edges()
	if name.is_empty():
		return
	var config: Dictionary = {
		"world_name": name,
		"world_size": SIZE_OPTIONS[_size_option.selected],
		"seed_str": _seed_input.text.strip_edges(),
		"difficulty": _difficulty_option.selected,
		"death_rule": ["all", "hotbar", "none"][_death_rule_option.selected],
		"cycle_duration_seconds": float(_cycle_duration_input.value),
		"sunrise_time": _sunrise_time_input.get_item_text(_sunrise_time_input.selected),
		"sunset_time": _sunset_time_input.get_item_text(_sunset_time_input.selected),
		"transition_duration": _parse_transition_seconds(_transition_time_input.get_item_text(_transition_time_input.selected))
	}
	var world_meta: Dictionary = GameManager.create_new_world(config)
	confirmed.emit(world_meta)
	queue_free()

func _make_time_option(default_hour: int, default_minute: int) -> OptionButton:
	## 生成时间选择下拉（30 分钟间隔，00:00 ~ 23:30）
	var opt: OptionButton = OptionButton.new()
	opt.custom_minimum_size = Vector2(90, 30)
	var default_idx: int = 0
	for h in range(24):
		for m in [0, 30]:
			var label: String = "%02d:%02d" % [h, m]
			opt.add_item(label)
			if h == default_hour and m == default_minute:
				default_idx = opt.item_count - 1
	opt.selected = default_idx
	return opt

func _make_transition_option(default_h: int, default_m: int, default_s: int) -> OptionButton:
	## 生成过渡时间选择下拉（游戏内时间）
	## 选项：0m30s / 1m / 5m / 10m / 15m / 30m / 1h / 2h
	var opt: OptionButton = OptionButton.new()
	opt.custom_minimum_size = Vector2(110, 30)
	var options: Array = [
		{"label": "30秒", "sec": 30},
		{"label": "1分钟", "sec": 60},
		{"label": "5分钟", "sec": 300},
		{"label": "10分钟", "sec": 600},
		{"label": "15分钟", "sec": 900},
		{"label": "30分钟", "sec": 1800},
		{"label": "1小时", "sec": 3600},
		{"label": "2小时", "sec": 7200},
	]
	var default_sec: int = default_h * 3600 + default_m * 60 + default_s
	var default_idx: int = 0
	for i in range(options.size()):
		opt.add_item(options[i].label)
		if options[i].sec == default_sec:
			default_idx = i
	# 默认值不在选项中时附加一项
	if default_idx == 0 and default_sec != options[0].sec:
		opt.add_item("%02d:%02d:%02d" % [default_h, default_m, default_s])
		default_idx = opt.item_count - 1
	opt.selected = default_idx
	return opt

func _parse_transition_seconds(label: String) -> float:
	## 从过渡时间选项标签解析秒数
	## 标签可能是"30秒"/"1分钟"/"1小时" 等中文标签，或"HH:MM:SS" 格式
	if label.find(":") >= 0:
		var parts: PackedStringArray = label.split(":")
		if parts.size() == 3:
			return float(int(parts[0]) * 3600 + int(parts[1]) * 60 + int(parts[2]))
		elif parts.size() == 2:
			return float(int(parts[0]) * 60 + int(parts[1]))
		return 3600.0  # 默认 1 小时
	match label:
		"30秒": return 30.0
		"1分钟": return 60.0
		"5分钟": return 300.0
		"10分钟": return 600.0
		"15分钟": return 900.0
		"30分钟": return 1800.0
		"1小时": return 3600.0
		"2小时": return 7200.0
		_: return 3600.0  # 默认 1 小时

func _on_cancel_pressed() -> void:
	cancelled.emit()
	queue_free()

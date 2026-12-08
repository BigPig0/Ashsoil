extends CanvasLayer
class_name WorldCreationUI3D
## 3D 原生世界创建（V4.0）：字段与 2D 一致（名称/大小/种子/难度/死亡规则/昼夜周期/日出日落/过渡）
## 确认数据 = GameManager.create_new_world(config) 的 world_meta，游戏内全部消费（种子/昼夜/死亡规则/难度）

signal confirmed(world_meta: Dictionary)
signal cancelled

## §2.1.1 世界大小：小 512×512 / 中 1024×1024 / 大 2048×2048（单位：米，1 tile = 1 m）
const SIZE_OPTIONS: Array[Vector2] = [
	Vector2(512, 512),    # 小
	Vector2(1024, 1024),  # 中
	Vector2(2048, 2048)   # 大
]
## 选项显示文案的翻译键（顺序与 SIZE_OPTIONS 一致）
const SIZE_NAME_KEYS: Array[String] = [
	"ui.world_create.size.small", "ui.world_create.size.medium", "ui.world_create.size.large"
]
const DIFFICULTY_NAME_KEYS: Array[String] = [
	"ui.world_create.difficulty.easy", "ui.world_create.difficulty.normal",
	"ui.world_create.difficulty.hard", "ui.world_create.difficulty.nightmare"
]
const DEATH_RULE_NAME_KEYS: Array[String] = [
	"ui.world_create.death_rule.all", "ui.world_create.death_rule.hotbar", "ui.world_create.death_rule.none"
]
const DEATH_RULE_VALUES: Array[String] = ["all", "hotbar", "none"]
## §2.5 温度模式（值传给 TimeSystem.init_from_world_config）
const TEMPERATURE_MODE_NAME_KEYS: Array[String] = [
	"ui.world_create.temperature.normal", "ui.world_create.temperature.hot",
	"ui.world_create.temperature.inferno", "ui.world_create.temperature.cold",
	"ui.world_create.temperature.ice_age"
]
const TEMPERATURE_MODE_VALUES: Array[String] = ["normal", "hot", "inferno", "cold", "ice_age"]

var _root: Control = null
var _name_input: LineEdit = null
var _size_option: OptionButton = null
var _seed_input: LineEdit = null
var _difficulty_option: OptionButton = null
var _temperature_option: OptionButton = null
var _death_rule_option: OptionButton = null
var _creative_check: CheckBox = null
var _cycle_input: SpinBox = null
var _sunrise_option: OptionButton = null
var _sunset_option: OptionButton = null
var _preview_subviewport: SubViewport = null
var _preview_terrain: TerrainWorld = null
var _seed_debounce_timer: Timer = null


func _rebuild_preview() -> void:
	## 用当前种子重建地形预览（与进游戏同一生成器/噪声参数）
	if _preview_terrain == null:
		return
	var seed_value: int = 12345
	if _seed_input != null and _seed_input.text.strip_edges() != "":
		seed_value = int(_seed_input.text.strip_edges().hash())
	_preview_terrain.set_world_seed(seed_value)
	# 清空旧区块
	for coords in _preview_terrain._chunks.keys():
		(_preview_terrain._chunks[coords] as TerrainChunk).queue_free()
	_preview_terrain._chunks.clear()
	_preview_terrain._mesh_task_queue.clear()
	# 同步生成 2×2 区块（64×64 m 俯瞰）
	for cz in 2:
		for cx in 2:
			_preview_terrain.create_chunk(Vector2i(cx, cz))


func _ready() -> void:
	layer = 3
	_build_ui()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：保留表单当前值重建界面文案
	var was_visible: bool = visible
	var snapshot: Dictionary = _snapshot_form()
	if _root != null:
		remove_child(_root)
		_root.queue_free()
	_build_ui()
	_apply_snapshot(snapshot)
	visible = was_visible


func _snapshot_form() -> Dictionary:
	if _name_input == null:
		return {}
	return {
		"name": _name_input.text,
		"size": _size_option.selected,
		"seed": _seed_input.text,
		"difficulty": _difficulty_option.selected,
		"temperature": _temperature_option.selected,
		"death_rule": _death_rule_option.selected,
		"creative": _creative_check.button_pressed,
		"cycle": _cycle_input.value,
		"sunrise": _sunrise_option.selected,
		"sunset": _sunset_option.selected,
	}


func _apply_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	_name_input.text = str(snapshot.get("name", ""))
	_size_option.select(int(snapshot.get("size", 1)))
	_seed_input.text = str(snapshot.get("seed", ""))
	_difficulty_option.select(int(snapshot.get("difficulty", 1)))
	_temperature_option.select(int(snapshot.get("temperature", 0)))
	_death_rule_option.select(int(snapshot.get("death_rule", 0)))
	_creative_check.button_pressed = bool(snapshot.get("creative", false))
	_cycle_input.value = float(snapshot.get("cycle", 900.0))
	_sunrise_option.select(int(snapshot.get("sunrise", 2)))
	_sunset_option.select(int(snapshot.get("sunset", 2)))
	_rebuild_preview()


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	_root.add_child(UITheme3D.menu_background(true))
	# 顶部标题块
	var header: VBoxContainer = VBoxContainer.new()
	header.set_anchors_preset(Control.PRESET_TOP_LEFT)
	header.position = Vector2(40, 22)
	header.add_theme_constant_override("separation", 2)
	_root.add_child(header)
	header.add_child(UITheme3D.title_label(I18nManager.t("ui.world_create.title"), UITheme3D.FONT_H1))
	header.add_child(UITheme3D.label(I18nManager.t("ui.world_create.subtitle"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM))

	# 左：表单画框（分区行）
	var form_frame: PanelContainer = PanelContainer.new()
	form_frame.name = "FormFrame"
	form_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	form_frame.set_anchors_preset(Control.PRESET_TOP_LEFT)
	form_frame.position = Vector2(385, 100)
	_root.add_child(form_frame)
	var form: VBoxContainer = VBoxContainer.new()
	form.custom_minimum_size = Vector2(540, 0)
	form.add_theme_constant_override("separation", 12)
	form_frame.add_child(form)

	_name_input = LineEdit.new()
	_name_input.placeholder_text = I18nManager.t("ui.world_create.name_placeholder")
	_name_input.max_length = 16
	UITheme3D.apply_line_edit(_name_input, Vector2(300, 34))
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.name"), _name_input))

	_size_option = OptionButton.new()
	for size_key in SIZE_NAME_KEYS:
		_size_option.add_item(I18nManager.t(size_key))
	_size_option.select(1)
	UITheme3D.apply_option_button(_size_option, Vector2(240, 34))
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.size"), _size_option))

	var seed_row: HBoxContainer = HBoxContainer.new()
	seed_row.add_theme_constant_override("separation", 10)
	_seed_input = LineEdit.new()
	_seed_input.text = str(randi() % 999999)
	_seed_input.text_changed.connect(func(_t: String) -> void:
		_seed_debounce_timer.start())
	UITheme3D.apply_line_edit(_seed_input, Vector2(180, 34))
	seed_row.add_child(_seed_input)
	var seed_rand: Button = UITheme3D.ghost_button(I18nManager.t("ui.world_create.random_seed"), Vector2(96, 34))
	seed_rand.focus_mode = Control.FOCUS_NONE
	seed_rand.pressed.connect(func() -> void:
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.randomize()
		_seed_input.text = str(rng.randi() % 999999)
		_rebuild_preview())
	seed_row.add_child(seed_rand)
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.seed"), seed_row))

	_difficulty_option = OptionButton.new()
	for diff_key in DIFFICULTY_NAME_KEYS:
		_difficulty_option.add_item(I18nManager.t(diff_key))
	_difficulty_option.select(1)
	UITheme3D.apply_option_button(_difficulty_option, Vector2(200, 34))
	_difficulty_option.tooltip_text = I18nManager.t("ui.world_create.difficulty_tooltip")
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.difficulty"), _difficulty_option))

	_temperature_option = OptionButton.new()
	for mode_key in TEMPERATURE_MODE_NAME_KEYS:
		_temperature_option.add_item(I18nManager.t(mode_key))
	_temperature_option.select(0)
	UITheme3D.apply_option_button(_temperature_option, Vector2(200, 34))
	_temperature_option.tooltip_text = I18nManager.t("ui.world_create.temperature_tooltip")
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.temperature"), _temperature_option))

	_death_rule_option = OptionButton.new()
	for death_key in DEATH_RULE_NAME_KEYS:
		_death_rule_option.add_item(I18nManager.t(death_key))
	_death_rule_option.select(0)
	UITheme3D.apply_option_button(_death_rule_option, Vector2(200, 34))
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.death_rule"), _death_rule_option))

	_creative_check = CheckBox.new()
	_creative_check.text = I18nManager.t("ui.world_create.creative")
	_creative_check.tooltip_text = I18nManager.t("ui.world_create.creative_tooltip")
	form.add_child(_creative_check)

	_cycle_input = SpinBox.new()
	_cycle_input.min_value = 60.0
	_cycle_input.max_value = 3600.0
	_cycle_input.step = 60.0
	_cycle_input.value = 900.0
	UITheme3D.apply_spin_box(_cycle_input, Vector2(200, 34))
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.cycle"), _cycle_input))

	var sun_row: HBoxContainer = HBoxContainer.new()
	sun_row.add_theme_constant_override("separation", 10)
	_sunrise_option = OptionButton.new()
	for hour in ["04:00", "05:00", "06:00", "07:00", "08:00"]:
		_sunrise_option.add_item(hour)
	_sunrise_option.select(2)
	UITheme3D.apply_option_button(_sunrise_option, Vector2(110, 34))
	sun_row.add_child(_sunrise_option)
	var sunset_label: Label = UITheme3D.label(I18nManager.t("ui.world_create.sunset"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	sunset_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sun_row.add_child(sunset_label)
	_sunset_option = OptionButton.new()
	for hour in ["16:00", "17:00", "18:00", "19:00", "20:00"]:
		_sunset_option.add_item(hour)
	_sunset_option.select(2)
	UITheme3D.apply_option_button(_sunset_option, Vector2(110, 34))
	sun_row.add_child(_sunset_option)
	form.add_child(UITheme3D.form_row(I18nManager.t("ui.world_create.sun_times"), sun_row))

	# 右：地形预览画框（与进游戏同一生成器，种子实时重建）
	var preview_frame: PanelContainer = PanelContainer.new()
	preview_frame.name = "PreviewFrame"
	preview_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	preview_frame.set_anchors_preset(Control.PRESET_TOP_LEFT)
	preview_frame.position = Vector2(945, 100)
	_root.add_child(preview_frame)
	var preview_container: SubViewportContainer = SubViewportContainer.new()
	preview_container.custom_minimum_size = Vector2(560, 430)
	preview_container.size = Vector2(560, 430)
	preview_container.stretch = true
	preview_frame.add_child(preview_container)
	_preview_subviewport = SubViewport.new()
	_preview_subviewport.size = Vector2(560, 430)
	_preview_subviewport.own_world_3d = true
	preview_container.add_child(_preview_subviewport)
	var preview_world: Node3D = Node3D.new()
	_preview_subviewport.add_child(preview_world)
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.1, 0.12, 0.16)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.85, 0.85, 0.9)
	e.ambient_light_energy = 0.8
	env.environment = e
	preview_world.add_child(env)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	preview_world.add_child(sun)
	_preview_terrain = TerrainWorld.new()
	preview_world.add_child(_preview_terrain)
	# 正交俯视相机（俯瞰 2×2 chunk = 64×64 m 地形，与游戏观感一致）
	var cam: Camera3D = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 64.0
	cam.position = Vector3(32, 40, 32)
	cam.look_at_from_position(Vector3(32, 40, 32), Vector3(32, 0, 32), Vector3(0, 0, -1))
	preview_world.add_child(cam)
	var preview_hint: Label = UITheme3D.label(I18nManager.t("ui.world_create.preview_hint"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	preview_hint.set_anchors_preset(Control.PRESET_TOP_LEFT)
	preview_hint.position = Vector2(957, 566)
	_root.add_child(preview_hint)
	_seed_debounce_timer = Timer.new()
	_seed_debounce_timer.wait_time = 0.6
	_seed_debounce_timer.one_shot = true
	_seed_debounce_timer.timeout.connect(_rebuild_preview)
	preview_world.add_child(_seed_debounce_timer)
	_rebuild_preview()

	# 底部操作条（屏幕居中）
	var bar: HBoxContainer = HBoxContainer.new()
	bar.name = "BottomBar"
	bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.position.y = -36
	bar.add_theme_constant_override("separation", 20)
	_root.add_child(bar)
	var cancel: Button = UITheme3D.ghost_button(I18nManager.t("ui.common.back"), Vector2(140, 48))
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.pressed.connect(func() -> void: cancelled.emit())
	bar.add_child(cancel)
	var confirm: Button = UITheme3D.primary_button(I18nManager.t("ui.world_create.create"), Vector2(220, 48))
	confirm.focus_mode = Control.FOCUS_NONE
	confirm.pressed.connect(_on_confirm)
	bar.add_child(confirm)
	visible = false


func open() -> void:
	visible = true
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_seed_input.text = str(rng.randi() % 999999)


func _on_confirm() -> void:
	var world_name: String = _name_input.text.strip_edges()
	if world_name.is_empty():
		world_name = I18nManager.t("ui.world_create.default_name")
	var config: Dictionary = {
		"world_name": world_name,
		"world_size": SIZE_OPTIONS[_size_option.selected],
		"seed_str": _seed_input.text.strip_edges(),
		"difficulty": _difficulty_option.selected,
		"temperature_mode": TEMPERATURE_MODE_VALUES[_temperature_option.selected],
		"death_rule": DEATH_RULE_VALUES[_death_rule_option.selected],
		"creative_mode": _creative_check.button_pressed,
		"cycle_duration_seconds": float(_cycle_input.value),
		"sunrise_time": _sunrise_option.get_item_text(_sunrise_option.selected),
		"sunset_time": _sunset_option.get_item_text(_sunset_option.selected),
	}
	var world_meta: Dictionary = GameManager.create_new_world(config)
	confirmed.emit(world_meta)

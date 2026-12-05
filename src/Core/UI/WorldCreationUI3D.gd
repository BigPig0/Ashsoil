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
	# 地形预览（3D 原生：与进游戏同一 TerrainWorld 生成器，种子变化实时重建）
	var preview_container: SubViewportContainer = SubViewportContainer.new()
	preview_container.position = Vector2(620, 90)
	preview_container.size = Vector2(560, 420)
	preview_container.stretch = true
	root.add_child(preview_container)
	_preview_subviewport = SubViewport.new()
	_preview_subviewport.size = Vector2(560, 420)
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
	var preview_hint: Label = Label.new()
	preview_hint.text = "地形预览（随种子实时生成，与进游戏一致）"
	preview_hint.position = Vector2(620, 520)
	preview_hint.add_theme_font_size_override("font_size", 13)
	preview_hint.modulate = Color(0.7, 0.75, 0.85)
	root.add_child(preview_hint)
	_seed_debounce_timer = Timer.new()
	_seed_debounce_timer.wait_time = 0.6
	_seed_debounce_timer.one_shot = true
	_seed_debounce_timer.timeout.connect(_rebuild_preview)
	preview_world.add_child(_seed_debounce_timer)
	_rebuild_preview()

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
	_seed_input.text_changed.connect(func(_t: String) -> void:
		_seed_debounce_timer.start())
	root.add_child(_seed_input)
	var seed_rand: Button = Button.new()
	seed_rand.text = "🎲 随机"
	seed_rand.position = Vector2(form_x + 410, y - 4)
	seed_rand.focus_mode = Control.FOCUS_NONE
	seed_rand.pressed.connect(func() -> void:
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.randomize()
		_seed_input.text = str(rng.randi() % 999999)
		_rebuild_preview())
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

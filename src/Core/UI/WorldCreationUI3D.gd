extends CanvasLayer
class_name WorldCreationUI3D
## 3D 原生世界创建（V4.0）：字段与 2D 一致（名称/大小/种子/难度/死亡规则/昼夜周期/日出日落/过渡）
## 点击「创建」后按阶段生成世界并逐步更新俯视预览图；完成后由玩家确认创建或重新生成；
## 确认时用最终预览图作为新世界的初始卡面（进入游戏后由真实截图覆盖）。

signal confirmed(world_meta: Dictionary)
signal cancelled

enum GenState { READY, GENERATING, DONE }
const STEP_DELAY: float = 0.12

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
## 分步预览阶段（key 为 i18n 文案键；顺序与 WorldPreviewBuilder 各层一致）
const PREVIEW_STEPS: Array = [
	"ui.world_create.step.terrain",
	"ui.world_create.step.regions",
	"ui.world_create.step.city",
	"ui.world_create.step.village",
	"ui.world_create.step.forest",
	"ui.world_create.step.units",
]

var _root: Control = null
var _name_input: LineEdit = null
var _size_option: OptionButton = null
var _seed_input: LineEdit = null
var _difficulty_option: OptionButton = null
var _temperature_option: OptionButton = null
var _death_rule_option: OptionButton = null
var _terrain_checks: Dictionary = {}
var _creative_check: CheckBox = null
var _cycle_input: SpinBox = null
var _sunrise_option: OptionButton = null
var _sunset_option: OptionButton = null
var _preview_texture: TextureRect = null
var _preview_placeholder: Label = null
var _preview_status: Label = null
var _create_btn: Button = null
var _regenerate_btn: Button = null
var _confirm_btn: Button = null

var _preview_builder: WorldPreviewBuilder = null
var _generated_preview_image: Image = null
var _pending_config: Dictionary = {}
var _gen_state: int = GenState.READY
var _generation_token: int = 0
var _form_dirty_suppress: bool = false


func _ready() -> void:
	layer = 3
	_build_ui()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：保留表单当前值重建界面文案
	var was_visible: bool = visible
	var snapshot: Dictionary = _snapshot_form()
	_generation_token += 1
	_discard_preview_builder()
	_gen_state = GenState.READY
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
		"terrain_types": _selected_terrain_types(),
		"creative": _creative_check.button_pressed,
		"cycle": _cycle_input.value,
		"sunrise": _sunrise_option.selected,
		"sunset": _sunset_option.selected,
	}


func _apply_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	_form_dirty_suppress = true
	_name_input.text = str(snapshot.get("name", ""))
	_size_option.select(int(snapshot.get("size", 1)))
	_seed_input.text = str(snapshot.get("seed", ""))
	_difficulty_option.select(int(snapshot.get("difficulty", 1)))
	_temperature_option.select(int(snapshot.get("temperature", 0)))
	_death_rule_option.select(int(snapshot.get("death_rule", 0)))
	var tsel_v = snapshot.get("terrain_types", [])
	var tsel: Array = tsel_v if tsel_v is Array else []
	for tid in _terrain_checks.keys():
		(_terrain_checks[tid] as CheckBox).button_pressed = tsel.has(tid)
	_creative_check.button_pressed = bool(snapshot.get("creative", false))
	_cycle_input.value = float(snapshot.get("cycle", 900.0))
	_sunrise_option.select(int(snapshot.get("sunrise", 2)))
	_sunset_option.select(int(snapshot.get("sunset", 2)))
	_form_dirty_suppress = false
	_invalidate_preview()


func _build_ui() -> void:
	_preview_builder = null
	_generated_preview_image = null
	_pending_config = {}
	_gen_state = GenState.READY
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
	UITheme3D.apply_line_edit(_seed_input, Vector2(180, 34))
	seed_row.add_child(_seed_input)
	var seed_rand: Button = UITheme3D.ghost_button(I18nManager.t("ui.world_create.random_seed"), Vector2(96, 34))
	seed_rand.focus_mode = Control.FOCUS_NONE
	seed_rand.pressed.connect(func() -> void:
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.randomize()
		_seed_input.text = str(rng.randi() % 999999))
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

	# 地形类型多选（worldgen.terrain.feature_regions.types 数据驱动；勾选类型创建地图时必有对应区域）
	_terrain_checks = {}
	var tdefs: Array = _terrain_type_defs()
	if not tdefs.is_empty():
		var terrain_box: VBoxContainer = VBoxContainer.new()
		terrain_box.add_theme_constant_override("separation", 4)
		var terrain_label: Label = UITheme3D.label(I18nManager.t("ui.world_create.terrain_types"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
		terrain_label.tooltip_text = I18nManager.t("ui.world_create.terrain_types_tooltip")
		terrain_box.add_child(terrain_label)
		var terrain_grid: GridContainer = GridContainer.new()
		terrain_grid.columns = 3
		terrain_grid.add_theme_constant_override("h_separation", 14)
		terrain_grid.add_theme_constant_override("v_separation", 2)
		for td_v in tdefs:
			if not (td_v is Dictionary):
				continue
			var td: Dictionary = td_v
			var tid: String = str(td.get("id", ""))
			if tid.is_empty():
				continue
			var cb: CheckBox = CheckBox.new()
			cb.text = I18nManager.t(str(td.get("name_key", tid)))
			cb.tooltip_text = I18nManager.t("ui.world_create.terrain_types_tooltip")
			cb.toggled.connect(func(_p: bool) -> void: _on_form_changed())
			terrain_grid.add_child(cb)
			_terrain_checks[tid] = cb
		terrain_box.add_child(terrain_grid)
		form.add_child(terrain_box)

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

	# 右：世界生成预览画框（点击「创建」后按阶段绘制并更新；不提前显示未生成世界的假预览）
	var preview_frame: PanelContainer = PanelContainer.new()
	preview_frame.name = "PreviewFrame"
	preview_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	preview_frame.set_anchors_preset(Control.PRESET_TOP_LEFT)
	preview_frame.position = Vector2(945, 100)
	_root.add_child(preview_frame)
	var preview_box: Control = Control.new()
	preview_box.custom_minimum_size = Vector2(560, 430)
	preview_frame.add_child(preview_box)
	_preview_texture = TextureRect.new()
	_preview_texture.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview_texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview_texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_box.add_child(_preview_texture)
	_preview_placeholder = UITheme3D.label(I18nManager.t("ui.world_create.preview_empty"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	_preview_placeholder.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview_placeholder.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_placeholder.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_preview_placeholder.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_placeholder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_box.add_child(_preview_placeholder)
	_preview_status = UITheme3D.label(I18nManager.t("ui.world_create.preview_hint"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_preview_status.position = Vector2(953, 560)
	_preview_status.size = Vector2(560, 70)
	_preview_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_root.add_child(_preview_status)

	# 底部操作条（屏幕居中）：返回 / 创建（开始生成） / 重新生成 / 确认创建
	var bar: HBoxContainer = HBoxContainer.new()
	bar.name = "BottomBar"
	bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.position.y = -36
	bar.add_theme_constant_override("separation", 16)
	_root.add_child(bar)
	var cancel: Button = UITheme3D.ghost_button(I18nManager.t("ui.common.back"), Vector2(140, 48))
	cancel.pressed.connect(func() -> void:
		_generation_token += 1
		_discard_preview_builder()
		_gen_state = GenState.READY
		cancelled.emit())
	bar.add_child(cancel)
	_create_btn = UITheme3D.primary_button(I18nManager.t("ui.world_create.create"), Vector2(200, 48))
	_create_btn.pressed.connect(_on_confirm)
	bar.add_child(_create_btn)
	_regenerate_btn = UITheme3D.ghost_button(I18nManager.t("ui.world_create.regenerate"), Vector2(180, 48))
	_regenerate_btn.pressed.connect(_on_regenerate)
	bar.add_child(_regenerate_btn)
	_confirm_btn = UITheme3D.primary_button(I18nManager.t("ui.world_create.confirm"), Vector2(200, 48))
	_confirm_btn.pressed.connect(_on_confirm_final)
	bar.add_child(_confirm_btn)

	# 输入变化会使已生成预览失效（避免预览与实际创建配置不一致）
	_name_input.text_changed.connect(func(_t: String) -> void: _on_form_changed())
	_seed_input.text_changed.connect(func(_t: String) -> void: _on_form_changed())
	_size_option.item_selected.connect(func(_i: int) -> void: _on_form_changed())
	_difficulty_option.item_selected.connect(func(_i: int) -> void: _on_form_changed())
	_temperature_option.item_selected.connect(func(_i: int) -> void: _on_form_changed())
	_death_rule_option.item_selected.connect(func(_i: int) -> void: _on_form_changed())
	_creative_check.toggled.connect(func(_p: bool) -> void: _on_form_changed())
	_cycle_input.value_changed.connect(func(_v: float) -> void: _on_form_changed())
	_sunrise_option.item_selected.connect(func(_i: int) -> void: _on_form_changed())
	_sunset_option.item_selected.connect(func(_i: int) -> void: _on_form_changed())
	_update_action_buttons()
	visible = false


func open() -> void:
	visible = true
	_generation_token += 1
	_discard_preview_builder()
	_gen_state = GenState.READY
	_generated_preview_image = null
	_pending_config = {}
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_form_dirty_suppress = true
	_seed_input.text = str(rng.randi() % 999999)
	_form_dirty_suppress = false
	if _preview_texture != null:
		_preview_texture.texture = null
	if _preview_placeholder != null:
		_preview_placeholder.visible = true
		_preview_placeholder.text = I18nManager.t("ui.world_create.preview_empty")
	if _preview_status != null:
		_preview_status.text = I18nManager.t("ui.world_create.preview_hint")
	_update_action_buttons()


func is_generation_done() -> bool:
	return _gen_state == GenState.DONE


func get_generated_preview_image() -> Image:
	return _generated_preview_image


func _update_action_buttons() -> void:
	if _create_btn != null:
		_create_btn.visible = _gen_state == GenState.READY
	if _regenerate_btn != null:
		_regenerate_btn.visible = _gen_state == GenState.DONE
	if _confirm_btn != null:
		_confirm_btn.visible = _gen_state == GenState.DONE


func _discard_preview_builder() -> void:
	if _preview_builder != null:
		_preview_builder.cleanup()
		_preview_builder = null


func _on_form_changed() -> void:
	if _form_dirty_suppress:
		return
	_invalidate_preview()


func _invalidate_preview() -> void:
	_generation_token += 1
	_discard_preview_builder()
	_gen_state = GenState.READY
	_generated_preview_image = null
	_pending_config = {}
	if _preview_texture != null:
		_preview_texture.texture = null
	if _preview_placeholder != null:
		_preview_placeholder.visible = true
		_preview_placeholder.text = I18nManager.t("ui.world_create.preview_empty")
	if _preview_status != null:
		_preview_status.text = I18nManager.t("ui.world_create.preview_hint")
	_update_action_buttons()


func _terrain_type_defs() -> Array:
	## 可选地形类型（worldgen.terrain.feature_regions.types，按 order 排序）
	var defs: Array = []
	var terrain_v = DataRegistry.get_data("worldgen", "worldgen.terrain")
	if not (terrain_v is Dictionary):
		return defs
	var fr_v = (terrain_v as Dictionary).get("feature_regions", {})
	if not (fr_v is Dictionary):
		return defs
	var tv = (fr_v as Dictionary).get("types", [])
	if not (tv is Array):
		return defs
	for d in (tv as Array):
		if d is Dictionary:
			defs.append((d as Dictionary).duplicate(true))
	defs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("order", 999.0)) < float(b.get("order", 999.0)))
	return defs


func _selected_terrain_types() -> Array:
	var out: Array = []
	for tid in _terrain_checks.keys():
		if (_terrain_checks[tid] as CheckBox).button_pressed:
			out.append(str(tid))
	return out


func _build_config() -> Dictionary:
	var world_name: String = _name_input.text.strip_edges()
	if world_name.is_empty():
		world_name = I18nManager.t("ui.world_create.default_name")
	return {
		"world_name": world_name,
		"world_size": SIZE_OPTIONS[_size_option.selected],
		"seed_str": _seed_input.text.strip_edges(),
		"difficulty": _difficulty_option.selected,
		"temperature_mode": TEMPERATURE_MODE_VALUES[_temperature_option.selected],
		"death_rule": DEATH_RULE_VALUES[_death_rule_option.selected],
		"terrain_types": _selected_terrain_types(),
		"creative_mode": _creative_check.button_pressed,
		"cycle_duration_seconds": float(_cycle_input.value),
		"sunrise_time": _sunrise_option.get_item_text(_sunrise_option.selected),
		"sunset_time": _sunset_option.get_item_text(_sunset_option.selected),
	}


func _on_confirm() -> void:
	## 「创建」按钮：开始分步生成预览（完成后仍需玩家确认创建才真正保存世界）
	if _gen_state == GenState.GENERATING:
		return
	if _seed_input.text.strip_edges().is_empty():
		_form_dirty_suppress = true
		_seed_input.text = str(randi() % 999999)
		_form_dirty_suppress = false
	_run_generation(_build_config())


func _preview_seed_for_config(config: Dictionary) -> int:
	var seed_str: String = str(config.get("seed_str", ""))
	if not seed_str.is_empty():
		return seed_str.hash()
	return int(config.get("seed", 12345))


func _preview_bounds_for_config(config: Dictionary) -> Vector2i:
	var size_val = config.get("world_size", Vector2(1024, 1024))
	if size_val is Vector2:
		return Vector2i(int((size_val as Vector2).x), int((size_val as Vector2).y))
	if size_val is Array and (size_val as Array).size() >= 2:
		return Vector2i(int((size_val as Array)[0]), int((size_val as Array)[1]))
	return Vector2i(1024, 1024)


func _set_step_status(step_key: String, step: int, total: int) -> void:
	var text: String = I18nManager.t("ui.world_create.generating_step", {
		"step": step, "total": total, "name": I18nManager.t(step_key),
	})
	if _preview_status != null:
		_preview_status.text = text
	if _preview_placeholder != null:
		_preview_placeholder.text = text


func _run_generation(config: Dictionary) -> void:
	_discard_preview_builder()
	_generation_token += 1
	var token: int = _generation_token
	_gen_state = GenState.GENERATING
	_pending_config = config.duplicate(true)
	_generated_preview_image = null
	_update_action_buttons()
	if _preview_texture != null:
		_preview_texture.texture = null
	if _preview_placeholder != null:
		_preview_placeholder.visible = true
	var builder: WorldPreviewBuilder = WorldPreviewBuilder.new()
	builder.setup(_preview_seed_for_config(config), _preview_bounds_for_config(config), config.get("terrain_types", []))
	_preview_builder = builder
	var total: int = PREVIEW_STEPS.size()
	for i in total:
		if token != _generation_token:
			builder.cleanup()
			return
		_set_step_status(str(PREVIEW_STEPS[i]), i + 1, total)
		await get_tree().process_frame
		if token != _generation_token:
			builder.cleanup()
			return
		var img: Image
		match i:
			0: img = builder.build_terrain()
			1: img = builder.build_regions()
			2: img = builder.build_city()
			3: img = builder.build_village()
			4: img = builder.build_forest()
			_: img = builder.build_units()
		if token != _generation_token:
			builder.cleanup()
			return
		if _preview_texture != null:
			_preview_texture.texture = ImageTexture.create_from_image(img)
		if _preview_placeholder != null:
			_preview_placeholder.visible = false
		await get_tree().create_timer(STEP_DELAY).timeout
	if token != _generation_token:
		builder.cleanup()
		return
	_generated_preview_image = builder.get_image().duplicate()
	builder.cleanup()
	_preview_builder = null
	_gen_state = GenState.DONE
	if _preview_status != null:
		_preview_status.text = I18nManager.t("ui.world_create.generated_ready")
	_update_action_buttons()
	if _confirm_btn != null:
		_confirm_btn.grab_focus()


func _on_regenerate() -> void:
	## 「重新生成」：重掷新种子并重新走分步预览生成（不保存世界）
	if _gen_state == GenState.GENERATING:
		return
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_form_dirty_suppress = true
	_seed_input.text = str(rng.randi() % 999999)
	_form_dirty_suppress = false
	_run_generation(_build_config())


func _on_confirm_final() -> void:
	## 「确认创建」：按当前预览配置创建世界元数据，并用预览图作为初始世界卡面
	if _gen_state != GenState.DONE or _pending_config.is_empty() or _generated_preview_image == null:
		return
	var config: Dictionary = _pending_config.duplicate(true)
	var world_meta: Dictionary = GameManager.create_new_world(config)
	var world_id: String = str(world_meta.get("world_id", ""))
	if not world_id.is_empty():
		SaveSystem.save_world_preview(world_id, _generated_preview_image)
	_generation_token += 1
	_gen_state = GenState.READY
	_generated_preview_image = null
	_pending_config.clear()
	_update_action_buttons()
	confirmed.emit(world_meta)

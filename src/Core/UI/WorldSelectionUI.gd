extends Control
class_name WorldSelectionUI
## 世界选择界面（策划案 §8.4.1）
##
## 列出已保存世界，玩家可选中已有世界或新建世界。
## 选中并进入游戏 → 触发 GameManager.enter_game
## 新建世界 → 切换到 WorldCreationUI

# ============================================================
# Signals
# ============================================================
signal continue_pressed(world_meta: Dictionary)
signal create_new_pressed
signal back_pressed

# ============================================================
# State
# ============================================================
var _worlds: Array[Dictionary] = []
var _selected_index: int = -1

# UI 节点
var _world_list: ItemList
var _info_panel: VBoxContainer
var _name_label: Label
var _seed_label: Label
var _size_label: Label
var _difficulty_label: Label
var _game_day_label: Label
var _mods_label: Label
var _day_night_label: Label
var _thumbnail_rect: TextureRect
var _thumbnail_placeholder: Label

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_build_ui()
	_refresh_world_list()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：重建界面文案并恢复选中项
	var prev_selected: int = _selected_index
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_build_ui()
	_refresh_world_list()
	if prev_selected >= 0 and prev_selected < _world_list.item_count:
		_world_list.select(prev_selected)
		_on_world_selected(prev_selected)


func _build_ui() -> void:
	# 背景（程序化渐变 + 余烬，与主菜单同语言）
	add_child(UITheme3D.menu_background(true))

	# 标题（顶部居中）
	var title_box: VBoxContainer = VBoxContainer.new()
	title_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	title_box.grow_vertical = Control.GROW_DIRECTION_END
	title_box.position.y = 26
	title_box.add_theme_constant_override("separation", 2)
	add_child(title_box)
	var title: Label = UITheme3D.title_label(I18nManager.t("ui.world_select.title"), UITheme3D.FONT_H1)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_box.add_child(title)
	var subtitle: Label = UITheme3D.label(I18nManager.t("ui.world_select.subtitle"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_box.add_child(subtitle)

	# 双栏布局（锚点铺满，随窗口缩放）
	var layout: HBoxContainer = HBoxContainer.new()
	layout.name = "Layout"
	layout.set_anchors_preset(Control.PRESET_FULL_RECT)
	layout.offset_left = 60.0
	layout.offset_right = -60.0
	layout.offset_top = 104.0
	layout.offset_bottom = -124.0
	layout.add_theme_constant_override("separation", 20)
	add_child(layout)

	# 左：世界列表（画框 + 主题化列表）
	var list_frame: PanelContainer = PanelContainer.new()
	list_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	layout.add_child(list_frame)
	_world_list = ItemList.new()
	UITheme3D.style_item_list(_world_list)
	_world_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_world_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_world_list.custom_minimum_size = Vector2(380, 0)
	_world_list.item_selected.connect(_on_world_selected)
	list_frame.add_child(_world_list)

	# 右：信息面板（画框：上=缩略图，下=文字信息）
	var info_frame: PanelContainer = PanelContainer.new()
	info_frame.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	layout.add_child(info_frame)
	_info_panel = VBoxContainer.new()
	_info_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info_panel.custom_minimum_size = Vector2(460, 0)
	_info_panel.add_theme_constant_override("separation", 12)
	info_frame.add_child(_info_panel)

	_info_panel.add_child(UITheme3D.label(I18nManager.t("ui.world_select.preview"), UITheme3D.FONT_BODY, UITheme3D.ACCENT))

	# 缩略图（基于 seed 生成的地形概览，非真实地图）
	_thumbnail_rect = TextureRect.new()
	_thumbnail_rect.custom_minimum_size = Vector2(400, 280)
	_thumbnail_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_thumbnail_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_thumbnail_rect.visible = false
	_info_panel.add_child(_thumbnail_rect)
	# 占位文字
	_thumbnail_placeholder = _make_label(I18nManager.t("ui.world_select.preview_placeholder"), 14)
	_thumbnail_placeholder.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_thumbnail_placeholder.custom_minimum_size = Vector2(400, 280)
	_info_panel.add_child(_thumbnail_placeholder)

	_info_panel.add_child(UITheme3D.label(I18nManager.t("ui.world_select.info"), UITheme3D.FONT_BODY, UITheme3D.ACCENT))
	_name_label = _make_label(I18nManager.t("ui.world_select.name", {"value": "-"}), UITheme3D.FONT_BODY)
	_info_panel.add_child(_name_label)
	_seed_label = _make_label(I18nManager.t("ui.world_select.seed", {"value": "-"}), UITheme3D.FONT_SMALL)
	_info_panel.add_child(_seed_label)
	_size_label = _make_label(I18nManager.t("ui.world_select.size", {"value": "-"}), UITheme3D.FONT_SMALL)
	_info_panel.add_child(_size_label)
	_difficulty_label = _make_label(I18nManager.t("ui.world_select.difficulty", {"value": "-"}), UITheme3D.FONT_SMALL)
	_info_panel.add_child(_difficulty_label)
	_game_day_label = _make_label(I18nManager.t("ui.world_select.game_day", {"value": "-"}), UITheme3D.FONT_SMALL)
	_info_panel.add_child(_game_day_label)
	_day_night_label = _make_label(I18nManager.t("ui.world_select.day_night", {"value": "-"}), UITheme3D.FONT_SMALL)
	_info_panel.add_child(_day_night_label)
	_mods_label = _make_label(I18nManager.t("ui.world_select.mods", {"count": "-"}), UITheme3D.FONT_SMALL)
	_info_panel.add_child(_mods_label)

	# 底部按钮（锚点居中：返回 | 新建 | 删除 | 进入游戏[主按钮]）
	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.name = "BottomBar"
	bottom_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bottom_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom_bar.position.y = -28
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_bar.add_theme_constant_override("separation", 24)
	add_child(bottom_bar)

	_add_button(bottom_bar, I18nManager.t("ui.world_select.back"), _on_back_pressed, UITheme3D.ghost_button(I18nManager.t("ui.world_select.back"), Vector2(170, 44)))
	_add_button(bottom_bar, I18nManager.t("ui.world_select.create"), _on_create_new_pressed, UITheme3D.ghost_button(I18nManager.t("ui.world_select.create"), Vector2(150, 44)))
	_add_button(bottom_bar, I18nManager.t("ui.world_select.delete"), _on_delete_pressed, UITheme3D.danger_button(I18nManager.t("ui.world_select.delete"), Vector2(150, 44)))
	_add_button(bottom_bar, I18nManager.t("ui.world_select.enter"), _on_continue_pressed, UITheme3D.primary_button(I18nManager.t("ui.world_select.enter"), Vector2(200, 44)))
	if visible:
		_world_list.grab_focus.call_deferred()

func _add_button(parent: Control, text: String, callback: Callable, styled: Button) -> Button:
	styled.text = text
	styled.pressed.connect(callback)
	parent.add_child(styled)
	return styled

func _make_label(text: String, font_size: int) -> Label:
	var label: Label = UITheme3D.label(text, font_size)
	return label

# ============================================================
# Data
# ============================================================
func _refresh_world_list() -> void:
	_world_list.clear()
	_worlds = SaveSystem.list_worlds()
	if _worlds.is_empty():
		_world_list.add_item(I18nManager.t("ui.world_select.empty"))
		_world_list.set_item_disabled(0, true)
		return
	for world_meta in _worlds:
		var name: String = str(world_meta.get("world_name", I18nManager.t("ui.world_select.unnamed")))
		var created: int = int(world_meta.get("created_at", 0))
		var created_str: String = Time.get_datetime_string_from_unix_time(created, true) if created > 0 else I18nManager.t("ui.world_select.unknown_date")
		_world_list.add_item(I18nManager.t("ui.world_select.item", {"name": name, "date": created_str}))
	_selected_index = -1

func _on_world_selected(index: int) -> void:
	if index < 0 or index >= _worlds.size():
		return
	_selected_index = index
	var world_meta: Dictionary = _worlds[index]
	_name_label.text = I18nManager.t("ui.world_select.name", {"value": String(world_meta.get("world_name", "-"))})
	_seed_label.text = I18nManager.t("ui.world_select.seed", {"value": str(world_meta.get("seed", "-"))})
	# world_size 可能是 Vector2 或 [x, y] 数组
	var size_val: Variant = world_meta.get("world_size", "-")
	var size_str: String = "-"
	if size_val is Vector2:
		size_str = "%d × %d" % [int((size_val as Vector2).x), int((size_val as Vector2).y)]
	elif size_val is Array and (size_val as Array).size() >= 2:
		size_str = "%d × %d" % [int((size_val as Array)[0]), int((size_val as Array)[1])]
	_size_label.text = I18nManager.t("ui.world_select.size", {"value": size_str})
	var diff: int = int(world_meta.get("difficulty", 1))
	var diff_key: String = "ui.world_create.difficulty.normal"
	if diff >= 0 and diff < WorldCreationUI3D.DIFFICULTY_NAME_KEYS.size():
		diff_key = WorldCreationUI3D.DIFFICULTY_NAME_KEYS[diff]
	_difficulty_label.text = I18nManager.t("ui.world_select.difficulty", {"value": I18nManager.t(diff_key)})
	_game_day_label.text = I18nManager.t("ui.world_select.game_day", {"value": int(world_meta.get("game_day", 1))})
	# 昼夜配置（旧存档可能没有此字段，使用默认值）
	var cycle_sec: float = float(world_meta.get("cycle_duration_seconds", 0.0))
	if cycle_sec <= 0.0:
		# 旧存档回退：用 day_duration + night_duration 推算
		cycle_sec = float(world_meta.get("day_duration", 600.0)) + float(world_meta.get("night_duration", 300.0))
	var sunrise: String = String(world_meta.get("sunrise_time", "06:00"))
	var sunset: String = String(world_meta.get("sunset_time", "18:00"))
	# 旧存档没有 transition_duration 字段时默认 3600（1 小时游戏内）
	var trans_sec: float = float(world_meta.get("transition_duration", 3600.0))
	var trans_str: String
	if trans_sec >= 3600.0 and fmod(trans_sec, 3600.0) < 0.01:
		trans_str = I18nManager.t("game.time.hours", {"value": "%.0f" % (trans_sec / 3600.0)})
	elif trans_sec >= 60.0 and fmod(trans_sec, 60.0) < 0.01:
		trans_str = I18nManager.t("game.time.minutes", {"value": "%.0f" % (trans_sec / 60.0)})
	else:
		trans_str = I18nManager.t("game.time.seconds", {"value": "%.0f" % trans_sec})
	_day_night_label.text = I18nManager.t("ui.world_select.day_night_value", {
		"cycle": int(cycle_sec), "sunrise": sunrise, "sunset": sunset, "transition": trans_str,
	})
	# 显示 MOD 数量
	var world_id_val: Variant = world_meta.get("world_id", "")
	var world_id: String = String(world_id_val) if world_id_val != null else ""
	var mods: Array = SaveSystem.load_world_mods(world_id)
	_mods_label.text = I18nManager.t("ui.world_select.mods", {"count": mods.size()})
	# 更新缩略图
	_update_thumbnail(world_meta)

# ============================================================
# Thumbnail Generation
# ============================================================
const THUMB_WIDTH: int = 200
const THUMB_HEIGHT: int = 140

func _update_thumbnail(world_meta: Dictionary) -> void:
	## 基于 seed 生成一张地形概览缩略图（不是真实地图，仅作预览）
	var seed_val: Variant = world_meta.get("seed", 0)
	var seed_int: int = int(seed_val) if seed_val != null else 0
	var image: Image = Image.create(THUMB_WIDTH, THUMB_HEIGHT, false, Image.FORMAT_RGBA8)
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = seed_int
	noise.frequency = 0.04
	# 生成像素
	for y in range(THUMB_HEIGHT):
		for x in range(THUMB_WIDTH):
			var n: float = noise.get_noise_2d(x, y)
			image.set_pixel(x, y, _noise_to_thumb_color(n))
	var texture: ImageTexture = ImageTexture.create_from_image(image)
	_thumbnail_rect.texture = texture
	_thumbnail_rect.visible = true
	_thumbnail_placeholder.visible = false

func _noise_to_thumb_color(n: float) -> Color:
	## 噪声值映射到地形颜色（与 WorldGenerator._noise_to_tile 一致：水→草→泥）
	if n < -0.1:
		return Color(0.12, 0.32, 0.62)  # water 深蓝
	elif n < 0.4:
		return Color(0.30, 0.62, 0.28)  # grass 绿
	else:
		return Color(0.45, 0.35, 0.25)  # dirt 泥土

# ============================================================
# Button Handlers
# ============================================================
func _on_continue_pressed() -> void:
	if _selected_index < 0 or _selected_index >= _worlds.size():
		return
	var world_meta: Dictionary = _worlds[_selected_index]
	# MOD 一致性校验（§8.4.1）
	var consistency: Dictionary = SaveSystem.check_mods_consistency(world_meta.get("world_id", ""), ModManager.get_loaded_mods())
	if not consistency.consistent:
		# 简化处理：仅打印警告，仍继续
		print("[WorldSelection] MOD 不一致: 缺失=%s 多余=%s" % [consistency.missing, consistency.extra])
	GameManager.select_world(world_meta)
	continue_pressed.emit(world_meta)

func _on_create_new_pressed() -> void:
	create_new_pressed.emit()

func _on_delete_pressed() -> void:
	## 删除选中的世界（带确认框）
	if _selected_index < 0 or _selected_index >= _worlds.size():
		return
	var world_meta: Dictionary = _worlds[_selected_index]
	var world_id: String = String(world_meta.get("world_id", ""))
	var world_name: String = String(world_meta.get("world_name", I18nManager.t("ui.world_select.unnamed")))
	if world_id == "":
		return
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.title = I18nManager.t("ui.world_select.delete_title")
	dialog.dialog_text = I18nManager.t("ui.world_select.delete_confirm", {"name": world_name})
	dialog.confirmed.connect(func(): _do_delete_world(world_id))
	add_child(dialog)
	dialog.popup_centered()

func _do_delete_world(world_id: String) -> void:
	var ok: bool = SaveSystem.delete_world(world_id)
	if ok:
		_refresh_world_list()
		# 清空预览（用本 UI 实际存在的字段）
		_name_label.text = I18nManager.t("ui.world_select.name", {"value": "-"})
		_seed_label.text = I18nManager.t("ui.world_select.seed", {"value": "-"})
		_size_label.text = I18nManager.t("ui.world_select.size", {"value": "-"})
		_difficulty_label.text = I18nManager.t("ui.world_select.difficulty", {"value": "-"})
		_game_day_label.text = I18nManager.t("ui.world_select.game_day", {"value": "-"})
		_day_night_label.text = I18nManager.t("ui.world_select.day_night", {"value": "-"})
		_mods_label.text = I18nManager.t("ui.world_select.mods", {"count": "-"})
		_thumbnail_rect.texture = null
		_thumbnail_rect.visible = false
		_thumbnail_placeholder.visible = true
		_selected_index = -1

func _on_back_pressed() -> void:
	back_pressed.emit()

# ============================================================
# Public API
# ============================================================
func refresh() -> void:
	_refresh_world_list()

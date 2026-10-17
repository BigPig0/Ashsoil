extends Control
class_name SaveSlotsUI
## 存档槽位选择界面（策划案 §11.2/§11.3）
##
## 双模式：
##   - MODE_SAVE（保存模式）：从 PauseMenu 唤起，列出当前世界的 6 个槽位（slot 0=自动，1~5=手动），
##     玩家选择一个槽位保存。已占用槽位需确认覆盖。
##   - MODE_LOAD（加载模式）：从 MainMenu"加载存档"唤起，列出所有世界的所有已占用槽位，
##     玩家选择一个槽位加载。
##
## 信号：
##   - save_completed(slot: int, success: bool)  # 保存模式：玩家选定槽位后发出
##   - load_requested(world_id: String, slot: int)  # 加载模式：玩家选定槽位后发出
##   - back_pressed  # 返回

signal save_completed(slot: int, success: bool)
signal load_requested(world_id: String, slot: int)
signal back_pressed

enum Mode { SAVE, LOAD }

var _mode: int = Mode.SAVE
var _world_id: String = ""  # 保存模式：当前世界 ID
var _slots: Array[Dictionary] = []  # 当前显示的槽位列表
var _selected_index: int = -1

# UI 节点
var _bg: ColorRect
var _panel: Panel
var _title_label: Label
var _slot_list: ItemList
var _info_panel: VBoxContainer
var _slot_name_label: Label
var _save_time_label: Label
var _game_day_label: Label
var _play_time_label: Label
var _player_hp_label: Label
var _player_pos_label: Label
var _world_name_label: Label
var _status_label: Label
var _save_btn: Button
var _load_btn: Button
var _delete_btn: Button
var _back_btn: Button

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()

func _build_ui() -> void:
	_bg = ColorRect.new()
	_bg.color = Color(0, 0, 0, 0.6)
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_bg)

	_panel = Panel.new()
	_panel.custom_minimum_size = Vector2(720, 560)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.position = -_panel.custom_minimum_size / 2.0
	add_child(_panel)

	_title_label = Label.new()
	_title_label.text = "存档槽位"
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.add_theme_font_size_override("font_size", 24)
	_title_label.position = Vector2(0, 20)
	_title_label.size = Vector2(720, 36)
	_panel.add_child(_title_label)

	# 主体：左列表 + 右信息
	var layout: HBoxContainer = HBoxContainer.new()
	layout.position = Vector2(40, 70)
	layout.size = Vector2(640, 380)
	layout.add_theme_constant_override("separation", 16)
	_panel.add_child(layout)

	_slot_list = ItemList.new()
	_slot_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slot_list.custom_minimum_size = Vector2(320, 0)
	_slot_list.item_selected.connect(_on_slot_selected)
	layout.add_child(_slot_list)

	_info_panel = VBoxContainer.new()
	_info_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info_panel.custom_minimum_size = Vector2(280, 0)
	_info_panel.add_theme_constant_override("separation", 8)
	layout.add_child(_info_panel)

	_info_panel.add_child(_make_label("槽位信息", 18))
	_slot_name_label = _make_label("槽位: -", 14)
	_info_panel.add_child(_slot_name_label)
	_world_name_label = _make_label("世界: -", 14)
	_info_panel.add_child(_world_name_label)
	_save_time_label = _make_label("保存时间: -", 14)
	_info_panel.add_child(_save_time_label)
	_game_day_label = _make_label("游戏日: -", 14)
	_info_panel.add_child(_game_day_label)
	_play_time_label = _make_label("游玩时长: -", 14)
	_info_panel.add_child(_play_time_label)
	_player_hp_label = _make_label("生命值: -", 14)
	_info_panel.add_child(_player_hp_label)
	_player_pos_label = _make_label("位置: -", 14)
	_info_panel.add_child(_player_pos_label)

	# 底部按钮
	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.position = Vector2(40, 470)
	bottom_bar.size = Vector2(640, 50)
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_bar.add_theme_constant_override("separation", 16)
	_panel.add_child(bottom_bar)

	_back_btn = _make_button("返回")
	_back_btn.pressed.connect(_on_back_pressed)
	bottom_bar.add_child(_back_btn)

	_delete_btn = _make_button("删除")
	_delete_btn.pressed.connect(_on_delete_pressed)
	_delete_btn.disabled = true
	bottom_bar.add_child(_delete_btn)

	_save_btn = _make_button("保存到此槽位")
	_save_btn.pressed.connect(_on_save_pressed)
	_save_btn.visible = false
	bottom_bar.add_child(_save_btn)

	_load_btn = _make_button("加载此槽位")
	_load_btn.pressed.connect(_on_load_pressed)
	_load_btn.visible = false
	bottom_bar.add_child(_load_btn)

	# 状态提示
	_status_label = Label.new()
	_status_label.text = ""
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.position = Vector2(0, 525)
	_status_label.size = Vector2(720, 24)
	_status_label.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9, 0.8))
	_panel.add_child(_status_label)

func _make_label(text: String, font_size: int) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	return label

func _make_button(text: String) -> Button:
	var btn: Button = Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(140, 40)
	return btn

# ============================================================
# Public API
# ============================================================

## 保存模式：显示当前世界的所有槽位（含空槽位）
func show_for_save(world_id: String) -> void:
	_mode = Mode.SAVE
	_world_id = world_id
	_title_label.text = "保存到槽位"
	_save_btn.visible = true
	_load_btn.visible = false
	_delete_btn.visible = true
	_refresh_save_slots()
	visible = true
	_status_label.text = ""

## 加载模式：列出所有世界的所有已占用槽位
func show_for_load() -> void:
	_mode = Mode.LOAD
	_world_id = ""
	_title_label.text = "加载存档"
	_save_btn.visible = false
	_load_btn.visible = true
	_delete_btn.visible = true
	_refresh_load_slots()
	visible = true
	_status_label.text = ""

func hide_panel() -> void:
	visible = false

# ============================================================
# Data Refresh
# ============================================================
func _refresh_save_slots() -> void:
	## 保存模式：列出 6 个槽位（含空槽位），用 _slots 存元信息或空标记
	_slot_list.clear()
	_slots.clear()
	for slot in range(SaveSystem.MAX_SLOTS):
		var slot_meta: Dictionary = SaveSystem.load_slot_meta(_world_id, slot)
		var occupied: bool = SaveSystem.has_save_slot(_world_id, slot)
		var entry: Dictionary = {
			"slot": slot,
			"occupied": occupied,
			"is_auto": (slot == SaveSystem.AUTO_SLOT),
			"save_time": int(slot_meta.get("save_time", 0)),
			"game_day": int(slot_meta.get("game_day", 1)),
			"play_time": float(slot_meta.get("play_time", 0.0)),
			"player_health": int(slot_meta.get("player_health", 0)),
			"player_position": slot_meta.get("player_position", []),
			"world_id": _world_id,
			"world_meta": SaveSystem.load_world_meta(_world_id)
		}
		_slots.append(entry)
		var label: String = _format_slot_label(entry)
		_slot_list.add_item(label)
	_selected_index = -1
	_clear_info_panel()

func _refresh_load_slots() -> void:
	## 加载模式：列出所有世界的所有已占用槽位
	_slot_list.clear()
	_slots.clear()
	var all_slots: Array[Dictionary] = SaveSystem.list_all_save_slots()
	if all_slots.is_empty():
		_slot_list.add_item("（暂无存档）")
		_slot_list.set_item_disabled(0, true)
		return
	for slot_meta in all_slots:
		var entry: Dictionary = {
			"slot": int(slot_meta.get("slot", 0)),
			"occupied": true,
			"is_auto": bool(slot_meta.get("is_auto", false)),
			"save_time": int(slot_meta.get("save_time", 0)),
			"game_day": int(slot_meta.get("game_day", 1)),
			"play_time": float(slot_meta.get("play_time", 0.0)),
			"player_health": int(slot_meta.get("player_health", 0)),
			"player_position": slot_meta.get("player_position", []),
			"world_id": String(slot_meta.get("world_id", "")),
			"world_meta": slot_meta.get("world_meta", {}) if slot_meta.has("world_meta") else SaveSystem.load_world_meta(String(slot_meta.get("world_id", "")))
		}
		_slots.append(entry)
		_slot_list.add_item(_format_slot_label(entry))
	_selected_index = -1
	_clear_info_panel()

func _format_slot_label(entry: Dictionary) -> String:
	var slot: int = int(entry.get("slot", 0))
	var prefix: String = "槽位 %d" % slot
	if entry.get("is_auto", false):
		prefix += " (自动)"
	if not entry.get("occupied", false):
		return "%s  [空]" % prefix
	var save_time: int = int(entry.get("save_time", 0))
	var time_str: String = Time.get_datetime_string_from_unix_time(save_time, true) if save_time > 0 else "未知"
	var game_day: int = int(entry.get("game_day", 1))
	var world_meta: Dictionary = entry.get("world_meta", {})
	var world_name: String = String(world_meta.get("world_name", "?"))
	return "%s  ·  %s  ·  第%d天  ·  %s" % [prefix, world_name, game_day, time_str]

# ============================================================
# Selection
# ============================================================
func _on_slot_selected(index: int) -> void:
	if index < 0 or index >= _slots.size():
		return
	_selected_index = index
	var entry: Dictionary = _slots[index]
	var slot: int = int(entry.get("slot", 0))
	var is_auto: bool = bool(entry.get("is_auto", false))
	var occupied: bool = bool(entry.get("occupied", false))

	_slot_name_label.text = "槽位: %d%s" % [slot, " (自动存档)" if is_auto else ""]
	var world_meta: Dictionary = entry.get("world_meta", {})
	_world_name_label.text = "世界: %s" % String(world_meta.get("world_name", "-"))

	if not occupied:
		_save_time_label.text = "保存时间: [空槽位]"
		_game_day_label.text = "游戏日: -"
		_play_time_label.text = "游玩时长: -"
		_player_hp_label.text = "生命值: -"
		_player_pos_label.text = "位置: -"
		_delete_btn.disabled = true
		_load_btn.disabled = true
		_save_btn.disabled = false
		_status_label.text = ""
		return

	var save_time: int = int(entry.get("save_time", 0))
	_save_time_label.text = "保存时间: %s" % (Time.get_datetime_string_from_unix_time(save_time, true) if save_time > 0 else "未知")
	_game_day_label.text = "游戏日: %d" % int(entry.get("game_day", 1))
	var play_time: float = float(entry.get("play_time", 0.0))
	_play_time_label.text = "游玩时长: %.1f 小时" % (play_time / 3600.0)
	_player_hp_label.text = "生命值: %d" % int(entry.get("player_health", 0))
	var pos_arr: Array = entry.get("player_position", [])
	if pos_arr is Array and pos_arr.size() >= 2:
		_player_pos_label.text = "位置: (%d, %d)" % [int(pos_arr[0]), int(pos_arr[1])]
	else:
		_player_pos_label.text = "位置: -"

	_delete_btn.disabled = false
	_load_btn.disabled = false
	# 保存模式下，自动槽位也允许覆盖（自动存档本就覆盖）；手动槽位覆盖需确认
	_save_btn.disabled = false
	_status_label.text = ""

func _clear_info_panel() -> void:
	_slot_name_label.text = "槽位: -"
	_world_name_label.text = "世界: -"
	_save_time_label.text = "保存时间: -"
	_game_day_label.text = "游戏日: -"
	_play_time_label.text = "游玩时长: -"
	_player_hp_label.text = "生命值: -"
	_player_pos_label.text = "位置: -"
	_delete_btn.disabled = true
	_load_btn.disabled = true
	_save_btn.disabled = true

# ============================================================
# Button Handlers
# ============================================================
func _on_save_pressed() -> void:
	if _selected_index < 0 or _selected_index >= _slots.size():
		return
	var entry: Dictionary = _slots[_selected_index]
	var slot: int = int(entry.get("slot", 0))
	var occupied: bool = bool(entry.get("occupied", false))
	if not occupied:
		_do_save(slot)
		return
	# 已占用 → 确认覆盖
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.title = "确认覆盖"
	dialog.dialog_text = "槽位 %d 已有存档，是否覆盖？\n原存档将被永久删除。" % slot
	dialog.confirmed.connect(func(): _do_save(slot))
	add_child(dialog)
	dialog.popup_centered()

func _do_save(slot: int) -> void:
	var ok: bool = GameManager.save_game(slot)
	if ok:
		_status_label.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5, 0.9))
		_status_label.text = "已保存到槽位 %d" % slot
		save_completed.emit(slot, true)
		# 刷新列表
		if _mode == Mode.SAVE:
			_refresh_save_slots()
	else:
		_status_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.5, 0.9))
		_status_label.text = "保存失败"
		save_completed.emit(slot, false)

func _on_load_pressed() -> void:
	if _selected_index < 0 or _selected_index >= _slots.size():
		return
	var entry: Dictionary = _slots[_selected_index]
	var slot: int = int(entry.get("slot", 0))
	var world_id: String = String(entry.get("world_id", ""))
	if world_id.is_empty():
		return
	# 加载前可选校验 MOD 一致性
	var consistency: Dictionary = SaveSystem.check_mods_consistency(world_id, ModManager.get_loaded_mods())
	if not consistency.consistent:
		var dialog: ConfirmationDialog = ConfirmationDialog.new()
		dialog.title = "MOD 不一致"
		var msg: String = "存档的 MOD 列表与当前不一致：\n"
		if not consistency.missing.is_empty():
			msg += "缺失 MOD: %s\n" % str(consistency.missing)
		if not consistency.extra.is_empty():
			msg += "多余 MOD: %s\n" % str(consistency.extra)
		msg += "\n继续加载可能导致存档损坏。是否继续？"
		dialog.dialog_text = msg
		dialog.confirmed.connect(func(): _do_load(world_id, slot))
		add_child(dialog)
		dialog.popup_centered()
		return
	_do_load(world_id, slot)

func _do_load(world_id: String, slot: int) -> void:
	load_requested.emit(world_id, slot)

func _on_delete_pressed() -> void:
	if _selected_index < 0 or _selected_index >= _slots.size():
		return
	var entry: Dictionary = _slots[_selected_index]
	var slot: int = int(entry.get("slot", 0))
	var world_id: String = String(entry.get("world_id", ""))
	if world_id.is_empty():
		return
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.title = "确认删除"
	dialog.dialog_text = "确定要删除槽位 %d 的存档吗？\n该操作不可撤销。" % slot
	dialog.confirmed.connect(func(): _do_delete(world_id, slot))
	add_child(dialog)
	dialog.popup_centered()

func _do_delete(world_id: String, slot: int) -> void:
	var ok: bool = SaveSystem.delete_save_slot(world_id, slot)
	if ok:
		_status_label.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5, 0.9))
		_status_label.text = "已删除槽位 %d" % slot
		if _mode == Mode.SAVE:
			_refresh_save_slots()
		else:
			_refresh_load_slots()
	else:
		_status_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.5, 0.9))
		_status_label.text = "删除失败"

func _on_back_pressed() -> void:
	visible = false
	back_pressed.emit()

# ============================================================
# Input
# ============================================================
func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).keycode == KEY_ESCAPE:
			_on_back_pressed()
			get_viewport().set_input_as_handled()

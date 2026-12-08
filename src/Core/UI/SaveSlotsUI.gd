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
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：重建界面并恢复当前模式/选中项
	var was_visible: bool = visible
	var prev_selected: int = _selected_index
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_build_ui()
	_title_label.text = I18nManager.t(
		"ui.save_slots.title_save" if _mode == Mode.SAVE else "ui.save_slots.title_load")
	if _mode == Mode.SAVE:
		_refresh_save_slots()
	else:
		_refresh_load_slots()
	if prev_selected >= 0 and prev_selected < _slot_list.item_count:
		_slot_list.select(prev_selected)
		_on_slot_selected(prev_selected)
	visible = was_visible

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
	_title_label.text = I18nManager.t("ui.save_slots.title")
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

	_info_panel.add_child(_make_label(I18nManager.t("ui.save_slots.info"), 18))
	_slot_name_label = _make_label(I18nManager.t("ui.save_slots.slot", {"value": "-"}), 14)
	_info_panel.add_child(_slot_name_label)
	_world_name_label = _make_label(I18nManager.t("ui.save_slots.world", {"value": "-"}), 14)
	_info_panel.add_child(_world_name_label)
	_save_time_label = _make_label(I18nManager.t("ui.save_slots.save_time", {"value": "-"}), 14)
	_info_panel.add_child(_save_time_label)
	_game_day_label = _make_label(I18nManager.t("ui.save_slots.game_day", {"value": "-"}), 14)
	_info_panel.add_child(_game_day_label)
	_play_time_label = _make_label(I18nManager.t("ui.save_slots.play_time", {"value": "-"}), 14)
	_info_panel.add_child(_play_time_label)
	_player_hp_label = _make_label(I18nManager.t("ui.save_slots.hp", {"value": "-"}), 14)
	_info_panel.add_child(_player_hp_label)
	_player_pos_label = _make_label(I18nManager.t("ui.save_slots.position", {"value": "-"}), 14)
	_info_panel.add_child(_player_pos_label)

	# 底部按钮
	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.position = Vector2(40, 470)
	bottom_bar.size = Vector2(640, 50)
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_bar.add_theme_constant_override("separation", 16)
	_panel.add_child(bottom_bar)

	_back_btn = _make_button(I18nManager.t("ui.common.back"))
	_back_btn.pressed.connect(_on_back_pressed)
	bottom_bar.add_child(_back_btn)

	_delete_btn = _make_button(I18nManager.t("ui.save_slots.delete"))
	_delete_btn.pressed.connect(_on_delete_pressed)
	_delete_btn.disabled = true
	bottom_bar.add_child(_delete_btn)

	_save_btn = _make_button(I18nManager.t("ui.save_slots.save_here"))
	_save_btn.pressed.connect(_on_save_pressed)
	_save_btn.visible = false
	bottom_bar.add_child(_save_btn)

	_load_btn = _make_button(I18nManager.t("ui.save_slots.load_here"))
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
	_title_label.text = I18nManager.t("ui.save_slots.title_save")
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
	_title_label.text = I18nManager.t("ui.save_slots.title_load")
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
		_slot_list.add_item(I18nManager.t("ui.save_slots.empty_list"))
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
	var prefix: String = I18nManager.t("ui.save_slots.slot_prefix", {"slot": slot})
	if entry.get("is_auto", false):
		prefix += I18nManager.t("ui.save_slots.auto_suffix")
	if not entry.get("occupied", false):
		return I18nManager.t("ui.save_slots.empty_label", {"prefix": prefix})
	var save_time: int = int(entry.get("save_time", 0))
	var time_str: String = Time.get_datetime_string_from_unix_time(save_time, true) if save_time > 0 else I18nManager.t("ui.save_slots.unknown")
	var game_day: int = int(entry.get("game_day", 1))
	var world_meta: Dictionary = entry.get("world_meta", {})
	var world_name: String = String(world_meta.get("world_name", "?"))
	return I18nManager.t("ui.save_slots.item", {
		"prefix": prefix, "world": world_name, "day": game_day, "time": time_str,
	})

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

	_slot_name_label.text = I18nManager.t("ui.save_slots.slot", {
		"value": "%d%s" % [slot, I18nManager.t("ui.save_slots.auto_save_suffix") if is_auto else ""],
	})
	var world_meta: Dictionary = entry.get("world_meta", {})
	_world_name_label.text = I18nManager.t("ui.save_slots.world", {"value": String(world_meta.get("world_name", "-"))})

	if not occupied:
		_save_time_label.text = I18nManager.t("ui.save_slots.save_time", {"value": I18nManager.t("ui.save_slots.empty_slot")})
		_game_day_label.text = I18nManager.t("ui.save_slots.game_day", {"value": "-"})
		_play_time_label.text = I18nManager.t("ui.save_slots.play_time", {"value": "-"})
		_player_hp_label.text = I18nManager.t("ui.save_slots.hp", {"value": "-"})
		_player_pos_label.text = I18nManager.t("ui.save_slots.position", {"value": "-"})
		_delete_btn.disabled = true
		_load_btn.disabled = true
		_save_btn.disabled = false
		_status_label.text = ""
		return

	var save_time: int = int(entry.get("save_time", 0))
	_save_time_label.text = I18nManager.t("ui.save_slots.save_time", {
		"value": Time.get_datetime_string_from_unix_time(save_time, true) if save_time > 0 else I18nManager.t("ui.save_slots.unknown"),
	})
	_game_day_label.text = I18nManager.t("ui.save_slots.game_day", {"value": int(entry.get("game_day", 1))})
	var play_time: float = float(entry.get("play_time", 0.0))
	_play_time_label.text = I18nManager.t("ui.save_slots.play_time", {
		"value": I18nManager.t("ui.save_slots.play_hours", {"value": "%.1f" % (play_time / 3600.0)}),
	})
	_player_hp_label.text = I18nManager.t("ui.save_slots.hp", {"value": int(entry.get("player_health", 0))})
	var pos_arr: Array = entry.get("player_position", [])
	if pos_arr is Array and pos_arr.size() >= 2:
		_player_pos_label.text = I18nManager.t("ui.save_slots.position", {
			"value": I18nManager.t("ui.save_slots.position_value", {"x": int(pos_arr[0]), "y": int(pos_arr[1])}),
		})
	else:
		_player_pos_label.text = I18nManager.t("ui.save_slots.position", {"value": "-"})

	_delete_btn.disabled = false
	_load_btn.disabled = false
	# 保存模式下，自动槽位也允许覆盖（自动存档本就覆盖）；手动槽位覆盖需确认
	_save_btn.disabled = false
	_status_label.text = ""

func _clear_info_panel() -> void:
	_slot_name_label.text = I18nManager.t("ui.save_slots.slot", {"value": "-"})
	_world_name_label.text = I18nManager.t("ui.save_slots.world", {"value": "-"})
	_save_time_label.text = I18nManager.t("ui.save_slots.save_time", {"value": "-"})
	_game_day_label.text = I18nManager.t("ui.save_slots.game_day", {"value": "-"})
	_play_time_label.text = I18nManager.t("ui.save_slots.play_time", {"value": "-"})
	_player_hp_label.text = I18nManager.t("ui.save_slots.hp", {"value": "-"})
	_player_pos_label.text = I18nManager.t("ui.save_slots.position", {"value": "-"})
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
	dialog.title = I18nManager.t("ui.save_slots.overwrite_title")
	dialog.dialog_text = I18nManager.t("ui.save_slots.overwrite_confirm", {"slot": slot})
	dialog.confirmed.connect(func(): _do_save(slot))
	add_child(dialog)
	dialog.popup_centered()

func _do_save(slot: int) -> void:
	var ok: bool = GameManager.save_game(slot)
	if ok:
		_status_label.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5, 0.9))
		_status_label.text = I18nManager.t("ui.save_slots.saved", {"slot": slot})
		save_completed.emit(slot, true)
		# 刷新列表
		if _mode == Mode.SAVE:
			_refresh_save_slots()
	else:
		_status_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.5, 0.9))
		_status_label.text = I18nManager.t("ui.save_slots.save_failed")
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
		dialog.title = I18nManager.t("ui.save_slots.mod_mismatch_title")
		var msg: String = I18nManager.t("ui.save_slots.mod_header")
		if not consistency.missing.is_empty():
			msg += I18nManager.t("ui.save_slots.mod_missing", {"list": str(consistency.missing)})
		if not consistency.extra.is_empty():
			msg += I18nManager.t("ui.save_slots.mod_extra", {"list": str(consistency.extra)})
		msg += I18nManager.t("ui.save_slots.mod_footer")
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
	dialog.title = I18nManager.t("ui.save_slots.delete_title")
	dialog.dialog_text = I18nManager.t("ui.save_slots.delete_confirm", {"slot": slot})
	dialog.confirmed.connect(func(): _do_delete(world_id, slot))
	add_child(dialog)
	dialog.popup_centered()

func _do_delete(world_id: String, slot: int) -> void:
	var ok: bool = SaveSystem.delete_save_slot(world_id, slot)
	if ok:
		_status_label.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5, 0.9))
		_status_label.text = I18nManager.t("ui.save_slots.deleted", {"slot": slot})
		if _mode == Mode.SAVE:
			_refresh_save_slots()
		else:
			_refresh_load_slots()
	else:
		_status_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.5, 0.9))
		_status_label.text = I18nManager.t("ui.save_slots.delete_failed")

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

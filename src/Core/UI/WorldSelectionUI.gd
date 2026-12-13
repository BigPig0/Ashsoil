extends Control
class_name WorldSelectionUI
## 世界选择界面（策划案 §8.4.1）：可滚动网格卡片
##
## 每个世界 = 横向大卡片（圆角），卡面为世界内实时截图（自动存档时更新）；
## 信息叠在卡片底部；点击卡片直接进入游戏，右上角 × 删除。

signal continue_pressed(world_meta: Dictionary)
signal create_new_pressed
signal back_pressed

const CARD_SIZE: Vector2 = Vector2(420.0, 260.0)
const GRID_COLUMNS: int = 4
const CARD_GAP: int = 22
const DIFFICULTY_KEYS: Array[String] = [
	"game.difficulty.easy", "game.difficulty.normal", "game.difficulty.hard", "game.difficulty.nightmare",
]

var _worlds: Array[Dictionary] = []
var _selected_index: int = -1

var _grid: GridContainer = null
var _scroll: ScrollContainer = null
var _first_focus: Control = null
var _card_material: ShaderMaterial = null
var _detail_overlay: Control = null


func _ready() -> void:
	_build_ui()
	_refresh_world_list()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	var was_visible: bool = visible
	_detail_overlay = null
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_build_ui()
	_refresh_world_list()
	visible = was_visible


# ============================================================
# UI 构建
# ============================================================
func _build_ui() -> void:
	add_child(UITheme3D.menu_background(true))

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

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scroll.offset_left = 60.0
	_scroll.offset_right = -60.0
	_scroll.offset_top = 104.0
	_scroll.offset_bottom = -96.0
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	add_child(_scroll)

	var margin: MarginContainer = MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 12)
	_scroll.add_child(margin)

	_grid = GridContainer.new()
	_grid.name = "Grid"
	_grid.columns = GRID_COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", CARD_GAP)
	_grid.add_theme_constant_override("v_separation", CARD_GAP)
	margin.add_child(_grid)

	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.name = "BottomBar"
	bottom_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bottom_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom_bar.position.y = -26
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_bar.add_theme_constant_override("separation", 24)
	add_child(bottom_bar)

	var back_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.world_select.back"), Vector2(190, 44))
	back_btn.pressed.connect(func() -> void: back_pressed.emit())
	UITheme3D.apply_focus_visible(back_btn)
	bottom_bar.add_child(back_btn)

	_card_material = _make_rounded_material(CARD_SIZE)


func _make_rounded_material(size: Vector2) -> ShaderMaterial:
	var shader: Shader = Shader.new()
	shader.code = """
shader_type canvas_item;
render_mode unshaded;
uniform vec2 rect_size = vec2(420.0, 260.0);
uniform float radius = 14.0;
void fragment() {
	vec2 p = abs(UV * rect_size - rect_size * 0.5) - (rect_size * 0.5 - vec2(radius));
	float d = length(max(p, vec2(0.0))) + min(max(p.x, p.y), 0.0) - radius;
	if (d > 0.0) {
		discard;
	}
	COLOR = texture(TEXTURE, UV);
}
"""
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("rect_size", size)
	mat.set_shader_parameter("radius", 14.0)
	return mat


# ============================================================
# 列表刷新
# ============================================================
func _refresh_world_list() -> void:
	_first_focus = null
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_worlds = SaveSystem.list_worlds()
	_build_add_card()
	if _worlds.is_empty():
		_build_empty_card()
	else:
		for i in _worlds.size():
			_build_world_card(i, _worlds[i])
	_selected_index = -1
	if _first_focus != null and visible:
		_first_focus.grab_focus.call_deferred()


func _build_add_card() -> void:
	## 首张“＋”新建卡片（与角色选择一致，点击进入世界创建）
	var card: Panel = _make_card_base()
	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	card.add_child(center)
	var box: VBoxContainer = VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 2)
	center.add_child(box)
	var plus: Label = UITheme3D.title_label("+", 84, UITheme3D.ACCENT)
	plus.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(plus)
	var text: Label = UITheme3D.label(I18nManager.t("ui.world_select.create"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(text)

	var btn: Button = _make_overlay_button(card)
	btn.pressed.connect(func() -> void: create_new_pressed.emit())
	if _first_focus == null:
		_first_focus = btn
	card.mouse_entered.connect(func() -> void: card.add_theme_stylebox_override("panel", UITheme3D.card_style(true)))
	card.mouse_exited.connect(func() -> void: card.add_theme_stylebox_override("panel", UITheme3D.card_style(false)))
	_grid.add_child(card)


func _build_empty_card() -> void:
	var card: Panel = _make_card_base()
	var hint: Label = UITheme3D.label(I18nManager.t("ui.world_select.empty"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	hint.set_anchors_preset(Control.PRESET_FULL_RECT)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	card.add_child(hint)
	_grid.add_child(card)


func _build_world_card(index: int, meta: Dictionary) -> void:
	var card: Panel = _make_card_base()
	var world_id: String = str(meta.get("world_id", ""))

	var preview: TextureRect = TextureRect.new()
	preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	preview.material = _card_material
	var tex: ImageTexture = SaveSystem.load_world_preview(world_id)
	if tex != null:
		preview.texture = tex
	card.add_child(preview)

	if tex == null:
		var missing: Label = UITheme3D.label(I18nManager.t("ui.world_select.preview_missing"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
		missing.set_anchors_preset(Control.PRESET_FULL_RECT)
		missing.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		missing.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		card.add_child(missing)

	var shade: ColorRect = ColorRect.new()
	shade.color = Color(0.02, 0.025, 0.035, 0.66)
	shade.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	shade.offset_top = -84.0
	shade.offset_bottom = 0.0
	card.add_child(shade)

	var info: VBoxContainer = VBoxContainer.new()
	info.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	info.offset_left = 14.0
	info.offset_right = -14.0
	info.offset_top = -78.0
	info.offset_bottom = -10.0
	info.add_theme_constant_override("separation", 2)
	card.add_child(info)

	var name_label: Label = UITheme3D.label(str(meta.get("world_name", I18nManager.t("ui.world_select.unnamed"))), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(name_label)

	var day: int = int(meta.get("game_day", 1))
	var saved_at: int = int(meta.get("last_played_at", 0))
	if saved_at <= 0:
		saved_at = int(meta.get("created_at", 0))
	var saved_str: String = Time.get_datetime_string_from_unix_time(saved_at, true) if saved_at > 0 else I18nManager.t("ui.world_select.unknown_date")
	var sub_text: String = I18nManager.t("ui.world_select.card_day", {"value": day})
	if not saved_str.is_empty():
		sub_text += "   ·   " + I18nManager.t("ui.world_select.card_saved", {"value": saved_str})
	var sub_label: Label = UITheme3D.label(sub_text, UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	sub_label.clip_text = true
	sub_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(sub_label)

	var btn: Button = _make_overlay_button(card)
	btn.pressed.connect(func() -> void: _enter_world(index))
	if _first_focus == null:
		_first_focus = btn

	var detail: Button = UITheme3D.ghost_button(I18nManager.t("ui.common.details"), Vector2(64, 28))
	detail.position = Vector2(8.0, 8.0)
	detail.size = Vector2(64, 28)
	detail.add_theme_font_size_override("font_size", 12)
	detail.focus_mode = Control.FOCUS_NONE
	detail.tooltip_text = I18nManager.t("ui.world_select.details_tooltip")
	detail.pressed.connect(func() -> void: _show_world_details(index))
	card.add_child(detail)

	var del: Button = UITheme3D.danger_button("×", Vector2(28, 28))
	del.position = Vector2(CARD_SIZE.x - 36.0, 8.0)
	del.size = Vector2(28, 28)
	del.tooltip_text = I18nManager.t("ui.world_select.delete")
	del.pressed.connect(func() -> void: _confirm_delete(index))
	card.add_child(del)

	card.mouse_entered.connect(func() -> void: card.add_theme_stylebox_override("panel", UITheme3D.card_style(true)))
	card.mouse_exited.connect(func() -> void: card.add_theme_stylebox_override("panel", UITheme3D.card_style(false)))
	_grid.add_child(card)


func _make_card_base() -> Panel:
	var card: Panel = Panel.new()
	card.custom_minimum_size = CARD_SIZE
	card.size = CARD_SIZE
	card.clip_contents = true
	card.add_theme_stylebox_override("panel", UITheme3D.card_style(false))
	return card


func _make_overlay_button(card: Panel) -> Button:
	var btn: Button = Button.new()
	btn.flat = true
	btn.set_anchors_preset(Control.PRESET_FULL_RECT)
	btn.focus_mode = Control.FOCUS_ALL
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	UITheme3D.apply_focus_visible(btn)
	card.add_child(btn)
	return btn


# ============================================================
# 交互
# ============================================================
func _enter_world(index: int) -> void:
	if index < 0 or index >= _worlds.size():
		return
	_selected_index = index
	var world_meta: Dictionary = _worlds[index]
	var consistency: Dictionary = SaveSystem.check_mods_consistency(world_meta.get("world_id", ""), ModManager.get_loaded_mods())
	if not consistency.consistent:
		print("[WorldSelection] MOD 不一致: 缺失=%s 多余=%s" % [consistency.missing, consistency.extra])
	GameManager.select_world(world_meta)
	continue_pressed.emit(world_meta)


func _confirm_delete(index: int) -> void:
	if index < 0 or index >= _worlds.size():
		return
	var world_meta: Dictionary = _worlds[index]
	var world_id: String = str(world_meta.get("world_id", ""))
	if world_id.is_empty():
		return
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.title = I18nManager.t("ui.world_select.delete_title")
	dialog.dialog_text = I18nManager.t("ui.world_select.delete_confirm", {
		"name": str(world_meta.get("world_name", I18nManager.t("ui.world_select.unnamed"))),
	})
	dialog.confirmed.connect(func() -> void: _do_delete_world(world_id))
	add_child(dialog)
	dialog.popup_centered()


func _do_delete_world(world_id: String) -> void:
	if not SaveSystem.delete_world(world_id):
		return
	if GameManager.current_world_meta is Dictionary \
			and str((GameManager.current_world_meta as Dictionary).get("world_id", "")) == world_id:
		GameManager.current_world_meta = {}
	_refresh_world_list()


# ============================================================
# 世界详情弹窗（点击卡片仍直接进入，详情按钮单独查看）
# ============================================================
func _show_world_details(index: int) -> void:
	if _detail_overlay != null or index < 0 or index >= _worlds.size():
		return
	var meta: Dictionary = _worlds[index]
	var world_id: String = str(meta.get("world_id", ""))
	var world_name: String = str(meta.get("world_name", I18nManager.t("ui.world_select.unnamed")))
	var overlay: ColorRect = ColorRect.new()
	overlay.color = Color(0.02, 0.02, 0.03, 0.72)
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_close_details())
	add_child(overlay)
	_detail_overlay = overlay

	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(center)
	var panel: PanelContainer = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	center.add_child(panel)
	var margin: MarginContainer = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(margin)
	var box: VBoxContainer = VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)
	box.add_child(UITheme3D.title_label(I18nManager.t("ui.world_select.details_title", {"name": world_name}),
		UITheme3D.FONT_H2))

	var preview: TextureRect = TextureRect.new()
	preview.custom_minimum_size = Vector2(420, 236)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	preview.material = _card_material
	var tex: ImageTexture = SaveSystem.load_world_preview(world_id)
	if tex != null:
		preview.texture = tex
	box.add_child(preview)

	var info: VBoxContainer = VBoxContainer.new()
	info.add_theme_constant_override("separation", 4)
	box.add_child(info)
	var seed_value: int = int(meta.get("seed", 0))
	var size_v = meta.get("world_size", [])
	var size_text: String = "-"
	if size_v is Array and (size_v as Array).size() >= 2:
		size_text = "%s × %s" % [int((size_v as Array)[0]), int((size_v as Array)[1])]
	var diff_index: int = clampi(int(meta.get("difficulty", 1)), 0, DIFFICULTY_KEYS.size() - 1)
	var day: int = int(meta.get("game_day", 1))
	var saved_at: int = int(meta.get("last_played_at", 0))
	if saved_at <= 0:
		saved_at = int(meta.get("created_at", 0))
	var saved_str: String = Time.get_datetime_string_from_unix_time(saved_at, true) \
		if saved_at > 0 else I18nManager.t("ui.world_select.unknown_date")
	var mods_v = meta.get("mods", [])
	var mods_count: int = (mods_v as Array).size() if mods_v is Array else 0
	info.add_child(UITheme3D.label(I18nManager.t("ui.world_select.seed", {"value": seed_value}),
		UITheme3D.FONT_BODY, UITheme3D.TEXT))
	info.add_child(UITheme3D.label(I18nManager.t("ui.world_select.size", {"value": size_text}),
		UITheme3D.FONT_BODY, UITheme3D.TEXT))
	info.add_child(UITheme3D.label(I18nManager.t("ui.world_select.difficulty", {
		"value": I18nManager.t(DIFFICULTY_KEYS[diff_index]),
	}), UITheme3D.FONT_BODY, UITheme3D.TEXT))
	info.add_child(UITheme3D.label(I18nManager.t("ui.world_select.game_day", {"value": day}),
		UITheme3D.FONT_BODY, UITheme3D.TEXT))
	info.add_child(UITheme3D.label(I18nManager.t("ui.world_select.card_saved", {"value": saved_str}),
		UITheme3D.FONT_BODY, UITheme3D.TEXT))
	info.add_child(UITheme3D.label(I18nManager.t("ui.world_select.mods", {"count": mods_count}),
		UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM))

	var close_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.common.close"), Vector2(160, 44))
	close_btn.pressed.connect(_close_details)
	box.add_child(close_btn)
	close_btn.grab_focus.call_deferred()


func _close_details() -> void:
	if _detail_overlay == null:
		return
	_detail_overlay.queue_free()
	_detail_overlay = null


func _unhandled_key_input(event: InputEvent) -> void:
	if _detail_overlay != null and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_close_details()
		get_viewport().set_input_as_handled()


func refresh() -> void:
	_refresh_world_list()

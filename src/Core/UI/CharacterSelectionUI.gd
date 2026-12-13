extends Control
class_name CharacterSelectionUI
## 角色选择界面（策划案 §8.3.1）：可滚动网格卡片
##
## 每个角色 = 黄金比例竖版卡片（圆角），卡面为角色正面照，信息叠在底部；
## 第一张是“＋”空卡片用于新建角色；点击角色卡片直接进入世界选择。
## 角色正面照由隐藏的 SubViewport 实时渲染 CharacterModel（复用外观数据），并缓存本会话。

signal continue_pressed(char_data: Dictionary)
signal create_new_pressed
signal back_pressed

const CARD_SIZE: Vector2 = Vector2(246.0, 398.0)		## 1 : 1.618 黄金比例
const GRID_COLUMNS: int = 5
const CARD_GAP: int = 22
const PORTRAIT_SIZE: Vector2i = Vector2i(256, 414)
const TYPE_LABEL_KEYS: Dictionary = {
	"talent": "ui.char_select.type.talent",
	"skill": "ui.char_select.type.skill",
	"item": "ui.char_select.type.item",
	"tool": "ui.char_select.type.tool",
}

var _characters: Array[Dictionary] = []
var _selected_index: int = -1

var _grid: GridContainer = null
var _scroll: ScrollContainer = null
var _first_focus: Control = null

var _portrait_vp: SubViewport = null
var _portrait_model: CharacterModel = null
var _portrait_cache: Dictionary = {}		## char_id → Texture2D
var _portrait_targets: Dictionary = {}		## char_id → TextureRect
var _portrait_token: int = 0
var _default_appearance: Dictionary = {}
var _card_material: ShaderMaterial = null
var _detail_overlay: Control = null


func _ready() -> void:
	_build_ui()
	_refresh_character_list()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	var was_visible: bool = visible
	_detail_overlay = null
	_portrait_token += 1
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_build_ui()
	_refresh_character_list()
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
	var title: Label = UITheme3D.title_label(I18nManager.t("ui.char_select.title"), UITheme3D.FONT_H1)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_box.add_child(title)
	var subtitle: Label = UITheme3D.label(I18nManager.t("ui.char_select.subtitle"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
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

	# 底部：只保留返回（新建走第一张“＋”卡片，删除在卡片右上角）
	var bottom_bar: HBoxContainer = HBoxContainer.new()
	bottom_bar.name = "BottomBar"
	bottom_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bottom_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom_bar.position.y = -26
	bottom_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(bottom_bar)
	var back_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.common.back"), Vector2(150, 44))
	back_btn.pressed.connect(func() -> void: back_pressed.emit())
	UITheme3D.apply_focus_visible(back_btn)
	bottom_bar.add_child(back_btn)

	_build_portrait_renderer()
	_card_material = _make_rounded_material(CARD_SIZE)


func _build_portrait_renderer() -> void:
	## 隐藏 SubViewport：实时渲染角色正面照（透明背景，卡片底透出）
	_portrait_vp = SubViewport.new()
	_portrait_vp.name = "PortraitViewport"
	_portrait_vp.size = PORTRAIT_SIZE
	_portrait_vp.own_world_3d = true
	_portrait_vp.transparent_bg = true
	_portrait_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_portrait_vp)

	var world: Node3D = Node3D.new()
	_portrait_vp.add_child(world)
	_portrait_model = CharacterModel.new()
	world.add_child(_portrait_model)
	_portrait_model.set_customization_enabled(true)
	_default_appearance = _portrait_model.appearance.duplicate(true)

	var cam: Camera3D = Camera3D.new()
	cam.look_at_from_position(Vector3(0.0, 1.10, -3.35), Vector3(0.0, 0.96, 0.0))
	cam.fov = 32.0
	world.add_child(cam)
	var key: DirectionalLight3D = DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-32, 24, 0)
	key.light_energy = 1.25
	world.add_child(key)
	var fill: DirectionalLight3D = DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-8, -150, 0)
	fill.light_energy = 0.45
	world.add_child(fill)
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0, 0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.76, 0.77, 0.82)
	e.ambient_light_energy = 0.8
	env.environment = e
	world.add_child(env)


func _make_rounded_material(size: Vector2) -> ShaderMaterial:
	## 圆角裁切（CanvasItem shader）：让照片四角与卡片圆角一致
	var shader: Shader = Shader.new()
	shader.code = """
shader_type canvas_item;
render_mode unshaded;
uniform vec2 rect_size = vec2(246.0, 398.0);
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
func _refresh_character_list() -> void:
	_portrait_token += 1
	var token: int = _portrait_token
	_portrait_targets.clear()
	_first_focus = null
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_characters = SaveSystem.list_characters()
	_build_add_card()
	for i in _characters.size():
		_build_character_card(i, _characters[i])
	if _characters.is_empty():
		var hint: Label = UITheme3D.label(I18nManager.t("ui.char_select.empty"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
		hint.custom_minimum_size = Vector2(CARD_SIZE.x, CARD_SIZE.y)
		hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_grid.add_child(hint)
	_selected_index = -1
	if _first_focus != null and visible:
		_first_focus.grab_focus.call_deferred()
	_render_portraits(token)


func _build_add_card() -> void:
	var card: Panel = _make_card_base()
	# 居中容器包裹“＋ + 新建角色”，避免手工锚点偏移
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
	var text: Label = UITheme3D.label(I18nManager.t("ui.char_select.card_new"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(text)

	var btn: Button = _make_overlay_button(card)
	btn.pressed.connect(func() -> void: create_new_pressed.emit())
	if _first_focus == null:
		_first_focus = btn
	card.mouse_entered.connect(func() -> void: card.add_theme_stylebox_override("panel", UITheme3D.card_style(true)))
	card.mouse_exited.connect(func() -> void: card.add_theme_stylebox_override("panel", UITheme3D.card_style(false)))
	_grid.add_child(card)


func _build_character_card(index: int, data: Dictionary) -> void:
	var card: Panel = _make_card_base()
	var char_id: String = str(data.get("char_id", ""))
	var portrait: TextureRect = TextureRect.new()
	portrait.set_anchors_preset(Control.PRESET_FULL_RECT)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	portrait.material = _card_material
	if _portrait_cache.has(char_id):
		portrait.texture = _portrait_cache[char_id]
	card.add_child(portrait)
	_portrait_targets[char_id] = portrait

	var shade: ColorRect = ColorRect.new()
	shade.color = Color(0.02, 0.025, 0.035, 0.62)
	shade.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	shade.offset_top = -104.0
	shade.offset_bottom = 0.0
	card.add_child(shade)

	var info: VBoxContainer = VBoxContainer.new()
	info.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	info.offset_left = 14.0
	info.offset_right = -14.0
	info.offset_top = -96.0
	info.offset_bottom = -10.0
	info.add_theme_constant_override("separation", 2)
	card.add_child(info)

	var name_val: Variant = data.get("name", I18nManager.t("ui.char_select.unnamed"))
	var name_text: String = String(name_val) if name_val != null else I18nManager.t("ui.char_select.unnamed")
	var name_label: Label = UITheme3D.label(name_text, UITheme3D.FONT_H2, UITheme3D.ACCENT)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(name_label)

	var last_world_val: Variant = data.get("last_played_world", "")
	var last_world: String = String(last_world_val) if last_world_val != null else ""
	if last_world == "null":
		last_world = ""
	var world_label: Label = UITheme3D.label(I18nManager.t("ui.char_select.card_last_world", {
		"value": last_world if not last_world.is_empty() else "-",
	}), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	world_label.clip_text = true
	world_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(world_label)

	var play_time: float = float(data.get("play_time", 0.0))
	var hours_label: Label = UITheme3D.label(I18nManager.t("ui.char_select.card_play_time", {
		"value": "%.1f" % (play_time / 3600.0),
	}), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	info.add_child(hours_label)

	var btn: Button = _make_overlay_button(card)
	btn.pressed.connect(func() -> void: _enter_character(index))
	if _first_focus == null:
		_first_focus = btn

	var detail: Button = UITheme3D.ghost_button(I18nManager.t("ui.common.details"), Vector2(64, 28))
	detail.position = Vector2(8.0, 8.0)
	detail.size = Vector2(64, 28)
	detail.add_theme_font_size_override("font_size", 12)
	detail.focus_mode = Control.FOCUS_NONE
	detail.tooltip_text = I18nManager.t("ui.char_select.details_tooltip")
	detail.pressed.connect(func() -> void: _show_character_details(index))
	card.add_child(detail)

	var del: Button = UITheme3D.danger_button("×", Vector2(28, 28))
	del.position = Vector2(CARD_SIZE.x - 36.0, 8.0)
	del.size = Vector2(28, 28)
	del.tooltip_text = I18nManager.t("ui.char_select.delete")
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
# 角色正面照渲染（隐藏 SubViewport）
# ============================================================
func _render_portraits(token: int) -> void:
	if _portrait_vp == null or _portrait_model == null:
		return
	_portrait_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for data in _characters:
		if not is_instance_valid(_portrait_vp):
			return
		if token != _portrait_token:
			break
		var char_id: String = str(data.get("char_id", ""))
		if char_id.is_empty() or _portrait_cache.has(char_id):
			continue
		_portrait_model.set_appearance_all(_default_appearance)
		var appearance = data.get("appearance", {})
		if appearance is Dictionary and not (appearance as Dictionary).is_empty():
			_portrait_model.import_2d_appearance(appearance)
		_portrait_model.rotation.y = 0.0
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		if token != _portrait_token:
			break
		var img: Image = _portrait_vp.get_texture().get_image()
		if img != null and not img.is_empty():
			_portrait_cache[char_id] = ImageTexture.create_from_image(img)
			var target: TextureRect = _portrait_targets.get(char_id)
			if target != null:
				target.texture = _portrait_cache[char_id]
	if token == _portrait_token and is_instance_valid(_portrait_vp):
		_portrait_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


# ============================================================
# 交互
# ============================================================
func _enter_character(index: int) -> void:
	if index < 0 or index >= _characters.size():
		return
	_selected_index = index
	var char_data: Dictionary = _characters[index]
	GameManager.select_character(char_data)
	continue_pressed.emit(char_data)


func _confirm_delete(index: int) -> void:
	if index < 0 or index >= _characters.size():
		return
	var char_data: Dictionary = _characters[index]
	var char_id: String = str(char_data.get("char_id", ""))
	if char_id.is_empty():
		return
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.title = I18nManager.t("ui.char_select.delete_title")
	dialog.dialog_text = I18nManager.t("ui.char_select.delete_confirm", {
		"name": String(char_data.get("name", I18nManager.t("ui.char_select.unnamed"))),
	})
	dialog.confirmed.connect(func() -> void: _do_delete_character(char_id))
	add_child(dialog)
	dialog.popup_centered()


func _do_delete_character(char_id: String) -> void:
	if not SaveSystem.delete_character(char_id):
		return
	if GameManager.current_character is Dictionary \
			and str((GameManager.current_character as Dictionary).get("char_id", "")) == char_id:
		GameManager.current_character = {}
	_portrait_cache.erase(char_id)
	_refresh_character_list()


# ============================================================
# 角色详情弹窗（点击卡片仍直接进入，详情按钮单独查看）
# ============================================================
func _show_character_details(index: int) -> void:
	if _detail_overlay != null or index < 0 or index >= _characters.size():
		return
	var data: Dictionary = _characters[index]
	var char_id: String = str(data.get("char_id", ""))
	var char_name: String = String(data.get("name", I18nManager.t("ui.char_select.unnamed")))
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
	var title: Label = UITheme3D.title_label(I18nManager.t("ui.char_select.details_title", {"name": char_name}),
		UITheme3D.FONT_H2)
	box.add_child(title)

	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	box.add_child(row)
	var portrait: TextureRect = TextureRect.new()
	portrait.custom_minimum_size = Vector2(200, 260)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	portrait.texture = _portrait_cache.get(char_id, null)
	row.add_child(portrait)
	var info: VBoxContainer = VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 6)
	row.add_child(info)

	var created_at: int = int(data.get("created_at", 0))
	var created_str: String = Time.get_datetime_string_from_unix_time(created_at, true) \
		if created_at > 0 else I18nManager.t("ui.char_select.unknown")
	info.add_child(UITheme3D.label(I18nManager.t("ui.char_select.created", {"value": created_str}),
		UITheme3D.FONT_BODY, UITheme3D.TEXT))
	var play_hours: float = float(data.get("play_time", 0.0)) / 3600.0
	info.add_child(UITheme3D.label(I18nManager.t("ui.char_select.play_time", {
		"value": I18nManager.t("ui.char_select.play_hours", {"value": "%.1f" % play_hours}),
	}), UITheme3D.FONT_BODY, UITheme3D.TEXT))
	info.add_child(UITheme3D.label(I18nManager.t("ui.char_select.attributes"), UITheme3D.FONT_BODY, UITheme3D.ACCENT))
	var attrs_v = data.get("attributes", {})
	var attrs: Dictionary = attrs_v if attrs_v is Dictionary else {}
	for attr_def in [["strength", "ui.char_create.attr.strength"], ["agility", "ui.char_create.attr.agility"],
			["speed", "ui.char_create.attr.speed"]]:
		info.add_child(UITheme3D.label(I18nManager.t("ui.char_select.attr_value", {
			"label": I18nManager.t(str(attr_def[1])),
			"value": int(attrs.get(str(attr_def[0]), 0)),
		}), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM))
	info.add_child(UITheme3D.label(I18nManager.t("ui.char_select.innate"), UITheme3D.FONT_BODY, UITheme3D.ACCENT))
	var innate_v = data.get("skills", [])
	var innate: Array = innate_v if innate_v is Array else []
	if innate.is_empty():
		info.add_child(UITheme3D.label("-", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM))
	for entry in innate:
		if not (entry is Dictionary):
			continue
		var category: String = str((entry as Dictionary).get("category", ""))
		var entry_id: String = str((entry as Dictionary).get("id", ""))
		var entry_name: String = _innate_display_name(category, entry_id, entry as Dictionary)
		var qty: int = int((entry as Dictionary).get("quantity", 1))
		var type_key: String = str(TYPE_LABEL_KEYS.get(category, ""))
		var type_text: String = I18nManager.t(type_key) if not type_key.is_empty() else category
		var line: String = I18nManager.t("ui.char_select.innate_line", {"type": type_text, "name": entry_name})
		if qty > 1:
			line += I18nManager.t("ui.char_select.qty_suffix", {"count": qty})
		info.add_child(UITheme3D.label(line, UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM))

	var close_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.common.close"), Vector2(160, 44))
	close_btn.pressed.connect(_close_details)
	box.add_child(close_btn)
	close_btn.grab_focus.call_deferred()


func _innate_display_name(category: String, entry_id: String, entry: Dictionary) -> String:
	var data = null
	match category:
		"talent":
			data = DataRegistry.get_talent(entry_id)
		"skill":
			data = DataRegistry.get_data("skills", entry_id)
		"tool":
			data = DataRegistry.get_data("tools", entry_id)
		_:
			data = DataRegistry.get_item(entry_id)
	if data is Dictionary and not (data as Dictionary).is_empty():
		return I18nManager.data_display_name(data as Dictionary, entry_id)
	return str(entry.get("name", entry_id))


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
	_refresh_character_list()

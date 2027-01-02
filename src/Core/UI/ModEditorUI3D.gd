extends Control
class_name ModEditorUI3D
## MOD 所见即所得编辑器（主菜单 MOD 管理进入）
## 5 类可编辑数据：items / tools / recipes / buildings / status_attrs
## core 与各 MOD 独立目录读写；schema 自动表单 + 实时 tooltip/图标/3D 模型/属性条预览

signal closed

const FLOAT_HINT_KEYS := ["weight", "attack_speed", "crit_chance", "knockback", "attack_range", "attack_width",
	"reach_min", "reach_max", "armor_penetration", "mining_power", "temperature_mod", "duration", "range",
	"craft_time", "heat_radius", "active_below_c", "pickup_scale", "held_scale", "default_value", "max_value",
	"min_value", "max_stack", "regen_rate", "tick_interval"]
const MODEL_RELOAD_KEYS := ["model", "model_scale", "model_offset", "model_rotation", "color", "outfit_style",
	"type", "category", "size", "model_style"]

var root_override: Dictionary = {}		## 测试用：source_id → 自定义数据根目录

var _source_id: String = "core"
var _category: String = "items"
var _entries: Array = []
var _filtered: Array = []
var _selected_entry: Dictionary = {}
var _working: Dictionary = {}
var _dirty: bool = false
var _editor_guard: bool = false

var _title_label: Label = null
var _source_label: Label = null
var _status_label: Label = null
var _tabs_row: HBoxContainer = null
var _tab_buttons: Dictionary = {}
var _search_edit: LineEdit = null
var _entry_list: ItemList = null
var _entries_title: Label = null
var _form_title: Label = null
var _form_box: VBoxContainer = null
var _form_scroll: ScrollContainer = null
var _preview_title: Label = null
var _preview_name: Label = null
var _preview_icon: ItemIconView = null
var _preview_tip: Label = null
var _preview_model_frame: SubViewportContainer = null
var _preview_viewport: SubViewport = null
var _model_holder: Node3D = null
var _preview_model: Node3D = null
var _status_box: VBoxContainer = null
var _status_bar_holder: VBoxContainer = null
var _status_summary: Label = null
var _status_desc: Label = null
var _save_btn: Button = null
var _reload_btn: Button = null
var _back_btn: Button = null


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_ui()
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _process(delta: float) -> void:
	if visible and _preview_model != null and is_instance_valid(_preview_model) and _preview_model_frame != null \
			and _preview_model_frame.visible:
		_model_holder.rotate_y(delta * 0.7)


func open_source(source_id: String) -> void:
	_source_id = source_id
	_category = "items"
	_selected_entry = {}
	_working = {}
	_dirty = false
	visible = true
	_update_header()
	_refresh_tabs()
	_refresh_entries()
	_set_status("")
	if _search_edit != null:
		_search_edit.text = ""
		_search_edit.call_deferred("grab_focus")


func _on_language_changed(_lang: String) -> void:
	if not is_inside_tree():
		return
	var was_visible: bool = visible
	var keep_source: String = _source_id
	var keep_cat: String = _category
	var keep_entry: Dictionary = _selected_entry.duplicate(true)
	var keep_work: Dictionary = _working.duplicate(true)
	_clear_children(self)
	_build_ui()
	_source_id = keep_source
	_category = keep_cat
	_selected_entry = keep_entry
	_working = keep_work
	visible = was_visible
	if keep_source != "":
		_update_header()
		_refresh_tabs()
		_refresh_entries(keep_entry)
		if not _working.is_empty():
			_build_form()
			_refresh_preview(true)


# ============================================================
# 构建 UI
# ============================================================
func _build_ui() -> void:
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.045, 0.048, 0.06, 0.98)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bg)

	var margin: MarginContainer = MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	add_child(margin)

	var root: VBoxContainer = VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	# 顶栏
	var header: HBoxContainer = HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	root.add_child(header)
	_title_label = UITheme3D.title_label(I18nManager.t("ui.mod_editor.title"), UITheme3D.FONT_H1, UITheme3D.ACCENT)
	header.add_child(_title_label)
	_source_label = UITheme3D.label("", UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM)
	_source_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_source_label.clip_text = true
	header.add_child(_source_label)
	_reload_btn = UITheme3D.ghost_button(I18nManager.t("ui.mod_editor.reload"), Vector2(120, 36))
	_reload_btn.focus_mode = Control.FOCUS_NONE
	_reload_btn.pressed.connect(_on_reload_pressed)
	header.add_child(_reload_btn)
	_save_btn = UITheme3D.primary_button(I18nManager.t("ui.mod_editor.save"), Vector2(110, 38))
	_save_btn.focus_mode = Control.FOCUS_NONE
	_save_btn.pressed.connect(_on_save_pressed)
	header.add_child(_save_btn)
	_back_btn = UITheme3D.ghost_button(I18nManager.t("ui.mod_editor.back"), Vector2(160, 36))
	_back_btn.focus_mode = Control.FOCUS_NONE
	_back_btn.pressed.connect(_on_close_pressed)
	header.add_child(_back_btn)

	_status_label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_status_label.clip_text = true
	root.add_child(_status_label)

	# 分类页签
	_tabs_row = HBoxContainer.new()
	_tabs_row.add_theme_constant_override("separation", 8)
	root.add_child(_tabs_row)
	for cat in ModDataEditor.CATEGORIES:
		var btn: Button = UITheme3D.ghost_button(I18nManager.t(str(ModDataEditor.CATEGORY_LABELS.get(cat, cat))), Vector2(120, 34))
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_tab_pressed.bind(cat))
		_tabs_row.add_child(btn)
		_tab_buttons[cat] = btn

	# 三栏主体
	var body: HBoxContainer = HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	root.add_child(body)

	# 左：条目列表
	var left_panel: PanelContainer = PanelContainer.new()
	left_panel.custom_minimum_size = Vector2(330, 0)
	left_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	body.add_child(left_panel)
	var left_box: VBoxContainer = VBoxContainer.new()
	left_box.add_theme_constant_override("separation", 8)
	left_panel.add_child(left_box)
	_entries_title = UITheme3D.label(I18nManager.t("ui.mod_editor.entries"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	left_box.add_child(_entries_title)
	_search_edit = LineEdit.new()
	UITheme3D.apply_line_edit(_search_edit, Vector2(290, 32))
	_search_edit.placeholder_text = I18nManager.t("ui.mod_editor.search_placeholder")
	_search_edit.text_changed.connect(_on_search_changed)
	left_box.add_child(_search_edit)
	_entry_list = ItemList.new()
	UITheme3D.style_item_list(_entry_list)
	_entry_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_entry_list.custom_minimum_size = Vector2(290, 0)
	_entry_list.item_selected.connect(_on_entry_selected)
	left_box.add_child(_entry_list)

	# 中：属性表单
	var mid_panel: PanelContainer = PanelContainer.new()
	mid_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	body.add_child(mid_panel)
	var mid_box: VBoxContainer = VBoxContainer.new()
	mid_box.add_theme_constant_override("separation", 8)
	mid_panel.add_child(mid_box)
	_form_title = UITheme3D.label(I18nManager.t("ui.mod_editor.fields"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	mid_box.add_child(_form_title)
	_form_scroll = ScrollContainer.new()
	_form_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_form_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	mid_box.add_child(_form_scroll)
	_form_box = VBoxContainer.new()
	_form_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form_box.add_theme_constant_override("separation", 6)
	_form_scroll.add_child(_form_box)

	# 右：实时预览
	var right_panel: PanelContainer = PanelContainer.new()
	right_panel.custom_minimum_size = Vector2(360, 0)
	right_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	body.add_child(right_panel)
	var right_box: VBoxContainer = VBoxContainer.new()
	right_box.add_theme_constant_override("separation", 8)
	right_panel.add_child(right_box)
	_preview_title = UITheme3D.label(I18nManager.t("ui.mod_editor.preview"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	right_box.add_child(_preview_title)
	_preview_name = UITheme3D.label("", UITheme3D.FONT_BODY, UITheme3D.TEXT)
	_preview_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right_box.add_child(_preview_name)
	_preview_icon = ItemIconView.new()
	_preview_icon.custom_minimum_size = Vector2(72, 72)
	_preview_icon.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	right_box.add_child(_preview_icon)
	_preview_model_frame = SubViewportContainer.new()
	_preview_model_frame.stretch = true
	_preview_model_frame.custom_minimum_size = Vector2(320, 220)
	right_box.add_child(_preview_model_frame)
	_build_preview_viewport()
	_status_box = VBoxContainer.new()
	_status_box.add_theme_constant_override("separation", 6)
	right_box.add_child(_status_box)
	_status_summary = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_status_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_box.add_child(_status_summary)
	_status_bar_holder = VBoxContainer.new()
	_status_box.add_child(_status_bar_holder)
	_status_desc = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT)
	_status_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_box.add_child(_status_desc)
	var preview_scroll: ScrollContainer = ScrollContainer.new()
	preview_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_box.add_child(preview_scroll)
	_preview_tip = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT)
	_preview_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_tip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_scroll.add_child(_preview_tip)


func _build_preview_viewport() -> void:
	_preview_viewport = SubViewport.new()
	_preview_viewport.size = Vector2i(320, 220)
	_preview_viewport.own_world_3d = true
	_preview_viewport.transparent_bg = false
	_preview_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_preview_model_frame.add_child(_preview_viewport)
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.075, 0.08, 0.10)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.55, 0.62)
	env.ambient_light_energy = 0.85
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = env
	_preview_viewport.add_child(we)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 35, 0)
	sun.light_energy = 1.4
	sun.shadow_enabled = false
	_preview_viewport.add_child(sun)
	var fill: OmniLight3D = OmniLight3D.new()
	fill.position = Vector3(-1.8, 1.4, 1.8)
	fill.light_energy = 1.0
	fill.omni_range = 8.0
	_preview_viewport.add_child(fill)
	var camera: Camera3D = Camera3D.new()
	camera.fov = 40.0
	camera.near = 0.05
	camera.far = 100.0
	camera.position = Vector3(0.0, 0.55, 2.9)
	camera.current = true
	_preview_viewport.add_child(camera)
	camera.look_at(Vector3(0, 0, 0), Vector3.UP)
	_model_holder = Node3D.new()
	_preview_viewport.add_child(_model_holder)


# ============================================================
# 来源 / 分类 / 列表
# ============================================================
func _source_override_root() -> String:
	if root_override.has(_source_id):
		return str(root_override[_source_id])
	return ""


func _update_header() -> void:
	if _source_label == null:
		return
	if _source_id == "core":
		_source_label.text = I18nManager.t("ui.mod_editor.source_core")
	else:
		var info = ModManager.get_mod_info(_source_id)
		var mod_name: String = str(info.name) if info != null else _source_id
		_source_label.text = I18nManager.t("ui.mod_editor.source_mod", {"name": mod_name, "id": _source_id})


func _refresh_tabs() -> void:
	for cat in _tab_buttons.keys():
		var btn: Button = _tab_buttons[cat] as Button
		btn.text = I18nManager.t(str(ModDataEditor.CATEGORY_LABELS.get(cat, cat)))
		UITheme3D.apply_slot(btn, str(cat) == _category)


func _refresh_entries(keep_entry: Dictionary = {}) -> void:
	_entries = ModDataEditor.list_entries_for_source(_source_id, _category, _source_override_root())
	if keep_entry.is_empty():
		_selected_entry = {}
		_working = {}
	else:
		_selected_entry = keep_entry
	_apply_filter()


func _apply_filter() -> void:
	if _entry_list == null:
		return
	var q: String = _search_edit.text.strip_edges().to_lower() if _search_edit != null else ""
	_filtered.clear()
	for e_v in _entries:
		var e: Dictionary = e_v
		if q.is_empty() or str(e.get("id", "")).to_lower().contains(q) \
				or str(e.get("display_name", "")).to_lower().contains(q):
			_filtered.append(e)
	_entry_list.clear()
	var current_idx: int = -1
	for i in _filtered.size():
		var e2: Dictionary = _filtered[i]
		_entry_list.add_item("%s  [%s]" % [str(e2.get("display_name", "?")), str(e2.get("id", ""))])
		if not _selected_entry.is_empty() and str(e2.get("file_path", "")) == str(_selected_entry.get("file_path", "")) \
				and int(e2.get("array_index", -1)) == int(_selected_entry.get("array_index", -1)):
			current_idx = i
	if current_idx >= 0:
		_entry_list.select(current_idx)
	elif _selected_entry.is_empty():
		if _filtered.is_empty():
			_show_empty_state()
		else:
			_entry_list.select(0)
			_load_entry(_filtered[0])
	else:
		# 当前编辑条目被过滤掉：保留表单内容，不清空未保存修改
		_entry_list.deselect_all()


func _show_empty_state() -> void:
	_selected_entry = {}
	_working = {}
	if _form_box != null:
		_clear_children(_form_box)
		_form_box.add_child(UITheme3D.label(I18nManager.t("ui.mod_editor.empty"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM))
	_refresh_preview(true)


func _on_search_changed(_text: String) -> void:
	_apply_filter()


func _on_tab_pressed(cat: String) -> void:
	if cat == _category:
		return
	_category = cat
	_selected_entry = {}
	_working = {}
	_dirty = false
	_set_status("")
	_refresh_tabs()
	_refresh_entries()


func _on_entry_selected(index: int) -> void:
	if index < 0 or index >= _filtered.size():
		return
	_load_entry(_filtered[index])


func _load_entry(entry: Dictionary) -> void:
	_selected_entry = entry
	_working = (entry.get("data", {}) as Dictionary).duplicate(true) if entry.get("data", null) is Dictionary else {}
	_dirty = false
	_set_status("")
	_build_form()
	_refresh_preview(true)


# ============================================================
# 表单构建（递归 JSON 字段编辑）
# ============================================================
func _field_label(key: String) -> String:
	var ikey: String = "ui.mod_editor.field." + key
	if I18nManager.has_key(ikey):
		return I18nManager.t(ikey)
	return key


func _build_form() -> void:
	if _form_box == null:
		return
	_editor_guard = true
	_clear_children(_form_box)
	if _working.is_empty():
		_form_box.add_child(UITheme3D.label(I18nManager.t("ui.mod_editor.empty"), UITheme3D.FONT_BODY, UITheme3D.TEXT_DIM))
		_editor_guard = false
		return
	var head: Label = UITheme3D.label(
		I18nManager.t("ui.mod_editor.editing", {
			"name": I18nManager.data_display_name(_working, str(_working.get("id", "?"))),
			"file": str(_selected_entry.get("file_path", "")).get_file(),
		}), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	head.clip_text = true
	head.tooltip_text = str(_selected_entry.get("file_path", ""))
	_form_box.add_child(head)
	_build_dict_fields(_form_box, _working, 0)
	_editor_guard = false


func _build_dict_fields(parent: VBoxContainer, dict: Dictionary, depth: int) -> void:
	for key in dict.keys().duplicate():
		_build_field_row(parent, dict, key, depth)
	var add_row: HBoxContainer = HBoxContainer.new()
	add_row.add_theme_constant_override("separation", 6)
	var key_edit: LineEdit = LineEdit.new()
	UITheme3D.apply_line_edit(key_edit, Vector2(150, 28))
	key_edit.placeholder_text = I18nManager.t("ui.mod_editor.key_placeholder")
	add_row.add_child(key_edit)
	var type_opt: OptionButton = OptionButton.new()
	UITheme3D.apply_option_button(type_opt, Vector2(110, 28))
	var type_keys: Array[String] = ["string", "int", "float", "bool", "object", "array"]
	for tk in type_keys:
		type_opt.add_item(I18nManager.t("ui.mod_editor.type." + tk))
	add_row.add_child(type_opt)
	var add_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.mod_editor.add_item"), Vector2(76, 28))
	add_btn.focus_mode = Control.FOCUS_NONE
	add_btn.pressed.connect(_on_add_dict_field.bind(dict, key_edit, type_opt, type_keys))
	add_row.add_child(add_btn)
	parent.add_child(add_row)


func _build_field_row(parent: VBoxContainer, container: Dictionary, key: Variant, depth: int) -> void:
	var value: Variant = container[key]
	var key_str: String = str(key)
	if value is Dictionary:
		var header: HBoxContainer = HBoxContainer.new()
		header.add_theme_constant_override("separation", 6)
		var lbl: Label = UITheme3D.label(_field_label(key_str), UITheme3D.FONT_BODY, UITheme3D.ACCENT)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.add_child(lbl)
		var del: Button = _make_remove_button()
		del.pressed.connect(_on_remove_dict_field.bind(container, key))
		header.add_child(del)
		parent.add_child(header)
		var indented: MarginContainer = _indent_box()
		parent.add_child(indented)
		var box: VBoxContainer = VBoxContainer.new()
		box.add_theme_constant_override("separation", 5)
		indented.add_child(box)
		_build_dict_fields(box, value, depth + 1)
	elif value is Array:
		var arr: Array = value
		var header2: HBoxContainer = HBoxContainer.new()
		header2.add_theme_constant_override("separation", 6)
		var lbl2: Label = UITheme3D.label("%s [%d]" % [_field_label(key_str), arr.size()], UITheme3D.FONT_BODY, UITheme3D.ACCENT)
		lbl2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header2.add_child(lbl2)
		var del2: Button = _make_remove_button()
		del2.pressed.connect(_on_remove_dict_field.bind(container, key))
		header2.add_child(del2)
		parent.add_child(header2)
		var indented2: MarginContainer = _indent_box()
		parent.add_child(indented2)
		var arr_box: VBoxContainer = VBoxContainer.new()
		arr_box.add_theme_constant_override("separation", 5)
		indented2.add_child(arr_box)
		_build_array_items(arr_box, arr, depth + 1)
	else:
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var lbl3: Label = UITheme3D.label(_field_label(key_str), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
		lbl3.custom_minimum_size = Vector2(150, 0)
		lbl3.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lbl3.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl3.tooltip_text = key_str
		row.add_child(lbl3)
		var editor: Control = _make_scalar_editor(container, key, value)
		editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(editor)
		var del3: Button = _make_remove_button()
		del3.pressed.connect(_on_remove_dict_field.bind(container, key))
		row.add_child(del3)
		parent.add_child(row)


func _build_array_items(parent: VBoxContainer, arr: Array, depth: int) -> void:
	for i in arr.size():
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var idx_lbl: Label = UITheme3D.label("[%d]" % i, UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
		idx_lbl.custom_minimum_size = Vector2(34, 0)
		idx_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		idx_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(idx_lbl)
		var value: Variant = arr[i]
		var editor: Control = _make_value_editor(arr, i, value, depth)
		editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(editor)
		var del: Button = _make_remove_button()
		del.pressed.connect(_on_remove_array_item.bind(arr, i))
		row.add_child(del)
		parent.add_child(row)
	var add_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.mod_editor.add_item"), Vector2(76, 26))
	add_btn.focus_mode = Control.FOCUS_NONE
	add_btn.pressed.connect(_on_add_array_item.bind(arr))
	parent.add_child(add_btn)


func _make_value_editor(container: Variant, key: Variant, value: Variant, depth: int) -> Control:
	if value is Dictionary:
		var box: VBoxContainer = VBoxContainer.new()
		box.add_theme_constant_override("separation", 4)
		_build_dict_fields(box, value, depth + 1)
		return box
	if value is Array:
		var box2: VBoxContainer = VBoxContainer.new()
		box2.add_theme_constant_override("separation", 4)
		_build_array_items(box2, value, depth + 1)
		return box2
	return _make_scalar_editor(container, key, value)


func _make_scalar_editor(container: Variant, key: Variant, value: Variant) -> Control:
	if value is bool:
		var cb: CheckBox = CheckBox.new()
		cb.button_pressed = bool(value)
		cb.toggled.connect(_on_bool_changed.bind(container, key))
		return cb
	if value is int or value is float:
		var fval: float = float(value)
		var integral: bool = is_equal_approx(fval, roundf(fval)) and not FLOAT_HINT_KEYS.has(str(key))
		var spin: SpinBox = SpinBox.new()
		spin.min_value = -999999.0
		spin.max_value = 999999.0
		spin.step = 1.0 if integral else 0.01
		spin.allow_greater = true
		spin.allow_lesser = true
		spin.value = fval
		UITheme3D.apply_spin_box(spin, Vector2(180, 28))
		spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spin.value_changed.connect(_on_number_changed.bind(container, key, integral))
		return spin
	var edit: LineEdit = LineEdit.new()
	UITheme3D.apply_line_edit(edit, Vector2(180, 28))
	edit.text = str(value) if value != null else ""
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_changed.connect(_on_text_changed.bind(container, key))
	return edit


func _make_remove_button() -> Button:
	var btn: Button = UITheme3D.ghost_button("×", Vector2(28, 24))
	btn.focus_mode = Control.FOCUS_NONE
	return btn


func _indent_box() -> MarginContainer:
	var mc: MarginContainer = MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 16)
	return mc


# ============================================================
# 表单值回调
# ============================================================
func _on_text_changed(text: String, container: Variant, key: Variant) -> void:
	if _editor_guard:
		return
	container[key] = text
	_on_value_changed(str(key))


func _on_number_changed(value: float, container: Variant, key: Variant, integral: bool) -> void:
	if _editor_guard:
		return
	container[key] = int(roundf(value)) if integral else float(value)
	_on_value_changed(str(key))


func _on_bool_changed(pressed: bool, container: Variant, key: Variant) -> void:
	if _editor_guard:
		return
	container[key] = pressed
	_on_value_changed(str(key))


func _on_remove_dict_field(container: Variant, key: Variant) -> void:
	if _editor_guard:
		return
	if container is Dictionary:
		(container as Dictionary).erase(key)
	_after_structure_changed()


func _on_remove_array_item(arr: Array, index: int) -> void:
	if _editor_guard:
		return
	if index >= 0 and index < arr.size():
		arr.remove_at(index)
	_after_structure_changed()


func _on_add_dict_field(dict: Dictionary, key_edit: LineEdit, type_opt: OptionButton, type_keys: Array[String]) -> void:
	var key: String = key_edit.text.strip_edges()
	if key.is_empty() or dict.has(key):
		return
	var idx: int = clampi(type_opt.selected, 0, type_keys.size() - 1)
	dict[key] = _default_value_for_type(type_keys[idx])
	_after_structure_changed()


func _on_add_array_item(arr: Array) -> void:
	var type_name: String = "string"
	if not arr.is_empty():
		var first: Variant = arr[0]
		if first is Dictionary:
			type_name = "object"
		elif first is Array:
			type_name = "array"
		elif first is bool:
			type_name = "bool"
		elif first is int:
			type_name = "int"
		elif first is float:
			type_name = "float"
	arr.append(_default_value_for_type(type_name))
	_after_structure_changed()


func _default_value_for_type(type_name: String) -> Variant:
	match type_name:
		"int":
			return 0
		"float":
			return 0.0
		"bool":
			return false
		"object":
			return {}
		"array":
			return []
		_:
			return ""


func _after_structure_changed() -> void:
	_mark_dirty()
	_build_form()
	_refresh_preview(false, "")


func _on_value_changed(changed_key: String) -> void:
	_mark_dirty()
	_refresh_preview(false, changed_key)


func _mark_dirty() -> void:
	_dirty = true
	if _status_label != null:
		_status_label.text = I18nManager.t("ui.mod_editor.dirty")
		_status_label.add_theme_color_override("font_color", UITheme3D.ACCENT)


func _set_status(text: String, color: Color = UITheme3D.TEXT_DIM) -> void:
	if _status_label == null:
		return
	_status_label.text = text
	_status_label.add_theme_color_override("font_color", color)


# ============================================================
# 实时预览（图标 / tooltip / 3D 模型 / 属性条）
# ============================================================
func _refresh_preview(force_model: bool = false, changed_key: String = "") -> void:
	if _preview_tip == null:
		return
	if _working.is_empty():
		_preview_name.text = ""
		_preview_tip.text = ""
		_preview_icon.clear()
		_preview_icon.visible = false
		_preview_model_frame.visible = false
		_status_box.visible = false
		return
	match _category:
		"recipes":
			_refresh_recipe_preview()
		"status_attrs":
			_refresh_status_preview()
		_:
			_refresh_item_preview(force_model, changed_key)


func _refresh_item_preview(force_model: bool, changed_key: String) -> void:
	_preview_name.text = I18nManager.data_display_name(_working, "?") + DataRegistry.get_rarity_text(_working)
	_preview_icon.visible = true
	_preview_icon.set_item(_working)
	_preview_tip.text = ItemTooltip.build(_working, [], false)
	_preview_model_frame.visible = true
	_status_box.visible = false
	if force_model or changed_key.is_empty() or MODEL_RELOAD_KEYS.has(changed_key):
		_reload_preview_model()


func _refresh_recipe_preview() -> void:
	var res_v = _working.get("result", null)
	var res: Dictionary = res_v if res_v is Dictionary else {}
	var rid: String = str(res.get("id", ""))
	var rcount: int = maxi(int(res.get("count", 1)), 1)
	var rdata: Dictionary = {}
	if rid != "":
		var dv = DataRegistry.get_item_or_tool(rid)
		if dv is Dictionary and not (dv as Dictionary).is_empty():
			rdata = (dv as Dictionary).duplicate(true)
		rdata["id"] = rid
		rdata["quantity"] = rcount
	_preview_name.text = I18nManager.data_display_name(rdata, rid) if not rdata.is_empty() else str(_working.get("name", "?"))
	_preview_icon.visible = not rdata.is_empty()
	if not rdata.is_empty():
		_preview_icon.set_item(rdata)
	else:
		_preview_icon.clear()
	_preview_model_frame.visible = false
	_status_box.visible = false
	var mat_parts: Array[String] = []
	var mats_v = _working.get("materials", [])
	if mats_v is Array:
		for m_v in (mats_v as Array):
			if not (m_v is Dictionary):
				continue
			var mid: String = str((m_v as Dictionary).get("id", ""))
			var cnt: int = int((m_v as Dictionary).get("count", 1))
			var mdata = DataRegistry.get_item_or_tool(mid)
			var mname: String = I18nManager.data_display_name(mdata, mid) if mdata is Dictionary else mid
			mat_parts.append("%s×%d" % [mname, cnt])
	var mats_text: String = I18nManager.t("ui.mod_editor.recipe_materials", {"materials": ", ".join(mat_parts)})
	var extra: Array[String] = [mats_text]
	if _working.has("craft_time"):
		extra.append(I18nManager.t("ui.mod_editor.recipe_time", {"value": _fmt_num(_working.get("craft_time", 0.0))}))
	if not rdata.is_empty():
		_preview_tip.text = ItemTooltip.build(rdata, extra, true)
	else:
		_preview_tip.text = mats_text


func _refresh_status_preview() -> void:
	_preview_name.text = I18nManager.data_display_name(_working, str(_working.get("id", "?")))
	_preview_icon.visible = false
	_preview_icon.clear()
	_preview_model_frame.visible = false
	_status_box.visible = true
	_preview_tip.text = ""
	var lines: Array[String] = []
	lines.append(I18nManager.t("ui.mod_editor.status_type", {"value": str(_working.get("type", ""))}))
	if _working.has("bind"):
		lines.append(I18nManager.t("ui.mod_editor.status_bind", {"value": str(_working.get("bind", ""))}))
	var min_v: float = float(_working.get("min_value", 0.0))
	var max_v: float = float(_working.get("max_value", 100.0))
	var def_v: float = float(_working.get("default_value", max_v))
	lines.append(I18nManager.t("ui.mod_editor.status_range", {
		"default": _fmt_num(def_v), "min": _fmt_num(min_v), "max": _fmt_num(max_v),
	}))
	_status_summary.text = "\n".join(lines)
	_status_desc.text = I18nManager.data_text(_working, "description")
	_clear_children(_status_bar_holder)
	var col: Color = Color(0.62, 0.56, 0.85)
	var hud_v = _working.get("hud", null)
	if hud_v is Dictionary and str((hud_v as Dictionary).get("color", "")) != "":
		col = Color.from_string(str((hud_v as Dictionary).get("color", "")), col)
	var bar: ProgressBar = UITheme3D.hud_bar(280.0, 18.0, col, maxf(max_v, min_v + 0.001))
	bar.value = clampf(def_v, min_v, max_v)
	_status_bar_holder.add_child(bar)


func _reload_preview_model() -> void:
	if _model_holder == null:
		return
	for c in _model_holder.get_children():
		c.queue_free()
	_preview_model = null
	_model_holder.rotation = Vector3.ZERO
	var path: String = PathResolver.model_path_for_data(_working)
	if path.is_empty():
		return
	var model: Node3D = PathResolver.load_model_for_data(_working)
	if model == null:
		return
	var pivot: Node3D = Node3D.new()
	_model_holder.add_child(pivot)
	pivot.add_child(model)
	var acc: Dictionary = {"min": Vector3(1e9, 1e9, 1e9), "max": Vector3(-1e9, -1e9, -1e9), "found": false}
	_collect_aabb(model, Transform3D.IDENTITY, acc)
	if bool(acc["found"]):
		var min_v: Vector3 = acc["min"]
		var max_v: Vector3 = acc["max"]
		var center: Vector3 = (min_v + max_v) * 0.5
		var sz: Vector3 = max_v - min_v
		var max_dim: float = maxf(sz.x, maxf(sz.y, sz.z))
		var scale_f: float = 1.45 / maxf(max_dim, 0.001)
		model.scale = model.scale * scale_f
		model.position = -center * scale_f
	_preview_model = model


func _collect_aabb(node: Node, xf: Transform3D, acc: Dictionary) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null:
			var aabb: AABB = mi.mesh.get_aabb()
			for corner in [Vector3(aabb.position.x, aabb.position.y, aabb.position.z),
					Vector3(aabb.end.x, aabb.position.y, aabb.position.z),
					Vector3(aabb.position.x, aabb.end.y, aabb.position.z),
					Vector3(aabb.end.x, aabb.end.y, aabb.position.z),
					Vector3(aabb.position.x, aabb.position.y, aabb.end.z),
					Vector3(aabb.end.x, aabb.position.y, aabb.end.z),
					Vector3(aabb.position.x, aabb.end.y, aabb.end.z),
					Vector3(aabb.end.x, aabb.end.y, aabb.end.z)]:
				var p: Vector3 = xf * corner
				var mn: Vector3 = acc["min"]
				var mx: Vector3 = acc["max"]
				acc["min"] = Vector3(minf(mn.x, p.x), minf(mn.y, p.y), minf(mn.z, p.z))
				acc["max"] = Vector3(maxf(mx.x, p.x), maxf(mx.y, p.y), maxf(mx.z, p.z))
				acc["found"] = true
	for c in node.get_children():
		if c is Node3D:
			_collect_aabb(c, xf * (c as Node3D).transform, acc)


func _fmt_num(v: Variant) -> String:
	var f: float = float(v)
	if is_equal_approx(f, roundf(f)):
		return str(int(roundf(f)))
	return str(snappedf(f, 0.01))


# ============================================================
# 保存 / 重载 / 关闭
# ============================================================
func _on_save_pressed() -> void:
	if _working.is_empty() or _selected_entry.is_empty():
		return
	var errors: Array[String] = ModDataEditor.validate_entry(_category, _working)
	if not errors.is_empty():
		var msgs: Array[String] = []
		for code in errors:
			var ek: String = "ui.mod_editor.err." + code
			msgs.append(I18nManager.t(ek) if I18nManager.has_key(ek) else code)
		_set_status(I18nManager.t("ui.mod_editor.validation_failed", {"errors": "；".join(msgs)}), UITheme3D.DANGER)
		return
	var res: Dictionary = ModDataEditor.save_entry(_selected_entry, _working)
	if not bool(res.get("ok", false)):
		_set_status(I18nManager.t("ui.mod_editor.save_failed", {"error": str(res.get("error", ""))}), UITheme3D.DANGER)
		return
	_selected_entry["data"] = _working.duplicate(true)
	_selected_entry["id"] = str(_working.get("id", _selected_entry.get("id", "")))
	_selected_entry["display_name"] = I18nManager.data_display_name(_working, str(_selected_entry.get("id", "")))
	_dirty = false
	_set_status(I18nManager.t("ui.mod_editor.saved", {"path": str(res.get("path", ""))}), UITheme3D.SUCCESS)
	_refresh_entries(_selected_entry)


func _on_reload_pressed() -> void:
	if _selected_entry.is_empty():
		return
	var fresh: Dictionary = ModDataEditor.read_entry_data(_selected_entry)
	if fresh.is_empty():
		return
	_selected_entry["data"] = fresh.duplicate(true)
	_working = fresh.duplicate(true)
	_dirty = false
	_build_form()
	_refresh_preview(true)
	_set_status("")


func _on_close_pressed() -> void:
	visible = false
	closed.emit()


# ============================================================
# 工具
# ============================================================
func _clear_children(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()

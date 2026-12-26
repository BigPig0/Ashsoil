extends CanvasLayer
class_name CraftingUI3D
## 制作面板（上半屏 20 列网格 + 分类页签）
##
## - 与背包同时打开（Main3D 控制），面板在上半屏，背包贴底栏
## - 配方按附近制作站过滤（随身 basic 永远可用；超出范围隐藏）
## - 页签：全部 + 各 recipe_type + 修复（有可修复装备时）
## - 点击可制作格子制作 1 个；修复页点击装备消耗材料修复

signal closed

const CELL_SIZE: float = 56.0
const GRID_COLS: int = 20

var player: Player3D = null
var _panel: PanelContainer = null
var _title: Label = null
var _station_label: Label = null
var _toast_label: Label = null
var _tab_row: HBoxContainer = null
var _tab_buttons: Dictionary = {}
var _current_tab: String = "all"
var _scroll: ScrollContainer = null
var _grid: GridContainer = null
var _station_provider: Callable = Callable()
var _toast_timer: float = 0.0
var _recipes: Array = []
var _repairs: Array = []
var _available_types: Array = []


func setup(p_player: Player3D, p_station_provider: Callable = Callable()) -> void:
	player = p_player
	_station_provider = p_station_provider


func _ready() -> void:
	layer = 4
	_build_ui()
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	if _title != null:
		_title.text = I18nManager.t("ui.craft.title")
		_toast_label.text = ""
	_build_tabs()
	refresh()


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "CraftPanel"
	_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	# 上半屏居中：与背包（下半屏）上下分区
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 0.0
	_panel.offset_left = -620.0
	_panel.offset_right = 620.0
	_panel.offset_top = 16.0
	_panel.offset_bottom = 486.0
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)

	var title_row: HBoxContainer = HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 12)
	vbox.add_child(title_row)
	_title = UITheme3D.label(I18nManager.t("ui.craft.title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	title_row.add_child(_title)
	_station_label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_station_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_row.add_child(_station_label)
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(spacer)
	var close_btn: Button = UITheme3D.ghost_button("X", Vector2(36, 30))
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(close)
	title_row.add_child(close_btn)

	var tab_scroll: ScrollContainer = ScrollContainer.new()
	tab_scroll.name = "CraftTabScroll"
	tab_scroll.custom_minimum_size = Vector2(0, 36)
	tab_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	tab_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(tab_scroll)
	_tab_row = HBoxContainer.new()
	_tab_row.add_theme_constant_override("separation", 4)
	tab_scroll.add_child(_tab_row)

	_toast_label = UITheme3D.label("", UITheme3D.FONT_SMALL, Color(0.65, 1.0, 0.65))
	vbox.add_child(_toast_label)

	var scroll_holder: Control = Control.new()
	scroll_holder.name = "CraftScrollHolder"
	scroll_holder.custom_minimum_size = Vector2(CELL_SIZE * GRID_COLS + 4.0 * (GRID_COLS - 1), 344)
	vbox.add_child(scroll_holder)
	_scroll = ScrollContainer.new()
	_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll_holder.add_child(_scroll)
	_grid = GridContainer.new()
	_grid.name = "CraftGrid"
	_grid.columns = GRID_COLS
	_grid.add_theme_constant_override("h_separation", 4)
	_grid.add_theme_constant_override("v_separation", 4)
	_scroll.add_child(_grid)


func open() -> void:
	visible = true
	refresh()


func close() -> void:
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func refresh() -> void:
	## 收集全部配方（未解锁制作站的配方置灰展示，避免内容“找不到”）+ 修复项，构建页签与网格
	_available_types = _available_recipe_types()
	_recipes.clear()
	var recipes: Array = DataRegistry.get_all("recipes")
	for recipe in recipes:
		if not (recipe is Dictionary) or (recipe as Dictionary).is_empty():
			continue
		# 去重：产出建筑的配方由建造面板统一处理，避免制造/建筑重复出现
		var result_v = (recipe as Dictionary).get("result", {})
		var result_id: String = str((result_v as Dictionary).get("id", "")) if result_v is Dictionary else ""
		if result_id.begins_with("building."):
			continue
		var building_check = DataRegistry.get_data("buildings", result_id)
		if building_check is Dictionary and not (building_check as Dictionary).is_empty():
			continue
		_recipes.append(recipe)
	_repairs = player.get_repair_options()
	if _station_label != null:
		_station_label.text = I18nManager.t("ui.craft.stations", {"stations": _station_names(_available_types)})
	_build_tabs()
	_rebuild_grid()


func _build_tabs() -> void:
	if _tab_row == null:
		return
	for child in _tab_row.get_children():
		child.queue_free()
	_tab_buttons.clear()
	# 可用 recipe_type 集合（保持稳定顺序）
	var types: Array = []
	for recipe in _recipes:
		var rt: String = str((recipe as Dictionary).get("recipe_type", ""))
		if rt != "" and not types.has(rt):
			types.append(rt)
	types.sort_custom(func(a, b): return _recipe_type_order(str(a)) < _recipe_type_order(str(b)))
	var tabs: Array = [["all", I18nManager.t("ui.craft.tab.all")]]
	for rt in types:
		var rt_data = DataRegistry.get_data("recipe_types", str(rt))
		var label_text: String = str(rt)
		if rt_data is Dictionary:
			label_text = I18nManager.data_display_name(rt_data as Dictionary, str(rt))
		tabs.append([str(rt), label_text])
	if not _repairs.is_empty():
		tabs.append(["repair", I18nManager.t("ui.craft.tab.repair")])
	var valid_tabs: Array = []
	for tab in tabs:
		valid_tabs.append(str(tab[0]))
	if not valid_tabs.has(_current_tab):
		_current_tab = "all"
	for tab in tabs:
		var btn: Button = UITheme3D.ghost_button(str(tab[1]), Vector2(96, 30))
		btn.focus_mode = Control.FOCUS_NONE
		btn.toggle_mode = true
		btn.button_pressed = str(tab[0]) == _current_tab
		btn.pressed.connect(_on_tab_pressed.bind(str(tab[0])))
		_tab_row.add_child(btn)
		_tab_buttons[str(tab[0])] = btn


func _on_tab_pressed(tab: String) -> void:
	_current_tab = tab
	for key in _tab_buttons.keys():
		(_tab_buttons[key] as Button).button_pressed = (key == tab)
	_rebuild_grid()


func _rebuild_grid() -> void:
	if _grid == null:
		return
	for child in _grid.get_children():
		child.queue_free()
	if _current_tab == "repair":
		for option in _repairs:
			if not (option is Dictionary):
				continue
			_grid.add_child(_make_repair_cell(option))
		return
	for recipe in _recipes:
		if not (recipe is Dictionary):
			continue
		if _current_tab != "all" and str((recipe as Dictionary).get("recipe_type", "")) != _current_tab:
			continue
		_grid.add_child(_make_recipe_cell(recipe))


func _recipe_type_order(recipe_type: String) -> int:
	var rt = DataRegistry.get_data("recipe_types", recipe_type)
	if rt is Dictionary and not (rt as Dictionary).is_empty():
		return int((rt as Dictionary).get("order", 999))
	return 999


func _recipe_type_name(recipe_type: String) -> String:
	var rt = DataRegistry.get_data("recipe_types", recipe_type)
	if rt is Dictionary and not (rt as Dictionary).is_empty():
		return I18nManager.data_display_name(rt as Dictionary, recipe_type)
	return recipe_type


func _make_recipe_cell(recipe: Dictionary) -> Button:
	var result: Dictionary = recipe.get("result", {})
	var result_id: String = str(result.get("id", ""))
	var item = DataRegistry.get_item_or_tool(result_id)
	var display_data: Dictionary = item if item is Dictionary and not (item as Dictionary).is_empty() else recipe
	var display_name: String = I18nManager.data_display_name(display_data, result_id)
	var recipe_type: String = str(recipe.get("recipe_type", ""))
	var locked_station: bool = recipe_type != "" and not _available_types.has(recipe_type)
	var has_materials: bool = GameManager.is_creative() or player.has_materials(recipe.get("materials", []))
	var can: bool = has_materials and not locked_station
	var action_text: String = I18nManager.t("ui.craft.craft") if can else (
		I18nManager.t("ui.craft.need_station", {"station": _recipe_type_name(recipe_type)}) if locked_station
		else I18nManager.t("ui.craft.missing"))
	var btn: Button = _make_grid_cell(display_data, result_id, display_name, "")
	btn.disabled = not can
	btn.tooltip_text = "%s ×%d\n%s\n%s" % [
		display_name, int(result.get("count", 1)),
		_materials_text(recipe.get("materials", [])),
		action_text,
	]
	btn.pressed.connect(_on_craft_pressed.bind(recipe))
	btn.modulate = Color(1, 1, 1, 1) if can else Color(0.5, 0.5, 0.55, 0.75)
	return btn


func _make_grid_cell(display_data: Dictionary, item_id: String, display_name: String, sub_text: String) -> Button:
	var btn: Button = Button.new()
	btn.custom_minimum_size = Vector2(CELL_SIZE, CELL_SIZE)
	btn.size = Vector2(CELL_SIZE, CELL_SIZE)
	btn.focus_mode = Control.FOCUS_NONE
	UITheme3D.apply_slot(btn, false)
	var icon: ItemIconView = ItemIconView.new()
	icon.name = "Icon"
	icon.position = Vector2(6, 4)
	icon.size = Vector2(CELL_SIZE - 12, CELL_SIZE - 20)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if item_id != "" and not display_data.is_empty():
		icon.set_item(display_data)
	btn.add_child(icon)
	var label: Label = UITheme3D.label(sub_text if sub_text != "" else display_name.substr(0, 5), 10, UITheme3D.TEXT_DIM)
	label.position = Vector2(2, CELL_SIZE - 16)
	label.size = Vector2(CELL_SIZE - 4, 14)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(label)
	return btn


func _make_repair_cell(option: Dictionary) -> Button:
	var item_id: String = str(option.get("item_id", ""))
	var item = DataRegistry.get_item_or_tool(item_id)
	var display_data: Dictionary = item if item is Dictionary and not (item as Dictionary).is_empty() else option
	var display_name: String = I18nManager.data_display_name(display_data, item_id)
	var material: String = _material_name(str(option.get("repair_material", "")))
	var count: int = int(option.get("repair_material_count", 1))
	var can: bool = player.has_materials([{"id": str(option.get("repair_material", "")), "count": count}])
	var btn: Button = _make_grid_cell(display_data, item_id, display_name, I18nManager.t("ui.craft.repair"))
	btn.disabled = not can
	btn.tooltip_text = "%s %d/%d\n%s" % [
		display_name, int(option.get("durability", 0)), int(option.get("max_durability", 0)),
		I18nManager.t("ui.craft.repair_line", {
			"name": display_name, "current": int(option.get("durability", 0)),
			"max": int(option.get("max_durability", 0)), "amount": int(option.get("repair_amount", 0)),
			"material": material, "count": count,
		}),
	]
	btn.pressed.connect(_on_repair_pressed.bind(option))
	btn.modulate = Color(1, 1, 1, 1) if can else Color(0.5, 0.5, 0.55, 0.75)
	return btn


func _available_recipe_types() -> Array:
	if _station_provider.is_valid():
		var result = _station_provider.call()
		if result is Array:
			return result
	return ["recipe_type.basic"]


func _station_names(available: Array) -> String:
	var names: PackedStringArray = PackedStringArray()
	for recipe_type_id in available:
		var rt = DataRegistry.get_data("recipe_types", str(recipe_type_id))
		if rt is Dictionary:
			names.append(I18nManager.data_display_name(rt as Dictionary, str(recipe_type_id)))
	return I18nManager.t("game.list_separator").join(names) if names.size() > 0 else I18nManager.t("ui.craft.portable_station")


func _material_name(item_id: String) -> String:
	var item = DataRegistry.get_item_or_tool(item_id)
	if item is Dictionary and not (item as Dictionary).is_empty():
		return I18nManager.data_display_name(item as Dictionary, item_id)
	return item_id


func _materials_text(materials: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for m in materials:
		var item = DataRegistry.get_item_or_tool(str(m.get("id", "")))
		var item_name: String = str(m.get("id", ""))
		if item is Dictionary and not (item as Dictionary).is_empty():
			item_name = I18nManager.data_display_name(item as Dictionary, str(m.get("id", "")))
		parts.append("%s×%d" % [item_name, int(m.get("count", 1))])
	return " ".join(parts)


func _on_craft_pressed(recipe: Dictionary) -> void:
	var materials: Array = recipe.get("materials", [])
	var result: Dictionary = recipe.get("result", {})
	if not GameManager.is_creative() and not player.has_materials(materials):
		return
	if not player.try_spend_stamina_action("craft_cost"):
		return
	if not GameManager.is_creative():
		player.consume_materials(materials)
	player.add_item(str(result.get("id", "")), int(result.get("count", 1)))
	_show_crafted_toast(recipe)
	refresh()


func _on_repair_pressed(option: Dictionary) -> void:
	if not player.can_afford_stamina_action("repair_cost"):
		player.try_spend_stamina_action("repair_cost")
		return
	if not player.repair_item(option):
		return
	player.try_spend_stamina_action("repair_cost")
	_show_toast_line(I18nManager.t("ui.craft.repaired", {"name": I18nManager.data_display_name(option, "?")}))
	refresh()


func _show_crafted_toast(recipe: Dictionary) -> void:
	var result: Dictionary = recipe.get("result", {})
	var item = DataRegistry.get_item_or_tool(str(result.get("id", "")))
	var item_name: String = I18nManager.data_display_name(recipe, "?")
	if item is Dictionary and not (item as Dictionary).is_empty():
		item_name = I18nManager.data_display_name(item as Dictionary, item_name)
	_show_toast_line(I18nManager.t("ui.craft.crafted", {"name": item_name, "count": int(result.get("count", 1))}))


func _show_toast_line(text: String) -> void:
	if _toast_label != null:
		_toast_label.text = text
		_toast_timer = 2.0

func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0 and _toast_label != null:
			_toast_label.text = ""

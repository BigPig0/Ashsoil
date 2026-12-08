extends CanvasLayer
class_name CraftingUI3D
## 3D 制作面板（Phase 5 后期；内容体系 §9.2 分层制作 + §4.4 修复）
##
## C 键随处打开：面板按玩家附近 3.5m 内制作站过滤配方（随身制作/basic 永远可用；超出范围的配方隐藏）
## 修复区：装备/快捷栏/背包中耐久未满的工具与防具，消耗同材质材料×1 → 恢复 25% 耐久

signal closed

var player: Player3D = null
var _panel: PanelContainer = null
var _title: Label = null
var _list_box: VBoxContainer = null
var _scroll: ScrollContainer = null
var _station_provider: Callable = Callable()


func setup(p_player: Player3D, p_station_provider: Callable = Callable()) -> void:
	player = p_player
	_station_provider = p_station_provider


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.name = "CraftPanel"
	# 右侧（2D 布局基准：制造面板在屏幕右下）
	_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	_panel.position = Vector2(1420, 320)
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)
	_title = UITheme3D.label(I18nManager.t("ui.craft.title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	vbox.add_child(_title)
	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(420, 420)
	vbox.add_child(_scroll)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_list_box)
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	if visible:
		refresh()


func open() -> void:
	visible = true
	refresh()


func close() -> void:
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func refresh() -> void:
	for child in _list_box.get_children():
		child.queue_free()
	var available: Array = _available_recipe_types()
	if _title != null:
		_title.text = I18nManager.t("ui.craft.title_stations", {"stations": _station_names(available)})
	# 配方区：按可用制作站过滤（basic 随处可用）
	var recipes: Array = DataRegistry.get_all("recipes")
	for recipe in recipes:
		if not (recipe is Dictionary) or recipe.is_empty():
			continue
		var recipe_type: String = str((recipe as Dictionary).get("recipe_type", ""))
		if recipe_type != "" and not available.has(recipe_type):
			continue
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		_list_box.add_child(row)
		var info: Label = Label.new()
		info.custom_minimum_size = Vector2(250, 0)
		info.text = I18nManager.t("ui.craft.recipe_line", {
			"name": I18nManager.data_display_name(recipe as Dictionary, "?"),
			"materials": _format_materials((recipe as Dictionary).get("materials", [])),
		})
		info.add_theme_font_size_override("font_size", 14)
		row.add_child(info)
		var can: bool = GameManager.is_creative() or player.has_materials((recipe as Dictionary).get("materials", []))
		var btn: Button = Button.new()
		btn.text = I18nManager.t("ui.craft.craft") if can else I18nManager.t("ui.craft.missing")
		btn.disabled = not can
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_craft_pressed.bind(recipe))
		row.add_child(btn)
	# 修复区（内容体系 §4.4 / §6.1）
	var repairs: Array = player.get_repair_options()
	if not repairs.is_empty():
		var divider: Label = Label.new()
		divider.text = I18nManager.t("ui.craft.repair_divider")
		divider.add_theme_font_size_override("font_size", 14)
		divider.modulate = Color(0.85, 0.8, 0.65)
		_list_box.add_child(divider)
		for option in repairs:
			if not (option is Dictionary):
				continue
			var row2: HBoxContainer = HBoxContainer.new()
			row2.add_theme_constant_override("separation", 10)
			_list_box.add_child(row2)
			var info2: Label = Label.new()
			info2.custom_minimum_size = Vector2(250, 0)
			info2.text = I18nManager.t("ui.craft.repair_line", {
				"name": I18nManager.data_display_name(option as Dictionary, "?"),
				"current": int((option as Dictionary).get("durability", 0)),
				"max": int((option as Dictionary).get("max_durability", 0)),
				"amount": int((option as Dictionary).get("repair_amount", 0)),
				"material": _material_name(str((option as Dictionary).get("repair_material", ""))),
				"count": int((option as Dictionary).get("repair_material_count", 1)),
			})
			info2.add_theme_font_size_override("font_size", 14)
			row2.add_child(info2)
			var can_repair: bool = player.has_materials([{
				"id": str((option as Dictionary).get("repair_material", "")),
				"count": int((option as Dictionary).get("repair_material_count", 1)),
			}])
			var repair_btn: Button = Button.new()
			repair_btn.text = I18nManager.t("ui.craft.repair") if can_repair else I18nManager.t("ui.craft.missing")
			repair_btn.disabled = not can_repair
			repair_btn.focus_mode = Control.FOCUS_NONE
			repair_btn.pressed.connect(_on_repair_pressed.bind(option))
			row2.add_child(repair_btn)


func _available_recipe_types() -> Array:
	## 可用制作站：Main3D 注入附近建筑判定；未注入时退回随身制作（basic）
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
	var item = DataRegistry.get_item(item_id)
	if item is Dictionary:
		return I18nManager.data_display_name(item as Dictionary, item_id)
	return item_id


func _format_materials(materials: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for m in materials:
		var item = DataRegistry.get_item(str(m.get("id", "")))
		var item_name: String = str(m.get("id", ""))
		if item is Dictionary:
			item_name = I18nManager.data_display_name(item, str(m.get("id", "")))
		parts.append("%s×%d" % [item_name, int(m.get("count", 1))])
	return " ".join(parts)


func _on_craft_pressed(recipe: Dictionary) -> void:
	var materials: Array = recipe.get("materials", [])
	var result: Dictionary = recipe.get("result", {})
	# 创造模式：不校验/不消耗材料（§12.4 无限资源）
	if not GameManager.is_creative():
		if not player.has_materials(materials):
			return
		player.consume_materials(materials)
	player.add_item(str(result.get("id", "")), int(result.get("count", 1)))
	_show_crafted_toast(recipe)
	refresh()


func _on_repair_pressed(option: Dictionary) -> void:
	if not player.repair_item(option):
		return
	_show_toast_line(I18nManager.t("ui.craft.repaired", {"name": I18nManager.data_display_name(option, "?")}))
	refresh()


func _show_crafted_toast(recipe: Dictionary) -> void:
	var result: Dictionary = recipe.get("result", {})
	var item = DataRegistry.get_item(str(result.get("id", "")))
	var item_name: String = I18nManager.data_display_name(recipe, "?")
	if item is Dictionary:
		item_name = I18nManager.data_display_name(item, item_name)
	_show_toast_line(I18nManager.t("ui.craft.crafted", {"name": item_name, "count": int(result.get("count", 1))}))


func _show_toast_line(text: String) -> void:
	var toast_label: Label = Label.new()
	toast_label.text = text
	toast_label.add_theme_font_size_override("font_size", 14)
	toast_label.modulate = Color(0.6, 1, 0.6)
	_list_box.add_child(toast_label)

extends CanvasLayer
class_name CraftingUI3D
## 3D 制作面板（Phase 5 后期，对齐 2D 分层制作：T2+ 需工作台 3 格内——内容体系 §制作站体系）
##
## C 键：靠近工作台列出全部配方，材料校验 → 制作 → 产物入包

signal closed

var player: Player3D = null
var _panel: PanelContainer = null
var _list_box: VBoxContainer = null
var _scroll: ScrollContainer = null


func setup(p_player: Player3D) -> void:
	player = p_player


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
	var title: Label = UITheme3D.label("制作（工作台 · C/Esc 关闭）", UITheme3D.FONT_H2, UITheme3D.ACCENT)
	vbox.add_child(title)
	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(420, 420)
	vbox.add_child(_scroll)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_list_box)
	visible = false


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
	var recipes: Array = DataRegistry.get_all("recipes")
	for recipe in recipes:
		if not (recipe is Dictionary) or recipe.is_empty():
			continue
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		_list_box.add_child(row)
		var info: Label = Label.new()
		info.custom_minimum_size = Vector2(250, 0)
		info.text = "%s\n  材料：%s" % [
			str(recipe.get("name", "?")),
			_format_materials(recipe.get("materials", [])),
		]
		info.add_theme_font_size_override("font_size", 14)
		row.add_child(info)
		var can: bool = player.has_materials(recipe.get("materials", []))
		var btn: Button = Button.new()
		btn.text = "制作" if can else "材料不足"
		btn.disabled = not can
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_craft_pressed.bind(recipe))
		row.add_child(btn)


func _format_materials(materials: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for m in materials:
		var item = DataRegistry.get_item(str(m.get("id", "")))
		var item_name: String = str(m.get("id", ""))
		if item is Dictionary:
			item_name = str(item.get("name", m.get("id")))
		parts.append("%s×%d" % [item_name, int(m.get("count", 1))])
	return " ".join(parts)


func _on_craft_pressed(recipe: Dictionary) -> void:
	var materials: Array = recipe.get("materials", [])
	var result: Dictionary = recipe.get("result", {})
	if not player.has_materials(materials):
		return
	player.consume_materials(materials)
	player.add_item(str(result.get("id", "")), int(result.get("count", 1)))
	_show_crafted_toast(recipe)
	refresh()


func _show_crafted_toast(recipe: Dictionary) -> void:
	var toast_label: Label = Label.new()
	var result: Dictionary = recipe.get("result", {})
	var item = DataRegistry.get_item(str(result.get("id", "")))
	var item_name: String = str(recipe.get("name", "?"))
	if item is Dictionary:
		item_name = str(item.get("name", item_name))
	toast_label.text = "✓ 制作 %s ×%d" % [item_name, int(result.get("count", 1))]
	toast_label.add_theme_font_size_override("font_size", 14)
	toast_label.modulate = Color(0.6, 1, 0.6)
	_list_box.add_child(toast_label)

extends CanvasLayer
class_name InventoryUI3D
## 3D 背包面板（2D 布局基准：居中，标题"背包"+说明+X，分页 全部/武器/技能/工具/食物，整理，10×10 网格 + 快捷栏行）
##
## 交互（对齐 2D）：
## - 左键按下拾起整组（拖动），松开在目标格放下/交换；幽灵图标跟随鼠标
## - 右键点一下选中一个（可多次点选指定数量），左键放下
## - 物品显示图标 + 数量；分页过滤为原位灰化（不移位）

signal closed

const CELL_SIZE: float = 64.0
const GRID_COLS: int = 10

## 分页定义（对齐 2D InventoryUI：全部/武器/技能/工具/食物）
const TABS: Array = [
	["all", "全部"], ["weapon", "武器"], ["skill", "技能"], ["tool", "工具"], ["food", "食物"],
]

var player: Player3D = null
var _panel: PanelContainer = null
var _grid: GridContainer = null
var _hotbar_row: HBoxContainer = null
var _cells: Array = []			# 背包格按钮
var _hotbar_cells: Array = []	# 快捷栏按钮
var _tab_buttons: Dictionary = {}
var _current_tab: String = "all"
var _held_item: Dictionary = {}
var _ghost: TextureRect = null
var _info_label: Label = null


func setup(p_player: Player3D) -> void:
	player = p_player


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.name = "InventoryPanel"
	# 居中（2D 布局基准：背包在屏幕中央）
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.position.y = 110
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_panel.add_child(vbox)

	# 标题行：背包 + 说明 + X
	var title_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(title_row)
	var title: Label = Label.new()
	title.text = "背包"
	title.add_theme_font_size_override("font_size", 22)
	title_row.add_child(title)
	var caption: Label = Label.new()
	caption.text = "主动技能与物品一样可直接存入背包/快捷栏"
	caption.add_theme_font_size_override("font_size", 13)
	caption.modulate = Color(0.75, 0.78, 0.85)
	caption.custom_minimum_size = Vector2(360, 0)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_row.add_child(caption)
	var spacer: Control = Control.new()
	spacer.custom_minimum_size = Vector2(40, 0)
	title_row.add_child(spacer)
	var close_btn: Button = Button.new()
	close_btn.text = "X"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(close)
	title_row.add_child(close_btn)

	# 分页行：全部/武器/技能/工具/食物 + 整理（右）
	var tabs_row: HBoxContainer = HBoxContainer.new()
	tabs_row.add_theme_constant_override("separation", 4)
	vbox.add_child(tabs_row)
	for tab in TABS:
		var btn: Button = Button.new()
		btn.text = tab[1]
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.button_pressed = (tab[0] == _current_tab)
		btn.pressed.connect(_on_tab_pressed.bind(tab[0]))
		tabs_row.add_child(btn)
		_tab_buttons[tab[0]] = btn
	var tabs_spacer: Control = Control.new()
	tabs_spacer.custom_minimum_size = Vector2(120, 0)
	tabs_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs_row.add_child(tabs_spacer)
	var sort_btn: Button = Button.new()
	sort_btn.text = "整理"
	sort_btn.focus_mode = Control.FOCUS_NONE
	sort_btn.pressed.connect(_on_sort_pressed)
	tabs_row.add_child(sort_btn)

	# 快捷栏行（0-9）
	var hotbar_title: Label = Label.new()
	hotbar_title.text = "快捷栏（数字键 1~0 使用）"
	hotbar_title.add_theme_font_size_override("font_size", 13)
	vbox.add_child(hotbar_title)
	_hotbar_row = HBoxContainer.new()
	_hotbar_row.add_theme_constant_override("separation", 4)
	vbox.add_child(_hotbar_row)
	for i in 10:
		var cell: Button = _make_cell()
		cell.gui_input.connect(_on_cell_gui_input.bind(i, true))
		_hotbar_row.add_child(cell)
		_hotbar_cells.append(cell)

	# 背包 10×10 网格
	_grid = GridContainer.new()
	_grid.columns = GRID_COLS
	_grid.add_theme_constant_override("h_separation", 4)
	_grid.add_theme_constant_override("v_separation", 4)
	vbox.add_child(_grid)
	for i in 100:
		var cell: Button = _make_cell()
		cell.gui_input.connect(_on_cell_gui_input.bind(i, false))
		_grid.add_child(cell)
		_cells.append(cell)

	_info_label = Label.new()
	_info_label.add_theme_font_size_override("font_size", 13)
	vbox.add_child(_info_label)

	# 拖动幽灵图标
	_ghost = TextureRect.new()
	_ghost.size = Vector2(40, 40)
	_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.visible = false
	add_child(_ghost)
	visible = false


func _make_cell() -> Button:
	var cell: Button = Button.new()
	cell.custom_minimum_size = Vector2(CELL_SIZE, CELL_SIZE)
	cell.focus_mode = Control.FOCUS_NONE
	cell.clip_text = false
	var icon_rect: TextureRect = TextureRect.new()
	icon_rect.name = "Icon"
	icon_rect.size = Vector2(44, 44)
	icon_rect.position = Vector2(10, 4)
	icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(icon_rect)
	var qty_label: Label = Label.new()
	qty_label.name = "Qty"
	qty_label.position = Vector2(CELL_SIZE - 30, CELL_SIZE - 22)
	qty_label.add_theme_font_size_override("font_size", 13)
	qty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(qty_label)
	return cell


# ---------- 分页 / 整理 ----------

func _on_tab_pressed(tab: String) -> void:
	_current_tab = tab
	_refresh_tab_buttons()
	refresh()


func _refresh_tab_buttons() -> void:
	for tab in _tab_buttons.keys():
		(_tab_buttons[tab] as Button).button_pressed = (tab == _current_tab)


func _on_sort_pressed() -> void:
	player.inv.sort_inventory()
	refresh()


func _matches_tab(item: Dictionary) -> bool:
	match _current_tab:
		"weapon":
			return str(item.get("category", "")) == "weapon"
		"skill":
			return str(item.get("category", "")) == "skill"
		"tool":
			return str(item.get("category", "")) == "tool"
		"food":
			return str(item.get("category", "")) == "food"
		_:
			return true


# ---------- 点击/拖动交互（对齐 2D：左键整组拖动，右键单选） ----------

func _on_cell_gui_input(event: InputEvent, slot: int, from_hotbar: bool) -> void:
	## 格子鼠标事件（对齐 2D）：左键按下拾起整组拖动 / 左键松开放下交换 / 右键单选一个
	if player == null or not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event
	var arr: Array = player.inv.hotbar if from_hotbar else player.inv.inventory
	if slot < 0 or slot >= arr.size():
		return
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			# 左键按下：无持物 → 拾起整组开始拖动
			if _held_item.is_empty():
				var picked: Dictionary = player.inv.pickup_slot(slot, from_hotbar)
				if not picked.is_empty():
					_held_item = picked
					_update_ghost()
			refresh()
		else:
			# 左键松开（拖到目标格）：放下/交换
			if not _held_item.is_empty():
				var previous: Dictionary = player.inv.place_slot(_held_item, slot, from_hotbar)
				_held_item = previous
				_update_ghost()
				refresh()
	elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		_on_cell_right(slot, from_hotbar)


func _on_cell_right(slot: int, from_hotbar: bool) -> void:
	## 右键点一下：无持物 → 选中一个到手上；持同物 → 放回一个（可多次点选指定数量）
	if player == null:
		return
	var arr: Array = player.inv.hotbar if from_hotbar else player.inv.inventory
	if slot < 0 or slot >= arr.size():
		return
	var cell_item = arr[slot]
	if _held_item.is_empty():
		if cell_item is Dictionary and int(cell_item.get("quantity", 1)) > 1:
			# 多于 1：拆 1 个到手上
			cell_item["quantity"] = int(cell_item.get("quantity", 1)) - 1
			_held_item = (cell_item as Dictionary).duplicate(true)
			_held_item["quantity"] = 1
			player.inv.changed()
		elif cell_item is Dictionary:
			_held_item = player.inv.pickup_slot(slot, from_hotbar)
	elif cell_item is Dictionary and str(cell_item.get("id", "")) == str(_held_item.get("id", "")):
		# 同物：手上放回 1 个（受堆叠上限约束）
		var max_stack: int = int(cell_item.get("max_stack", 99))
		if int(cell_item.get("quantity", 1)) < max_stack:
			cell_item["quantity"] = int(cell_item.get("quantity", 1)) + 1
			_held_item["quantity"] = int(_held_item.get("quantity", 1)) - 1
			if int(_held_item.get("quantity", 0)) <= 0:
				_held_item = {}
			player.inv.changed()
	else:
		# 不同物：整组交换
		var previous: Dictionary = player.inv.place_slot(_held_item, slot, from_hotbar)
		_held_item = previous
	_update_ghost()
	refresh()


func _update_ghost() -> void:
	if _held_item.is_empty():
		_ghost.visible = false
		return
	_ghost.texture = AssetsPaths.get_icon_or_default(str(_held_item.get("id", "")))
	_ghost.visible = true


func _process(_delta: float) -> void:
	## 幽灵图标跟随鼠标
	if _ghost != null and _ghost.visible:
		_ghost.position = get_viewport().get_mouse_position() + Vector2(8, 8)


func open() -> void:
	visible = true
	refresh()


func close() -> void:
	## 关闭时持物放回背包（防物品丢失）
	if not _held_item.is_empty():
		player.inv.store_item(_held_item)
		_held_item = {}
		_update_ghost()
	refresh()
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func refresh() -> void:
	if player == null:
		return
	for i in _cells.size():
		_refresh_cell(_cells[i], player.inv.inventory[i], _matches_tab(player.inv.inventory[i] if player.inv.inventory[i] is Dictionary else {}))
	for i in _hotbar_cells.size():
		_refresh_cell(_hotbar_cells[i], player.inv.hotbar[i], true)
		(_hotbar_cells[i] as Button).self_modulate = Color(0.7, 1.0, 0.7, 1) if i == player.inv.hotbar_index else Color(1, 1, 1, 1)
	if _held_item.is_empty():
		_info_label.text = "左键拖动整组 / 右键点选一个 / 分页过滤"
	else:
		_info_label.text = "手持：%s ×%d（左键放下，右键点同类格放回一个）" % [str(_held_item.get("name", "?")), int(_held_item.get("quantity", 1))]


func _refresh_cell(btn: Button, item, match_tab: bool) -> void:
	var icon_rect: TextureRect = btn.get_node("Icon") as TextureRect
	var qty_label: Label = btn.get_node("Qty") as Label
	if item is Dictionary and int(item.get("quantity", 0)) > 0:
		btn.tooltip_text = "%s ×%d" % [str(item.get("name", "?")), int(item.get("quantity", 1))]
		icon_rect.texture = AssetsPaths.get_icon_or_default(str(item.get("id", "")))
		qty_label.text = "×%d" % int(item.get("quantity", 1)) if int(item.get("quantity", 1)) > 1 else ""
		# 分页过滤：原位灰化（不移位，仍可操作）
		btn.modulate = Color(1, 1, 1, 1) if match_tab else Color(0.35, 0.35, 0.35, 0.7)
	else:
		btn.tooltip_text = ""
		icon_rect.texture = null
		qty_label.text = ""
		btn.modulate = Color(1, 1, 1, 1)

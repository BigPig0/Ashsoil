extends CanvasLayer
class_name InventoryUI3D
## 3D 背包面板（Phase 5 后期，移植 2D InventoryUI 交互语义）
##
## B 键开关；100 格网格 + 快捷栏一行；左键拾起/放下/交换（点击式，对齐 2D「引用存储→直接存放」重构后的语义）
## 整理按钮（分类优先级 + 名称排序）；物品名 + 数量文本格（图标接入留待美术管线）

signal closed

const CELL_SIZE: float = 64.0
const GRID_COLS: int = 10

var player: Player3D = null
var _panel: PanelContainer = null
var _grid: GridContainer = null
var _hotbar_row: HBoxContainer = null
var _held_item: Dictionary = {}
var _held_from_hotbar: bool = false
var _cells: Array = []			# 背包格按钮
var _hotbar_cells: Array = []	# 快捷栏按钮
var _info_label: Label = null


func setup(p_player: Player3D) -> void:
	player = p_player


func _ready() -> void:
	_build_panel()
	visible = false


func _build_panel() -> void:
	_panel = PanelContainer.new()
	_panel.name = "InventoryPanel"
	# 居中（2D 布局基准：背包在屏幕中央）
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.position.y = 130
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)

	var title_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(title_row)
	var title: Label = Label.new()
	title.text = "背包（B/Esc 关闭）"
	title.add_theme_font_size_override("font_size", 22)
	title_row.add_child(title)
	var sort_btn: Button = Button.new()
	sort_btn.text = "整理"
	sort_btn.focus_mode = Control.FOCUS_NONE
	sort_btn.pressed.connect(_on_sort_pressed)
	title_row.add_child(sort_btn)

	# 快捷栏行（0-9）
	var hotbar_title: Label = Label.new()
	hotbar_title.text = "快捷栏（数字键 1~0 使用，当前选中高亮）"
	hotbar_title.add_theme_font_size_override("font_size", 14)
	vbox.add_child(hotbar_title)
	_hotbar_row = HBoxContainer.new()
	_hotbar_row.add_theme_constant_override("separation", 4)
	vbox.add_child(_hotbar_row)
	for i in 10:
		var btn: Button = Button.new()
		btn.custom_minimum_size = Vector2(CELL_SIZE, CELL_SIZE)
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_cell_pressed.bind(i, true))
		_hotbar_row.add_child(btn)
		_hotbar_cells.append(btn)

	# 背包 10×10 网格
	var grid_title: Label = Label.new()
	grid_title.text = "背包（100 格）"
	grid_title.add_theme_font_size_override("font_size", 14)
	vbox.add_child(grid_title)
	_grid = GridContainer.new()
	_grid.columns = GRID_COLS
	_grid.add_theme_constant_override("h_separation", 4)
	_grid.add_theme_constant_override("v_separation", 4)
	vbox.add_child(_grid)
	for i in 100:
		var btn: Button = Button.new()
		btn.custom_minimum_size = Vector2(CELL_SIZE, CELL_SIZE)
		btn.focus_mode = Control.FOCUS_NONE
		btn.clip_text = true
		btn.pressed.connect(_on_cell_pressed.bind(i, false))
		_grid.add_child(btn)
		_cells.append(btn)

	_info_label = Label.new()
	_info_label.add_theme_font_size_override("font_size", 14)
	vbox.add_child(_info_label)


func _on_sort_pressed() -> void:
	player.inv.sort_inventory()
	refresh()


func _on_cell_pressed(slot: int, from_hotbar: bool) -> void:
	## 点击式拖放：无持物 → 拾起整组；有持物 → 放下到点击格（被占则交换）
	if _held_item.is_empty():
		var picked: Dictionary = player.inv.pickup_slot(slot, from_hotbar)
		if not picked.is_empty():
			_held_item = picked
	else:
		var previous: Dictionary = player.inv.place_slot(_held_item, slot, from_hotbar)
		_held_item = previous
	refresh()


func open() -> void:
	visible = true
	refresh()


func close() -> void:
	## 关闭时持物放回背包（防物品丢失）
	if not _held_item.is_empty():
		player.inv.store_item(_held_item)
		_held_item = {}
	refresh()
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func refresh() -> void:
	if player == null:
		return
	for i in _cells.size():
		_refresh_cell(_cells[i], player.inv.inventory[i], i)
	for i in _hotbar_cells.size():
		_refresh_cell(_hotbar_cells[i], player.inv.hotbar[i], i)
		(_hotbar_cells[i] as Button).self_modulate = Color(1, 1, 1, 1) if i != player.inv.hotbar_index else Color(0.7, 1, 0.7, 1)
	if _held_item.is_empty():
		_info_label.text = "点击格子拾起，再点目标格放下/交换"
	else:
		_info_label.text = "手持：%s ×%d（点目标格放置）" % [str(_held_item.get("name", "?")), int(_held_item.get("quantity", 1))]


func _refresh_cell(btn: Button, item, slot_index: int) -> void:
	if item is Dictionary and int(item.get("quantity", 0)) > 0:
		btn.text = "%s\n×%d" % [str(item.get("name", "?")), int(item.get("quantity", 1))]
	else:
		btn.text = ""

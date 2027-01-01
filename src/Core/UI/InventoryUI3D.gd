extends CanvasLayer
class_name InventoryUI3D
## 3D 背包面板（V4.0 新 UI 资源体系：程序化几何图标 + 青铜灰烬主题）
##
## 布局：
## - 居中面板：标题"背包"+说明+X、分页 全部/武器/技能/工具/食物、整理、10×10 背包网格
## - 面板内不再重复快捷栏；背包 10 列与屏幕底部的 HUD 快捷栏同尺寸（64×64 / 间隔 4）严格对齐
##
## 交互：
## - 左键按下拾起整组（拖动），松开在另一格 / 底部快捷栏放下或交换；拖动时图标跟随鼠标
## - 右键点一下选中一个（可多次点选指定数量）
## - 关闭面板时手持物品优先放回原格，其次背包，最后快捷栏（不丢物品）

signal closed
signal notify(text: String)
signal storage_changed
signal item_drop_requested(item: Dictionary)

const CELL_SIZE: float = UITheme3D.CELL_SIZE
const CELL_GAP: float = UITheme3D.CELL_GAP
const GRID_COLS: int = 10

## 分页定义（对齐 2D InventoryUI：全部/武器/技能/工具/食物）
const TABS: Array = [
	["all", "ui.inventory.tab.all"], ["weapon", "ui.inventory.tab.weapon"],
	["skill", "ui.inventory.tab.skill"], ["tool", "ui.inventory.tab.tool"],
	["food", "ui.inventory.tab.food"],
]

var player: Player3D = null
var _panel: PanelContainer = null
var _grid: GridContainer = null
var _cells: Array = []			# 背包格按钮
var _hotbar_cells: Array = []	# HUD 底部快捷栏按钮（由 Main3D 注册，不再是面板内副本）
var _equipment_slots: Dictionary = {}	# 装备槽：slot → Button（由 EquipmentUI3D 注册，可直接拖入装备）
var _tab_buttons: Dictionary = {}
var _current_tab: String = "all"
var _held_item: Dictionary = {}
var _drag_key: String = ""		# 本次拖拽起点 "grid:5" / "hotbar:2" / "equip:quiver"
var _equip_drag_slot: String = ""	# 装备槽按下待拖拽（未移动=点击卸下）
var _equip_drag_start: Vector2 = Vector2.ZERO
var _equip_drag_active: bool = false
var _ghost: Panel = null
var _ghost_icon: ItemIconView = null
var _ghost_qty: Label = null
var _info_label: Label = null
## 储物箱面板（与背包/快捷栏/装备共用同一拖拽系统；位于背包上方）
var _ghost_layer: CanvasLayer = null
var _drop_zone: PanelContainer = null	## 丢弃区（拖入即丢弃，与 Q 相同）
var _storage_panel: PanelContainer = null
var _storage_title_label: Label = null
var _storage_grid: GridContainer = null
var _storage_scroll: ScrollContainer = null
var _storage_cells: Array = []
var _storage_items: Array = []
var _storage_open: bool = false
var _storage_title_text: String = ""
const STORAGE_COLS: int = 5
const STORAGE_MAX_VISIBLE_ROWS: int = 4


func setup(p_player: Player3D) -> void:
	player = p_player


func _ready() -> void:
	layer = 4
	_build_ui()
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：重建面板文案（保留快捷栏注册、手持物品、分页与储物箱状态）
	var was_visible: bool = visible
	var hotbar_copy: Array = _hotbar_cells.duplicate()
	var storage_items_ref: Array = _storage_items
	var storage_open_was: bool = _storage_open
	var storage_title_was: String = _storage_title_text
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_ghost_layer = null
	_drop_zone = null
	_storage_panel = null
	_storage_grid = null
	_storage_scroll = null
	_storage_cells.clear()
	_cells.clear()
	_tab_buttons.clear()
	_build_ui()
	_hotbar_cells = hotbar_copy
	_storage_items = storage_items_ref
	_storage_title_text = storage_title_was
	if storage_open_was and not _storage_items.is_empty():
		_storage_open = true
		_show_storage_panel()
	visible = was_visible
	_update_ghost()
	refresh()


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "InventoryPanel"
	_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	# 贴住底部快捷栏：下沿 = 快捷栏上沿（y=992），10 列与快捷栏同轴；高度上限不越过屏幕下半部分
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = -354.0
	_panel.offset_right = 354.0
	_panel.offset_top = -520.0
	_panel.offset_bottom = -88.0
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)

	# 标题行：背包 + 说明 + X
	var title_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(title_row)
	var title: Label = Label.new()
	title.text = I18nManager.t("ui.inventory.title")
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", UITheme3D.TEXT)
	title_row.add_child(title)
	var caption: Label = Label.new()
	caption.text = I18nManager.t("ui.inventory.caption")
	caption.add_theme_font_size_override("font_size", 13)
	caption.add_theme_color_override("font_color", UITheme3D.TEXT_DIM)
	caption.custom_minimum_size = Vector2(380, 0)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_row.add_child(caption)
	var spacer: Control = Control.new()
	spacer.custom_minimum_size = Vector2(40, 0)
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(spacer)
	var close_btn: Button = Button.new()
	close_btn.text = "X"
	close_btn.focus_mode = Control.FOCUS_NONE
	UITheme3D.apply_button(close_btn)
	close_btn.pressed.connect(close)
	title_row.add_child(close_btn)

	# 分页行：全部/武器/技能/工具/食物 + 整理（右）
	var tabs_row: HBoxContainer = HBoxContainer.new()
	tabs_row.add_theme_constant_override("separation", 4)
	vbox.add_child(tabs_row)
	for tab in TABS:
		var btn: Button = Button.new()
		btn.text = I18nManager.t(String(tab[1]))
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.button_pressed = (tab[0] == _current_tab)
		UITheme3D.apply_button(btn)
		btn.pressed.connect(_on_tab_pressed.bind(tab[0]))
		tabs_row.add_child(btn)
		_tab_buttons[tab[0]] = btn
	var tabs_spacer: Control = Control.new()
	tabs_spacer.custom_minimum_size = Vector2(120, 0)
	tabs_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs_row.add_child(tabs_spacer)
	# 丢弃区：拖动物品到此松手即丢弃（与 Q 相同），技能物品拒绝
	_drop_zone = PanelContainer.new()
	_drop_zone.name = "DropZone"
	_drop_zone.custom_minimum_size = Vector2(154, 28)
	_drop_zone.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_zone.tooltip_text = I18nManager.t("game.inventory.drop_zone_tooltip")
	var dz_style: StyleBoxFlat = StyleBoxFlat.new()
	dz_style.bg_color = Color(0.24, 0.08, 0.07, 0.88)
	dz_style.border_color = UITheme3D.DANGER
	dz_style.set_border_width_all(1)
	dz_style.set_corner_radius_all(4)
	dz_style.content_margin_left = 6.0
	dz_style.content_margin_right = 6.0
	_drop_zone.add_theme_stylebox_override("panel", dz_style)
	var dz_label: Label = Label.new()
	dz_label.text = I18nManager.t("game.inventory.drop_zone")
	dz_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dz_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dz_label.add_theme_font_size_override("font_size", 13)
	dz_label.add_theme_color_override("font_color", Color(1.0, 0.80, 0.74))
	dz_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_zone.add_child(dz_label)
	tabs_row.add_child(_drop_zone)
	var sort_btn: Button = Button.new()
	sort_btn.text = I18nManager.t("ui.inventory.sort")
	sort_btn.focus_mode = Control.FOCUS_NONE
	UITheme3D.apply_button(sort_btn)
	sort_btn.pressed.connect(_on_sort_pressed)
	tabs_row.add_child(sort_btn)

	# 背包 10 列网格（与快捷栏同尺寸、同列宽），限制可视高度（约 4.5 行，可滚动）
	var scroll_holder: Control = Control.new()
	scroll_holder.name = "InventoryScrollHolder"
	scroll_holder.custom_minimum_size = Vector2(CELL_SIZE * GRID_COLS + CELL_GAP * (GRID_COLS - 1), 286)
	vbox.add_child(scroll_holder)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "InventoryScroll"
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll_holder.add_child(scroll)
	_grid = GridContainer.new()
	_grid.name = "InventoryGrid"
	_grid.columns = GRID_COLS
	_grid.add_theme_constant_override("h_separation", int(CELL_GAP))
	_grid.add_theme_constant_override("v_separation", int(CELL_GAP))
	scroll.add_child(_grid)
	for i in 100:
		var cell: Button = _make_cell()
		_grid.add_child(cell)
		_cells.append(cell)

	_info_label = Label.new()
	_info_label.add_theme_font_size_override("font_size", 13)
	_info_label.add_theme_color_override("font_color", UITheme3D.TEXT_DIM)
	vbox.add_child(_info_label)

	# 拖动幽灵：格子底 + 程序化图标 + 数量
	_ghost = Panel.new()
	_ghost.name = "DragGhost"
	_ghost.add_theme_stylebox_override("panel", UITheme3D.slot_style(true))
	_ghost.size = Vector2(56, 56)
	_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost_icon = ItemIconView.new()
	_ghost_icon.name = "GhostIcon"
	_ghost_icon.size = Vector2(44, 44)
	_ghost_icon.position = Vector2(6, 6)
	_ghost_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.add_child(_ghost_icon)
	_ghost_qty = Label.new()
	_ghost_qty.name = "GhostQty"
	_ghost_qty.position = Vector2(20, 36)
	_ghost_qty.size = Vector2(36, 18)
	_ghost_qty.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ghost_qty.add_theme_font_size_override("font_size", 12)
	_ghost_qty.add_theme_color_override("font_color", Color(1.0, 0.9, 0.6))
	_ghost_qty.add_theme_constant_override("outline_size", 4)
	_ghost_qty.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_ghost_qty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.add_child(_ghost_qty)
	_ghost.visible = false
	# 拖拽幽灵放在独立高层 CanvasLayer：始终盖在装备/背包/储物箱之上
	_ghost_layer = CanvasLayer.new()
	_ghost_layer.name = "DragGhostLayer"
	_ghost_layer.layer = 10
	add_child(_ghost_layer)
	_ghost_layer.add_child(_ghost)
	_build_storage_panel()
	visible = false


func _build_storage_panel() -> void:
	## 储物箱面板：贴在背包面板正上方；格子同背包格尺寸并纳入统一拖拽
	_storage_panel = PanelContainer.new()
	_storage_panel.name = "StoragePanel"
	_storage_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	_storage_panel.anchor_left = 0.5
	_storage_panel.anchor_right = 0.5
	_storage_panel.anchor_top = 1.0
	_storage_panel.anchor_bottom = 1.0
	_storage_panel.offset_left = -184.0
	_storage_panel.offset_right = 184.0
	_storage_panel.offset_bottom = -528.0
	_storage_panel.offset_top = -760.0
	add_child(_storage_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_storage_panel.add_child(vbox)
	var title_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(title_row)
	_storage_title_label = UITheme3D.label(I18nManager.t("game.interact.storage_title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	title_row.add_child(_storage_title_label)
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(spacer)
	var close_btn: Button = UITheme3D.ghost_button("X", Vector2(36, 30))
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(close)
	title_row.add_child(close_btn)
	_storage_scroll = ScrollContainer.new()
	_storage_scroll.name = "StorageScroll"
	_storage_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_storage_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	vbox.add_child(_storage_scroll)
	_storage_grid = GridContainer.new()
	_storage_grid.name = "StorageGrid"
	_storage_grid.columns = STORAGE_COLS
	_storage_grid.add_theme_constant_override("h_separation", int(CELL_GAP))
	_storage_grid.add_theme_constant_override("v_separation", int(CELL_GAP))
	_storage_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_storage_scroll.add_child(_storage_grid)
	_storage_panel.visible = false


func _show_storage_panel() -> void:
	if _storage_panel == null or _storage_grid == null:
		return
	if _storage_title_label != null:
		_storage_title_label.text = _storage_title_text
	for child in _storage_grid.get_children():
		_storage_grid.remove_child(child)
		child.queue_free()
	_storage_cells.clear()
	var n: int = _storage_items.size()
	for i in n:
		var cell: Button = _make_cell()
		_storage_grid.add_child(cell)
		_storage_cells.append(cell)
	var rows: int = int(ceil(float(maxi(n, 1)) / float(STORAGE_COLS)))
	var visible_rows: int = mini(rows, STORAGE_MAX_VISIBLE_ROWS)
	var scroll_h: float = float(visible_rows) * CELL_SIZE + float(maxi(visible_rows - 1, 0)) * CELL_GAP
	_storage_scroll.custom_minimum_size = Vector2(float(STORAGE_COLS) * CELL_SIZE + float(STORAGE_COLS - 1) * CELL_GAP, scroll_h)
	_storage_grid.custom_minimum_size = Vector2(float(STORAGE_COLS) * CELL_SIZE + float(STORAGE_COLS - 1) * CELL_GAP, 0.0)
	# 面板高度 = 内容高度 + 标题行/间距/面板内边距；底边固定在背包上方 8px
	var content_h: float = 34.0 + 6.0 + scroll_h + 28.0
	_storage_panel.offset_top = _storage_panel.offset_bottom - content_h
	_storage_panel.visible = true
	call_deferred("_focus_storage_first")


func _focus_storage_first() -> void:
	if _storage_cells.is_empty():
		return
	var cell = _storage_cells[0]
	if cell is Control and is_instance_valid(cell) and (cell as Control).is_inside_tree():
		(cell as Control).grab_focus()


func has_storage_open() -> bool:
	return _storage_open and _storage_panel != null and _storage_panel.visible


func open_storage(items: Array, title: String, slots: int) -> void:
	## 打开储物箱：同时显示背包面板（两者共用拖拽）；items 为建筑 storage_items 引用
	_storage_items = items
	if _storage_items.size() != slots:
		_storage_items.resize(slots)
		_storage_items.fill(null)
	_storage_title_text = title
	_storage_open = true
	_show_storage_panel()
	open()


func _storage_place(index: int, held: Dictionary) -> Dictionary:
	## 统一存放规则：同 ID 可堆叠先合并（目标补满、余量留手持、满格不交换），不同物品才交换
	if index < 0 or index >= _storage_items.size() or held.is_empty():
		return held
	if InventoryData.is_protected_item(held):
		notify.emit(I18nManager.t("game.inventory.skill_protected"))
		return held		# 技能物品不可存入储物箱
	var cur_v = _storage_items[index]
	if not (cur_v is Dictionary) or (cur_v as Dictionary).is_empty():
		_storage_items[index] = held
		return {}
	var cur: Dictionary = cur_v
	if str(cur.get("id", "")) == str(held.get("id", "")) and not str(cur.get("id", "")).is_empty():
		var max_stack: int = player.inv.get_max_stack(cur) if player != null else int(cur.get("max_stack", 99))
		var cur_q: int = int(cur.get("quantity", 1))
		if cur_q >= max_stack:
			return held
		var move_n: int = mini(max_stack - cur_q, int(held.get("quantity", 1)))
		cur["quantity"] = cur_q + move_n
		var rem: int = int(held.get("quantity", 1)) - move_n
		if rem <= 0:
			return {}
		held["quantity"] = rem
		return held
	_storage_items[index] = held
	return cur


func _make_cell() -> Button:
	## 正方形格子：程序化图标 + 右下数量（名称走 tooltip）
	var cell: Button = Button.new()
	cell.custom_minimum_size = Vector2(CELL_SIZE, CELL_SIZE)
	cell.size = Vector2(CELL_SIZE, CELL_SIZE)
	cell.focus_mode = Control.FOCUS_NONE
	cell.clip_text = false
	UITheme3D.apply_slot(cell, false)
	var icon: ItemIconView = ItemIconView.new()
	icon.name = "Icon"
	icon.size = Vector2(CELL_SIZE - 16, CELL_SIZE - 16)
	icon.position = Vector2(8, 8)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(icon)
	var qty_label: Label = Label.new()
	qty_label.name = "Qty"
	qty_label.position = Vector2(4, CELL_SIZE - 20)
	qty_label.size = Vector2(CELL_SIZE - 8, 18)
	qty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	qty_label.add_theme_font_size_override("font_size", 12)
	qty_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.72))
	qty_label.add_theme_constant_override("outline_size", 4)
	qty_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	qty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(qty_label)
	return cell


func register_hotbar_cells(cells: Array) -> void:
	## Main3D 建好底部快捷栏后注册：背包与快捷栏之间可直接拖放
	_hotbar_cells = cells
	if visible:
		refresh()


func register_equipment_slots(slots: Dictionary) -> void:
	## Main3D 建好装备面板后注册：背包物品可直接拖到装备槽生效
	_equipment_slots = slots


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


# ---------- 全局拖拽（背包格 + 底部快捷栏统一处理） ----------

func _input(event: InputEvent) -> void:
	## 面板打开时统一接管鼠标：按下拾起 / 松开放下（含拖到底部快捷栏/装备槽）
	if not visible or player == null:
		return
	if event is InputEventMouseMotion:
		# 装备槽按下后移动超过阈值 → 开始拖拽（取到手上）
		if not _equip_drag_slot.is_empty() and not _equip_drag_active:
			var mm: InputEventMouseMotion = event
			if mm.position.distance_to(_equip_drag_start) >= 6.0:
				var picked: Dictionary = player.take_equipment_item(_equip_drag_slot)
				if not picked.is_empty():
					_held_item = picked
					_drag_key = "equip:" + _equip_drag_slot
					_equip_drag_active = true
					_update_ghost()
					refresh()
		return
	if not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event
	var pos: Vector2 = mb.position
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			var target: Dictionary = _slot_at(pos)
			if str(target.get("kind", "")) == "drop":
				if not _held_item.is_empty():
					_discard_held_item()
				get_viewport().set_input_as_handled()
				return
			if str(target.get("kind", "")) == "storage":
				var s_idx: int = int(target["index"])
				if _held_item.is_empty():
					if s_idx >= 0 and s_idx < _storage_items.size() and _storage_items[s_idx] is Dictionary \
							and not (_storage_items[s_idx] as Dictionary).is_empty():
						_held_item = _storage_items[s_idx]
						_storage_items[s_idx] = null
						_drag_key = "storage:" + str(s_idx)
						_update_ghost()
						refresh()
						storage_changed.emit()
				else:
					_held_item = _storage_place(s_idx, _held_item)
					_drag_key = "storage:" + str(s_idx)
					_update_ghost()
					refresh()
					storage_changed.emit()
				get_viewport().set_input_as_handled()
				return
			if str(target.get("kind", "")) == "equipment":
				var equip_slot: String = str(target.get("slot", ""))
				if _held_item.is_empty():
					# 空手按装备槽：先记录，松开未拖动=卸下到背包，拖动=拖到背包/其它槽
					var equipped_v = player.equipment.get(equip_slot, null)
					if equipped_v is Dictionary and not (equipped_v as Dictionary).is_empty():
						_equip_drag_slot = equip_slot
						_equip_drag_start = pos
						_equip_drag_active = false
				else:
					_try_equip_held(equip_slot)
				get_viewport().set_input_as_handled()
				return
			if target.is_empty():
				# 面板内（分页/整理/关闭等）的点击交给 GUI 处理，不吞事件；面板外点击则收回手持物品
				if _panel != null and _panel.get_global_rect().has_point(pos):
					return
				if _storage_panel != null and _storage_panel.visible and _storage_panel.get_global_rect().has_point(pos):
					return
				if not _held_item.is_empty():
					_return_held_to_storage()
					refresh()
					get_viewport().set_input_as_handled()
				return
			_press_slot(int(target["index"]), bool(target["hotbar"]))
			get_viewport().set_input_as_handled()
		else:
			# 装备槽：未拖动（单击）→ 卸下；拖动中 → 走正常放置流程
			if not _equip_drag_slot.is_empty():
				var pending_slot: String = _equip_drag_slot
				var was_active: bool = _equip_drag_active
				_equip_drag_slot = ""
				_equip_drag_active = false
				if not was_active:
					player.unequip_slot(pending_slot)
					refresh()
					get_viewport().set_input_as_handled()
					return
			var target: Dictionary = _slot_at(pos)
			if str(target.get("kind", "")) == "drop":
				if not _held_item.is_empty():
					_discard_held_item()
				if _held_item.is_empty():
					_drag_key = ""
				get_viewport().set_input_as_handled()
				return
			if _held_item.is_empty():
				_drag_key = ""
				return
			if target.is_empty():
				return
			if str(target.get("kind", "")) == "storage":
				var s_idx2: int = int(target["index"])
				if "storage:" + str(s_idx2) != _drag_key:
					_held_item = _storage_place(s_idx2, _held_item)
					_update_ghost()
					refresh()
					storage_changed.emit()
					_drag_key = ""
					get_viewport().set_input_as_handled()
				return
			if str(target.get("kind", "")) == "equipment":
				# 从背包/装备槽拖动到装备槽：松开时生效
				_try_equip_held(str(target.get("slot", "")))
				get_viewport().set_input_as_handled()
				_drag_key = ""
				return
			var index: int = int(target["index"])
			var from_hotbar: bool = bool(target["hotbar"])
			if _slot_key(index, from_hotbar) != _drag_key:
				_place_slot(index, from_hotbar)
				refresh()
				get_viewport().set_input_as_handled()
			_drag_key = ""
	elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		var target: Dictionary = _slot_at(pos)
		if target.is_empty():
			return
		if str(target.get("kind", "")) == "drop":
			if not _held_item.is_empty():
				_discard_held_item()
			get_viewport().set_input_as_handled()
			return
		if str(target.get("kind", "")) == "storage":
			_on_storage_cell_right(int(target["index"]))
			get_viewport().set_input_as_handled()
			return
		_on_cell_right(int(target["index"]), bool(target["hotbar"]))
		get_viewport().set_input_as_handled()


func _slot_at(pos: Vector2) -> Dictionary:
	## 命中测试：丢弃区 → 储物箱（显示时最上层）→ 背包格 → 底部快捷栏 → 装备槽
	if _drop_zone != null and is_instance_valid(_drop_zone) and _drop_zone.is_visible_in_tree() and _drop_zone.get_global_rect().has_point(pos):
		return {"kind": "drop"}
	if _storage_panel != null and _storage_panel.visible and _storage_panel.get_global_rect().has_point(pos):
		if _storage_scroll != null and not _storage_scroll.get_global_rect().has_point(pos):
			return {}
		for i in _storage_cells.size():
			var scell: Control = _storage_cells[i] as Control
			if scell != null and scell.is_visible_in_tree() and scell.get_global_rect().has_point(pos):
				return {"kind": "storage", "index": i}
		return {}
	var within_panel: bool = _panel != null and _panel.get_global_rect().has_point(pos)
	if within_panel:
		for i in _cells.size():
			var cell: Control = _cells[i] as Control
			if cell != null and cell.is_visible_in_tree() and cell.get_global_rect().has_point(pos):
				return {"index": i, "hotbar": false}
	for i in _hotbar_cells.size():
		var cell: Control = _hotbar_cells[i] as Control
		if cell != null and cell.is_visible_in_tree() and cell.get_global_rect().has_point(pos):
			return {"index": i, "hotbar": true}
	for slot in _equipment_slots.keys():
		var slot_control: Control = _equipment_slots[slot] as Control
		if slot_control != null and slot_control.is_visible_in_tree() and slot_control.get_global_rect().has_point(pos):
			return {"kind": "equipment", "slot": slot}
	return {}


func _slot_key(index: int, from_hotbar: bool) -> String:
	return ("hotbar:" if from_hotbar else "grid:") + str(index)


func _press_slot(index: int, from_hotbar: bool) -> void:
	## 左键按下：空手 → 拾起整组；持物 → 放下/交换
	if _held_item.is_empty():
		var picked: Dictionary = player.inv.pickup_slot(index, from_hotbar)
		if not picked.is_empty():
			_held_item = picked
			_drag_key = _slot_key(index, from_hotbar)
			_update_ghost()
	else:
		var previous: Dictionary = player.inv.place_slot(_held_item, index, from_hotbar)
		_held_item = previous
		_drag_key = _slot_key(index, from_hotbar)
		_update_ghost()
	refresh()


func _place_slot(index: int, from_hotbar: bool) -> void:
	var previous: Dictionary = player.inv.place_slot(_held_item, index, from_hotbar)
	_held_item = previous
	_update_ghost()


func _discard_held_item() -> void:
	## 拖入丢弃区/点击丢弃区：清空手持并请求世界生成拾取物（技能物品受保护，保持手持并提示）
	if _held_item.is_empty():
		return
	if InventoryData.is_protected_item(_held_item):
		notify.emit(I18nManager.t("game.inventory.skill_protected"))
		return
	var item: Dictionary = _held_item
	_held_item = {}
	_drag_key = ""
	_update_ghost()
	refresh()
	item_drop_requested.emit(item)


func _try_equip_held(slot: String) -> void:
	## 把手上物品放入装备槽：类型必须匹配槽位；支持堆叠装备（只装备 1 个）
	if player == null or _held_item.is_empty():
		return
	var target_slot: String = player._slot_for_item(_held_item)
	if target_slot != slot:
		notify.emit(I18nManager.t("ui.equipment.wrong_slot"))
		return
	# 同 ID 可堆叠物品（如箭矢进箭筒、子弹进弹夹）：优先合并，超出上限留在手上
	var equipped_v = player.equipment.get(slot, null)
	if equipped_v is Dictionary and not (equipped_v as Dictionary).is_empty() \
			and str((equipped_v as Dictionary).get("id", "")) == str(_held_item.get("id", "")):
		var merged: int = player.merge_into_equipment(slot, _held_item)
		if merged > 0:
			_held_item["quantity"] = int(_held_item.get("quantity", 1)) - merged
			if int(_held_item.get("quantity", 0)) <= 0:
				_held_item = {}
			_drag_key = ""
			_update_ghost()
			refresh()
			return
		if str(_held_item.get("type", "")) == "ammo":
			return		# 弹药槽已满：不交换不清空
	var equip_one: Dictionary = _held_item.duplicate(true)
	var is_ammo: bool = str(_held_item.get("type", "")) == "ammo"
	var quantity: int = int(equip_one.get("quantity", 1))
	if not is_ammo:
		equip_one["quantity"] = 1
	if not player.equip_item_direct(equip_one):
		notify.emit(I18nManager.t("ui.equipment.cannot_equip"))
		return
	if is_ammo or quantity <= 1:
		_held_item = {}
	else:
		_held_item["quantity"] = quantity - 1
	_drag_key = ""
	_update_ghost()
	refresh()


func _release_slot(index: int, from_hotbar: bool) -> void:
	## 左键松开：拖到另一格才放下（同格松开保持手持，支持"点一下拿起"）
	if _held_item.is_empty():
		return
	if _slot_key(index, from_hotbar) == _drag_key:
		return
	_place_slot(index, from_hotbar)
	_drag_key = ""
	refresh()


func _on_cell_gui_input(event: InputEvent, slot: int, from_hotbar: bool) -> void:
	## 兼容入口（测试/程序化调用）：左键按下拾起、松开放下、右键单选
	if player == null or not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event
	var arr: Array = player.inv.hotbar if from_hotbar else player.inv.inventory
	if slot < 0 or slot >= arr.size():
		return
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_press_slot(slot, from_hotbar)
		else:
			_release_slot(slot, from_hotbar)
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
			_drag_key = _slot_key(slot, from_hotbar)
	elif cell_item is Dictionary and str(cell_item.get("id", "")) == str(_held_item.get("id", "")):
		# 同物：手上放回 1 个（受堆叠上限约束）
		var max_stack: int = player.inv.get_max_stack(cell_item)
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


func _on_storage_cell_right(slot: int) -> void:
	## 储物格右键：无手持时拆 1 个/拾起整组；持同物放回 1 个；持异物交换
	if player == null or slot < 0 or slot >= _storage_items.size():
		return
	if not _held_item.is_empty() and InventoryData.is_protected_item(_held_item):
		notify.emit(I18nManager.t("game.inventory.skill_protected"))
		return
	var cell_item = _storage_items[slot]
	if _held_item.is_empty():
		if cell_item is Dictionary and int((cell_item as Dictionary).get("quantity", 1)) > 1:
			(cell_item as Dictionary)["quantity"] = int((cell_item as Dictionary).get("quantity", 1)) - 1
			_held_item = (cell_item as Dictionary).duplicate(true)
			_held_item["quantity"] = 1
		elif cell_item is Dictionary and not (cell_item as Dictionary).is_empty():
			_held_item = cell_item
			_storage_items[slot] = null
			_drag_key = "storage:" + str(slot)
	elif cell_item is Dictionary and str((cell_item as Dictionary).get("id", "")) == str(_held_item.get("id", "")):
		var max_stack: int = player.inv.get_max_stack(cell_item)
		if int((cell_item as Dictionary).get("quantity", 1)) < max_stack:
			(cell_item as Dictionary)["quantity"] = int((cell_item as Dictionary).get("quantity", 1)) + 1
			_held_item["quantity"] = int(_held_item.get("quantity", 1)) - 1
			if int(_held_item.get("quantity", 0)) <= 0:
				_held_item = {}
	else:
		_held_item = _storage_place(slot, _held_item)
	_update_ghost()
	refresh()
	storage_changed.emit()


func _update_ghost() -> void:
	if _ghost == null:
		return
	if _held_item.is_empty():
		_ghost.visible = false
		return
	_ghost_icon.set_item(_held_item)
	_ghost_qty.text = "×%d" % int(_held_item.get("quantity", 1)) if int(_held_item.get("quantity", 1)) > 1 else ""
	_ghost.visible = true
	_ghost.position = get_viewport().get_mouse_position() + Vector2(10, 10)


func _process(_delta: float) -> void:
	## 幽灵图标跟随鼠标
	if _ghost != null and _ghost.visible:
		_ghost.position = get_viewport().get_mouse_position() + Vector2(10, 10)


func _return_held_to_storage() -> void:
	## 关闭面板 / 点空白：手持物品优先放回原格，其次背包，最后快捷栏
	if _held_item.is_empty():
		return
	if not _drag_key.is_empty():
		var parts: PackedStringArray = _drag_key.split(":")
		if parts.size() == 2 and parts[0] == "storage":
			var sidx: int = int(parts[1])
			if sidx >= 0 and sidx < _storage_items.size() and _storage_items[sidx] == null:
				_storage_items[sidx] = _held_item
				_held_item = {}
				_drag_key = ""
				_update_ghost()
				storage_changed.emit()
				return
		if parts.size() == 2 and parts[0] in ["grid", "hotbar"]:
			var idx: int = int(parts[1])
			var arr: Array = player.inv.hotbar if parts[0] == "hotbar" else player.inv.inventory
			if idx >= 0 and idx < arr.size() and arr[idx] == null:
				arr[idx] = _held_item
				player.inv.changed()
				_held_item = {}
				_drag_key = ""
				_update_ghost()
				return
	var placed: int = player.inv.store_item(_held_item)
	if placed < 0:
		for i in player.inv.hotbar.size():
			if player.inv.hotbar[i] == null:
				player.inv.hotbar[i] = _held_item
				player.inv.changed()
				placed = 0
				break
	_held_item = {}
	_drag_key = ""
	_update_ghost()


func open() -> void:
	visible = true
	refresh()


func close() -> void:
	## 关闭时持物放回（防物品丢失）；同时收起储物箱面板
	_equip_drag_slot = ""
	_equip_drag_active = false
	_return_held_to_storage()
	_storage_open = false
	if _storage_panel != null:
		_storage_panel.visible = false
	refresh()
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func refresh() -> void:
	if player == null:
		return
	_sync_grid_cells()
	for i in _cells.size():
		var item = player.inv.inventory[i] if i < player.inv.inventory.size() else null
		var item_dict: Dictionary = item if item is Dictionary else {}
		_refresh_cell(_cells[i], item, _matches_tab(item_dict))
	for i in _hotbar_cells.size():
		_refresh_cell(_hotbar_cells[i], player.inv.hotbar[i], true)
	if _storage_panel != null and _storage_panel.visible:
		for i in _storage_cells.size():
			var s_cell: Button = _storage_cells[i] as Button
			_refresh_cell(s_cell, _storage_items[i] if i < _storage_items.size() else null, true)
	if _held_item.is_empty():
		_info_label.text = I18nManager.t("ui.inventory.hint")
	else:
		_info_label.text = I18nManager.t("ui.inventory.held", {
			"name": I18nManager.data_display_name(_held_item, "?"),
			"count": int(_held_item.get("quantity", 1)),
		})


func _sync_grid_cells() -> void:
	## 背包格随「背包」属性 / 背包装备 / 天赋 / 被动技能动态增减
	if player == null or _grid == null:
		return
	var want: int = player.inv.inventory.size()
	while _cells.size() < want:
		var cell: Button = _make_cell()
		_grid.add_child(cell)
		_cells.append(cell)
	while _cells.size() > want:
		var extra: Button = _cells.pop_back() as Button
		if extra != null:
			extra.queue_free()


func _refresh_cell(btn: Button, item, match_tab: bool) -> void:
	var icon_view: ItemIconView = btn.get_node_or_null("Icon") as ItemIconView
	var qty_label: Label = btn.get_node_or_null("Qty") as Label
	if icon_view == null:
		return
	if item is Dictionary and not (item as Dictionary).is_empty() and int(item.get("quantity", 1)) > 0:
		btn.tooltip_text = ItemTooltip.build(item, [], true)
		icon_view.set_item(item)
		icon_view.visible = true
		if qty_label != null:
			qty_label.text = "×%d" % int(item.get("quantity", 1)) if int(item.get("quantity", 1)) > 1 else ""
		# 分页过滤：原位灰化（不移位，仍可操作）
		btn.modulate = Color(1, 1, 1, 1) if match_tab else Color(0.42, 0.42, 0.45, 0.75)
	else:
		btn.tooltip_text = ""
		icon_view.clear()
		icon_view.visible = false
		if qty_label != null:
			qty_label.text = ""
		btn.modulate = Color(1, 1, 1, 1)

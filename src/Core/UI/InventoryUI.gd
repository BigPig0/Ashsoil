extends Control
class_name InventoryUI
## 背包面板（技能与物品统一为普通物品，共用同一网格）
## 显示 100 格网格：主背包物品与主动技能（type=="active"）直接存放在 inventory[]，可拖拽/丢弃。
## 顶部 5 个过滤 tab（全部/武器/技能/工具/食物）：按物品 category 字段「原位高亮」——
## 过滤不压缩、不移位，每格恒等于真实 inventory[cell]（切 tab 位置不跳变），
## 命中项正常显示、未命中项灰化弱化，任意 tab 下均可拖拽整理。
## 「整理」按钮：按 category→name 物理排序压缩（唯一真实重排，用户主动触发）。
## 统一索引：0-9 = HUD 快捷栏，10-109 = 面板网格（cell = idx-10 → inventory[cell]）。
## 交互：左键拖拽整组；右键逐个拾取。

const SLOT_SIZE: int = 48
const SLOT_GAP: int = 4
const COLUMNS: int = 10
const ROWS: int = 10
const MAIN_COUNT: int = COLUMNS * ROWS  # 100
const HOTBAR_COUNT: int = 10
const COMBINED_MAIN_START: int = 10  # 网格在统一索引中的起点（= HOTBAR_COUNT）
const HOTBAR_Y: int = 20  # 与 HUD.HOTBAR_Y 保持一致（快捷栏距底部距离）

# 过滤 tab：key（category 匹配值，all=不过滤）与显示名
const FILTER_TABS: Array = [
	{"key": "all", "label": "全部"},
	{"key": "weapon", "label": "武器"},
	{"key": "skill", "label": "技能"},
	{"key": "tool", "label": "工具"},
	{"key": "food", "label": "食物"},
]

var _panel: Panel
var _visible: bool = false
var _slot_rects: Array[ColorRect] = []  # 网格 100 格（统一索引 10-109）
var _slot_labels: Array[Label] = []
var _slot_icons: Array[TextureRect] = []  # 每格图标
var _filter_buttons: Array[Button] = []   # 5 个过滤 tab 按钮
var _sort_button: Button                  # 「整理」按钮
var _player: Player
var _tooltip

# ---- 过滤状态 ----
var _current_filter: String = "all"          # 当前 tab key

# ---- 拖拽状态（物品）----
var _dragging: bool = false
var _drag_source: int = -1          # 统一索引：拖拽来源（物品）
var _held_item: Variant = null      # 当前拖着的物品引用（Dictionary 或 null）
var _held_count: int = 0            # 拖着的数量（右键逐个拾取时累加）
var _ghost_icon: TextureRect        # 跟随鼠标的大图标
var _drag_source_dim: ColorRect     # 来源槽半透明遮罩（物品尚未全部移走时显示）
var _held_label: Label              # 拖拽中显示物品名 + 数量
var _drag_frame: int = -1          # 拖拽启动帧号（防止同帧 press+release 导致拖拽瞬间取消）

func _ready() -> void:
	EventBus.subscribe("toggle_inventory", _on_toggle_inventory)
	EventBus.subscribe("toggle_skill_panel", _on_toggle_skill_panel)
	EventBus.subscribe("ui_panel_opened", _on_other_panel_opened)
	_create_panel()
	_create_tooltip()
	_create_drag_nodes()
	hide()

# 技能按钮复用背包面板：点击技能按钮 = 打开/关闭背包
func _on_toggle_skill_panel(_data = null) -> void:
	_on_toggle_inventory()

func _create_panel() -> void:
	# 背景面板（置于 HUD 快捷栏上方，宽度与快捷栏一致）
	_panel = Panel.new()
	_panel.name = "InventoryPanel"
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	# 宽度 = HUD 快捷栏背景宽度：10 槽 + 9 间隔 + 12 边距
	var panel_width: float = 10 * SLOT_SIZE + 9 * SLOT_GAP + 12
	# 高度 = 标题区 + 过滤 tab + 10 行槽位 + 底部留白
	var panel_height: float = 40 + 30 + ROWS * (SLOT_SIZE + SLOT_GAP) - SLOT_GAP + 10
	var panel_size: Vector2 = Vector2(panel_width, panel_height)
	_panel.size = panel_size
	# 水平居中（与快捷栏同 x），垂直放在快捷栏正上方
	var hotbar_top_y: float = viewport_size.y - HOTBAR_Y - SLOT_SIZE - 8
	var panel_y: float = hotbar_top_y - panel_height - 8
	if panel_y < 0:
		panel_y = 60
	_panel.position = Vector2((viewport_size.x - panel_width) / 2.0, panel_y)

	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.15, 0.95)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.4, 0.4, 0.5)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	# 关闭按钮 (X)
	var close_btn: Button = Button.new()
	close_btn.name = "CloseBtn"
	close_btn.text = "X"
	close_btn.position = Vector2(panel_size.x - 30, 6)
	close_btn.size = Vector2(24, 24)
	close_btn.add_theme_font_size_override("font_size", 14)
	close_btn.pressed.connect(_on_close)
	_panel.add_child(close_btn)

	# 标题
	var title: Label = Label.new()
	title.name = "Title"
	title.text = "背包"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color.WHITE)
	title.position = Vector2(10, 8)
	_panel.add_child(title)

	# 提示
	var hint: Label = Label.new()
	hint.name = "Hint"
	hint.text = "主动技能与物品一样可直接存入背包/快捷栏"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	hint.position = Vector2(200, 10)
	_panel.add_child(hint)

	# 过滤 tab 行（全部/武器/技能/工具/食物）
	_create_filter_tabs(panel_width)

	# 网格槽位 (100, 10x10)
	var start_x: int = 4
	var start_y: int = 76
	for i in range(MAIN_COUNT):
		var col: int = i % COLUMNS
		var row: int = i / COLUMNS
		var slot: ColorRect = ColorRect.new()
		slot.name = "InvSlot%d" % i
		slot.size = Vector2(SLOT_SIZE, SLOT_SIZE)
		slot.color = Color(0.25, 0.25, 0.35, 0.9)
		slot.position = Vector2(start_x + col * (SLOT_SIZE + SLOT_GAP), start_y + row * (SLOT_SIZE + SLOT_GAP))
		_panel.add_child(slot)
		_slot_rects.append(slot)

		# 物品/技能名称
		var label: Label = Label.new()
		label.name = "InvSlotLabel%d" % i
		label.add_theme_font_size_override("font_size", 9)
		label.add_theme_color_override("font_color", Color.WHITE)
		label.position = slot.position + Vector2(2, 2)
		label.size = Vector2(SLOT_SIZE - 4, 14)
		label.clip_text = true
		_panel.add_child(label)
		_slot_labels.append(label)

		# 数量
		var qty_label: Label = Label.new()
		qty_label.name = "InvQty%d" % i
		qty_label.add_theme_font_size_override("font_size", 11)
		qty_label.add_theme_color_override("font_color", Color.WHITE)
		qty_label.position = slot.position + Vector2(2, SLOT_SIZE - 16)
		_panel.add_child(qty_label)
		_slot_labels.append(qty_label)

		# 物品/技能图标
		var icon: TextureRect = TextureRect.new()
		icon.name = "InvIcon%d" % i
		icon.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 8)
		icon.position = slot.position + Vector2(4, 4)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.visible = false
		_panel.add_child(icon)
		_slot_icons.append(icon)

func _create_filter_tabs(panel_width: float) -> void:
	## 创建过滤 tab 行（radio 风格 button）
	var tab_w: float = 56.0
	var gap: float = 6.0
	var x: float = 4.0
	var y: float = 44.0
	for t in FILTER_TABS:
		var key: String = String(t.get("key", "all"))
		var btn: Button = Button.new()
		btn.name = "FilterTab%s" % String(key).capitalize()
		btn.text = String(t.get("label", key))
		btn.toggle_mode = false
		btn.button_pressed = (key == _current_filter)
		btn.size = Vector2(tab_w, 26)
		btn.position = Vector2(x, y)
		btn.add_theme_font_size_override("font_size", 13)
		var key_cap: String = key
		btn.pressed.connect(_on_filter_tab_pressed.bind(key_cap))
		_panel.add_child(btn)
		_filter_buttons.append(btn)
		x += tab_w + gap

	# 整理按钮：按 category→name 物理排序压缩（用户主动触发，唯一真实重排）
	var sort_btn: Button = Button.new()
	sort_btn.name = "SortBtn"
	sort_btn.text = "整理"
	sort_btn.size = Vector2(56, 26)
	sort_btn.position = Vector2(panel_width - 60, y)
	sort_btn.add_theme_font_size_override("font_size", 13)
	sort_btn.pressed.connect(_on_sort_pressed)
	_panel.add_child(sort_btn)
	_sort_button = sort_btn

func _on_filter_tab_pressed(key: String) -> void:
	## 切换过滤 tab
	if _current_filter == key:
		return
	_end_drag()
	_current_filter = key
	_update_filter_button_style()
	_refresh_display()

func _update_filter_button_style() -> void:
	for i in range(_filter_buttons.size()):
		if i < FILTER_TABS.size():
			var key: String = String(FILTER_TABS[i].get("key", "all"))
			var btn: Button = _filter_buttons[i]
			btn.button_pressed = (key == _current_filter)

# ============================================================
# 一键整理（方案C：物理排序压缩）
# ============================================================
const _SORT_RANK: Dictionary = {
	"weapon": 0, "skill": 1, "tool": 2, "food": 3, "": 9,
}

func _sort_rank(item: Dictionary) -> int:
	var cat: String = String(item.get("category", ""))
	return int(_SORT_RANK.get(cat, 9))

func _on_sort_pressed() -> void:
	## 按 category→name 物理排序压缩：同类相邻、压缩到格子前段（用户主动触发）
	if not _player:
		return
	_end_drag()
	var inv: Array = _player.inventory
	var items: Array = []
	for i in range(inv.size()):
		var it = inv[i]
		if it is Dictionary and not (it as Dictionary).is_empty():
			items.append((it as Dictionary).duplicate(true))
	# 排序：category 优先级（武器>技能>工具>食物>其他），再按名称
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ra: int = _sort_rank(a)
		var rb: int = _sort_rank(b)
		if ra != rb:
			return ra < rb
		var na: int = str(a.get("name", "")).unicode_at(0) if str(a.get("name", "")).length() > 0 else 0
		var nb: int = str(b.get("name", "")).unicode_at(0) if str(b.get("name", "")).length() > 0 else 0
		return na < nb
	)
	# 压缩回填前段，其余清空
	for i in range(inv.size()):
		inv[i] = items[i] if i < items.size() else null
	EventBus.emit("hotbar_changed", {"index": _player.hotbar_index})
	_refresh_display()

func _on_toggle_inventory(_data = null) -> void:
	_visible = not _visible
	if _visible:
		EventBus.emit("ui_panel_opened", "inventory")
		_ensure_player()
		show()
		_refresh_display()
	else:
		_end_drag()
		hide()

func _on_other_panel_opened(name_tag: String) -> void:
	if String(name_tag) != "inventory" and _visible:
		_end_drag()
		hide()

func _on_close() -> void:
	_visible = false
	_end_drag()
	hide()

func _ensure_player() -> void:
	if not _player or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Player

func _process(_delta: float) -> void:
	if not _visible:
		return
	_ensure_player()
	_refresh_display()
	_handle_click()
	_handle_release()
	_update_ghost_pos()
	_update_inventory_hover()

# ============================================================
# 过滤
# ============================================================
func _item_matches_filter(item) -> bool:
	## 条目是否命中当前过滤 tab（全部=true；空槽/非字典=false）
	if not (item is Dictionary) or (item as Dictionary).is_empty():
		return false
	if _current_filter == "all":
		return true
	return String((item as Dictionary).get("category", "")) == _current_filter

func _is_filtered_visible(item) -> bool:
	## 过滤 tab 下该槽是否保持正常显示（命中保持高亮，未命中灰化）
	if _current_filter == "all":
		return true
	return _item_matches_filter(item)

# 统一索引 → inventory 数组索引（恒等映射，过滤不改变格子）
func _inv_index(idx: int) -> int:
	## 统一索引 → inventory 数组索引；快捷栏(0-9) 与越界返回 -1
	## 恒等：网格 cell 直接对应 inventory[cell]，切 tab 位置不跳变
	if not _player:
		return -1
	if idx < HOTBAR_COUNT:
		return -1  # 快捷栏（直接存储）
	var cell: int = idx - COMBINED_MAIN_START
	if cell >= 0 and cell < _player.inventory.size():
		return cell
	return -1

# ============================================================
# 拖拽节点
# ============================================================
func _create_drag_nodes() -> void:
	# 鼠标跟随大图标
	_ghost_icon = TextureRect.new()
	_ghost_icon.name = "DragGhostIcon"
	_ghost_icon.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 8)
	_ghost_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_ghost_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_ghost_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost_icon.visible = false
	add_child(_ghost_icon)
	# 来源槽遮罩（拖拽中来源槽未清空时覆盖）
	_drag_source_dim = ColorRect.new()
	_drag_source_dim.name = "DragSourceDim"
	_drag_source_dim.size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_drag_source_dim.color = Color(0, 0, 0, 0.45)
	_drag_source_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_source_dim.visible = false
	add_child(_drag_source_dim)
	# 拖拽中物品名 + 数量标签（显示在大图标下方）
	_held_label = Label.new()
	_held_label.name = "HeldLabel"
	_held_label.add_theme_font_size_override("font_size", 10)
	_held_label.add_theme_color_override("font_color", Color.WHITE)
	_held_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_held_label.size = Vector2(SLOT_SIZE * 2, 16)
	_held_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_held_label.visible = false
	add_child(_held_label)

func _start_drag(idx: int, count: int) -> void:
	## 开始物品拖拽：idx = 统一索引来源，count = 拾取数量
	var item = _get_item_at(idx)
	if item == null:
		return
	_dragging = true
	_drag_source = idx
	_held_count = count
	_held_item = item
	_ghost_icon.texture = AssetsPaths.get_icon_or_default(String(item.get("id", "")))
	_ghost_icon.visible = true
	_update_ghost_pos()
	var item_name: String = String(item.get("name", ""))
	_held_label.text = "%s × %d" % [item_name, count] if count > 1 else item_name
	_held_label.visible = true

func _end_drag() -> void:
	_dragging = false
	_drag_source = -1
	_held_item = null
	_held_count = 0
	_ghost_icon.visible = false
	_drag_source_dim.visible = false
	_held_label.visible = false

func _update_ghost_pos() -> void:
	if not _dragging:
		return
	var mpos: Vector2 = get_global_mouse_position()
	_ghost_icon.global_position = mpos - Vector2(SLOT_SIZE / 2.0, SLOT_SIZE / 2.0)
	_held_label.global_position = mpos + Vector2(SLOT_SIZE / 2.0 + 4, -8)
	# 来源槽遮罩位置
	if _drag_source >= COMBINED_MAIN_START:
		var inv_i: int = _inv_index(_drag_source)
		if inv_i >= 0 and inv_i < _slot_rects.size():
			_drag_source_dim.global_position = _slot_rects[inv_i].get_global_position()
	elif _drag_source >= 0:
		var rect: Rect2 = _combined_slot_rect(_drag_source)
		_drag_source_dim.global_position = rect.position
	_drag_source_dim.visible = _held_count > 0 and _drag_source >= 0 and _get_item_at(_drag_source) != null

# ============================================================
# 拾取 / 放置
# ============================================================
func _get_slot_at(gpos: Vector2) -> int:
	for i in range(HOTBAR_COUNT):
		if _combined_slot_rect(i).has_point(gpos):
			return i
	for i in range(MAIN_COUNT):
		if _combined_slot_rect(COMBINED_MAIN_START + i).has_point(gpos):
			return COMBINED_MAIN_START + i
	return -1

func _combined_slot_rect(idx: int) -> Rect2:
	if idx < HOTBAR_COUNT:
		var hud: Node = get_parent()
		var slots = hud.get("_hotbar_slots") if hud and hud.has_method("get") else null
		if slots is Array and idx < (slots as Array).size():
			return ((slots as Array)[idx] as Control).get_global_rect()
		return Rect2(0, 0, SLOT_SIZE, SLOT_SIZE)
	var i: int = idx - COMBINED_MAIN_START
	if i >= 0 and i < _slot_rects.size():
		return _slot_rects[i].get_global_rect()
	return Rect2(0, 0, SLOT_SIZE, SLOT_SIZE)

func _get_item_at(idx: int) -> Variant:
	## 返回指定统一索引直接存放的物品/技能（快捷栏或背包格）
	if not _player:
		return null
	if idx < HOTBAR_COUNT:
		var item = _player.hotbar[idx] if idx >= 0 and idx < _player.hotbar.size() else null
		return item if item is Dictionary else null
	var inv_i: int = _inv_index(idx)
	if inv_i < 0 or inv_i >= _player.inventory.size():
		return null
	return _player.inventory[inv_i]

func _find_empty_slot() -> int:
	for i in range(_player.inventory.size()):
		if _player.inventory[i] == null:
			return i
	return -1

# ============================================================
# Display
# ============================================================
func _refresh_display() -> void:
	if not _player:
		return
	for cell in range(MAIN_COUNT):
		var inv_i: int = _inv_index(COMBINED_MAIN_START + cell)
		var item = _player.inventory[inv_i] if inv_i >= 0 and inv_i < _player.inventory.size() else null
		_render_cell(cell, inv_i, item)

func _render_cell(cell: int, inv_i: int, item) -> void:
	if cell >= _slot_rects.size():
		return
	var has_item: bool = item != null and not (item as Dictionary).is_empty()
	# 过滤 tab：未命中项灰化弱化（原位高亮，不移位）
	var dimmed: bool = has_item and not _is_filtered_visible(item)
	# 来源槽着色：拖拽中且已全部拾走则空槽正常色，否则半透明遮罩
	var combined: int = COMBINED_MAIN_START + cell
	if _dragging and combined == _drag_source and _held_count > 0:
		_slot_rects[cell].color = Color(0.15, 0.15, 0.25, 0.6)
	elif dimmed:
		_slot_rects[cell].color = Color(0.14, 0.14, 0.2, 0.55)  # 未命中灰化
	else:
		_slot_rects[cell].color = Color(0.25, 0.25, 0.35, 0.9)
	# 图标
	if cell < _slot_icons.size():
		var icon: TextureRect = _slot_icons[cell]
		if has_item and not dimmed:
			icon.texture = AssetsPaths.get_icon_or_default(String((item as Dictionary).get("id", "")))
			icon.visible = true
		else:
			icon.visible = false
			icon.modulate = Color.WHITE
		if has_item and dimmed:
			icon.modulate = Color(0.5, 0.5, 0.5, 0.55)  # 未命中图标灰化
	# 名称（图标显示时隐藏名称，细节走 tooltip）
	var label_idx: int = cell * 2
	if label_idx < _slot_labels.size():
		var show_name: bool = has_item and (not _is_filtered_visible(item)) and (cell >= _slot_icons.size() or not _slot_icons[cell].visible)
		_slot_labels[label_idx].text = String((item as Dictionary).get("name", "")) if show_name else ""
		_slot_labels[label_idx].add_theme_color_override("font_color", Color(0.65, 0.65, 0.7) if dimmed else Color.WHITE)
	# 数量
	var qty_idx: int = label_idx + 1
	if qty_idx < _slot_labels.size():
		if has_item and (item as Dictionary).get("quantity", 1) > 1:
			_slot_labels[qty_idx].text = str((item as Dictionary).get("quantity", 1))
			_slot_labels[qty_idx].add_theme_color_override("font_color", Color(0.65, 0.65, 0.7) if dimmed else Color.WHITE)
		else:
			_slot_labels[qty_idx].text = ""

# ============================================================
# 点击 / 拖拽交互（原位过滤：任意 tab 下均可拖拽整理，位置恒等不跳变）
# ============================================================
func _handle_click() -> void:
	if not _panel:
		return
	var gpos: Vector2 = get_global_mouse_position()
	if Input.is_action_just_pressed("attack"):
		var clicked: int = _get_slot_at(gpos)
		if clicked >= 0:
			if _dragging:
				if clicked == _drag_source:
					_end_drag()
				else:
					_place_or_stack(clicked)
			else:
				var item = _get_item_at(clicked)
				if item != null:
					_pickup_all(clicked)
	elif Input.is_action_just_pressed("interact"):
		var clicked: int = _get_slot_at(gpos)
		if clicked >= 0:
			if _dragging:
				if clicked == _drag_source:
					_pickup_one(clicked)
				else:
					_place_one_at(clicked)
			else:
				var item = _get_item_at(clicked)
				if item != null:
					_pickup_one(clicked)

func _pickup_all(idx: int) -> void:
	## 左键拖拽：拾取来源槽全部物品（快捷栏直接存储物品）
	var item = _get_item_at(idx)
	if item == null:
		return
	var qty: int = int((item as Dictionary).get("quantity", 1))
	_held_item = item
	_held_count = qty
	_drag_source = idx
	_dragging = true
	_drag_frame = Engine.get_process_frames()
	var inv_i: int = _inv_index(idx)
	if inv_i >= 0:
		_player.inventory[inv_i] = null
	elif idx >= 0 and idx < _player.hotbar.size():
		_player.hotbar[idx] = null
	_ghost_icon.texture = AssetsPaths.get_icon_or_default(String(item.get("id", "")))
	_ghost_icon.visible = true
	_update_ghost_pos()
	var item_name: String = String(item.get("name", ""))
	_held_label.text = "%s × %d" % [item_name, qty] if qty > 1 else item_name
	_held_label.visible = true
	EventBus.emit("hotbar_changed", {"index": _player.hotbar_index})

func _pickup_one(idx: int) -> void:
	## 右键逐个拾取：累加 _held_count，扣减来源物品 quantity
	if _held_item != null and _drag_source >= 0 and _drag_source != idx:
		return
	var item = _get_item_at(idx)
	if item == null:
		return
	var qty: int = int((item as Dictionary).get("quantity", 1))
	if _held_item != null and _held_item != item:
		return
	if _held_item == null:
		_held_item = item
		_drag_source = idx
		_dragging = true
		_drag_frame = Engine.get_process_frames()
		_ghost_icon.texture = AssetsPaths.get_icon_or_default(String(item.get("id", "")))
		_ghost_icon.visible = true
	_held_count += 1
	if _held_count >= qty:
		var inv_i: int = _inv_index(idx)
		if inv_i >= 0:
			_player.inventory[inv_i] = null
		elif idx >= 0 and idx < _player.hotbar.size():
			_player.hotbar[idx] = null
		_held_count = qty
	var item_name: String = String((item as Dictionary).get("name", ""))
	_held_label.text = "%s × %d" % [item_name, _held_count] if _held_count > 1 else item_name
	_held_label.visible = true
	_update_ghost_pos()
	EventBus.emit("hotbar_changed", {"index": _player.hotbar_index})

func _place_or_stack(target: int) -> void:
	## 将手中物品放置/堆叠到目标槽（快捷栏直接存放物品）
	if _held_item == null or _held_count <= 0:
		return
	var item_id: String = String(_held_item.get("id", ""))
	var target_item = _get_item_at(target)
	if target_item == null:
		# 空槽：直接放入
		if target >= COMBINED_MAIN_START:
			var inv_i: int = _inv_index(target)
			if inv_i < 0:
				_end_drag()
				return
			var new_item: Dictionary = (_held_item as Dictionary).duplicate(true)
			new_item["quantity"] = _held_count
			_player.inventory[inv_i] = new_item
		else:
			var new_item: Dictionary = (_held_item as Dictionary).duplicate(true)
			new_item["quantity"] = _held_count
			_player.hotbar[target] = new_item
		_end_drag()
	elif String((target_item as Dictionary).get("id", "")) == item_id:
		# 同类物品：尝试堆叠
		var max_stack: int = int((target_item as Dictionary).get("max_stack", 99))
		var cur_qty: int = int((target_item as Dictionary).get("quantity", 1))
		var space: int = max_stack - cur_qty
		if space >= _held_count:
			(target_item as Dictionary)["quantity"] = cur_qty + _held_count
			_end_drag()
		elif space > 0:
			(target_item as Dictionary)["quantity"] = max_stack
			_held_count -= space
			var inv_i: int = _inv_index(target)
			if inv_i >= 0:
				var insert_at: int = inv_i + 1
				var new_item: Dictionary = (_held_item as Dictionary).duplicate(true)
				new_item["quantity"] = _held_count
				_player.shift_inventory_slot(insert_at, 1, 1)
				_player.inventory[insert_at] = new_item
			_end_drag()
		else:
			_place_insert(target)
	else:
		# 异类物品：插入后移
		_place_insert(target)
	EventBus.emit("hotbar_changed", {"index": _player.hotbar_index})

func _place_insert(target: int) -> void:
	## 在目标位置插入手中物品（异类物品插入 / 满堆叠后移）
	if target < COMBINED_MAIN_START:
		if target >= 0 and target < _player.hotbar.size():
			var new_item: Dictionary = (_held_item as Dictionary).duplicate(true)
			new_item["quantity"] = _held_count
			var old_item = _player.hotbar[target]
			_player.hotbar[target] = new_item
			if old_item is Dictionary:
				_player.store_item(old_item, int(old_item.get("quantity", 1)))
		_end_drag()
		return
	var inv_i: int = _inv_index(target)
	if inv_i < 0:
		_end_drag()
		return
	var new_item: Dictionary = (_held_item as Dictionary).duplicate(true)
	new_item["quantity"] = _held_count
	_player.shift_inventory_slot(inv_i, 1, 1)
	_player.inventory[inv_i] = new_item
	_end_drag()

func _place_one_at(target: int) -> void:
	## 右键放置 1 个物品到目标槽（堆叠 / 插入后移；快捷栏直接存储物品）
	if _held_item == null or _held_count <= 0:
		return
	var item_id: String = String(_held_item.get("id", ""))
	var target_item = _get_item_at(target)
	if target_item == null:
		if target >= COMBINED_MAIN_START:
			var inv_i: int = _inv_index(target)
			if inv_i < 0:
				return
			var single: Dictionary = (_held_item as Dictionary).duplicate(true)
			single["quantity"] = 1
			_player.inventory[inv_i] = single
		else:
			var single: Dictionary = (_held_item as Dictionary).duplicate(true)
			single["quantity"] = 1
			_player.hotbar[target] = single
		_held_count -= 1
		if _held_count <= 0:
			_end_drag()
		else:
			_held_label.text = "%s × %d" % [String(_held_item.get("name", "")), _held_count]
			_held_label.visible = true
	elif String((target_item as Dictionary).get("id", "")) == item_id:
		var max_stack: int = int((target_item as Dictionary).get("max_stack", 99))
		var cur_qty: int = int((target_item as Dictionary).get("quantity", 1))
		if cur_qty < max_stack:
			(target_item as Dictionary)["quantity"] = cur_qty + 1
			_held_count -= 1
			if _held_count <= 0:
				_end_drag()
			else:
				_held_label.text = "%s × %d" % [String(_held_item.get("name", "")), _held_count]
				_held_label.visible = true
	else:
		if target >= COMBINED_MAIN_START:
			var inv_i: int = _inv_index(target)
			if inv_i >= 0:
				var single: Dictionary = (_held_item as Dictionary).duplicate(true)
				single["quantity"] = 1
				_player.shift_inventory_slot(inv_i, 1, 1)
				_player.inventory[inv_i] = single
				_held_count -= 1
				if _held_count <= 0:
					_end_drag()
				else:
					_held_label.text = "%s × %d" % [String(_held_item.get("name", "")), _held_count]
					_held_label.visible = true
	EventBus.emit("hotbar_changed", {"index": _player.hotbar_index})

func _handle_release() -> void:
	if not _dragging:
		return
	if Engine.get_process_frames() <= _drag_frame:
		return
	if not Input.is_action_just_released("attack"):
		return
	var gpos: Vector2 = get_global_mouse_position()
	var target: int = _get_slot_at(gpos)
	if target >= 0 and target != _drag_source:
		_place_or_stack(target)
	else:
		_return_to_source()

func _return_to_source() -> void:
	## 将手中物品放回来源槽（左键取消时 / 右键部分拾取后点击空白）
	if _held_item == null or _drag_source < 0:
		_end_drag()
		return
	var inv_i: int = _inv_index(_drag_source)
	if inv_i >= 0:
		var existing = _player.inventory[inv_i]
		if existing == null:
			var restored: Dictionary = (_held_item as Dictionary).duplicate(true)
			restored["quantity"] = _held_count
			_player.inventory[inv_i] = restored
		elif String((existing as Dictionary).get("id", "")) == String(_held_item.get("id", "")):
			var cur_qty: int = int((existing as Dictionary).get("quantity", 1))
			(existing as Dictionary)["quantity"] = cur_qty + _held_count
		else:
			var restored: Dictionary = (_held_item as Dictionary).duplicate(true)
			restored["quantity"] = _held_count
			_player.inventory[inv_i] = restored
	elif _drag_source >= 0 and _drag_source < _player.hotbar.size():
		var existing = _player.hotbar[_drag_source]
		if existing == null:
			var restored: Dictionary = (_held_item as Dictionary).duplicate(true)
			restored["quantity"] = _held_count
			_player.hotbar[_drag_source] = restored
		elif String((existing as Dictionary).get("id", "")) == String(_held_item.get("id", "")):
			var cur_qty: int = int((existing as Dictionary).get("quantity", 1))
			(existing as Dictionary)["quantity"] = cur_qty + _held_count
		else:
			var restored: Dictionary = (_held_item as Dictionary).duplicate(true)
			restored["quantity"] = _held_count
			_player.hotbar[_drag_source] = restored
	_end_drag()
	EventBus.emit("hotbar_changed", {"index": _player.hotbar_index})

# ============================================================
# Tooltip
# ============================================================
func _create_tooltip() -> void:
	var TooltipScript: Script = preload("res://Core/UI/ItemTooltip.gd")
	_tooltip = TooltipScript.new()
	_tooltip.name = "InventoryTooltip"
	add_child(_tooltip)

func _update_inventory_hover() -> void:
	if not _tooltip or not _player or not _panel:
		return
	if _dragging:
		_tooltip.hide()
		return
	var gpos: Vector2 = get_global_mouse_position()
	for i in range(HOTBAR_COUNT + MAIN_COUNT):
		var idx: int = i if i < HOTBAR_COUNT else COMBINED_MAIN_START + (i - HOTBAR_COUNT)
		if _combined_slot_rect(idx).has_point(gpos):
			var item = _get_item_at(idx)
			if item != null and not item.is_empty():
				_tooltip.show_tooltip(item, get_viewport().get_mouse_position())
				return
	_tooltip.hide()

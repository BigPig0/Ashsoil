extends Control
class_name BuildingPanel
## 建造面板（红警2 风格竖长条）
## 紧贴右侧操作栏左侧显示
## 顶部两个 Tab：地形 / 建造
##
## 选中条目后 emit "edit_mode_changed" 事件：
##   {"mode": "terrain", "terrain": "grass"}    - 地形改造模式
##   {"mode": "building", "data": building_dict} - 建筑放置模式
##   {"mode": "none"}                            - 取消模式
##
## 可重载设计：
##   MOD 可通过 register_building_panel_tab 事件注册新 Tab
##   {"id": "mod_tab_id", "label": "MOD Tab", "loader": Callable}

const PANEL_WIDTH: int = 224
const SLOT_SIZE: int = 64
const SLOT_GAP: int = 4
const TAB_HEIGHT: int = 28
const TITLE_HEIGHT: int = 32
const TOOLBAR_WIDTH: int = 72  # RightToolbar 宽度（用于贴边定位）

# 启用的地形列表（从 DataRegistry 动态构建，不硬编码具体地形名）
# _ready 时填充：[{"type": "grass", "name": "草地"}, ...]
var _terrain_types: Array = []

var _panel: Panel
var _scroll: ScrollContainer
var _grid: GridContainer
var _tab_buttons: Dictionary = {}  # {tab_id: Button}
var _tab_order: Array[String] = []  # tab 顺序
var _current_tab: String = "terrain"
var _visible: bool = false
var _slot_entries: Array = []  # [{rect, data, tab}]
var _player: Player

func _ready() -> void:
	EventBus.subscribe("toggle_side_panel", _on_toggle_side_panel)
	EventBus.subscribe("register_building_panel_tab", _on_register_tab)
	_create_panel()
	hide()

# ============================================================
# 面板创建
# ============================================================
func _create_panel() -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var panel_h: float = vp.y * 0.7
	_panel = Panel.new()
	_panel.name = "BuildingPanel"
	_panel.size = Vector2(PANEL_WIDTH, panel_h)
	# 紧贴 RightToolbar 左侧
	_panel.position = Vector2(
		vp.x - TOOLBAR_WIDTH - 4 - PANEL_WIDTH - 4,
		(vp.y - panel_h) / 2.0
	)
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.15, 0.95)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.4, 0.4, 0.5)
	_panel.add_theme_stylebox_override("panel", style)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)

	# 标题
	var title: Label = Label.new()
	title.name = "Title"
	title.text = "建造"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color.WHITE)
	title.position = Vector2(10, 8)
	_panel.add_child(title)

	# 关闭按钮
	var close_btn: Button = Button.new()
	close_btn.name = "CloseBtn"
	close_btn.text = "X"
	close_btn.position = Vector2(PANEL_WIDTH - 30, 6)
	close_btn.size = Vector2(24, 24)
	close_btn.add_theme_font_size_override("font_size", 14)
	close_btn.pressed.connect(_on_close)
	_panel.add_child(close_btn)

	# Tab 容器（横向排列）
	# 使用 HBoxContainer 自动布局
	var tab_box: HBoxContainer = HBoxContainer.new()
	tab_box.name = "TabBox"
	tab_box.position = Vector2(4, TITLE_HEIGHT)
	tab_box.size = Vector2(PANEL_WIDTH - 8, TAB_HEIGHT)
	tab_box.mouse_filter = Control.MOUSE_FILTER_PASS
	tab_box.add_theme_constant_override("separation", 4)
	_panel.add_child(tab_box)
	# 暂存 tab_box 引用，注册 tab 时使用
	_panel.set_meta("tab_box", tab_box)

	# 内容滚动区
	_scroll = ScrollContainer.new()
	_scroll.name = "ScrollContainer"
	_scroll.position = Vector2(4, TITLE_HEIGHT + TAB_HEIGHT + 4)
	_scroll.size = Vector2(PANEL_WIDTH - 8, panel_h - TITLE_HEIGHT - TAB_HEIGHT - 8)
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_panel.add_child(_scroll)

	_grid = GridContainer.new()
	_grid.name = "ItemGrid"
	_grid.columns = 3
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid.add_theme_constant_override("h_separation", SLOT_GAP)
	_grid.add_theme_constant_override("v_separation", SLOT_GAP)
	_scroll.add_child(_grid)

	# 注册本体两个 Tab
	_register_tab_internal("terrain", "地形", Callable(self, "_load_terrain_items"))
	_register_tab_internal("building", "建造", Callable(self, "_load_building_items"))
	# 默认选中第一个
	_switch_tab("terrain")

func _register_tab_internal(tab_id: String, label: String, loader: Callable) -> void:
	var tab_box: HBoxContainer = _panel.get_meta("tab_box") as HBoxContainer
	if tab_box == null:
		return
	var btn: Button = Button.new()
	btn.name = "Tab_" + tab_id
	btn.text = label
	btn.toggle_mode = true
	btn.custom_minimum_size = Vector2((PANEL_WIDTH - 16) / 2, TAB_HEIGHT)
	btn.add_theme_font_size_override("font_size", 13)
	btn.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	btn.add_theme_color_override("font_pressed_color", Color(1.0, 0.85, 0.3))
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.button_pressed = (tab_id == _current_tab)
	btn.pressed.connect(_switch_tab.bind(tab_id))
	btn.set_meta("loader", loader)
	tab_box.add_child(btn)
	_tab_buttons[tab_id] = btn
	_tab_order.append(tab_id)

# ============================================================
# MOD Tab 注册
# ============================================================
func _on_register_tab(data: Variant) -> void:
	if not data is Dictionary:
		return
	var tab_id: String = data.get("id", "")
	if tab_id.is_empty() or _tab_buttons.has(tab_id):
		return
	var label: String = data.get("label", tab_id)
	var loader: Callable = data.get("loader", Callable())
	_register_tab_internal(tab_id, label, loader)

# ============================================================
# Tab 切换
# ============================================================
func _switch_tab(tab_id: String) -> void:
	if not _tab_buttons.has(tab_id):
		return
	_current_tab = tab_id
	# 更新所有 tab 按钮状态
	for tid in _tab_buttons.keys():
		var btn: Button = _tab_buttons[tid]
		btn.button_pressed = (tid == tab_id)
	_refresh_items()

# ============================================================
# 数据加载
# ============================================================
func _refresh_items() -> void:
	# 清空旧槽位
	for c in _grid.get_children():
		c.queue_free()
	_slot_entries.clear()
	if not _tab_buttons.has(_current_tab):
		return
	var btn: Button = _tab_buttons[_current_tab]
	var loader: Callable = btn.get_meta("loader", Callable())
	if loader.is_valid():
		loader.call()

func _load_terrain_items() -> void:
	## 地形 Tab：显示所有启用的地形（从 DataRegistry 动态读取）
	## 不再硬编码地形列表，由 terrain JSON 的 enabled 字段决定
	if _terrain_types.is_empty():
		_terrain_types = _build_terrain_types()
	for terrain in _terrain_types:
		_add_terrain_slot(terrain)

func _build_terrain_types() -> Array:
	## 从 DataRegistry 读取启用地形，构建 UI 显示列表
	## 返回 [{"type": "grass", "name": "草地"}, ...]
	var result: Array = []
	for terrain in DataRegistry.get_enabled_terrains():
		var ttype: String = String(terrain.get("id", "")).substr("terrain.".length())
		if ttype.is_empty():
			continue
		var tname: String = String(terrain.get("name", ttype))
		result.append({"type": ttype, "name": tname})
	return result

func _load_building_items() -> void:
	## 建造 Tab：显示所有建筑
	var all_buildings: Array = DataRegistry.get_all("buildings")
	for b in all_buildings:
		_add_building_slot(b)

func _add_terrain_slot(terrain: Dictionary) -> void:
	## 添加一个地形槽位到网格
	var ttype: String = terrain.get("type", "")
	var tname: String = terrain.get("name", ttype)
	# 槽位容器
	var slot: Panel = Panel.new()
	slot.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	slot.mouse_filter = Control.MOUSE_FILTER_STOP
	var slot_style: StyleBoxFlat = StyleBoxFlat.new()
	slot_style.bg_color = Color(0.15, 0.15, 0.2, 0.9)
	slot_style.border_width_left = 1
	slot_style.border_width_right = 1
	slot_style.border_width_top = 1
	slot_style.border_width_bottom = 1
	slot_style.border_color = Color(0.35, 0.35, 0.45)
	slot.add_theme_stylebox_override("panel", slot_style)
	_grid.add_child(slot)

	# 图标：加载对应 tile 贴图
	var tex: Texture2D = _load_terrain_texture(ttype)
	if tex != null:
		var icon: TextureRect = TextureRect.new()
		icon.texture = tex
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		icon.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 22)
		icon.position = Vector2(4, 3)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(icon)
	else:
		var placeholder: ColorRect = ColorRect.new()
		placeholder.color = Color(0.3, 0.3, 0.4, 0.8)
		placeholder.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 22)
		placeholder.position = Vector2(4, 3)
		placeholder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(placeholder)

	# 名称
	var label: Label = Label.new()
	label.text = tname
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.position = Vector2(2, SLOT_SIZE - 18)
	label.size = Vector2(SLOT_SIZE - 4, 14)
	label.clip_text = true
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(label)

	slot.tooltip_text = "%s\n类型: %s" % [tname, ttype]
	_slot_entries.append({"rect": slot, "data": terrain, "tab": "terrain"})

func _load_terrain_texture(ttype: String) -> Texture2D:
	## 加载对应地形的 tile 贴图（通用化，数据驱动）
	## 单 atlas 地形：返回整张贴图
	## 多 atlas 地形（如 dirt narrow/wide）：返回 narrow 版本
	## 路径来自 AssetsPaths.TERRAIN_TEXTURES（已扫描 terrain JSON 的 texture 字段）
	var path_entry = AssetsPaths.TERRAIN_TEXTURES.get(ttype, null)
	if path_entry == null:
		return null
	if path_entry is String:
		return AssetsPaths.load_texture(String(path_entry))
	if path_entry is Dictionary:
		# 多 atlas 地形：优先 narrow，回退 wide
		var narrow: String = String(path_entry.get("narrow", ""))
		if not narrow.is_empty():
			var tex = AssetsPaths.load_texture(narrow)
			if tex != null:
				return tex
		var wide: String = String(path_entry.get("wide", ""))
		if not wide.is_empty():
			return AssetsPaths.load_texture(wide)
	return null

func _add_building_slot(building: Dictionary) -> void:
	## 添加一个建筑槽位到网格
	var bid: String = building.get("id", "")
	var bname: String = building.get("name", bid)
	# 槽位容器
	var slot: Panel = Panel.new()
	slot.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	slot.mouse_filter = Control.MOUSE_FILTER_STOP
	var slot_style: StyleBoxFlat = StyleBoxFlat.new()
	slot_style.bg_color = Color(0.15, 0.15, 0.2, 0.9)
	slot_style.border_width_left = 1
	slot_style.border_width_right = 1
	slot_style.border_width_top = 1
	slot_style.border_width_bottom = 1
	slot_style.border_color = Color(0.35, 0.35, 0.45)
	slot.add_theme_stylebox_override("panel", slot_style)
	_grid.add_child(slot)

	# 图标
	var tex: Texture2D = AssetsPaths.get_building_texture(bid)
	if tex != null:
		var icon: TextureRect = TextureRect.new()
		icon.texture = tex
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 22)
		icon.position = Vector2(4, 3)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(icon)
	else:
		# 无贴图时显示一个色块占位
		var placeholder: ColorRect = ColorRect.new()
		placeholder.color = Color(0.3, 0.3, 0.4, 0.8)
		placeholder.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 22)
		placeholder.position = Vector2(4, 3)
		placeholder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(placeholder)

	# 名称
	var label: Label = Label.new()
	label.text = bname
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.position = Vector2(2, SLOT_SIZE - 18)
	label.size = Vector2(SLOT_SIZE - 4, 14)
	label.clip_text = true
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(label)

	# tooltip 显示材料消耗
	var costs: Array = building.get("material_cost", [])
	var tip: String = "%s\n%s\n" % [bname, bid]
	if costs.size() > 0:
		tip += "材料:\n"
		for cost in costs:
			var cost_id: String = cost.get("id", "")
			var count: int = cost.get("count", 0)
			tip += "  %s x%d\n" % [cost_id, count]
	else:
		tip += "无需材料\n"
	slot.tooltip_text = tip

	_slot_entries.append({"rect": slot, "data": building, "tab": _current_tab})

# ============================================================
# 鼠标点击处理
# ============================================================
func _process(_delta: float) -> void:
	if not _visible:
		return
	# 左键选中条目
	if Input.is_action_just_pressed("attack"):
		var mouse_local: Vector2 = _panel.get_local_mouse_position()
		var panel_rect: Rect2 = Rect2(Vector2.ZERO, _panel.size)
		if not panel_rect.has_point(mouse_local):
			return
		var grid_local: Vector2 = mouse_local - _grid.get_global_position() + _panel.get_global_position()
		# 修正：用 _grid 的本地坐标
		var grid_pos: Vector2 = _panel.get_global_transform().affine_inverse() * _grid.get_global_position()
		# 简化：直接遍历 slot 检测命中
		for entry in _slot_entries:
			var slot: Panel = entry.get("rect", null)
			if slot == null:
				continue
			var slot_rect: Rect2 = Rect2(slot.global_position, slot.size)
			if slot_rect.has_point(get_global_mouse_position()):
				_on_slot_clicked(entry)
				return

func _on_slot_clicked(entry: Dictionary) -> void:
	var building: Dictionary = entry.get("data", {})
	if building.is_empty():
		return
	var tab: String = entry.get("tab", "")
	# 高亮选中
	for e in _slot_entries:
		var s: Panel = e.get("rect", null)
		if s == null:
			continue
		var style: StyleBoxFlat = s.get_theme_stylebox("panel") as StyleBoxFlat
		if style != null:
			if e == entry:
				# 选中态
				var sel_style: StyleBoxFlat = style.duplicate() as StyleBoxFlat
				sel_style.bg_color = Color(0.35, 0.3, 0.15, 0.95)
				sel_style.border_color = Color(1.0, 0.85, 0.3)
				s.remove_theme_stylebox_override("panel")
				s.add_theme_stylebox_override("panel", sel_style)
			else:
				# 恢复默认
				var def_style: StyleBoxFlat = style.duplicate() as StyleBoxFlat
				def_style.bg_color = Color(0.15, 0.15, 0.2, 0.9)
				def_style.border_color = Color(0.35, 0.35, 0.45)
				s.remove_theme_stylebox_override("panel")
				s.add_theme_stylebox_override("panel", def_style)
	# 发出选中事件 - 根据 tab 类型发不同的 edit_mode
	if tab == "terrain":
		EventBus.emit("edit_mode_changed", {
			"mode": "terrain",
			"terrain": building.get("type", "")
		})
	else:
		EventBus.emit("edit_mode_changed", {
			"mode": "building",
			"data": building,
			"id": building.get("id", "")
		})

# ============================================================
# 显示/隐藏
# ============================================================
func _on_toggle_side_panel(data: Variant) -> void:
	if not data is Dictionary:
		return
	var panel_id: String = data.get("id", "")
	if panel_id != "building":
		return
	_visible = not _visible
	if _visible:
		_switch_tab(_current_tab)
		show()
	else:
		hide()

func _on_close() -> void:
	_visible = false
	hide()

# ============================================================
# 公开 API
# ============================================================
func refresh() -> void:
	## 公开方法：MOD 修改数据后可调用刷新
	_refresh_items()

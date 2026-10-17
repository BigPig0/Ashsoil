extends Control
class_name TalentPanel
## 天赋面板（被动技能）
## 显示角色已生效的天赋（talent_slots 全部生效）。3 列（COLUMNS）× 最多 8 行（ROW_VISIBLE）网格，
## 可视窗口 3×8=24 格，超出用滚动条滑动。
## 面板固定在屏幕最左侧（天赋按钮上方），与背包/技能面板可同屏显示（不互斥）。
## talent_max_count 决定显示多少格：若为 N，则只显示 N 格（不足 3×8 时多出的空间不绘制）。
## 右键点击生效天赋 → 移除（remove_talent，失效）。

const SLOT_SIZE: int = 48
const SLOT_GAP: int = 4
const COLUMNS: int = 3
const ROWS_VISIBLE: int = 8          # 可视行数（最多同时显示 24 格）
const GRID_VISIBLE: int = COLUMNS * ROWS_VISIBLE
const HOTBAR_Y: int = 20

var _panel: Panel
var _visible_flag: bool = false
var _player: Player
var _cells: Array = []               # [{ "index": 当前 talent_slots 下标, "rect": 全局矩形 }]
var _scroll: ScrollContainer
var _grid: Control
var _tooltip

func _ready() -> void:
	EventBus.subscribe("toggle_talent_panel", _on_toggle)
	# 不订阅 ui_panel_opened、不发出该事件 → 与其他面板可同时显示
	var script: Script = preload("res://Core/UI/ItemTooltip.gd")
	_tooltip = script.new()
	_tooltip.name = "TalentTooltip"
	_tooltip.z_index = 100  # 置于面板之上，避免被 _panel 遮挡
	add_child(_tooltip)
	hide()

func _on_toggle(_data = null) -> void:
	_visible_flag = not _visible_flag
	if _visible_flag:
		_ensure_player()
		_build()
		_bring_to_front()
		show()
	else:
		_close()

func _close() -> void:
	_visible_flag = false
	if _tooltip:
		_tooltip.hide()
	hide()

func _bring_to_front() -> void:
	# 让本面板显示在最上层（与其他面板同屏时的层级）
	z_index = 50
	move_to_front()

func _ensure_player() -> void:
	if not _player or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Player

func _resolve_skill(t: Dictionary) -> Dictionary:
	var data_v: Variant = DataRegistry.get_talent(String(t.get("id", "")))
	if data_v is Dictionary and not (data_v as Dictionary).is_empty():
		var merged: Dictionary = (data_v as Dictionary).duplicate(true)
		merged.merge(t)
		return merged
	return t

func _build() -> void:
	_ensure_player()
	if _panel:
		_panel.queue_free()
		_panel = null
	var vp: Vector2 = get_viewport().get_visible_rect().size
	_cells.clear()

	var max_count: int = _player.talent_max_count if _player else 24
	# 格子总数（3 列/行）；可视最多 8 行（=24 格），超出用滚动条
	var total_rows: int = maxi(1, ceili(float(max_count) / float(COLUMNS)))
	var view_rows: int = clampi(total_rows, 1, ROWS_VISIBLE)
	var grid_w: float = COLUMNS * (SLOT_SIZE + SLOT_GAP) + 6
	var grid_area_h: float = view_rows * (SLOT_SIZE + SLOT_GAP) + 4
	var panel_w: float = grid_w + 8
	var panel_h: float = 34 + grid_area_h  # 标题 + 可视网格
	var grid_content_h: float = total_rows * (SLOT_SIZE + SLOT_GAP)  # 全部格子（>可视时触发滚动）

	# 位置：屏幕最左侧、天赋按钮正上方
	# HUD：背包按钮 y=viewport_y-HOTBAR_Y-SLOT_SIZE-8-50；天赋按钮 y=背包按钮.y-92
	# 天赋按钮顶 = 天赋按钮.y（高 40）；面板底需在按钮顶之上
	var inventory_btn_y: float = vp.y - HOTBAR_Y - SLOT_SIZE - 8 - 50
	var talent_btn_top: float = inventory_btn_y - 92
	var py: float = talent_btn_top - panel_h - 10
	if py < 0:
		py = 8

	_panel = Panel.new()
	_panel.name = "TalentPanel"
	_panel.size = Vector2(panel_w, panel_h)
	_panel.position = Vector2(8, py)
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.15, 0.92)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.5, 0.45, 0.35)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var title: Label = Label.new()
	title.text = "天赋 (%d)" % _player.talent_slots.size()
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", Color.WHITE)
	title.position = Vector2(8, 4)
	_panel.add_child(title)

	var close_btn: Button = Button.new()
	close_btn.name = "TalentClose"
	close_btn.text = "X"
	close_btn.position = Vector2(panel_w - 30, 3)
	close_btn.size = Vector2(24, 24)
	close_btn.add_theme_font_size_override("font_size", 14)
	close_btn.pressed.connect(_on_toggle)
	_panel.add_child(close_btn)

	# 网格容器（固定可视高度；超出的可滚动）
	_scroll = ScrollContainer.new()
	_scroll.name = "TalentScroll"
	_scroll.position = Vector2(4, 28)
	_scroll.size = Vector2(grid_w + 8, grid_area_h)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_panel.add_child(_scroll)

	_grid = Control.new()
	_grid.name = "TalentGrid"
	_grid.custom_minimum_size = Vector2(grid_w, grid_content_h)
	_grid.position = Vector2.ZERO
	_scroll.add_child(_grid)

	# 绘制 grid 上的槽位（最多 max_count 格，超出则不绘制）
	for i in range(max_count):
		var col: int = i % COLUMNS
		var row: int = i / COLUMNS
		var cell_pos: Vector2 = Vector2(2 + col * (SLOT_SIZE + SLOT_GAP), 2 + row * (SLOT_SIZE + SLOT_GAP))
		var cell: ColorRect = ColorRect.new()
		cell.name = "TalentCell%d" % i
		cell.size = Vector2(SLOT_SIZE, SLOT_SIZE)
		cell.position = cell_pos
		# 先入树（底层），icon/label 后入树绘制其上
		_grid.add_child(cell)
		# 已有天赋：突出显示 + 图标；否则空槽
		var t: Variant = _player.talent_slots[i] if i < _player.talent_slots.size() else null
		if t is Dictionary:
			cell.color = Color(0.25, 0.4, 0.3, 0.95)
			var talent_data: Dictionary = _resolve_skill(t as Dictionary)
			# 天赋图标（有 icon 配置用配置贴图，否则统一默认图标）
			var icon: TextureRect = TextureRect.new()
			icon.name = "TalentIcon%d" % i
			icon.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 8)
			icon.position = cell.position + Vector2(4, 4)
			icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			icon.texture = AssetsPaths.get_icon_or_default(String(talent_data.get("id", "")))
			_grid.add_child(icon)
			var lab: Label = Label.new()
			lab.text = String(talent_data.get("name", "天赋"))
			lab.add_theme_font_size_override("font_size", 10)
			lab.add_theme_color_override("font_color", Color.WHITE)
			lab.position = cell.position + Vector2(3, 3)
			lab.size = Vector2(SLOT_SIZE - 6, SLOT_SIZE - 6)
			lab.clip_text = true
			lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			lab.visible = false  # 图标已覆盖格子，名称走 tooltip
			_grid.add_child(lab)
			# 记录节点（供悬浮/右键点击时取实时全局矩形，滚动后仍准）
			_cells.append({"index": i, "node": cell})
			cell.mouse_filter = Control.MOUSE_FILTER_PASS
		else:
			cell.color = Color(0.2, 0.2, 0.28, 0.5)

func _process(_delta: float) -> void:
	if not _visible_flag:
		return
	_ensure_player()
	_update_hover_tooltip()
	_handle_click()

func _update_hover_tooltip() -> void:
	## 悬停生效天赋格时显示详细信息，脱离则隐藏
	if not _tooltip:
		return
	var gpos: Vector2 = get_global_mouse_position()
	for entry in _cells:
		if (entry["node"] as Control).get_global_rect().has_point(gpos):
			var t: Variant = _player.talent_slots[entry["index"]] if (_player and entry["index"] < _player.talent_slots.size()) else null
			if t is Dictionary:
				_tooltip.show_tooltip(_resolve_skill(t as Dictionary), gpos)
				return
	_tooltip.hide()

func _handle_click() -> void:
	if not _panel:
		return
	var gpos: Vector2 = get_global_mouse_position()
	# 右键：移除生效天赋
	if Input.is_action_just_pressed("interact"):
		for entry in _cells:
			if (entry["node"] as Control).get_global_rect().has_point(gpos):
				if _player and entry["index"] < _player.talent_slots.size():
					_player.remove_talent(entry["index"])
					_player.refresh_talent_effects()
					EventBus.emit("hotbar_changed", {"index": _player.hotbar_index})
				_build()
				return
		return
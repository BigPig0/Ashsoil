extends CanvasLayer
class_name TalentUI3D
## 3D 天赋面板（2D 布局基准：左侧，标题"天赋 (N)" + 关闭 X + 格子列表）
##
## 天赋来源：创建角色时随机生成（开局 2 个）；游戏中仅小概率特殊事件可习得（MOD 注入点）
## 本面板只展示已获得天赋（格子 + tooltip），无学习列表

signal closed

var player: Player3D = null
var _panel: PanelContainer = null
var _title_label: Label = null
var _grid: GridContainer = null


func setup(p_player: Player3D) -> void:
	player = p_player


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.name = "TalentPanel"
	# 左侧（2D 布局基准：天赋面板在屏幕左上）
	_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	_panel.position = Vector2(24, 220)
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)
	# 标题行：天赋 (N) + 关闭 X
	var title_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(title_row)
	_title_label = UITheme3D.label(I18nManager.t("ui.talent.title", {"count": 0}), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	title_row.add_child(_title_label)
	var spacer: Control = Control.new()
	spacer.custom_minimum_size = Vector2(90, 0)
	title_row.add_child(spacer)
	var close_btn: Button = UITheme3D.ghost_button("X", Vector2(36, 30))
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(close)
	title_row.add_child(close_btn)
	# 天赋格子（5 列）
	_grid = GridContainer.new()
	_grid.columns = 5
	_grid.add_theme_constant_override("h_separation", 6)
	_grid.add_theme_constant_override("v_separation", 6)
	vbox.add_child(_grid)
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	if player != null:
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
	_title_label.text = I18nManager.t("ui.talent.title", {"count": player.talents.size()})
	for child in _grid.get_children():
		child.queue_free()
	for t in player.talents:
		var data_v = DataRegistry.get_talent(str((t as Dictionary).get("id", "")))
		if not (data_v is Dictionary):
			continue
		var data: Dictionary = data_v
		var cell: Button = Button.new()
		cell.custom_minimum_size = Vector2(72, 72)
		cell.focus_mode = Control.FOCUS_NONE
		UITheme3D.apply_slot(cell, false)
		var icon: ItemIconView = ItemIconView.new()
		icon.size = Vector2(56, 56)
		icon.position = Vector2(8, 8)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.set_item(data)
		cell.add_child(icon)
		cell.tooltip_text = "%s\n%s" % [I18nManager.data_display_name(data, "?"), I18nManager.data_text(data, "description")]
		_grid.add_child(cell)

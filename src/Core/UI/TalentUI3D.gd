extends CanvasLayer
class_name TalentUI3D
## 3D 天赋面板（移植 2D TalentPanel，§2.18.12 被动天赋）
##
## J 键开关；列表声明驱动（talents 数据），学习 → Player3D.learn_talent（attr_boosts 加成生效）

signal closed

var player: Player3D = null
var _panel: PanelContainer = null
var _list_box: VBoxContainer = null


func setup(p_player: Player3D) -> void:
	player = p_player


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.name = "TalentPanel"
	# 左侧（2D 布局基准：天赋面板在屏幕左上）
	_panel.position = Vector2(24, 220)
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)
	var title: Label = Label.new()
	title.text = "天赋（J/Esc 关闭）"
	title.add_theme_font_size_override("font_size", 22)
	vbox.add_child(title)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(430, 420)
	vbox.add_child(scroll)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 4)
	scroll.add_child(_list_box)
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
	var talents: Array = DataRegistry.get_all("talents")
	for talent in talents:
		if not (talent is Dictionary) or talent.is_empty():
			continue
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		_list_box.add_child(row)
		var info: Label = Label.new()
		info.custom_minimum_size = Vector2(280, 0)
		info.text = "%s\n  %s" % [str(talent.get("name", "?")), str(talent.get("description", ""))]
		info.add_theme_font_size_override("font_size", 14)
		row.add_child(info)
		var learned: bool = player.has_talent(str(talent.get("id", "")))
		var btn: Button = Button.new()
		btn.text = "已学习" if learned else "学习"
		btn.disabled = learned
		btn.focus_mode = Control.FOCUS_NONE
		if not learned:
			btn.pressed.connect(_on_learn_pressed.bind(talent))
		row.add_child(btn)


func _on_learn_pressed(talent: Dictionary) -> void:
	if player.learn_talent(talent):
		refresh()

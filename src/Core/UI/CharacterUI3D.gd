extends CanvasLayer
class_name CharacterUI3D
## 3D 角色数据面板（移植 2D HUD 属性显示，§2.11 属性体系）
##
## G 键开关；属性六项（基础+天赋加成）、HP/异能能量、已学天赋摘要

signal closed

var player: Player3D = null
var character_name: String = "旅人"
var _panel: PanelContainer = null
var _attr_label: Label = null
var _talent_label: Label = null


func setup(p_player: Player3D, p_name: String = "") -> void:
	player = p_player
	if p_name != "":
		character_name = p_name


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.name = "CharacterPanel"
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)
	var title: Label = Label.new()
	title.text = "角色数据（G/Esc 关闭）"
	title.add_theme_font_size_override("font_size", 22)
	vbox.add_child(title)
	_attr_label = Label.new()
	_attr_label.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_attr_label)
	_talent_label = Label.new()
	_talent_label.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_talent_label)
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
	if player == null:
		return
	var bonus: Dictionary = player.get_talent_stat_bonus()
	var lines: PackedStringArray = PackedStringArray()
	lines.append("姓名：%s" % character_name)
	lines.append("生命：%d/%d    异能能量：%d/%d" % [int(player.hp), int(player.max_hp), int(player.energy), int(Player3D.ENERGY_MAX)])
	lines.append("---------- 属性（基础+天赋） ----------")
	for pair in [["strength", "力量"], ["defense", "防御"], ["intelligence", "智力"], ["ability", "异能"], ["charisma", "魅力"], ["luck", "幸运"]]:
		var attr: String = pair[0]
		var label: String = pair[1]
		var base: int = int(player.attributes.get(attr, 10))
		var extra: int = int(bonus.get(attr, 0))
		if extra != 0:
			lines.append("%s：%d（+%d）" % [label, base + extra, extra])
		else:
			lines.append("%s：%d" % [label, base])
	lines.append("护甲：%d    移速加成：%d" % [int(bonus.get("armor", 0)), int(bonus.get("agility", 0))])
	_attr_label.text = "\n".join(lines)
	var learned: PackedStringArray = PackedStringArray()
	for t in player.talents:
		var data_v = DataRegistry.get_talent(str((t as Dictionary).get("id", "")))
		if data_v is Dictionary:
			learned.append(str((data_v as Dictionary).get("name", "?")))
	_talent_label.text = "已学天赋：%s" % ("、".join(learned) if learned.size() > 0 else "无")

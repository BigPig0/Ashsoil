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
var _equip_list: VBoxContainer = null


func setup(p_player: Player3D, p_name: String = "") -> void:
	player = p_player
	if p_name != "":
		character_name = p_name


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.name = "CharacterPanel"
	_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)
	var title: Label = UITheme3D.label("角色数据（G/Esc 关闭）", UITheme3D.FONT_H2, UITheme3D.ACCENT)
	vbox.add_child(title)
	_attr_label = Label.new()
	_attr_label.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_attr_label)
	_talent_label = Label.new()
	_talent_label.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_talent_label)
	# 装备列表（滚动）
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(420, 220)
	vbox.add_child(scroll)
	_equip_list = VBoxContainer.new()
	_equip_list.add_theme_constant_override("separation", 4)
	scroll.add_child(_equip_list)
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
	lines.append("饱食：%d  饥渴：%d  体力：%d" % [int(player.hunger), int(player.thirst), int(player.stamina)])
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
	lines.append("护甲：%d    移速加成：%d" % [int(player.player_armor), int(bonus.get("agility", 0))])
	_attr_label.text = "\n".join(lines)
	# 装备六槽（§2.19 移植）
	var slot_names: Dictionary = {
		"head": "头部", "body_top": "上装", "body_bottom": "下装",
		"shoes": "鞋", "left_hand": "左手", "right_hand": "右手",
		"accessory_1": "配饰1", "accessory_2": "配饰2", "accessory_3": "配饰3",
		"accessory_4": "配饰4", "accessory_5": "配饰5",
	}
	var equip_lines: PackedStringArray = PackedStringArray()
	equip_lines.append("---------- 装备 ----------")
	# 已学天赋摘要（§2.18.12）
	var learned: PackedStringArray = PackedStringArray()
	for t in player.talents:
		var data_v = DataRegistry.get_talent(str((t as Dictionary).get("id", "")))
		if data_v is Dictionary:
			learned.append(str((data_v as Dictionary).get("name", "?")))
	equip_lines.append("已学天赋：%s" % ("、".join(learned) if learned.size() > 0 else "无"))
	for slot in ["head", "body_top", "body_bottom", "shoes", "left_hand", "right_hand", "accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5"]:
		var item: Dictionary = player.equipment.get(slot, {})
		var slot_name: String = slot_names.get(slot, slot)
		if not item.is_empty():
			var durability_text: String = ""
			if item.has("durability"):
				durability_text = "（耐久 %d）" % int(item["durability"])
			var effect_text: String = str(item.get("effect_text", ""))
			if effect_text != "":
				durability_text += "（%s）" % effect_text
			equip_lines.append("%s：%s%s" % [slot_name, str(item.get("name", "?")), durability_text])
		else:
			equip_lines.append("%s：空" % slot_name)
	var set_buff: Dictionary = player.get_armor_set_buff()
	if not set_buff.is_empty():
		equip_lines.append("套装效果：%s - %s" % [str(set_buff.get("set_name", "套装")), str(set_buff.get("description", ""))])
	# 可装备列表（背包中的装备物品）
	equip_lines.append("---------- 可装备（点击装备） ----------")
	_talent_label.text = "\n".join(equip_lines)
	for child in _equip_list.get_children():
		child.queue_free()
	for slot_item in player.inv.inventory:
		if slot_item is Dictionary:
			var item: Dictionary = slot_item
			var slot: String = player._slot_for_item(item)
			if slot == "":
				continue
			var row: HBoxContainer = HBoxContainer.new()
			row.add_theme_constant_override("separation", 8)
			_equip_list.add_child(row)
			var info: Label = Label.new()
			info.text = "%s ×%d [%s]" % [str(item.get("name", "?")), int(item.get("quantity", 1)), slot_names.get(slot, slot)]
			info.add_theme_font_size_override("font_size", 13)
			row.add_child(info)
			var equip_btn: Button = Button.new()
			equip_btn.text = "装备"
			equip_btn.focus_mode = Control.FOCUS_NONE
			equip_btn.pressed.connect(_on_equip_pressed.bind(item.duplicate(true)))
			row.add_child(equip_btn)
	# 槽位卸下按钮
	for slot in ["head", "body_top", "body_bottom", "shoes", "left_hand", "right_hand", "accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5"]:
		var item: Dictionary = player.equipment.get(slot, {})
		if not item.is_empty():
			var row2: HBoxContainer = HBoxContainer.new()
			_equip_list.add_child(row2)
			var info2: Label = Label.new()
			info2.text = "%s：%s" % [slot_names.get(slot, slot), str(item.get("name", "?"))]
			info2.add_theme_font_size_override("font_size", 13)
			row2.add_child(info2)
			var unequip_btn: Button = Button.new()
			unequip_btn.text = "卸下"
			unequip_btn.focus_mode = Control.FOCUS_NONE
			unequip_btn.pressed.connect(func() -> void:
				player.unequip_slot(slot)
				refresh())
			row2.add_child(unequip_btn)


func _on_equip_pressed(item: Dictionary) -> void:
	if not player.equip_item(item):
		_show_equip_fail()
	refresh()


func _show_equip_fail() -> void:
	pass

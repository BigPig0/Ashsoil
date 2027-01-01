extends CanvasLayer
class_name CharacterUI3D
## 3D 角色数据面板（移植 2D HUD 属性显示，§2.11 属性体系）
##
## G 键开关；属性六项（基础+天赋加成）、HP/异能能量、已学天赋摘要

signal closed

var player: Player3D = null
var character_name: String = ""
var _panel: PanelContainer = null
var _title_label: Label = null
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
	var title: Label = UITheme3D.label(I18nManager.t("ui.character.title_full"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_title_label = title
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
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	if _title_label != null:
		_title_label.text = I18nManager.t("ui.character.title_full")
	if visible:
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
	if player == null:
		return
	var bonus: Dictionary = player.get_talent_stat_bonus()
	var lines: PackedStringArray = PackedStringArray()
	var display_name: String = character_name if not character_name.is_empty() else I18nManager.t("game.character.default_name")
	lines.append(I18nManager.t("ui.character.name", {"name": display_name}))
	lines.append(I18nManager.t("ui.character.hp_energy", {
		"hp": int(player.hp), "max_hp": int(player.max_hp),
		"energy": int(player.energy), "max_energy": int(player.get_max_energy()),
	}))
	if player.ability_awakened:
		var aff_key: String = "ability.affinity." + player.ability_affinity
		var aff_text: String = I18nManager.t(aff_key)
		lines.append(I18nManager.t("ui.character.ability_line", {
			"affinity": aff_text, "level": player.ability_level, "max_level": player.ability_max_level,
			"exp": int(player.ability_exp), "need": int(player.ability_exp_required),
		}))
		var ability_names: PackedStringArray = PackedStringArray()
		for sid_v in player.ability_skills:
			var sid: String = str(sid_v)
			var skill_data = DataRegistry.get_data("skills", sid)
			if not (skill_data is Dictionary) or (skill_data as Dictionary).is_empty():
				skill_data = DataRegistry.get_data("abilities", sid)
			if skill_data is Dictionary and not (skill_data as Dictionary).is_empty():
				ability_names.append(I18nManager.data_display_name(skill_data as Dictionary, sid))
			else:
				ability_names.append(sid)
		var ability_list: String = I18nManager.t("game.list_separator").join(ability_names) if not ability_names.is_empty() else I18nManager.t("ui.character.none")
		lines.append(I18nManager.t("ui.character.ability_skills", {"skills": ability_list}))
	elif player.ability_max_level > 0:
		lines.append(I18nManager.t("ui.character.ability_unawakened"))
	lines.append(I18nManager.t("ui.character.status", {
		"hunger": int(player.hunger), "thirst": int(player.thirst), "stamina": int(player.stamina),
	}))
	lines.append(I18nManager.t("ui.character.attr_divider"))
	# 属性行按 attr.* 配置渲染（MOD 可增删属性）；未配置属性时回退内置清单
	var attr_pairs: Array = []
	for cfg_v in DataRegistry.get_all("status_attrs"):
		if not (cfg_v is Dictionary):
			continue
		var cfg: Dictionary = cfg_v
		var aid: String = str(cfg.get("id", ""))
		if aid.begins_with("attr."):
			attr_pairs.append([aid.trim_prefix("attr."), I18nManager.data_display_name(cfg, "ui.character.attr." + aid.trim_prefix("attr."))])
	if attr_pairs.is_empty():
		attr_pairs = [["strength", I18nManager.t("ui.character.attr.strength")], ["defense", I18nManager.t("ui.character.attr.defense")], ["intelligence", I18nManager.t("ui.character.attr.intelligence")], ["ability", I18nManager.t("ui.character.attr.ability")], ["charisma", I18nManager.t("ui.character.attr.charisma")], ["luck", I18nManager.t("ui.character.attr.luck")]]
	for pair_v in attr_pairs:
		var pair: Array = pair_v
		var attr: String = str(pair[0])
		var label: String = str(pair[1])
		var base: int = int(player.attributes.get(attr, 10))
		var extra: int = int(bonus.get(attr, 0))
		if extra != 0:
			lines.append(I18nManager.t("ui.character.attr_value_bonus", {"label": label, "value": base + extra, "bonus": extra}))
		else:
			lines.append(I18nManager.t("ui.character.attr_value", {"label": label, "value": base}))
	lines.append(I18nManager.t("ui.character.basic_talents"))
	lines.append(BasicTalents.summary_text(player.basic_talents))
	lines.append(I18nManager.t("ui.character.armor_speed", {
		"armor": int(player.player_armor), "speed": int(bonus.get("agility", 0)),
	}))
	lines.append(I18nManager.t("ui.character.backpack_slots", {
		"value": player.get_inventory_capacity(), "bonus": player.get_inventory_slots_bonus(),
	}))
	_attr_label.text = "\n".join(lines)
	# 装备六槽（§2.19 移植）
	var slot_names: Dictionary = {
		"head": "ui.character.slot.head", "body_top": "ui.character.slot.body_top",
		"body_bottom": "ui.character.slot.body_bottom", "shoes": "ui.character.slot.shoes",
		"backpack": "ui.character.slot.backpack",
		"left_hand": "ui.character.slot.left_hand", "right_hand": "ui.character.slot.right_hand",
		"accessory_1": "ui.character.slot.accessory_1", "accessory_2": "ui.character.slot.accessory_2",
		"accessory_3": "ui.character.slot.accessory_3", "accessory_4": "ui.character.slot.accessory_4",
		"accessory_5": "ui.character.slot.accessory_5",
	}
	var equip_lines: PackedStringArray = PackedStringArray()
	equip_lines.append(I18nManager.t("ui.character.equip_divider"))
	# 已学天赋摘要（§2.18.12）
	var learned: PackedStringArray = PackedStringArray()
	for t in player.talents:
		var data_v = DataRegistry.get_talent(str((t as Dictionary).get("id", "")))
		if data_v is Dictionary:
			learned.append(I18nManager.data_display_name(data_v as Dictionary, "?"))
	var learned_text: String = I18nManager.t("game.list_separator").join(learned) if learned.size() > 0 else I18nManager.t("ui.character.none")
	equip_lines.append(I18nManager.t("ui.character.talents", {"list": learned_text}))
	for slot in ["head", "body_top", "body_bottom", "shoes", "backpack", "left_hand", "right_hand", "accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5"]:
		var item: Dictionary = player.equipment.get(slot, {})
		var slot_name: String = I18nManager.t(String(slot_names.get(slot, slot)))
		if not item.is_empty():
			var durability_text: String = ""
			if item.has("durability"):
				var dur_val: int = int(item["durability"])
				if dur_val < 0:
					durability_text = I18nManager.t("ui.character.durability_infinite")
				else:
					durability_text = I18nManager.t("ui.character.durability", {"value": dur_val})
					if dur_val == 0:
						durability_text += I18nManager.t("ui.tooltip.durability_broken")
			var effect_text: String = str(item.get("effect_text", ""))
			if effect_text != "":
				durability_text += I18nManager.t("ui.character.effect", {"value": effect_text})
			equip_lines.append(I18nManager.t("ui.character.equip_line", {
				"slot": slot_name, "name": I18nManager.data_display_name(item, "?"), "extra": durability_text,
			}))
		else:
			equip_lines.append(I18nManager.t("ui.character.empty_slot", {"slot": slot_name}))
	var set_buff: Dictionary = player.get_armor_set_buff()
	if not set_buff.is_empty():
		equip_lines.append(I18nManager.t("ui.character.set_buff", {
			"name": str(set_buff.get("set_name", I18nManager.t("ui.character.set_name_fallback"))),
			"desc": str(set_buff.get("description", "")),
		}))
	# 可装备列表（背包中的装备物品）
	equip_lines.append(I18nManager.t("ui.character.equippable_divider"))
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
			info.text = I18nManager.t("ui.character.item_line", {
				"name": I18nManager.data_display_name(item, "?"), "count": int(item.get("quantity", 1)),
				"slot": I18nManager.t(String(slot_names.get(slot, slot))),
			})
			info.add_theme_font_size_override("font_size", 13)
			row.add_child(info)
			var equip_btn: Button = Button.new()
			equip_btn.text = I18nManager.t("ui.character.equip")
			equip_btn.focus_mode = Control.FOCUS_NONE
			equip_btn.pressed.connect(_on_equip_pressed.bind(item.duplicate(true)))
			row.add_child(equip_btn)
	# 槽位卸下按钮
	for slot in ["head", "body_top", "body_bottom", "shoes", "backpack", "left_hand", "right_hand", "accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5"]:
		var item: Dictionary = player.equipment.get(slot, {})
		if not item.is_empty():
			var row2: HBoxContainer = HBoxContainer.new()
			_equip_list.add_child(row2)
			var info2: Label = Label.new()
			info2.text = I18nManager.t("ui.character.equip_line", {
				"slot": I18nManager.t(String(slot_names.get(slot, slot))),
				"name": I18nManager.data_display_name(item, "?"), "extra": "",
			})
			info2.add_theme_font_size_override("font_size", 13)
			row2.add_child(info2)
			var unequip_btn: Button = Button.new()
			unequip_btn.text = I18nManager.t("ui.character.unequip")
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

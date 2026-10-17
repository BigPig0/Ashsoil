extends Control
class_name ItemTooltip
## 物品悬浮提示框
## 鼠标悬停在物品槽上时显示物品详细信息

const PADDING: int = 10
const MAX_WIDTH: int = 220

var _bg: Panel
var _name_label: Label
var _type_label: Label
var _desc_label: Label
var _stats_label: Label

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_create_tooltip()
	hide()

func _create_tooltip() -> void:
	_bg = Panel.new()
	_bg.name = "TooltipBg"
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.08, 0.12, 0.95)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.border_color = Color(0.5, 0.5, 0.6)
	style.corner_radius_top_left = 4
	style.corner_radius_top_right = 4
	style.corner_radius_bottom_left = 4
	style.corner_radius_bottom_right = 4
	_bg.add_theme_stylebox_override("panel", style)
	add_child(_bg)

	# 物品名称
	_name_label = Label.new()
	_name_label.name = "ItemName"
	_name_label.add_theme_font_size_override("font_size", 14)
	_name_label.position = Vector2(PADDING, PADDING)
	add_child(_name_label)

	# 物品类型
	_type_label = Label.new()
	_type_label.name = "ItemType"
	_type_label.add_theme_font_size_override("font_size", 11)
	_type_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.65))
	_type_label.position = Vector2(PADDING, PADDING + 20)
	add_child(_type_label)

	# 描述
	_desc_label = Label.new()
	_desc_label.name = "ItemDesc"
	_desc_label.add_theme_font_size_override("font_size", 11)
	_desc_label.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
	_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_desc_label.position = Vector2(PADDING, PADDING + 38)
	add_child(_desc_label)

	# 属性
	_stats_label = Label.new()
	_stats_label.name = "ItemStats"
	_stats_label.add_theme_font_size_override("font_size", 11)
	_stats_label.add_theme_color_override("font_color", Color(0.55, 0.8, 0.55))
	_stats_label.position = Vector2(PADDING, PADDING + 56)
	add_child(_stats_label)

func show_tooltip(item: Dictionary, screen_pos: Vector2) -> void:
	if item == null or item.is_empty():
		hide()
		return

	var item_type: String = item.get("type", "")
	var item_id: String = item.get("id", "")
	var item_name: String = item.get("name", item_id)
	var desc: String = item.get("description", "")

	# 设置名称和颜色
	_name_label.text = item_name
	_name_label.add_theme_color_override("font_color", _get_rarity_color(item.get("rarity", 0)))

	# 设置类型
	_type_label.text = _get_type_text(item_type)

	# 设置描述
	_desc_label.text = desc
	_desc_label.size = Vector2(MAX_WIDTH - PADDING * 2, 0)
	_desc_label.visible = not desc.is_empty()

	# 设置属性
	var stats_text: String = _build_stats_text(item)
	_stats_label.text = stats_text
	_stats_label.visible = not stats_text.is_empty()

	# 计算高度
	await get_tree().process_frame
	var total_h: int = 0
	if _stats_label.visible:
		total_h = int(_stats_label.position.y + _stats_label.size.y + PADDING)
	elif _desc_label.visible:
		total_h = int(_desc_label.position.y + _desc_label.size.y + PADDING)
	else:
		total_h = int(_type_label.position.y + _type_label.size.y + PADDING)

	_bg.size = Vector2(MAX_WIDTH, total_h)

	# 定位在鼠标右上方
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	var pos_x: float = screen_pos.x + 16
	var pos_y: float = screen_pos.y - total_h - 8

	# 防止超出屏幕
	if pos_x + MAX_WIDTH > viewport_size.x:
		pos_x = screen_pos.x - MAX_WIDTH - 16
	if pos_y < 0:
		pos_y = screen_pos.y + 16

	position = Vector2(pos_x, pos_y)
	show()

func _get_rarity_color(rarity: int) -> Color:
	match rarity:
		0: return Color(0.8, 0.8, 0.8)       # 普通 - 白色
		1: return Color(0.4, 0.8, 0.4)       # 非凡 - 绿色
		2: return Color(0.3, 0.5, 1.0)       # 稀有 - 蓝色
		3: return Color(0.7, 0.3, 1.0)       # 史诗 - 紫色
		4: return Color(1.0, 0.6, 0.1)       # 传说 - 橙色
		5: return Color(1.0, 0.2, 0.2)       # 神话 - 红色
		_: return Color(0.8, 0.8, 0.8)

func _get_type_text(item_type: String) -> String:
	match item_type:
		"material": return "材料"
		"tool": return "工具"
		"pickaxe": return "镐子"
		"axe": return "斧头"
		"weapon": return "武器"
		"food": return "食物"
		"placeable": return "可放置"
		"misc": return "杂项"
		"active": return "主动技能"
		"passive": return "被动天赋"
		_: return item_type

func _build_stats_text(item: Dictionary) -> String:
	var lines: Array[String] = []
	var item_type: String = item.get("type", "")

	# 技能 / 天赋（type = active / passive，或含 origin 字段）
	if item_type in ["active", "passive"] or item.has("origin"):
		if item.has("origin") and not String(item.get("origin", "")).is_empty():
			lines.append("模板: %s" % String(item.get("origin", "")))
		if item.has("base_damage") and int(item.get("base_damage", 0)) > 0:
			lines.append("伤害: %d" % int(item.get("base_damage", 0)))
		if item.has("damage_type") and not String(item.get("damage_type", "")).is_empty():
			lines.append("属性: %s" % String(item.get("damage_type", "")))
		if item.has("aoe") and float(item.get("aoe", 0)) > 0:
			lines.append("范围: %.0f 格" % float(item.get("aoe", 0)))
		if item.has("base_cooldown") and float(item.get("base_cooldown", 0)) > 0:
			lines.append("冷却: %.1f 秒" % float(item.get("base_cooldown", 0)))
		if item.has("energy_cost") and int(item.get("energy_cost", 0)) > 0:
			lines.append("能量: %d" % int(item.get("energy_cost", 0)))
		if item.has("damage_mult") and float(item.get("damage_mult", 0)) != 0.0:
			lines.append("伤害加成: %+.0f%%" % (float(item.get("damage_mult", 0)) * 100))
		# attr_boosts（数组，如 [{attr, value}]）
		var ab: Variant = item.get("attr_boosts", null)
		if ab is Array:
			for entry in (ab as Array):
				if entry is Dictionary and (entry as Dictionary).has("attr") and (entry as Dictionary).has("value"):
					var v: int = int((entry as Dictionary)["value"])
					if v != 0:
						lines.append("%+d %s" % [v, _attr_label(String((entry as Dictionary)["attr"]))])
		# stat_bonus（旧字典格式）
		var sb: Variant = item.get("stat_bonus", null)
		if sb is Dictionary:
			for k in (sb as Dictionary):
				var vv: int = int((sb as Dictionary)[k])
				if vv != 0:
					lines.append("%+d %s" % [vv, _attr_label(String(k))])
		return "\n".join(lines)

	# 工具/武器属性（数据驱动：优先 attack_types，回退到 legacy damage 字段）
	if item_type in ["pickaxe", "axe", "tool", "weapon", "hand", "sword", "bow", "gun", "staff", "mace", "spear", "hammer"]:
		var attack_types_raw = item.get("attack_types", null)
		if attack_types_raw is Array and not attack_types_raw.is_empty():
			for atk in attack_types_raw:
				if not (atk is Dictionary):
					continue
				var atype: String = String(atk.get("attack_type", atk.get("type", "")))
				var power: int = int(atk.get("power", 0))
				lines.append("%s: %d" % [_attack_type_label(atype), power])
		elif item.has("damage"):
			# 回退：legacy damage 字段
			lines.append("伤害: %d" % int(item.get("damage", 0)))
		if item.has("attack_speed"):
			lines.append("攻速: %.1f" % float(item.get("attack_speed", 1.0)))
		if item.has("knockback"):
			lines.append("击退: %.1f" % float(item.get("knockback", 0)))
		if item.has("crit_chance"):
			lines.append("暴击率: %.0f%%" % (float(item.get("crit_chance", 0)) * 100))
		if item.has("durability") and item.has("max_durability"):
			lines.append("耐久: %d / %d" % [int(item.get("durability", 0)), int(item.get("max_durability", 0))])

	# 材料属性
	if item_type in ["material", "misc"]:
		if item.has("sell_value"):
			lines.append("售价: %d" % int(item.get("sell_value", 0)))
		if item.has("weight"):
			lines.append("重量: %.1f" % float(item.get("weight", 0)))

	# 堆叠信息
	if item.get("quantity", 1) > 1:
		var max_stack: int = item.get("max_stack", 99)
		lines.append("堆叠: %d / %d" % [int(item.get("quantity", 1)), max_stack])

	return "\n".join(lines)

func _attr_label(attr: String) -> String:
	## 属性ID → 中文标签（与《技能创意.md》属性映射一致）
	match attr:
		"strength": return "力量"
		"agility": return "敏捷"
		"speed": return "速度"
		"defense", "armor": return "防御"
		"max_health", "health": return "生命上限"
		_: return attr

func _attack_type_label(atype: String) -> String:
	match atype:
		"gather", "harvest": return "采集力"
		"chop": return "砍伐力"
		"mine": return "挖掘力"
		"bash": return "钝击力"
		"slash": return "切割力"
		"pierce": return "穿刺力"
		"attack": return "攻击伤害"
		"use": return "使用"
		"melee": return "近战伤害"
		"ranged": return "远程伤害"
		_: return atype
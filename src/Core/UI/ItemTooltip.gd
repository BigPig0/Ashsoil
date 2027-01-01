extends RefCounted
class_name ItemTooltip
## 统一物品悬浮提示：标题/描述/属性/耐久/食物效果与保质期/配饰与建筑信息
## 所有面板（背包/快捷栏/装备/制作/建造）共用，内容全部取自数据与 I18n

static func build(item: Dictionary, extra_lines: Array[String] = [], force_quantity: bool = false) -> String:
	## 构造富文本悬浮提示；extra_lines 为各面板追加的上下文行（材料/修复/建造消耗等）
	var data: Dictionary = _merged(item)
	if data.is_empty():
		return ""
	var lines: Array[String] = []
	var qty: int = int(item.get("quantity", 1))
	var title: String = I18nManager.data_display_name(data, "?")
	title += DataRegistry.get_rarity_text(data)
	if force_quantity or qty > 1:
		title += " ×%d" % qty
	lines.append(title)
	var desc: String = I18nManager.data_text(data, "description")
	if desc != "":
		lines.append(desc)
	_append_combat_stats(lines, data)
	_append_armor(lines, data)
	_append_durability(lines, data)
	_append_food(lines, data)
	_append_accessory(lines, data)
	_append_ammo(lines, data)
	_append_placeable(lines, data)
	_append_building(lines, data)
	_append_seed(lines, data)
	_append_summon(lines, data)
	for line in extra_lines:
		if line != "":
			lines.append(line)
	return "\n".join(lines)


static func _merged(item: Dictionary) -> Dictionary:
	## 模板数据兜底 + 实例字段覆盖（耐久/数量等以实例为准）
	if item.is_empty():
		return {}
	var out: Dictionary = item.duplicate(true)
	var id: String = str(item.get("id", ""))
	if id != "":
		var template = DataRegistry.get_data_by_id(id)
		if template is Dictionary and not (template as Dictionary).is_empty():
			out = (template as Dictionary).duplicate(true)
			out.merge(item, true)
	return out


static func _append_combat_stats(lines: Array[String], data: Dictionary) -> void:
	if data.has("level"):
		lines.append(I18nManager.t("ui.tooltip.level", {"value": _fmt(data.get("level"))}))
	if data.has("damage"):
		lines.append(I18nManager.t("ui.tooltip.damage", {"value": _fmt(data.get("damage"))}))
	if data.has("attack_speed"):
		lines.append(I18nManager.t("ui.tooltip.attack_speed", {"value": _fmt(data.get("attack_speed"))}))
	if data.has("crit_chance"):
		lines.append(I18nManager.t("ui.tooltip.crit_chance", {"value": _pct(data.get("crit_chance"))}))
	if data.has("knockback"):
		lines.append(I18nManager.t("ui.tooltip.knockback", {"value": _fmt(data.get("knockback"))}))
	if data.has("armor_penetration"):
		lines.append(I18nManager.t("ui.tooltip.armor_penetration", {"value": _fmt(data.get("armor_penetration"))}))
	if data.has("mining_power"):
		lines.append(I18nManager.t("ui.tooltip.mining_power", {"value": _fmt(data.get("mining_power"))}))
	if data.has("attack_range"):
		lines.append(I18nManager.t("ui.tooltip.attack_range", {"value": _fmt(data.get("attack_range"))}))


static func _append_armor(lines: Array[String], data: Dictionary) -> void:
	var armor: int = int(data.get("armor_value", data.get("armor", 0)))
	if armor > 0:
		lines.append(I18nManager.t("ui.tooltip.armor", {"value": armor}))
	if data.has("temperature_mod"):
		var mod: float = float(data.get("temperature_mod", 0.0))
		if not is_zero_approx(mod):
			lines.append(I18nManager.t("ui.tooltip.temperature", {"value": _signed(mod)}))


static func _append_durability(lines: Array[String], data: Dictionary) -> void:
	## 耐久（武器/工具/防具破损程度）：实例耐久优先，未初始化的实例按模板满值显示
	if not data.has("durability") and not data.has("max_durability"):
		return
	var max_v: int = int(data.get("max_durability", data.get("durability", 100)))
	var cur: int = int(data.get("durability", max_v))
	if max_v < 0 or cur < 0:
		# 负数耐久 = 无限耐久（如枪械/部分特殊工具）
		lines.append(I18nManager.t("ui.tooltip.durability_infinite"))
		return
	if max_v <= 0:
		return
	var pct: int = clampi(int(roundf(float(cur) / float(max_v) * 100.0)), 0, 100)
	var text: String = I18nManager.t("ui.tooltip.durability", {"value": cur, "max": max_v, "percent": pct})
	if cur <= 0:
		text += I18nManager.t("ui.tooltip.durability_broken")
	lines.append(text)


static func _append_food(lines: Array[String], data: Dictionary) -> void:
	var is_food: bool = str(data.get("type", "")) == "food" or str(data.get("category", "")) == "food"
	if not data.has("food") and not is_food:
		return
	var fd_v = data.get("food", null)
	var fd: Dictionary = fd_v if fd_v is Dictionary else {}
	var hunger: float = float(fd.get("hunger", 30.0))
	var thirst: float = float(fd.get("thirst", 15.0))
	var hp_gain: float = float(fd.get("hp", 5.0))
	if not is_zero_approx(hunger):
		lines.append(I18nManager.t("game.effect.hunger", {"value": _fmt(hunger)}))
	if not is_zero_approx(thirst):
		lines.append(I18nManager.t("game.effect.thirst", {"value": _fmt(thirst)}))
	if not is_zero_approx(hp_gain):
		lines.append(I18nManager.t("game.effect.hp", {"value": _fmt(hp_gain)}))
	if data.has("temperature_mod"):
		var mod: float = float(data.get("temperature_mod", 0.0))
		if not is_zero_approx(mod):
			var dur: float = float(data.get("temperature_duration",
				data.get("body_temp_duration", data.get("warmth_duration", 90.0))))
			lines.append(I18nManager.t("ui.tooltip.temp_effect", {
				"value": "%+.1f" % mod, "duration": _fmt(dur),
			}))
	if data.has("radiation_resist"):
		lines.append(I18nManager.t("game.effect.radiation_resist", {
			"value": int(roundf(float(data.get("radiation_resist", 0.0)) * 100.0)),
		}))
	var delta_v = data.get("status_delta", null)
	if delta_v is Dictionary:
		for sid in (delta_v as Dictionary).keys():
			var s_data = DataRegistry.get_data("status_attrs", String(sid))
			var s_name: String = String(sid)
			if s_data is Dictionary and not (s_data as Dictionary).is_empty():
				s_name = I18nManager.data_display_name(s_data, String(sid))
			lines.append(I18nManager.t("ui.tooltip.status_delta", {
				"name": s_name, "value": _signed(float((delta_v as Dictionary)[sid])),
			}))
	# shortcut: shelf_life_days 目前仅展示，暂无腐坏计时；接入食物腐坏系统时改读实例新鲜度
	var shelf: int = int(data.get("shelf_life_days", 0))
	if shelf > 0:
		lines.append(I18nManager.t("ui.tooltip.shelf_life", {"days": shelf}))


static func _append_accessory(lines: Array[String], data: Dictionary) -> void:
	var effects_v = data.get("accessory_effects", null)
	if effects_v is Array and not (effects_v as Array).is_empty():
		for ef in (effects_v as Array):
			if not (ef is Dictionary):
				continue
			var key: String = str((ef as Dictionary).get("key", ""))
			var value: float = float((ef as Dictionary).get("value", 0.0))
			var key_i18n: String = "ui.tooltip.effect." + key
			var text: String = I18nManager.t(key_i18n, {"value": _fmt(value)})
			if text == key_i18n:
				text = I18nManager.t("ui.tooltip.effect.generic", {"name": key, "value": _fmt(value)})
			elif key in ["drop_rate", "harvest_bonus", "move_speed", "arrow_damage", "thorns"]:
				text = I18nManager.t(key_i18n, {"value": _pct(value)})
			lines.append(text)
		return
	var effect_text: String = I18nManager.data_text(data, "effect_text")
	if effect_text != "":
		lines.append(effect_text)


static func _append_ammo(lines: Array[String], data: Dictionary) -> void:
	if not data.has("ammo_kind"):
		return
	var kind: String = str(data.get("ammo_kind", ""))
	if kind != "":
		var kind_key: String = "ui.tooltip.ammo_kind." + kind
		var kind_text: String = I18nManager.t(kind_key)
		if kind_text == kind_key:
			kind_text = kind
		lines.append(I18nManager.t("ui.tooltip.ammo", {"value": kind_text}))
	if data.has("damage_bonus"):
		lines.append(I18nManager.t("ui.tooltip.ammo_bonus", {"value": _fmt(data.get("damage_bonus"))}))


static func _append_placeable(lines: Array[String], data: Dictionary) -> void:
	if data.has("size") or data.has("hp"):
		return		# 建筑由 _append_building 处理
	if data.has("light_radius"):
		lines.append(I18nManager.t("ui.tooltip.place_light", {"value": _fmt(data.get("light_radius"))}))
	if data.has("heat_bonus"):
		lines.append(I18nManager.t("ui.tooltip.place_heat", {
			"value": _fmt(data.get("heat_bonus")), "radius": _fmt(data.get("heat_radius", 1)),
		}))
	if data.has("active_below_c"):
		lines.append(I18nManager.t("ui.tooltip.place_active_below", {"value": _fmt(data.get("active_below_c"))}))


static func _append_building(lines: Array[String], data: Dictionary) -> void:
	if not data.has("size") and not data.has("hp"):
		return
	if data.has("hp"):
		lines.append(I18nManager.t("ui.tooltip.building_hp", {"value": _fmt(data.get("hp"))}))
	var size_v = data.get("size", null)
	if size_v is Array and (size_v as Array).size() >= 2:
		lines.append(I18nManager.t("ui.tooltip.building_size", {
			"w": _fmt((size_v as Array)[0]), "d": _fmt((size_v as Array)[1]),
		}))
	var slots: int = int(data.get("storage_slots", 0))
	if slots > 0:
		lines.append(I18nManager.t("ui.tooltip.building_storage", {"value": slots}))
	if bool(data.get("enterable", false)):
		lines.append(I18nManager.t("ui.tooltip.building_enterable"))
	if data.has("light_radius"):
		lines.append(I18nManager.t("ui.tooltip.place_light", {"value": _fmt(data.get("light_radius"))}))
	if data.has("heat_bonus"):
		lines.append(I18nManager.t("ui.tooltip.place_heat", {
			"value": _fmt(data.get("heat_bonus")), "radius": _fmt(data.get("heat_radius", 1)),
		}))


static func _append_seed(lines: Array[String], data: Dictionary) -> void:
	var id: String = str(data.get("id", ""))
	var plant_id: String = str(data.get("plant", ""))
	if plant_id == "" and id.ends_with("_seed"):
		for plant_v in DataRegistry.get_all("plants"):
			if plant_v is Dictionary and str((plant_v as Dictionary).get("seed_item", "")) == id:
				plant_id = str((plant_v as Dictionary).get("id", ""))
				break
	if plant_id == "":
		return
	var plant_v = DataRegistry.get_data("plants", plant_id)
	if not (plant_v is Dictionary) or (plant_v as Dictionary).is_empty():
		return
	var plant: Dictionary = plant_v
	lines.append(I18nManager.t("ui.tooltip.seed_plant", {
		"name": I18nManager.data_display_name(plant, plant_id),
		"seconds": _fmt(plant.get("growth_time", 0)),
	}))


static func _append_summon(lines: Array[String], data: Dictionary) -> void:
	var boss_id: String = str(data.get("summon_boss", ""))
	if boss_id == "":
		return
	var boss_v = DataRegistry.get_data_by_id(boss_id)
	var boss_name: String = boss_id
	if boss_v is Dictionary and not (boss_v as Dictionary).is_empty():
		boss_name = I18nManager.data_display_name(boss_v, boss_id)
	lines.append(I18nManager.t("ui.tooltip.summon_boss", {"name": boss_name}))
	if bool(data.get("summon_night_only", false)):
		lines.append(I18nManager.t("ui.tooltip.summon_night"))
	var min_h: float = float(data.get("summon_min_height", 0.0))
	if min_h > 0.0:
		lines.append(I18nManager.t("ui.tooltip.summon_height", {"value": _fmt(min_h)}))


static func _fmt(value) -> String:
	## 数值格式化：整数去小数，其余保留两位
	var f: float = float(value)
	if is_equal_approx(f, roundf(f)):
		return str(int(roundf(f)))
	return str(snappedf(f, 0.01))


static func _pct(value) -> String:
	return str(int(roundf(float(value) * 100.0)))


static func _signed(value: float) -> String:
	var s: String = _fmt(absf(value))
	return ("+" if value >= 0.0 else "-") + s

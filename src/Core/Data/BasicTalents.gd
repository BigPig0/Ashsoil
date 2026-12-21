extends RefCounted
class_name BasicTalents
## 基础天赋（奔跑/游泳/攀爬）：角色创建时独立随机获得（非先天候选）
## 数据来自 worldgen.basic_talents：每项先按 talent_chance 判定是否拥有，拥有则随机 speed_mult/stamina_mult
## 两者均以原始行走速度/体力消耗为基准的倍数

const CONFIG_CATEGORY: String = "worldgen"
const CONFIG_ID: String = "worldgen.basic_talents"


static func get_config() -> Dictionary:
	var cfg_v = DataRegistry.get_data(CONFIG_CATEGORY, CONFIG_ID)
	return cfg_v if cfg_v is Dictionary else {}


static func entries() -> Array:
	var list_v = get_config().get("entries", [])
	return list_v if list_v is Array else []


static func get_entry(kind: String) -> Dictionary:
	for entry_v in entries():
		if entry_v is Dictionary and str((entry_v as Dictionary).get("id", "")) == kind:
			return entry_v
	return {}


static func get_chance() -> float:
	return clampf(float(get_config().get("talent_chance", 0.75)), 0.0, 1.0)


static func get_double_tap_window() -> float:
	return maxf(float(get_config().get("double_tap_window_sec", 0.35)), 0.05)


static func get_stand_stop_delay() -> float:
	return maxf(float(get_config().get("stand_stop_delay_sec", 0.5)), 0.0)


static func display_name(kind: String) -> String:
	var entry: Dictionary = get_entry(kind)
	if entry.is_empty():
		return kind
	return I18nManager.data_text(entry, "name")


static func roll_all() -> Dictionary:
	## 每项独立判定：75%（配置）概率拥有，拥有后随机速度/体力倍率
	var chance: float = get_chance()
	var out: Dictionary = {}
	for entry_v in entries():
		if not (entry_v is Dictionary):
			continue
		var kind: String = str((entry_v as Dictionary).get("id", ""))
		if kind.is_empty():
			continue
		if randf() < chance:
			out[kind] = roll_attributes(kind)
	return out


static func roll_attributes(kind: String) -> Dictionary:
	var entry: Dictionary = get_entry(kind)
	if entry.is_empty():
		return {}
	var sp_min: float = float(entry.get("speed_mult_min", 1.0))
	var sp_max: float = float(entry.get("speed_mult_max", sp_min))
	var st_min: float = float(entry.get("stamina_mult_min", 1.0))
	var st_max: float = float(entry.get("stamina_mult_max", st_min))
	return {
		"speed_mult": snappedf(randf_range(minf(sp_min, sp_max), maxf(sp_min, sp_max)), 0.01),
		"stamina_mult": snappedf(randf_range(minf(st_min, st_max), maxf(st_min, st_max)), 0.01),
	}


static func has_talent(data: Dictionary, kind: String) -> bool:
	return data.get(kind, null) is Dictionary


static func speed_mult(data: Dictionary, kind: String, fallback: float = 1.0) -> float:
	var v = data.get(kind, null)
	if v is Dictionary and (v as Dictionary).has("speed_mult"):
		return maxf(float((v as Dictionary)["speed_mult"]), 0.01)
	return fallback


static func stamina_mult(data: Dictionary, kind: String, fallback: float = 1.0) -> float:
	var v = data.get(kind, null)
	if v is Dictionary and (v as Dictionary).has("stamina_mult"):
		return maxf(float((v as Dictionary)["stamina_mult"]), 0.0)
	return fallback


static func format_line(kind: String, attrs: Variant) -> String:
	## 展示行：拥有显示 移速倍率/体力消耗倍率，未拥有显示「无」
	var t_name: String = display_name(kind)
	if not (attrs is Dictionary):
		return I18nManager.t("ui.talent.basic.none", {"name": t_name})
	var a: Dictionary = attrs
	return I18nManager.t("ui.talent.basic.line", {
		"name": t_name,
		"speed": "%.2f" % float(a.get("speed_mult", 1.0)),
		"stamina": "%.2f" % float(a.get("stamina_mult", 1.0)),
	})


static func summary_text(data: Dictionary) -> String:
	var lines: PackedStringArray = PackedStringArray()
	for entry_v in entries():
		if not (entry_v is Dictionary):
			continue
		var kind: String = str((entry_v as Dictionary).get("id", ""))
		if kind.is_empty():
			continue
		lines.append(format_line(kind, data.get(kind, null)))
	return "\n".join(lines)

extends Node
## 数据注册中心
## 所有游戏数据（物品、配方、建筑等）的统一注册和查询入口
## V3.0: 支持命名空间 + 显式覆盖（见策划案 §2.14）
##
## 内部存储结构:
##   _registry = {
##       "items": {
##           "core:item.tool.pickaxe.stone": {
##               "ns": "core",
##               "id": "tool.pickaxe.stone",
##               "full_id": "core:tool.pickaxe.stone",
##               "data": {...},         # 当前生效数据（含覆盖链最终结果）
##               "original": {...},     # 原始数据（未被覆盖）
##               "override_chain": [    # 覆盖链（按加载顺序）
##                   { "ns": "mod_a", "data": {...}, "fields": null }
##               ]
##           }
##       }
##   }

# ============================================================
# Signals
# ============================================================
signal data_registered(category: String, full_id: String)
signal data_overridden(category: String, full_id: String, by_ns: String)
signal registry_ready

# ============================================================
# State
# ============================================================
# { category: { full_id: Entry } }
var _registry: Dictionary = {}
var _is_ready: bool = false

# 对象/矿石反向索引：按 sprite.name / variant.name / "ore_<id>" 查询
# _object_index[name] = { "data": <full obj data>, "interactions": <effective array>, "category": "objects"|"ores" }
# variant 的 interactions 完全覆盖父对象（无继承）
var _object_index: Dictionary = {}

# §2.14.2.1 命名空间可见性图（ModManager 依赖拓扑排序后注入）
# { ns: [按解析顺序排列的可见命名空间...] }，顺序 = 自身 → 直接依赖（声明序）→ 传递依赖（拓扑序）→ core
var _ns_visibility: Dictionary = {}

const DEFAULT_NS := "core"

# ============================================================
# Entry inner class
# ============================================================
class Entry:
	var ns: String          # 注册者命名空间
	var id: String           # 逻辑 ID
	var full_id: String      # 全限定 ID (ns:id)
	var data: Dictionary     # 当前生效数据
	var original: Dictionary # 原始数据（首次注册）
	var override_chain: Array  # 覆盖链 [{ ns, data, fields }]
	var category: String = ""  # 所属类别（注册表元数据，整体覆盖后保留）

	func _init(p_ns: String, p_id: String, p_data: Dictionary) -> void:
		ns = p_ns
		id = p_id
		full_id = "%s:%s" % [p_ns, p_id]
		data = p_data.duplicate(true)
		original = p_data.duplicate(true)
		override_chain = []

	func apply_override(by_ns: String, override_data: Dictionary, fields: Array) -> void:
		# 记录到覆盖链
		override_chain.append({ "ns": by_ns, "data": override_data.duplicate(true), "fields": fields.duplicate() })
		# 应用覆盖
		if fields.is_empty():
			# 整体替换
			data = override_data.duplicate(true)
			# id/category 是注册表元数据，覆盖载荷遗漏时回填，避免条目失联
			if not data.has("id"):
				data["id"] = id
			if not data.has("category") and category != "":
				data["category"] = category
		else:
			# 只替换指定字段
			for field in fields:
				if override_data.has(field):
					data[field] = override_data[field]

# ============================================================
# Public API - Namespace Visibility (§2.14.2.1 依赖 = 可见性)
# ============================================================
func set_namespace_visibility(graph: Dictionary) -> void:
	## 由 ModManager 在依赖拓扑排序后注入可见性图
	## graph = { ns: [自身, 直接依赖..., 传递依赖..., "core"] }
	_ns_visibility = graph.duplicate(true)

func get_namespace_visibility_graph() -> Dictionary:
	## 返回可见性图副本（调试/测试用）
	return _ns_visibility.duplicate(true)

func get_namespace_visibility(ns: String) -> Array:
	## 获取某命名空间的短引用解析顺序；未登记返回空数组
	var chain = _ns_visibility.get(ns, [])
	return chain.duplicate() if chain is Array else []

func is_namespace_visible(caller_ns: String, target_ns: String) -> bool:
	## 判断 target_ns 的数据对 caller_ns 是否可见
	## core 对所有命名空间可见；自身始终可见；未登记可见性图的命名空间不限制（本体/测试）
	if target_ns == DEFAULT_NS or caller_ns == target_ns:
		return true
	if caller_ns == DEFAULT_NS or not _ns_visibility.has(caller_ns):
		return true
	var chain: Array = _ns_visibility[caller_ns]
	return chain.has(target_ns)

func can_override(ns: String, target_full_id: String) -> bool:
	## §2.14.3.2：只能覆盖依赖链内可见命名空间的数据
	var parts: PackedStringArray = target_full_id.split(":", true, 1)
	if parts.size() != 2:
		return false
	return is_namespace_visible(ns, parts[0])

# ============================================================
# Public API - Registration (V3.0 命名空间感知)
# ============================================================
func register_data(ns: String, id: String, data: Dictionary, category: String = "") -> bool:
	## 在指定命名空间注册新数据
	## 如果全限定 ID 已存在且未声明 override，返回 false（报错）
	## `enabled: false` 的条目视为「禁用声明」：移除所有命名空间的同名条目（MOD 关闭 core 内容的通用方式）
	if not data.has("id") and id == "":
		push_error("DataRegistry: 数据缺少 id 字段")
		return false

	var logical_id: String = id if id != "" else String(data.get("id", ""))
	var cat: String = category if category != "" else String(data.get("category", ""))
	if cat == "":
		push_error("DataRegistry: 数据缺少 category，id=%s" % logical_id)
		return false

	if data.has("enabled") and not bool(data.get("enabled", true)):
		return _disable_entry(logical_id, cat)
	if bool(data.get("enabled", true)) and is_disabled(cat, logical_id):
		_disabled_entries.erase("%s:%s" % [cat, logical_id])		# 显式 enabled=true 重新启用

	var full_id: String = "%s:%s" % [ns, logical_id]

	if not _registry.has(cat):
		_registry[cat] = {}

	if _registry[cat].has(full_id):
		push_error("DataRegistry: ID 冲突，%s 已存在。如需覆盖请使用 override_data()" % full_id)
		return false

	var entry: Entry = Entry.new(ns, logical_id, data)
	entry.category = cat
	# 自动补 category 字段（如未指定）
	if not entry.data.has("category"):
		entry.data["category"] = cat
	_registry[cat][full_id] = entry
	data_registered.emit(cat, full_id)
	return true


func _disable_entry(logical_id: String, category: String) -> bool:
	## 禁用条目：移除所有命名空间下同 category 的同名数据（含覆盖链），记录禁用名单
	_disabled_entries["%s:%s" % [category, logical_id]] = true
	var removed: int = 0
	for cat in _registry.keys():
		var cat_dict: Dictionary = _registry[cat]
		for full_id in cat_dict.keys().duplicate():
			# full_id 形如 "ns:逻辑ID"：按后缀匹配所有命名空间的同名条目（复制键数组再删，避免遍历中修改）
			if String(full_id).ends_with(":" + logical_id):
				cat_dict.erase(full_id)
				removed += 1
	if removed > 0:
		push_warning("DataRegistry: 条目已禁用并移除 %s:%s（enabled=false）" % [category, logical_id])
	return true


func is_disabled(category: String, logical_id: String) -> bool:
	return _disabled_entries.has("%s:%s" % [category, logical_id])

func override_data(ns: String, target_full_id: String, data: Dictionary, fields: Array = []) -> bool:
	## 显式覆盖目标全限定 ID 的数据
	## target_full_id 必须是 "命名空间:逻辑ID" 格式
	## fields 为空数组表示整体替换，非空表示只覆盖指定字段
	var parts: PackedStringArray = target_full_id.split(":", true, 1)
	if parts.size() != 2:
		push_error("DataRegistry: override 目标必须是全限定 ID (ns:id)，实际为 %s" % target_full_id)
		return false

	var target_ns: String = parts[0]
	var target_id: String = parts[1]
	# §2.14.3.2 依赖 = 可见性：不可见命名空间的数据禁止覆盖
	if not is_namespace_visible(ns, target_ns):
		push_error("DataRegistry: %s 无权覆盖不可见命名空间 %s 的数据 %s" % [ns, target_ns, target_full_id])
		return false
	# 通过数据中的 category 字段或遍历查找目标
	var cat: String = String(data.get("category", ""))
	var entry: Entry = null
	if cat != "" and _registry.has(cat) and _registry[cat].has(target_full_id):
		entry = _registry[cat][target_full_id]
	else:
		# 遍历所有类别查找
		for category in _registry:
			if _registry[category].has(target_full_id):
				entry = _registry[category][target_full_id]
				cat = category
				break

	if entry == null:
		push_error("DataRegistry: override 目标不存在 %s" % target_full_id)
		return false

	entry.apply_override(ns, data, fields)
	data_overridden.emit(cat, target_full_id, ns)
	# 通用禁用：覆盖载荷声明 enabled=false → 移除该条目（MOD 关闭 core 内容的标准方式）
	if entry.data.has("enabled") and not bool(entry.data.get("enabled", true)):
		_disable_entry(target_id, cat)
	return true

# ============================================================
# Public API - Query (V3.0 命名空间感知)
# ============================================================
func get_data_by_id(id: String, category: String = "") -> Dictionary:
	## 短引用查询：按命名空间优先级查找第一个匹配的逻辑 ID
	## 优先级: 调用方命名空间未知，按 ns 字母序 + core 优先
	## 若指定 category，只在该类别中查找
	## 全限定格式（ns:id）按精确命名空间查找（供本体配置引用 MOD 内容）
	if id.contains(":"):
		var entry: Entry = _find_entry(category, id)
		return entry.data if entry != null else {}
	var categories: Array = [category] if category != "" else _registry.keys()
	for cat in categories:
		if not _registry.has(cat):
			continue
		# 优先返回 core 命名空间的数据
		var core_full: String = "%s:%s" % [DEFAULT_NS, id]
		if _registry[cat].has(core_full):
			return _registry[cat][core_full].data
		# 否则返回第一个匹配的（按 ns 字母序，保证稳定）
		var matched_ids: Array = []
		for full_id in _registry[cat]:
			if _registry[cat][full_id].id == id:
				matched_ids.append(full_id)
		if not matched_ids.is_empty():
			matched_ids.sort()
			return _registry[cat][matched_ids[0]].data
	return {}

func get_data_by_ns(ns: String, id: String, category: String = "") -> Dictionary:
	## 精确查询指定命名空间的数据（含覆盖链解析后的最终值）
	var full_id: String = "%s:%s" % [ns, id]
	var categories: Array = [category] if category != "" else _registry.keys()
	for cat in categories:
		if _registry.has(cat) and _registry[cat].has(full_id):
			return _registry[cat][full_id].data
	return {}

func get_owner_ns(category: String, id: String, field: String = "") -> String:
	## 返回数据所属命名空间（资源路径按数据所属 ns 解析，§2.15.7）
	## field 为空：返回条目注册 ns
	## field 非空：从覆盖链末尾向前找最后提供该字段的 ns（MOD 覆盖 model 时按 MOD 资产解析）
	var entry: Entry = _find_entry(category, id)
	if entry == null:
		return ""
	if field == "":
		return entry.ns
	for i in range(entry.override_chain.size() - 1, -1, -1):
		var item: Dictionary = entry.override_chain[i]
		var payload = item.get("data", {})
		if payload is Dictionary and (payload as Dictionary).has(field):
			return String(item.get("ns", entry.ns))
	return entry.ns

func _find_entry(category: String, id: String) -> Entry:
	## 按短 ID / 全限定 ID 查找条目（优先级与 get_data_by_id 一致：core 优先，否则字母序）
	var logical_id: String = id
	var explicit_ns: String = ""
	if id.contains(":"):
		var parts: PackedStringArray = id.split(":", true, 1)
		if parts.size() == 2:
			explicit_ns = parts[0]
			logical_id = parts[1]
	var categories: Array = [category] if category != "" else _registry.keys()
	for cat in categories:
		if not _registry.has(cat):
			continue
		if explicit_ns != "":
			var target_full: String = "%s:%s" % [explicit_ns, logical_id]
			if _registry[cat].has(target_full):
				return _registry[cat][target_full]
			continue
		var core_full: String = "%s:%s" % [DEFAULT_NS, logical_id]
		if _registry[cat].has(core_full):
			return _registry[cat][core_full]
		var matched: Array = []
		for full_id in _registry[cat]:
			if _registry[cat][full_id].id == logical_id:
				matched.append(full_id)
		if not matched.is_empty():
			matched.sort()
			return _registry[cat][matched[0]]
	return null

func get_data_in_context(caller_ns: String, id: String, category: String = "") -> Dictionary:
	## §2.14.3.5 短引用解析（按引用方依赖链）：
	##   自身命名空间 → 直接依赖（声明顺序）→ 传递依赖（拓扑顺序）→ core
	## id 为全限定格式（ns:id）时按精确查询处理，但目标命名空间必须对 caller_ns 可见
	if id.contains(":"):
		var parts: PackedStringArray = id.split(":", true, 1)
		if parts.size() == 2:
			if not is_namespace_visible(caller_ns, parts[0]):
				return {}
			return get_data_by_ns(parts[0], parts[1], category)
	var order: Array = get_namespace_visibility(caller_ns)
	if order.is_empty():
		# 未注入可见性图：回退旧行为（core 优先 + 字母序）
		return get_data_by_id(id, category)
	if not order.has(caller_ns):
		order.push_front(caller_ns)
	if not order.has(DEFAULT_NS):
		order.append(DEFAULT_NS)
	var categories: Array = [category] if category != "" else _registry.keys()
	for ns in order:
		var full_id: String = "%s:%s" % [ns, id]
		for cat in categories:
			if _registry.has(cat) and _registry[cat].has(full_id):
				return _registry[cat][full_id].data
	return {}

func get_original(full_id: String, category: String = "") -> Dictionary:
	## 获取该全限定 ID 未被覆盖的原始数据
	var categories: Array = [category] if category != "" else _registry.keys()
	for cat in categories:
		if _registry.has(cat) and _registry[cat].has(full_id):
			return _registry[cat][full_id].original
	return {}

func list_by_prefix(prefix: String, category: String = "") -> Array:
	## 跨命名空间按前缀列出数据
	var result: Array = []
	var categories: Array = [category] if category != "" else _registry.keys()
	for cat in categories:
		if not _registry.has(cat):
			continue
		for full_id in _registry[cat]:
			var entry: Entry = _registry[cat][full_id]
			if entry.id.begins_with(prefix):
				result.append(entry.data)
	return result

func list_in_mod(ns: String, category: String = "") -> Array:
	## 列出某命名空间注册的所有数据
	var result: Array = []
	var categories: Array = [category] if category != "" else _registry.keys()
	for cat in categories:
		if not _registry.has(cat):
			continue
		for full_id in _registry[cat]:
			var entry: Entry = _registry[cat][full_id]
			if entry.ns == ns:
				result.append(entry.data)
	return result

func has_data_by_id(id: String, category: String = "") -> bool:
	return not get_data_by_id(id, category).is_empty()

func get_categories() -> Array:
	return _registry.keys()

func get_count(category: String) -> int:
	if not _registry.has(category):
		return 0
	return _registry[category].size()

# ============================================================
# Backward Compatibility - 旧接口（默认 ns=core）
# ============================================================
func register(category: String, data: Dictionary) -> void:
	## 旧接口兼容：在 core 命名空间注册数据
	## 注意：旧接口不报 ID 冲突，重复注册视为覆盖（保持向后兼容）
	## `enabled: false` 视为禁用声明：移除已存在的同名条目
	if not data.has("id"):
		push_error("DataRegistry: 数据缺少 id 字段，category=%s" % category)
		return
	var logical_id: String = String(data["id"])
	if data.has("enabled") and not bool(data.get("enabled", true)):
		_disable_entry(logical_id, category)
		return
	if bool(data.get("enabled", true)) and is_disabled(category, logical_id):
		_disabled_entries.erase("%s:%s" % [category, logical_id])		# 显式 enabled=true 重新启用
	var full_id: String = "%s:%s" % [DEFAULT_NS, logical_id]
	if not _registry.has(category):
		_registry[category] = {}
	if _registry[category].has(full_id):
		# 旧接口兼容：重复注册视为整体覆盖（不报错）
		_registry[category][full_id].apply_override(DEFAULT_NS, data, [])
	else:
		var entry: Entry = Entry.new(DEFAULT_NS, logical_id, data)
		entry.category = category
		if not entry.data.has("category"):
			entry.data["category"] = category
		_registry[category][full_id] = entry
	data_registered.emit(category, full_id)

func register_batch(category: String, data_list: Array) -> void:
	for data in data_list:
		if data is Dictionary:
			register(category, data)

func register_from_json(category: String, json_path: String) -> bool:
	if not FileAccess.file_exists(json_path):
		push_error("DataRegistry: 文件不存在 %s" % json_path)
		return false
	var file := FileAccess.open(json_path, FileAccess.READ)
	if file == null:
		return false
	var text := file.get_as_text()
	file.close()
	var json := JSON.new()
	var error := json.parse(text)
	if error != OK:
		push_error("DataRegistry: JSON 解析失败 %s" % json_path)
		return false
	var data = json.data
	if data is Array:
		register_batch(category, data)
	elif data is Dictionary:
		if data.has("skills"):
			register_batch(category, data["skills"])
		elif data.has("id"):
			register(category, data)
		else:
			var registered_count: int = 0
			for value in data.values():
				if value is Dictionary and value.has("id"):
					register(category, value)
					registered_count += 1
			if registered_count == 0:
				push_warning("DataRegistry: 无法识别的 JSON 结构 %s" % json_path)
				return false
	return true

func register_from_directory(category: String, dir_path: String) -> int:
	var count: int = 0
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return count
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".json"):
			if register_from_json(category, dir_path + "/" + file_name):
				count += 1
		file_name = dir.get_next()
	dir.list_dir_end()
	return count

# ============================================================
# Backward Compatibility - 旧查询接口
# ============================================================
func get_data(category: String, id: String):
	## 旧接口：获取单条数据。查无数据返回空 Dictionary（统一 is_empty 判断，杜绝 null 误用崩溃）
	return get_data_by_id(id, category)

func get_all(category: String) -> Array:
	## 获取某分类下所有数据（跨命名空间）
	if not _registry.has(category):
		return []
	var result: Array = []
	for full_id in _registry[category]:
		result.append(_registry[category][full_id].data)
	return result

func get_by_filter(category: String, filter_fn: Callable) -> Array:
	var result: Array = []
	if not _registry.has(category):
		return result
	for full_id in _registry[category]:
		var entry: Entry = _registry[category][full_id]
		if filter_fn.call(entry.data):
			result.append(entry.data)
	return result

func has_data(category: String, id: String) -> bool:
	return has_data_by_id(id, category)

# ============================================================
# Shortcut Methods
# ============================================================
func get_item(id: String):
	return get_data("items", id)

func get_item_or_tool(id: String):
	## 物品或工具统一查询（配方结果/修复项可能为工具）
	var item = get_data("items", id)
	if item is Dictionary and not (item as Dictionary).is_empty():
		return item
	return get_data("tools", id)


func get_station_recipe_types(building_data: Dictionary) -> Array:
	## 某建筑可作为制作站解锁的 recipe_type（required_building 匹配 + recipe_unlock/单字段声明）
	var out: Array = []
	if building_data == null or building_data.is_empty():
		return out
	var bid: String = str(building_data.get("id", ""))
	for rt_v in get_all("recipe_types"):
		if not (rt_v is Dictionary):
			continue
		var req_v = (rt_v as Dictionary).get("required_building", null)
		if req_v != null and str(req_v) == bid:
			var rt_id: String = str((rt_v as Dictionary).get("id", ""))
			if rt_id != "" and not out.has(rt_id):
				out.append(rt_id)
	var unlock_v = building_data.get("recipe_unlock", [])
	if unlock_v is Array:
		for x in (unlock_v as Array):
			var s: String = str(x)
			if s != "" and not out.has(s):
				out.append(s)
	for key in ["unlock_recipe_type", "unlocks_recipe_type", "recipe_type"]:
		var one: String = str(building_data.get(key, ""))
		if one != "" and not out.has(one):
			out.append(one)
	return out

func get_recipe(id: String):
	return get_data("recipes", id)

func get_building(id: String):
	return get_data("buildings", id)

func get_buff(id: String):
	return get_data("buffs", id)

func get_status_attr(id: String):
	return get_data("status_attrs", id)

func get_skill(id: String):
	return get_data("skills", id)

func get_talent(id: String):
	## 按短 ID/全限定 ID 查询天赋数据（被动技能，独立于主动技能类目）
	return get_data("talents", id)


func get_core(id: String):
	return get_data("cores", id)


var _rarity_levels: Dictionary = {}		## level → {name_key, color}（core.json config.rarity_levels，懒加载）
var _disabled_entries: Dictionary = {}	## 已禁用条目（category:id → true；enabled=false 声明）


func get_rarity_label(item_data: Dictionary) -> String:
	## 稀有度文本（无 rarity 或未配置等级时返回空串，tooltip 通用拼接）
	var level := int(item_data.get("rarity", -1))
	_ensure_rarity_levels()
	if level < 0 or not _rarity_levels.has(level):
		return ""
	return I18nManager.t(str(_rarity_levels[level].get("name_key", "")))


func get_rarity_color(level: int) -> Color:
	_ensure_rarity_levels()
	if _rarity_levels.has(level):
		return Color.from_string(str(_rarity_levels[level].get("color", "#ffffff")), Color.WHITE)
	return Color.WHITE


func get_rarity_text(item_data: Dictionary) -> String:
	## tooltip 前缀："·传说" 之类；未配置返回空
	var label := get_rarity_label(item_data)
	return "" if label.is_empty() else "·" + label


func _ensure_rarity_levels() -> void:
	if not _rarity_levels.is_empty():
		return
	var core_meta: Dictionary = {}
	var f := FileAccess.open(PathResolver.resolve_core("core.json"), FileAccess.READ)
	if f != null:
		var parsed = JSON.parse_string(f.get_as_text())
		f.close()
		if parsed is Dictionary:
			core_meta = parsed
	var cfg_v = core_meta.get("config", {})
	if cfg_v is Dictionary:
		var levels = (cfg_v as Dictionary).get("rarity_levels", null)
		if levels is Array:
			for lv in levels:
				if lv is Dictionary and lv.has("level"):
					_rarity_levels[int(lv["level"])] = lv


func attack_type_matches(attack_type: String, required: String) -> bool:
	## attack_type 层级匹配（内容体系 §2.6）：工具携带的 attack_type 通过 `implies`
	## 归并到通用类型（如 slash/pierce/bash ⇒ attack），再与采集物/建筑要求的类型比对
	## 参数均为短名（如 "slash"、"attack"）
	if attack_type == required or required == "":
		return true
	var data_v = get_data("attack_types", "attack_type." + attack_type)
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
		return false
	var implies: Array = (data_v as Dictionary).get("implies", [])
	return required in implies


func get_damage_type_armor_scale(damage_type: String) -> float:
	## damage_types 配置的 armor_scale（护甲对该类型伤害的减免系数）
	var data_v = get_data("damage_types", "damage_type." + damage_type)
	if data_v is Dictionary and not (data_v as Dictionary).is_empty():
		return clampf(float((data_v as Dictionary).get("armor_scale", 1.0)), 0.0, 1.0)
	return 1.0

# ============================================================
# Terrain API - 地形数据查询（数据驱动）
# terrain 数据存储在 "terrains" 类别下，id 格式为 "terrain.<type>"
# tile.type 字段是短名（如 "grass"），对应 terrain.id 的后缀
# ============================================================
func get_terrain(type: String) -> Dictionary:
	## 按短名查询地形数据（如 "grass" → terrain.grass）
	## 返回空 Dictionary 表示不存在
	if type.is_empty():
		return {}
	var full_id: String = "core:terrain." + type
	if _registry.has("terrains") and _registry["terrains"].has(full_id):
		return _registry["terrains"][full_id].data
	return {}

func is_terrain_enabled(type: String) -> bool:
	## 判断指定地形是否启用
	## 未配置 enabled 字段时默认视为启用（向后兼容）
	var data: Dictionary = get_terrain(type)
	if data.is_empty():
		return false
	if data.has("enabled"):
		return bool(data.get("enabled", false))
	return true  # 未设置 enabled 字段视为启用

func get_enabled_terrains() -> Array:
	## 获取所有启用的地形数据列表（按 layer 排序）
	var result: Array = []
	if not _registry.has("terrains"):
		return result
	for full_id in _registry["terrains"]:
		var data: Dictionary = _registry["terrains"][full_id].data
		var enabled: bool = bool(data.get("enabled", true))
		if enabled:
			result.append(data)
	# 按 layer 升序排序（底层在前）
	result.sort_custom(func(a, b): return int(a.get("layer", 0)) < int(b.get("layer", 0)))
	return result

func get_terrain_placeable_on(type: String) -> Array:
	## 获取该地形可放置于哪些地形上（返回短名列表）
	## placeable_on 字段为字符串数组，空字符串 "" 表示可放置在空白区域
	var data: Dictionary = get_terrain(type)
	if data.is_empty():
		return []
	var val = data.get("placeable_on", null)
	if val is Array:
		return val
	return []

func get_terrain_reverts_to(type: String) -> String:
	## 获取该地形删除时恢复为哪个地形（返回短名，空字符串表示真正清空）
	var data: Dictionary = get_terrain(type)
	if data.is_empty():
		return ""
	return String(data.get("reverts_to", ""))

func get_terrain_color(type: String) -> Color:
	## 获取地形颜色（用于贴图加载失败时的色块回退）
	var data: Dictionary = get_terrain(type)
	if data.is_empty():
		return Color.MAGENTA
	var color_val = data.get("color", null)
	if color_val is Array and color_val.size() >= 3:
		return Color(
			float(color_val[0]) / 255.0,
			float(color_val[1]) / 255.0,
			float(color_val[2]) / 255.0
		)
	return Color.MAGENTA

func get_terrain_require_not_adjacent_to(type: String) -> Array:
	## 获取该地形放置时要求邻位不能存在的地形类型列表
	## 用于"泥地不能邻接水域"等特殊规则
	var data: Dictionary = get_terrain(type)
	if data.is_empty():
		return []
	var val = data.get("require_not_adjacent_to", null)
	if val is Array:
		return val
	return []

func get_terrain_default_style(type: String) -> String:
	## 获取该地形默认 style（如 dirt 默认 "wide"）
	## 用于编辑器放置时确定 tile.style 字段
	var data: Dictionary = get_terrain(type)
	if data.is_empty():
		return ""
	return String(data.get("default_style", ""))

# ============================================================
# Object Index - 按 sprite/variant 名称反向查询对象数据
# 用于玩家攻击/采集系统：从 world_data 中的 tile type 反查对象配置
# ============================================================
func _build_object_index() -> void:
	## 构建 _object_index：按 sprite.name / variant.name / "ore_<id>" 索引对象和矿石
	## 在 mark_ready 时调用一次，运行时只读
	_object_index.clear()
	# 1. 对象（category="objects"）：按 sprite.name + variant.name 索引
	for data in get_all("objects"):
		if not (data is Dictionary):
			continue
		var parent_interactions: Array = data.get("interactions", []) if data.get("interactions", null) is Array else []
		# 主 sprite
		var sprite = data.get("sprite", null)
		if sprite is Dictionary:
			var sname: String = String(sprite.get("name", ""))
			if not sname.is_empty() and not _object_index.has(sname):
				_object_index[sname] = {
					"data": data,
					"interactions": parent_interactions,
					"category": "objects"
				}
		# variants：每个 variant 若有 name 则单独索引；interactions 完全覆盖父对象
		var variants = data.get("variants", null)
		if variants is Dictionary:
			for vkey in variants.keys():
				var v = variants[vkey]
				if not (v is Dictionary):
					continue
				var vname: String = String(v.get("name", ""))
				if vname.is_empty():
					continue  # variant 继承主 sprite.name，无需单独索引
				var v_interactions_raw = v.get("interactions", null)
				var v_interactions: Array = v_interactions_raw if v_interactions_raw is Array else parent_interactions
				# variant 可覆盖父对象的 hitbox；未指定时回退到父对象的 hitbox
				var v_hitbox = v.get("hitbox", data.get("hitbox", null))
				if not _object_index.has(vname):
					_object_index[vname] = {
						"data": data,
						"interactions": v_interactions,
						"category": "objects",
						"variant_hitbox": v_hitbox  # variant 自己的 hitbox（若有），覆盖父对象
					}
	# 2. 矿石（category="ores"）：按 "ore_<id>" 索引（与 Main.gd 生成时的 type 字段格式一致）
	for data in get_all("ores"):
		if not (data is Dictionary):
			continue
		var ore_id: String = String(data.get("id", ""))
		if ore_id.is_empty():
			continue
		var key: String = "ore_" + ore_id
		var ore_interactions: Array = data.get("interactions", []) if data.get("interactions", null) is Array else []
		_object_index[key] = {
			"data": data,
			"interactions": ore_interactions,
			"category": "ores"
		}

func get_object_data_by_type(type_name: String) -> Dictionary:
	## 按世界数据中的 type 字段（如 "mushroom"、"apple_tree_fruit"、"ore_ore.iron"）查询对象配置
	## 返回 { "data": <完整对象/矿石数据>, "interactions": <生效的交互数组>, "category": "objects"|"ores" }
	## 未找到返回空 Dictionary
	if type_name.is_empty():
		return {}
	return _object_index.get(type_name, {})

func get_object_interactions(type_name: String, attack_type: String) -> Dictionary:
	## 查询某 type 对指定 attack_type 的交互配置
	## 返回匹配的 interaction 字典（含 drops/transform_to/consume）；未找到返回空
	var entry: Dictionary = get_object_data_by_type(type_name)
	if entry.is_empty():
		return {}
	var interactions: Array = entry.get("interactions", [])
	for interaction in interactions:
		if interaction is Dictionary and String(interaction.get("attack_type", "")) == attack_type:
			return interaction
	return {}

## 查询对象触碰体积（hitbox，像素单位）
## 优先级：variant 的 hitbox > 父对象 hitbox > sprite.size × TILE_SIZE > (32, 32)
## 返回 Vector2i(w_px, h_px)；单位是像素
## 注意：hitbox 字段是像素值（如 [32, 32]），sprite.size 是 tile 数（如 [1, 2]）
## 回退到 sprite.size 时会乘以 TILE_SIZE(32) 转成像素
func get_object_hitbox(type_name: String) -> Vector2i:
	const TILE_SIZE: int = 32
	var entry: Dictionary = get_object_data_by_type(type_name)
	if entry.is_empty():
		return Vector2i(TILE_SIZE, TILE_SIZE)
	# 1. 优先用 variant 自己的 hitbox（若索引时存了）
	var v_hb = entry.get("variant_hitbox", null)
	if v_hb is Array and v_hb.size() >= 2:
		return Vector2i(int(v_hb[0]), int(v_hb[1]))
	var data: Dictionary = entry.get("data", {})
	# 2. 父对象的 hitbox 字段（像素值）
	var hb = data.get("hitbox", null)
	if hb is Array and hb.size() >= 2:
		return Vector2i(int(hb[0]), int(hb[1]))
	# 3. 回退到 sprite.size × TILE_SIZE（把 tile 数转成像素）
	var sprite = data.get("sprite", null)
	if sprite is Dictionary:
		var size = sprite.get("size", null)
		if size is Array and size.size() >= 2:
			return Vector2i(int(size[0]) * TILE_SIZE, int(size[1]) * TILE_SIZE)
	# 4. 最终回退
	return Vector2i(TILE_SIZE, TILE_SIZE)

## 查询对象是否阻挡通行
## 优先用 blocks_movement 字段（默认 false）
func is_object_blocking(type_name: String) -> bool:
	var entry: Dictionary = get_object_data_by_type(type_name)
	if entry.is_empty():
		return false
	var data: Dictionary = entry.get("data", {})
	return bool(data.get("blocks_movement", false))

## 查询对象最大 HP（用于交互进度显示）
## 优先级：对象实例 hp > 对象配置 hp > 1
func get_object_max_hp(type_name: String) -> int:
	var entry: Dictionary = get_object_data_by_type(type_name)
	if entry.is_empty():
		return 1
	var data: Dictionary = entry.get("data", {})
	var hp = data.get("hp", 1)
	if hp is int:
		return maxi(hp, 1)
	return 1

# ============================================================
# Lifecycle
# ============================================================
func mark_ready() -> void:
	_is_ready = true
	_build_object_index()
	registry_ready.emit()

func is_ready() -> bool:
	return _is_ready

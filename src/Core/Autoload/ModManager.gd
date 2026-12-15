extends Node
## MOD 管理器
## 负责扫描、解析依赖、拓扑排序、按序加载所有 MOD（策划案 §2.15）
##
## 支持两种目录结构:
##   新规范: mods/[mod_id]/mod.json + scripts/ + data/ + assets/
##   旧规范: data/[mod_id]/manifest.json (向后兼容)

# ============================================================
# Signals
# ============================================================
signal mod_loaded(mod_id: String)
signal all_mods_loaded
signal mod_load_failed(mod_id: String, error: String)

# ============================================================
# Inner Classes
# ============================================================
class ModInfo:
	var id: String
	var name: String
	var version: String
	var dependencies: Array  # 硬依赖 [{ id, version }]
	var optional_dependencies: Array
	var path: String                 # MOD 目录路径
	var entry_point: String = ""     # 入口脚本路径
	var loaded: bool = false
	var instance: Node = null        # BaseMod 实例（若有入口脚本）
	var manifest: Dictionary = {}
	var load_priority: int = 0
	var api_version: String = ""

	func _init(p_path: String, p_manifest: Dictionary) -> void:
		path = p_path
		manifest = p_manifest
		id = String(p_manifest.get("id", p_path.get_file()))
		name = String(p_manifest.get("name", id))
		version = String(p_manifest.get("version", "0.0.0"))
		entry_point = String(p_manifest.get("entry_point", p_manifest.get("script", "")))
		load_priority = int(p_manifest.get("load_priority", 0))
		api_version = String(p_manifest.get("api_version", ""))
		dependencies = p_manifest.get("dependencies", [])
		optional_dependencies = p_manifest.get("optional_dependencies", [])

	func get_dependency_ids() -> Array[String]:
		var ids: Array[String] = []
		for dep in dependencies:
			if dep is Dictionary:
				ids.append(String(dep.get("id", "")))
			elif dep is String:
				ids.append(dep)
		return ids

# ============================================================
# Constants
# ============================================================
const MANIFEST_NEW := "mod.json"
const MANIFEST_OLD := "manifest.json"
const ENTRY_OLD := "mod.gd"

# 内置回退清单（当 core.json 未声明 data_categories 时使用）
const _FALLBACK_DATA_CATEGORIES := [
	"items", "tools", "recipes", "buildings", "races", "factions",
	"damage_types", "attack_methods", "attack_types", "recipe_types", "terrains", "projectiles", "objects",
	"ores", "biomes", "status_attrs", "enemies", "creatures", "abilities",
	"skills", "talents", "cores", "buffs", "plants", "weathers", "seasons",
	"character_parts",
	"difficulties", "loadouts", "worldgen", "poses", "customization"
]

# ============================================================
# State
# ============================================================
var _mods: Dictionary = {}           # { "mod_id": ModInfo }
var _load_order: Array[String] = []  # 拓扑排序后的加载顺序
var _loaded_count: int = 0
# 数据类别清单（从 core.json 读取，本体 + MOD 共用）
# 新增数据类别只需修改 core.json，无需改代码
var _data_categories: Array[String] = []
var _config_dir_name: String = "cores"						## 类型/规则/配置类集中目录名（core.json config.dir）
var _config_categories: Array[String] = []					## 配置类类别清单（core.json config.categories）
var _config_filename_overrides: Dictionary = {"innate": "cores"}	## 文件名 → 类别特例（core.json config.filename_overrides，如 innate→cores）
# §2.15.11 MOD 启用状态（持久化到 user://mods_settings.json）
# 注：当前会话中已加载的 MOD 不能直接禁用，下次启动生效
var _mod_enabled: Dictionary = {}     # { "mod_id": bool }
const MOD_SETTINGS_PATH := "user://mods_settings.json"

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	call_deferred("_initialize")

## 数据是否已加载完成（延迟加载，首帧空闲后置真）。供依赖数据的 UI 据此等待。
var is_loaded := false

func _initialize() -> void:
	_load_data_categories()
	_load_mod_settings()  # §2.15.11 加载启用状态
	_scan_mods()
	var result: int = _resolve_dependencies()
	if result == OK:
		_build_namespace_visibility()  # §2.14.2.1 依赖链 = 可见性
		_load_core_data()
		_load_mods()
		is_loaded = true
	else:
		push_error("ModManager: 依赖解析失败，MOD 加载中止")

## §2.15.11 加载 MOD 启用状态
func _load_mod_settings() -> void:
	if not FileAccess.file_exists(MOD_SETTINGS_PATH):
		return
	var file := FileAccess.open(MOD_SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return
	var text: String = file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if parsed is Dictionary:
		for key in parsed.keys():
			_mod_enabled[String(key)] = bool(parsed[key])

## §2.15.11 保存 MOD 启用状态
func save_mod_settings() -> void:
	var file := FileAccess.open(MOD_SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		push_error("[ModManager] 无法写入 MOD 设置: %s" % MOD_SETTINGS_PATH)
		return
	file.store_string(JSON.stringify(_mod_enabled, "\t"))
	file.close()

func _load_data_categories() -> void:
	## 从 core.json 读取数据布局（失败时回退到内置清单）：
	## - data_categories：类别总清单（MOD 数据目录按它加载）
	## - config.dir / config.categories：类型/规则/配置类集中目录（文件名即类别）
	## - config.filename_overrides：文件名 → 类别特例（如 innate.json → cores 类别）
	## 新增数据类别只需在 core.json 中追加，无需改代码
	var core_json_path: String = PathResolver.resolve_core("core.json")
	var core_meta: Dictionary = _load_json(core_json_path)
	var cats_val = core_meta.get("data_categories", null)
	_data_categories.clear()
	if cats_val is Array:
		for c in cats_val:
			_data_categories.append(String(c))
	if _data_categories.is_empty():
		_data_categories = _FALLBACK_DATA_CATEGORIES.duplicate()
		push_warning("[ModManager] core.json 未声明 data_categories，使用内置回退清单 (%d 项)" % _data_categories.size())
	else:
		_log("数据类别清单已加载: %d 项" % _data_categories.size())
	var cfg_val = core_meta.get("config", null)
	if cfg_val is Dictionary:
		_config_dir_name = String((cfg_val as Dictionary).get("dir", _config_dir_name))
		_config_categories.clear()
		var ccats = (cfg_val as Dictionary).get("categories", null)
		if ccats is Array:
			for c in ccats:
				_config_categories.append(String(c))
		var overrides = (cfg_val as Dictionary).get("filename_overrides", null)
		if overrides is Dictionary:
			for k in (overrides as Dictionary).keys():
				_config_filename_overrides[String(k)] = String((overrides as Dictionary)[k])
	_log("配置集中目录: %s（%d 类，%d 个文件名特例）" % [_config_dir_name, _config_categories.size(), _config_filename_overrides.size()])

# ============================================================
# MOD Scanning
# ============================================================
func _scan_mods() -> void:
	## 从外部 mod/ 目录扫描所有 MOD（通过 PathResolver）
	# PathResolver 已处理 zip 解压到 user://cache/mods/ 的情况
	# 扫描所有子目录（不再过滤 ashsoil. 前缀）
	var mod_dirs: Array[String] = PathResolver.list_mod_dirs()
	for mod_path in mod_dirs:
		_scan_mod_directory(mod_path, true)

func _scan_mod_directory(mod_path: String, is_new_layout: bool) -> void:
	## 扫描单个 MOD 目录，读取 mod.json 或 manifest.json
	var manifest_path: String = mod_path + "/" + MANIFEST_NEW
	var manifest: Dictionary = _load_json(manifest_path)
	if manifest.is_empty():
		# 尝试旧规范 manifest.json
		manifest_path = mod_path + "/" + MANIFEST_OLD
		manifest = _load_json(manifest_path)
	if manifest.is_empty():
		# 无 manifest，自动生成基本信息
		var mod_id: String = mod_path.get_file()
		manifest = {
			"id": mod_id,
			"name": mod_id,
			"version": "1.0.0",
			"dependencies": []
		}
	var mod_id: String = String(manifest.get("id", mod_path.get_file()))
	if _mods.has(mod_id):
		return  # 已扫描过（新旧目录重复）
	var mod_info := ModInfo.new(mod_path, manifest)
	_mods[mod_id] = mod_info

# ============================================================
# Dependency Resolution (Topological Sort)
# ============================================================
func _resolve_dependencies() -> int:
	var in_degree: Dictionary = {}
	var adjacency: Dictionary = {}

	for mod_id in _mods:
		in_degree[mod_id] = 0
		adjacency[mod_id] = []

	for mod_id in _mods:
		var mod: ModInfo = _mods[mod_id]
		for dep in mod.get_dependency_ids():
			if dep == "core":
				continue
			if not _mods.has(dep):
				push_error("ModManager: MOD '%s' 依赖的 '%s' 不存在" % [mod_id, dep])
				mod_load_failed.emit(mod_id, "依赖缺失: %s" % dep)
				return ERR_DOES_NOT_EXIST
			adjacency[dep].append(mod_id)
			in_degree[mod_id] += 1

	# 按 load_priority 排序同级 MOD
	var queue: Array[String] = []
	for mod_id in in_degree:
		if in_degree[mod_id] == 0:
			queue.append(mod_id)
	# 按 load_priority 升序（数值小的先加载）
	queue.sort_custom(func(a, b): return _mods[a].load_priority < _mods[b].load_priority)

	_load_order.clear()
	while not queue.is_empty():
		var current: String = queue.pop_front()
		_load_order.append(current)
		var next_ready: Array[String] = []
		for neighbor: String in adjacency[current]:
			in_degree[neighbor] -= 1
			if in_degree[neighbor] == 0:
				next_ready.append(neighbor)
		# 保持 load_priority 排序
		next_ready.sort_custom(func(a, b): return _mods[a].load_priority < _mods[b].load_priority)
		for n in next_ready:
			queue.append(n)

	if _load_order.size() != _mods.size():
		push_error("ModManager: 检测到循环依赖！")
		for mod_id in _mods:
			if mod_id not in _load_order:
				push_error("ModManager: 未加载的 MOD: %s" % mod_id)
		return ERR_CYCLIC_LINK
	return OK

# ============================================================
# Namespace Visibility (§2.14.2.1)
# ============================================================
func _build_namespace_visibility() -> void:
	## 构建"依赖链 = 可见性"图并注入 DataRegistry
	## 解析顺序（§2.14.3.5）：自身 → 直接依赖（manifest 声明顺序）→ 传递依赖（拓扑顺序）→ core
	var graph: Dictionary = {}
	for mod_id in _mods:
		var order: Array = [mod_id]
		var mod: ModInfo = _mods[mod_id]
		# 1. 直接依赖（保持 manifest 声明顺序；core 恒为最低优先级，最后补）
		for dep in mod.get_dependency_ids():
			if dep == "" or dep == mod_id or dep == "core" or order.has(dep):
				continue
			order.append(dep)
		# 2. 传递依赖（按加载顺序补全）
		for dep_id in _load_order:
			if dep_id == mod_id or order.has(dep_id):
				continue
			if _depends_on(mod_id, dep_id):
				order.append(dep_id)
		# 3. 本体兜底
		if not order.has("core"):
			order.append("core")
		graph[mod_id] = order
	graph["core"] = ["core"]
	DataRegistry.set_namespace_visibility(graph)

func _depends_on(mod_id: String, target: String, visited: Dictionary = {}) -> bool:
	## 判断 mod_id 是否（直接或传递）依赖 target
	if visited.has(mod_id):
		return false
	visited[mod_id] = true
	if not _mods.has(mod_id):
		return false
	for dep in _mods[mod_id].get_dependency_ids():
		if dep == target:
			return true
		if _depends_on(dep, target, visited):
			return true
	return false

# ============================================================
# MOD Loading
# ============================================================
func _load_core_data() -> void:
	## 加载本体（core）数据（布局由 core.json 的 config 段声明）：
	## - 类型/规则/配置类别：统一集中在 data/<config.dir>/ 下（<名称>.json，文件名即类别，
	##   文件名特例走 config.filename_overrides，如 innate.json → cores 类别）
	## - 内容类别（items/tools/recipes 等）：data/<category>/ 目录逐条目文件加载
	var core_data_dir: String = PathResolver.get_core_root() + "data/"
	var config_dir: String = core_data_dir + _config_dir_name + "/"
	if DirAccess.dir_exists_absolute(config_dir):
		var dir := DirAccess.open(config_dir)
		if dir != null:
			dir.list_dir_begin()
			var file_name: String = dir.get_next()
			while file_name != "":
				if not dir.current_is_dir() and file_name.ends_with(".json"):
					var target_cat: String = file_name.trim_suffix(".json")
					if _config_filename_overrides.has(target_cat):
						target_cat = String(_config_filename_overrides[target_cat])
					DataRegistry.register_from_json(target_cat, config_dir + file_name)
				file_name = dir.get_next()
			dir.list_dir_end()
	for cat in _data_categories:
		if cat == _config_dir_name or _config_categories.has(cat):
			continue		# 配置类已按集中目录路由，本体不再逐目录加载
		var cat_dir: String = core_data_dir + cat + "/"
		if DirAccess.dir_exists_absolute(cat_dir):
			DataRegistry.register_from_directory(cat, cat_dir)
	_log("本体数据加载完成")

func _load_mods() -> void:
	## 按拓扑顺序加载所有 MOD
	for mod_id in _load_order:
		_load_single_mod(mod_id)
	DataRegistry.mark_ready()
	all_mods_loaded.emit()
	EventBus.emit("mods_loaded")
	_log("所有 MOD 加载完成，共 %d 个" % _loaded_count)

func _load_single_mod(mod_id: String) -> void:
	var mod: ModInfo = _mods[mod_id]
	if mod.loaded:
		return
	_log("正在加载 MOD: %s" % mod_id)

	# 1. 加载 MOD 数据到 DataRegistry（命名空间为 mod_id）
	_load_mod_data(mod)

	# 2. 加载翻译
	_load_mod_i18n(mod)

	# 3. 加载入口脚本（如果有）
	if mod.entry_point != "" and not mod.entry_point.is_empty():
		var script_path: String = mod.path + "/" + mod.entry_point
		if FileAccess.file_exists(script_path):
			_load_mod_script(mod, script_path)
		else:
			# 尝试旧规范 mod.gd
			var old_script: String = mod.path + "/" + ENTRY_OLD
			if FileAccess.file_exists(old_script):
				_load_mod_script(mod, old_script)

	mod.loaded = true
	_loaded_count += 1
	mod_loaded.emit(mod_id)

func _load_mod_data(mod: ModInfo) -> void:
	## 加载 MOD 的 JSON 数据，注册到 mod_id 命名空间
	# 规范布局: <mod>/data/<category>/*.json（推荐）
	# 兼容布局: <mod>/<category>/*.json（旧）
	for cat in _data_categories:
		var new_dir: String = mod.path + "/data/" + cat + "/"
		if DirAccess.dir_exists_absolute(new_dir):
			_register_mod_data_dir(mod.id, cat, new_dir)
			continue
		var legacy_dir: String = mod.path + "/" + cat + "/"
		if DirAccess.dir_exists_absolute(legacy_dir):
			_register_mod_data_dir(mod.id, cat, legacy_dir)

func _register_mod_data_dir(mod_id: String, category: String, dir_path: String) -> void:
	## 从目录加载 JSON 并注册到指定命名空间
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".json"):
			_register_mod_data_file(mod_id, category, dir_path + "/" + file_name)
		file_name = dir.get_next()
	dir.list_dir_end()

func _try_apply_override(mod_id: String, item: Dictionary) -> bool:
	## MOD 覆盖声明（§2.14.3.2 / §2.14.3.3）：
	##   { "id": "...", "override": "core:...", "override_fields": ["durability"], "data": {...} }
	## 兼容旧写法：覆盖字段直接写在条目顶层，字段列表键名为 "fields"
	## 字段列表为空 = 整体替换；无 override 字段返回 false（按普通注册处理）
	if not item.has("override"):
		return false
	var target: String = str(item.get("override", ""))
	# 有效载荷：优先取 data 子对象（策划案格式），否则条目自身（旧写法）
	var payload: Dictionary = {}
	var nested = item.get("data", null)
	if nested is Dictionary:
		payload = (nested as Dictionary).duplicate(true)
	else:
		payload = item.duplicate(true)
		payload.erase("override")
		payload.erase("fields")
		payload.erase("override_fields")
	var fields_v = item.get("override_fields", item.get("fields", []))
	var fields: Array = fields_v if fields_v is Array else []
	return DataRegistry.override_data(mod_id, target, payload, fields)

func _register_mod_data_file(mod_id: String, category: String, json_path: String) -> void:
	if not FileAccess.file_exists(json_path):
		return
	var file := FileAccess.open(json_path, FileAccess.READ)
	if file == null:
		return
	var text: String = file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		push_error("ModManager: JSON 解析失败 %s" % json_path)
		return
	var data = json.data
	if data is Array:
		for item in data:
			if item is Dictionary:
				# 覆盖声明优先（MOD 可覆盖/关闭 core 数据）
				if _try_apply_override(mod_id, item):
					continue
				# 使用新 API 注册到 MOD 命名空间
				if not DataRegistry.register_data(mod_id, String(item.get("id", "")), item, category):
					# 冲突时尝试作为覆盖
					var logical_id: String = String(item.get("id", ""))
					var full_id: String = "core:%s" % logical_id
					DataRegistry.override_data(mod_id, full_id, item, [])
	elif data is Dictionary:
		if data.has("override"):
			_try_apply_override(mod_id, data)
		elif data.has("id"):
			if not DataRegistry.register_data(mod_id, String(data.get("id", "")), data, category):
				var full_id: String = "core:%s" % String(data.get("id", ""))
				DataRegistry.override_data(mod_id, full_id, data, [])
		elif data.has("skills"):
			# 亲和系包裹结构（{"affinity": ..., "skills": [...]}，如 ashsoil.ability）：注册嵌套技能数组
			for skill in data.get("skills", []):
				if skill is Dictionary and skill.has("id"):
					if not DataRegistry.register_data(mod_id, String(skill.get("id", "")), skill, category):
						var full_id: String = "core:%s" % String(skill.get("id", ""))
						DataRegistry.override_data(mod_id, full_id, skill, [])
		else:
			for value in data.values():
				if value is Dictionary and value.has("id"):
					if not DataRegistry.register_data(mod_id, String(value.get("id", "")), value, category):
						var full_id: String = "core:%s" % String(value.get("id", ""))
						DataRegistry.override_data(mod_id, full_id, value, [])

func _load_mod_i18n(mod: ModInfo) -> void:
	var i18n_dir: String = mod.path + "/i18n/"
	if not DirAccess.dir_exists_absolute(i18n_dir):
		return
	var dir := DirAccess.open(i18n_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while file_name != "":
		if file_name.ends_with(".json"):
			var lang: String = file_name.trim_suffix(".json")
			var data: Dictionary = _load_json(i18n_dir + file_name)
			if not data.is_empty():
				# register_mod_translations 期望 { 语言: {键: 值} }，需按文件名包裹语言层
				I18nManager.register_mod_translations(mod.id, { lang: data })
		file_name = dir.get_next()
	dir.list_dir_end()

func _load_mod_script(mod: ModInfo, script_path: String) -> void:
	## 加载并实例化 MOD 入口脚本
	# 外部脚本用 GDScript.new() + 源码加载，绕过 Godot 资源导入系统
	var script: GDScript = null
	if script_path.begins_with("res://"):
		script = load(script_path) as GDScript
	else:
		# 外部绝对路径：读取源码创建 GDScript
		var file := FileAccess.open(script_path, FileAccess.READ)
		if file == null:
			push_warning("ModManager: 无法读取 MOD 脚本 %s" % script_path)
			return
		var source: String = file.get_as_text()
		file.close()
		script = GDScript.new()
		script.source_code = source
		var err: int = script.reload()
		if err != OK:
			push_warning("ModManager: MOD 脚本编译失败 %s (err=%d)" % [script_path, err])
			return
	if script == null:
		push_warning("ModManager: 无法加载 MOD 脚本 %s" % script_path)
		return
	var instance = script.new()
	if instance is BaseMod:
		mod.instance = instance
		instance.mod_id = mod.id
		instance.mod_name = mod.name
		instance.mod_version = mod.version
		instance.name = mod.id
		add_child(instance)
		instance._on_load()
	else:
		# 兼容非 BaseMod 脚本
		instance.mod_id = mod.id
		instance.name = mod.id
		add_child(instance)
		if instance.has_method("_on_load"):
			instance._on_load()

# ============================================================
# Lifecycle Dispatch (供 Main 调用)
# ============================================================
func notify_world_created(world_data: Dictionary) -> void:
	## 通知所有已加载 MOD：世界已创建
	for mod_id in _load_order:
		var mod: ModInfo = _mods[mod_id]
		if mod.loaded and mod.instance != null and is_instance_valid(mod.instance):
			mod.instance._on_world_created(world_data)

func notify_tick(delta: float) -> void:
	## 通知所有已加载 MOD：每帧更新
	for mod_id in _load_order:
		var mod: ModInfo = _mods[mod_id]
		if mod.loaded and mod.instance != null and is_instance_valid(mod.instance):
			mod.instance._on_tick(delta)

func notify_world_unloaded() -> void:
	## 通知所有已加载 MOD：世界已卸载
	for mod_id in _load_order:
		var mod: ModInfo = _mods[mod_id]
		if mod.loaded and mod.instance != null and is_instance_valid(mod.instance):
			mod.instance._on_world_unloaded()

# ============================================================
# Public API
# ============================================================
func get_mod_info(mod_id: String) -> ModInfo:
	return _mods.get(mod_id, null)

func get_loaded_mods() -> Array[String]:
	var result: Array[String] = []
	for mod_id in _mods:
		if _mods[mod_id].loaded:
			result.append(mod_id)
	return result

func get_load_order() -> Array[String]:
	return _load_order.duplicate()

func is_mod_loaded(mod_id: String) -> bool:
	return _mods.has(mod_id) and _mods[mod_id].loaded

func get_mod_count() -> int:
	return _mods.size()

# ============================================================
# §2.15.11 MOD 管理界面公共 API
# ============================================================
## 获取所有已扫描的 MOD（含未启用的），按 load_priority 排序
func get_all_mods() -> Array:
	var result: Array = []
	for mod_id in _mods:
		result.append(_mods[mod_id])
	result.sort_custom(func(a, b): return a.load_priority < b.load_priority)
	return result

## 检查 MOD 是否启用（未设置视为启用）
func is_mod_enabled(mod_id: String) -> bool:
	if not _mod_enabled.has(mod_id):
		return true
	return bool(_mod_enabled[mod_id])

## 设置 MOD 启用状态（下次启动生效）
func set_mod_enabled(mod_id: String, enabled: bool) -> void:
	_mod_enabled[mod_id] = enabled
	save_mod_settings()

## 获取 MOD 的依赖 ID 列表
func get_mod_dependencies(mod_id: String) -> Array[String]:
	if not _mods.has(mod_id):
		return []
	return _mods[mod_id].get_dependency_ids()

## 检查 MOD 依赖是否满足（所有依赖都已加载）
func check_dependencies_satisfied(mod_id: String) -> Dictionary:
	## 返回 { "satisfied": bool, "missing": Array[String], "loaded": Array[String] }
	var info: ModInfo = _mods.get(mod_id, null)
	if info == null:
		return {"satisfied": false, "missing": [mod_id], "loaded": []}
	var missing: Array[String] = []
	var loaded: Array[String] = []
	for dep_id in info.get_dependency_ids():
		if is_mod_loaded(dep_id):
			loaded.append(dep_id)
		else:
			missing.append(dep_id)
	return {
		"satisfied": missing.is_empty(),
		"missing": missing,
		"loaded": loaded,
	}

## 获取冲突信息（同命名空间 / API 版本不匹配）
func get_mod_conflicts(mod_id: String) -> Array:
	## 返回冲突列表 [{ "type": "namespace"/"api_version", "with": mod_id, "detail": ... }]
	var conflicts: Array = []
	if not _mods.has(mod_id):
		return conflicts
	var info: ModInfo = _mods[mod_id]
	# API 版本检查（与本体不匹配）
	if not info.api_version.is_empty() and info.api_version != "1.0":
		conflicts.append({
			"type": "api_version",
			"with": "core",
			"detail": "MOD API 版本 %s 与本体 API 版本 1.0 不匹配" % info.api_version,
		})
	return conflicts

# ============================================================
# Internal Helpers
# ============================================================
func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) == OK:
		return json.data if json.data is Dictionary else {}
	return {}

func _log(msg: String) -> void:
	print("[ModManager] " + msg)

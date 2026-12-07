extends Node
## MOD 公共 API
## MOD 访问本体的唯一入口（策划案 §2.15.5.3）
## 作为 Autoload 单例暴露给 MOD 脚本使用
##
## 用法（在 MOD 脚本中）:
##   ModAPI.log("mymod", "加载中...")
##   ModAPI.bus.subscribe("event", _on_event)
##   var item = ModAPI.data.get_data("item.sword_iron")

# ============================================================
# State - MOD 配置存储
# ============================================================
var _mod_configs: Dictionary = {}  # { mod_id: { key: value } }

# ============================================================
# Log API
# ============================================================
func log(mod_id: String, msg: String) -> void:
	print("[%s] %s" % [mod_id, msg])

func warn(mod_id: String, msg: String) -> void:
	push_warning("[%s] %s" % [mod_id, msg])

func error(mod_id: String, msg: String) -> void:
	push_error("[%s] %s" % [mod_id, msg])

# ============================================================
# Config API
# ============================================================
func get_config(mod_id: String, key: String, default = null):
	var configs: Dictionary = _mod_configs.get(mod_id, {})
	return configs.get(key, default)

func set_config(mod_id: String, key: String, value) -> void:
	if not _mod_configs.has(mod_id):
		_mod_configs[mod_id] = {}
	_mod_configs[mod_id][key] = value

func save_all_configs() -> bool:
	## 将所有 MOD 配置保存到 user://mod_configs.json
	var file := FileAccess.open("user://mod_configs.json", FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(_mod_configs))
	file.close()
	return true

func load_all_configs() -> bool:
	if not FileAccess.file_exists("user://mod_configs.json"):
		return false
	var file := FileAccess.open("user://mod_configs.json", FileAccess.READ)
	if file == null:
		return false
	var text: String = file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) == OK and json.data is Dictionary:
		_mod_configs = json.data
		return true
	return false

# ============================================================
# Data API
# ============================================================
func register_data(mod_id: String, id: String, data: Dictionary, category: String = "") -> bool:
	## 在当前 MOD 命名空间注册新数据
	return DataRegistry.register_data(mod_id, id, data, category)

func override_data(mod_id: String, target_full_id: String, data: Dictionary, fields: Array = []) -> bool:
	## 显式覆盖目标全限定 ID 的数据
	return DataRegistry.override_data(mod_id, target_full_id, data, fields)

func get_data(id: String, category: String = "") -> Dictionary:
	## 短引用查询（无调用方上下文时按 core 优先解析；MOD 内建议用 resolve_data）
	return DataRegistry.get_data_by_id(id, category)

func resolve_data(mod_id: String, id: String, category: String = "") -> Dictionary:
	## §2.14.3.5 按 MOD 依赖链解析短引用：自身 → 直接依赖 → 传递依赖 → core
	## 全限定引用（ns:id）仅当目标命名空间在依赖链内时可见
	return DataRegistry.get_data_in_context(mod_id, id, category)

func can_override(mod_id: String, target_full_id: String) -> bool:
	## §2.14.3.2 判断 MOD 是否有权覆盖目标（依赖链可见性）
	return DataRegistry.can_override(mod_id, target_full_id)

func get_data_in(mod_id: String, id: String, category: String = "") -> Dictionary:
	## 精确查询指定命名空间
	return DataRegistry.get_data_by_ns(mod_id, id, category)

func get_original_data(full_id: String, category: String = "") -> Dictionary:
	return DataRegistry.get_original(full_id, category)

func list_by_prefix(prefix: String, category: String = "") -> Array:
	return DataRegistry.list_by_prefix(prefix, category)

func list_in_mod(mod_id: String, category: String = "") -> Array:
	return DataRegistry.list_in_mod(mod_id, category)

# ============================================================
# Event Bus API
# ============================================================
func subscribe(event: String, callback: Callable) -> void:
	EventBus.subscribe(event, callback)

func unsubscribe(event: String, callback: Callable) -> void:
	EventBus.unsubscribe(event, callback)

func publish(event: String, data = null) -> void:
	EventBus.emit(event, data)

func unsubscribe_all(subscriptions: Array) -> void:
	## 退订回调列表中的所有事件
	## subscriptions 格式: [{ "event": "xxx", "callback": Callable }]
	for sub in subscriptions:
		if sub is Dictionary:
			var cb: Callable = sub.get("callback", Callable())
			EventBus.unsubscribe(sub.get("event", ""), cb)

# ============================================================
# Game State API
# ============================================================
func get_player() -> Node:
	## 通过 group 查找玩家（reparent 到 ObjectRenderer 后路径会变）
	return get_tree().get_first_node_in_group("player")

func get_world() -> Node:
	var main: Node = get_node_or_null("/root/Main")
	if main == null:
		return null
	return main.get_node_or_null("World")

func get_time() -> Dictionary:
	## 返回游戏时间信息
	var time_sys: Node = get_node_or_null("/root/Main/TimeSystem")
	if time_sys == null:
		return {}
	return {
		"day": time_sys.get_current_day(),
		"time_of_day": time_sys.get_time_of_day(),
		"period": time_sys.get_period(),
		"season": time_sys.get_season(),
		"weather": time_sys.get_weather_name()
	}

# ============================================================
# Skill Origin API（技能 origin 逻辑模板注入，见策划案 §2.18.12.1）
# ============================================================
func register_skill_origin(mod_id: String, origin_id: String, script: Script, is_passive: bool = false) -> bool:
	## MOD 注册自定义 origin 执行器脚本（主动或被动）
	## script 须继承 SkillBase（主动）或 PassiveTalent（被动）
	return SkillOriginRegistry.register_skill_origin(mod_id, origin_id, script, is_passive)

# ============================================================
# Resource API
# ============================================================
func res(mod_id: String, relative_path: String) -> String:
	## 获取 MOD 资源的绝对路径（通过 PathResolver 解析外部目录）
	return PathResolver.resolve_mod(mod_id, relative_path)

# ============================================================
# Localization API
# ============================================================
func t(key: String) -> String:
	## 翻译键（调用 I18nManager）
	return I18nManager.translate(key)

# ============================================================
# Dependency Query API
# ============================================================
func is_mod_loaded(mod_id: String) -> bool:
	return ModManager.is_mod_loaded(mod_id)

func get_loaded_mods() -> Array:
	return ModManager.get_loaded_mods()

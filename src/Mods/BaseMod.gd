extends Node
class_name BaseMod
## MOD 基类
## 所有 MOD 入口脚本必须继承此类（策划案 §2.15.5.4）
## 提供明确的生命周期钩子，子类按需重写

# ============================================================
# MOD Identity
# ============================================================
var mod_id: String = ""
var mod_name: String = ""
var mod_version: String = ""

# ============================================================
# Internal State
# ============================================================
# 已订阅的事件列表，用于 _on_unload 时自动退订
# 格式: [{ "event": "xxx", "callback": Callable }]
var _subscriptions: Array = []

# ============================================================
# MOD Identity Setup
# ============================================================
func _get_mod_id() -> String:
	## 子类必须重写此方法，返回 MOD ID
	return mod_id

# ============================================================
# Lifecycle Hooks (子类按需重写)
# ============================================================
func _on_load() -> void:
	## MOD 加载时调用（数据已注册，世界未创建）
	## 典型用途: 注册事件处理器、初始化系统
	pass

func _on_world_created(world_data: Dictionary) -> void:
	## 世界生成完成后调用
	## 典型用途: 生成初始实体、订阅世界事件
	pass

func _on_tick(delta: float) -> void:
	## 每帧调用（可选，重写后生效）
	## 典型用途: 更新 MOD 系统（AI、计时器等）
	pass

func _on_world_unloaded() -> void:
	## 世界卸载时调用
	## 典型用途: 清理世界相关资源
	pass

func _on_unload() -> void:
	## MOD 被禁用/游戏退出时调用
	## 典型用途: 退订所有事件、保存配置
	pass

# ============================================================
# Event Subscription Helpers (自动追踪订阅)
# ============================================================
func subscribe(event: String, callback: Callable) -> void:
	## 订阅事件（自动追踪，_on_unload 时自动退订）
	EventBus.subscribe(event, callback)
	_subscriptions.append({ "event": event, "callback": callback })

func unsubscribe(event: String, callback: Callable) -> void:
	EventBus.unsubscribe(event, callback)
	# 从追踪列表中移除
	for i in range(_subscriptions.size() - 1, -1, -1):
		var sub: Dictionary = _subscriptions[i]
		if sub.get("event") == event and sub.get("callback") == callback:
			_subscriptions.remove_at(i)
			break

func publish(event: String, data = null) -> void:
	EventBus.emit(event, data)

# ============================================================
# Internal Lifecycle (由 ModManager 调用，子类不应重写)
# ============================================================
func _internal_unload() -> void:
	## 内部卸载流程：自动退订所有事件，然后调用 _on_unload
	ModAPI.unsubscribe_all(_subscriptions)
	_subscriptions.clear()
	_on_unload()

# ============================================================
# Data Helpers (§2.14.3.5 依赖链解析)
# ============================================================
func get_data(id: String, category: String = "") -> Dictionary:
	## 按本 MOD 依赖链解析短引用：自身 → 直接依赖 → 传递依赖 → core
	return DataRegistry.get_data_in_context(mod_id, id, category)

# ============================================================
# Utility
# ============================================================
func log(msg: String) -> void:
	ModAPI.log(mod_id, msg)

func warn(msg: String) -> void:
	ModAPI.warn(mod_id, msg)

func error(msg: String) -> void:
	ModAPI.error(mod_id, msg)

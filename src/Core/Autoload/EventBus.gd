extends Node
## 全局事件总线
## MOD间通信、系统间解耦的核心机制
##
## §2.16 事件总线规范：
##   - §2.16.2 事件名一律 snake_case（如 entity_damaged / tile_digged / season_changed）
##   - §2.16.3 可变数据机制：emit_mutable 返回最后被回调修改的 data
##   - §2.16.3 取消机制：回调可调用 envelope.cancel() 阻止后续监听
##   - §2.16.3 同步广播：所有监听者按订阅顺序同步执行
##   - §2.16.4 本体保留核心事件控制权，MOD 可注册新事件类型

# ============================================================
# State
# ============================================================
var _listeners: Dictionary = {}   # { "event_name": [Callable, ...] }

## §2.16.3 已注册事件名清单（用于运行时校验 + MOD 自检）
var _registered_events: Dictionary = {}  # { "event_name": { "mutable": bool, "category": String } }

# ============================================================
# Public API - 订阅/触发
# ============================================================
func subscribe(event_name: String, callback: Callable) -> void:
	## 订阅事件。同一回调不会重复订阅
	if not _listeners.has(event_name):
		_listeners[event_name] = []
	if callback not in _listeners[event_name]:
		_listeners[event_name].append(callback)

func unsubscribe(event_name: String, callback: Callable) -> void:
	## 取消订阅
	if _listeners.has(event_name):
		_listeners[event_name].erase(callback)

func emit(event_name: String, data = null) -> void:
	## 触发事件（不可变模式）- data 仅作为只读载荷传递
	## 适合不需要修改数据的事件（如 ui_toggle / world_created）
	if not _listeners.has(event_name):
		return
	# 复制列表防止回调中修改
	var listeners: Array = _listeners[event_name].duplicate()
	for callback in listeners:
		if callback.is_valid():
			callback.call(data)

## §2.16.3 触发可变事件 - 回调可修改 data 并影响后续逻辑
## 用法：
##   var result = EventBus.emit_mutable("entity_damaged", {
##       "target": self, "damage": 10, "source": attacker, "type": "physical"
##   })
##   var final_damage: int = int(result.get("damage", 0))
##   target.take_damage(final_damage)
##
## 回调签名：func _on_event(data: Dictionary) -> void:
##   data["damage"] = data.get("damage", 0) * 2  # 修改伤害
##   data["cancelled"] = true  # 取消事件传播
##
## 返回值：经过所有回调处理后的 data（同一引用，修改已生效）
func emit_mutable(event_name: String, data: Dictionary) -> Dictionary:
	if not _listeners.has(event_name):
		return data
	var listeners: Array = _listeners[event_name].duplicate()
	for callback in listeners:
		if not callback.is_valid():
			continue
		callback.call(data)
		# 检查是否被取消（回调设置 data["cancelled"] = true 阻止后续传播）
		if data.get("cancelled", false):
			break
	return data

# ============================================================
# Public API - 事件注册（§2.16.4）
# ============================================================
## 注册事件名（运行时校验用，MOD 自检可调用）
func register_event(event_name: String, mutable: bool = false, category: String = "custom") -> void:
	_registered_events[event_name] = {
		"mutable": mutable,
		"category": category,
	}

## 检查事件是否已注册
func is_event_registered(event_name: String) -> bool:
	return _registered_events.has(event_name)

## 获取所有已注册事件（MOD 自检 / 调试用）
func get_registered_events() -> Dictionary:
	return _registered_events.duplicate(true)

# ============================================================
# Public API - 清理
# ============================================================
func clear_all() -> void:
	## 清除所有监听（场景切换时使用）
	_listeners.clear()

func clear_event(event_name: String) -> void:
	## 清除指定事件的所有监听
	if _listeners.has(event_name):
		_listeners.erase(event_name)

func get_listener_count(event_name: String) -> int:
	if _listeners.has(event_name):
		return _listeners[event_name].size()
	return 0

# ============================================================
# §2.16.2 核心事件清单（策划案规范事件名）
# 在 _ready 中注册，MOD 可查询校验
# ============================================================
func _ready() -> void:
	# 注册策划案 §2.16.2 列出的核心事件（snake_case 规范）
	register_event("entity_damaged", true, "combat")        # 可变：可修改伤害
	register_event("entity_death", false, "combat")
	register_event("player_attack", true, "combat")          # 可变：可修改伤害
	register_event("tile_digged", true, "world")             # 可变：可修改掉落
	register_event("tile_placed", false, "world")
	register_event("item_crafted", false, "craft")
	register_event("world_gen", false, "world")
	register_event("tick", false, "system")
	register_event("mod_loaded", false, "mod")
	register_event("player_death", false, "player")
	register_event("season_changed", false, "time")
	register_event("weather_changed", false, "time")
	register_event("day_night_transition", false, "time")
	register_event("temperature_tick", false, "time")
	register_event("layer_changed", false, "system")
	register_event("projectile_impact", false, "combat")
	# 项目实际使用的扩展事件（不在策划案原列表，但代码已发射）
	register_event("day_changed", false, "time")
	register_event("world_created", false, "world")
	register_event("chunks_streamed", false, "world")
	register_event("tile_changed", false, "world")
	register_event("object_changed", false, "world")
	register_event("building_placed", false, "building")
	register_event("building_removed", false, "building")
	register_event("building_interacted", false, "building")
	register_event("enemy_spawned", false, "spawn")
	register_event("boss_stage_changed", false, "boss")
	register_event("boss_summon", false, "boss")
	register_event("boss_defeated", false, "boss")
	# 事件框架（内容体系 §12.2）
	register_event("event_started", false, "event")
	register_event("event_ended", false, "event")
	register_event("event_wave", false, "event")
	register_event("drop_bag_created", false, "item")
	register_event("hotbar_changed", false, "ui")
	register_event("action_feedback", false, "ui")
	register_event("mining_progress", false, "ui")
	register_event("player_spawned", false, "player")
	register_event("player_respawned", false, "player")
	register_event("player_died", false, "player")
	register_event("game_saved", false, "save")
	register_event("game_loaded", false, "save")
	register_event("difficulty_changed", false, "system")
	register_event("dda_changed", false, "system")
	register_event("progression_stage_changed", false, "progression")
	register_event("fatigue_triggered", false, "progression")
	register_event("unlock_triggered", false, "progression")
	register_event("game_state_changed", false, "system")
	register_event("mods_loaded", false, "mod")
	register_event("season_archive_restored", false, "time")

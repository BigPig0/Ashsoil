class_name AggroList
extends RefCounted
## 仇恨列表（策划案 §7.3）
## 维护 NPC 的仇恨表，按威胁值排序选择目标
##
## 机制：
##   - 距离优先：探测到敌人时按距离计算基础仇恨（贴脸 100，视野边缘 0）
##   - 伤害触发：被攻击时累积仇恨值 × 1.5
##   - 治疗触发：治疗者累积仇恨 × 1.2（联机预留，单机不用）
##   - 丢失目标：目标离开视野 5 秒后从列表移除
##
## 使用方式：
##   var aggro := AggroList.new()
##   aggro.add_distance_threat(player, dist, sight_range)
##   aggro.add(player, damage, AggroList.DAMAGE_THREAT_MULT)
##   var target = aggro.get_top()
##   aggro.update(delta, position, sight_range)

const DAMAGE_THREAT_MULT: float = 1.5  # §7.3 被攻击建立 1.5 倍仇恨权重
const HEAL_THREAT_MULT: float = 1.2    # §7.3 治疗者建立 1.2 倍仇恨（联机用）
const MEMORY_TIME: float = 5.0          # §7.3 目标离开视野 5 秒后移除
const DISTANCE_BASE_THREAT: float = 100.0  # 距离仇恨基础值（贴脸满值）

## 仇恨条目结构：{ target: Node, threat: float, last_seen: float }
var _entries: Array = []
var _temporal_target: Node = null  # 临时锁定目标（被攻击时立即锁定，覆盖距离优先）

## 添加仇恨（基础值 × mult，已存在则累加）
func add(target: Node, base_threat: float, mult: float = 1.0) -> void:
	if not is_instance_valid(target):
		return
	var threat: float = base_threat * mult
	var now: float = Time.get_unix_time_from_system()
	for entry in _entries:
		if entry.target == target:
			entry.threat += threat
			entry.last_seen = now
			return
	_entries.append({
		"target": target,
		"threat": threat,
		"last_seen": now
	})

## 距离仇恨：探测到敌人时调用，距离越近仇恨越高
func add_distance_threat(target: Node, distance: float, sight_range: float) -> void:
	if not is_instance_valid(target) or sight_range <= 0.0:
		return
	# 距离归一化：贴脸 1.0，视野边缘 0.0
	var ratio: float = clampf(1.0 - distance / sight_range, 0.0, 1.0)
	var base: float = ratio * DISTANCE_BASE_THREAT
	# 距离仇恨只刷新不累加（避免持续探测导致仇恨爆炸）
	var now: float = Time.get_unix_time_from_system()
	for entry in _entries:
		if entry.target == target:
			# 取较大值：保留历史峰值
			if base > entry.threat:
				entry.threat = base
			entry.last_seen = now
			return
	_entries.append({
		"target": target,
		"threat": base,
		"last_seen": now
	})

## 获取仇恨最高的目标（按 threat 排序）
func get_top() -> Node:
	var top_threat: float = -1.0
	var top_target: Node = null
	for entry in _entries:
		if not is_instance_valid(entry.target):
			continue
		if entry.threat > top_threat:
			top_threat = entry.threat
			top_target = entry.target
	return top_target

## 获取对指定目标的仇恨值
func get_threat(target: Node) -> float:
	for entry in _entries:
		if entry.target == target:
			return float(entry.threat)
	return 0.0

## 临时锁定目标（被攻击时立即锁定，覆盖距离优先）
func set_temporal_target(target: Node) -> void:
	_temporal_target = target

## 获取当前生效的目标：优先临时锁定，否则仇恨最高
func get_current_target() -> Node:
	if is_instance_valid(_temporal_target):
		return _temporal_target
	return get_top()

## 清除临时锁定
func clear_temporal_target() -> void:
	_temporal_target = null

## 每帧更新：移除无效/超过 5 秒未见的目标，刷新视野内目标的 last_seen
func update(delta: float, self_pos: Vector2, sight_range: float) -> void:
	var now: float = Time.get_unix_time_from_system()
	var i: int = _entries.size() - 1
	while i >= 0:
		var entry: Dictionary = _entries[i]
		var target: Node = entry.target
		if not is_instance_valid(target):
			_entries.remove_at(i)
		else:
			# 在视野内：刷新 last_seen
			var dist: float = self_pos.distance_to(target.position)
			if dist <= sight_range:
				entry.last_seen = now
			# 超过 5 秒未见：移除
			if now - float(entry.last_seen) > MEMORY_TIME:
				_entries.remove_at(i)
		i -= 1
	# 清理临时锁定
	if _temporal_target != null and not is_instance_valid(_temporal_target):
		_temporal_target = null

## 移除指定目标
func remove(target: Node) -> void:
	for i in range(_entries.size()):
		if _entries[i].target == target:
			_entries.remove_at(i)
			return
	if _temporal_target == target:
		_temporal_target = null

## 清空仇恨表
func clear() -> void:
	_entries.clear()
	_temporal_target = null

## 获取所有仇恨条目（用于调试/UI）
func get_all() -> Array:
	return _entries

## 是否为空
func is_empty() -> bool:
	return _entries.is_empty() and _temporal_target == null

## 条目数
func size() -> int:
	return _entries.size()

class_name DropLuck
extends RefCounted
## §6 关键掉落保底：为概率掉落实物「N 次内必掉」。
## 按掉落 key（物品 id）记录连续失败次数：概率 p 时 N = ceil(1/p)，
## 连续失败达 N-1 次后下一次强制成功（即最多 N 次尝试必掉一次，防脸黑）。

static var _fails: Dictionary = {}

static func roll(key: String, chance: float) -> bool:
	## 对一次掉落判定的保底封装。成功/判定后清除该 key 的失败计数。
	if key.is_empty():
		return randf() < chance
	if chance >= 1.0:
		_fails.erase(key)
		return true
	var n: int = maxi(1, ceili(1.0 / chance))  # 保底窗口
	var fails: int = int(_fails.get(key, 0))
	if fails >= n - 1:
		# 已达保底：强制成功
		_fails.erase(key)
		return true
	if randf() < chance:
		_fails.erase(key)
		return true
	_fails[key] = fails + 1
	return false

static func reset(key: String) -> void:
	## 清空指定 key 的保底累计（如新世界/新 boss 阶段）
	_fails.erase(key)

static func reset_all() -> void:
	_fails.clear()
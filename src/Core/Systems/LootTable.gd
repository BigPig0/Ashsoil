class_name LootTable
## 掉落表随机工具（数据驱动）：
##  - chance：命中概率（0~1），失败不掉
##  - count / count_min+count_max：数量；给区间时默认“二项式分布”（中间值概率最高、两端低）
##  - count_weights：可选自定义权重数组（长度 = max-min+1），显式覆盖分布
## 种子等需要“0~4 颗、2 颗最常见”的掉落直接写 count_min/count_max 即可。

static func roll_count(drop: Dictionary) -> int:
	var has_range: bool = drop.has("count_min") or drop.has("count_max")
	if not has_range:
		return maxi(int(drop.get("count", 1)), 0)
	var cmin: int = int(drop.get("count_min", 0))
	var cmax: int = int(drop.get("count_max", cmin))
	if cmax < cmin:
		var tmp: int = cmin
		cmin = cmax
		cmax = tmp
	var weights_v = drop.get("count_weights", null)
	var weights: Array = []
	if weights_v is Array and (weights_v as Array).size() == cmax - cmin + 1:
		weights = weights_v
	else:
		weights = _bell_weights(cmax - cmin)
	var total: float = 0.0
	for w in weights:
		total += maxf(float(w), 0.0)
	if total <= 0.0:
		return cmin
	var roll: float = randf() * total
	var acc: float = 0.0
	for i in weights.size():
		acc += maxf(float(weights[i]), 0.0)
		if roll <= acc:
			return cmin + i
	return cmax


static func roll_drops(drops: Array) -> Array:
	## 返回 [{id, count}]（已过滤概率未命中与数量 0）
	var result: Array = []
	for drop in drops:
		if not (drop is Dictionary):
			continue
		var d: Dictionary = drop
		var id: String = str(d.get("id", ""))
		if id.is_empty():
			continue
		if randf() > clampf(float(d.get("chance", 1.0)), 0.0, 1.0):
			continue
		var count: int = roll_count(d)
		if count <= 0:
			continue
		result.append({"id": id, "count": count})
	return result


static func item_value(item_id: String) -> float:
	## 物品价值（sell_value；工具/防具从 tools 类目回退），用于宝箱总价值预算
	var data = DataRegistry.get_item(item_id)
	if data is Dictionary:
		return maxf(float((data as Dictionary).get("sell_value", 1.0)), 1.0)
	data = DataRegistry.get_data("tools", item_id)
	if data is Dictionary:
		return maxf(float((data as Dictionary).get("sell_value", 1.0)), 1.0)
	return 1.0


static func roll_chest_loot(chest_data: Dictionary) -> Array:
	## 宝箱随机内容：1~5 种物品（种数按 types_weights，1 种概率最高），
	## 总价值按 value_min~value_max 预算分配（数量随物品价值折算），返回 [{id, count}]
	var loot_v = chest_data.get("loot", {})
	if not (loot_v is Dictionary):
		return []
	var loot: Dictionary = loot_v
	var pool_v = loot.get("pool", [])
	var pool: Array = []
	if pool_v is Array:
		for entry in pool_v:
			if entry is Dictionary and str((entry as Dictionary).get("id", "")) != "":
				pool.append(entry)
	if pool.is_empty():
		return []
	var max_types: int = mini(5, pool.size())
	var type_count: int = _weighted_index(loot.get("types_weights", [55, 25, 12, 6, 2]), max_types) + 1
	var value_min: float = float(loot.get("value_min", 15.0))
	var value_max: float = maxf(float(loot.get("value_max", value_min)), value_min)
	var budget: float = randf_range(value_min, value_max)
	# 按权重抽不重复的物品类型
	var picks: Array = []
	var candidates: Array = pool.duplicate()
	for i in type_count:
		var idx: int = _weighted_pick(candidates)
		if idx < 0:
			break
		picks.append(candidates[idx])
		candidates.remove_at(idx)
	if picks.is_empty():
		return []
	# 分配价值预算 → 数量
	var result: Array = []
	var remaining: float = budget
	for i in picks.size():
		var entry: Dictionary = picks[i]
		var item_id: String = str(entry.get("id", ""))
		var unit_value: float = item_value(item_id)
		var max_count: int = maxi(int(entry.get("max_count", 8)), 1)
		var share: float = remaining
		if i < picks.size() - 1:
			share = budget / float(picks.size()) * randf_range(0.6, 1.4)
		share = minf(share, remaining)
		var count: int = clampi(int(roundf(share / unit_value)), 1, max_count)
		remaining -= float(count) * unit_value
		result.append({"id": item_id, "count": count})
	# 预算仍有剩余：在未达 max_count 的条目上补量（最多 64 次，避免死循环）
	var guard: int = 0
	while remaining > 0.0 and guard < 64:
		guard += 1
		var filled: bool = true
		for i in result.size():
			var entry2: Dictionary = picks[i]
			var unit2: float = item_value(str(result[i].get("id", "")))
			var max2: int = maxi(int(entry2.get("max_count", 8)), 1)
			if int(result[i].get("count", 1)) >= max2 or unit2 > remaining:
				continue
			result[i]["count"] = int(result[i].get("count", 1)) + 1
			remaining -= unit2
			filled = false
			if remaining <= 0.0:
				break
		if filled:
			break
	return result


static func _weighted_index(weights_v: Variant, limit: int) -> int:
	## 数值权重数组 → 索引（0..limit-1）；权重缺失/全 0 时均匀
	var weights: Array = []
	if weights_v is Array:
		weights = weights_v
	var total: float = 0.0
	for i in limit:
		total += maxf(float(weights[i]) if i < weights.size() else 1.0, 0.0)
	if total <= 0.0:
		return randi() % maxi(limit, 1)
	var roll: float = randf() * total
	var acc: float = 0.0
	for i in limit:
		acc += maxf(float(weights[i]) if i < weights.size() else 1.0, 0.0)
		if roll <= acc:
			return i
	return limit - 1


static func _weighted_pick(entries: Array) -> int:
	## 从 [{weight}] 数组按权重抽取索引
	var total: float = 0.0
	for entry in entries:
		total += maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
	if total <= 0.0:
		return -1 if entries.is_empty() else randi() % entries.size()
	var roll: float = randf() * total
	var acc: float = 0.0
	for i in entries.size():
		acc += maxf(float((entries[i] as Dictionary).get("weight", 1.0)), 0.0)
		if roll <= acc:
			return i
	return entries.size() - 1


static func _bell_weights(spread: int) -> Array:
	## 二项式系数（展开 0..spread），如 4 → [1,4,6,4,1]（中间值概率最高）
	var weights: Array = []
	var n: int = maxi(spread, 0)
	for k in n + 1:
		weights.append(_binom(n, k))
	return weights


static func _binom(n: int, k: int) -> int:
	if k < 0 or k > n:
		return 0
	var kk: int = mini(k, n - k)
	var result: int = 1
	for i in kk:
		result = result * (n - i) / (i + 1)
	return result

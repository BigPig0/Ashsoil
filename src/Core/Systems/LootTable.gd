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

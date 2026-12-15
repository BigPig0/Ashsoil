extends RefCounted
class_name Congenital
## 先天（初始加成）辅助：从 core/data/cores/cores.json（innate 条目） 读取候选池配置，
## 随机展示 offer_count 个具体条目（天赋/技能/物品/工具混合），供用户选择 pick_count 个。
## 条目以 { category, id, name, description, quantity, seed, type_label } 形式返回。

const CONFIG_CATEGORY: String = "cores"
const CONFIG_ID: String = "innate"

const TYPE_LABELS: Dictionary = {
	"talent": "天赋",
	"skill": "技能",
	"item": "物品",
	"tool": "工具",
}


## 读取先天配置（缺失/结构异常回退默认 offer=6 / pick=1 / 空池）
static func get_config() -> Dictionary:
	var cfg: Dictionary = DataRegistry.get_data(CONFIG_CATEGORY, CONFIG_ID)
	if cfg == null or cfg.is_empty() or not (cfg is Dictionary):
		return {"offer_count": 6, "pick_count": 1, "pool": []}
	return cfg


## 从 registry 解析某类型/ID 的展示数据（填充 name/description），返回 Dictionary（缺省为空）
static func resolve_entry(category: String, id: String, quantity: int = 1) -> Dictionary:
	var data: Dictionary = {}
	match category:
		"talent":
			data = DataRegistry.get_data("talents", id)
		"skill":
			data = DataRegistry.get_data("skills", id)
		"tool":
			data = DataRegistry.get_data("tools", id)
		"item", _:
			if data.is_empty():
				data = DataRegistry.get_data("items", id)
	var out: Dictionary = {
		"category": category,
		"id": id,
		"quantity": quantity,
		"name": String(data.get("name", id)),
		"description": String(data.get("description", "")),
		"type_label": String(TYPE_LABELS.get(category, "物品")),
	}
	if data.has("type"):
		out["type"] = String(data.get("type", ""))
	return out


## 从候选池随机抽取 count 个互不重复的具体条目（不按类别区分，直接列出具体内容）
static func roll_offers(count: int = -1) -> Array:
	var cfg: Dictionary = get_config()
	var pool: Array = cfg.get("pool", [])
	if count < 0:
		count = int(cfg.get("offer_count", 6))
	if pool.is_empty() or count <= 0:
		return []
	# 打乱候选索引（随机抽样，避免重复展示同一条目）
	var indices: Array = []
	for i in range(pool.size()):
		indices.append(i)
	# Fisher-Yates
	for i in range(indices.size() - 1, 0, -1):
		var j: int = randi() % (i + 1)
		var tmp: int = indices[i]
		indices[i] = indices[j]
		indices[j] = tmp
	count = mini(count, indices.size())
	var offers: Array = []
	for i in range(count):
		var entry: Dictionary = pool[indices[i]]
		if not (entry is Dictionary):
			continue
		var category: String = String(entry.get("category", "item"))
		var id: String = String(entry.get("id", ""))
		if id.is_empty():
			continue
		var qty: int = int(entry.get("quantity", 1))
		offers.append(resolve_entry(category, id, qty))
	return offers

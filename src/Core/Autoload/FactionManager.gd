extends Node
## 阵营关系矩阵管理器（Autoload 单例）
## 实现策划案 §7.4：5 阵营关系矩阵
##
## 5 阵营：faction.player / faction.wildlife / faction.zombie / faction.demon / faction.boss
## 关系枚举：
##   - NEUTRAL：不主动攻击，被攻击后变 HOSTILE
##   - FLEE：发现威胁立即 FLEE
##   - ATTACK：主动追击（仇恨权重 ×1.0）
##   - HOSTILE：主动追击且仇恨权重 ×1.5（§7.3）
##
## 关系矩阵（§7.4，行=自身，列=对方）：
##   player    vs wildlife=NEUTRAL, zombie=HOSTILE, demon=HOSTILE, boss=HOSTILE
##   wildlife  vs player=NEUTRAL,  zombie=FLEE,     demon=FLEE,    boss=FLEE
##   zombie    vs player=HOSTILE,  wildlife=ATTACK, demon=NEUTRAL, boss=NEUTRAL
##   demon     vs player=HOSTILE,  wildlife=ATTACK, zombie=NEUTRAL, boss=NEUTRAL
##   boss      vs player=HOSTILE,  wildlife=ATTACK, zombie=NEUTRAL, demon=NEUTRAL
##
## 数据来源：
##   - 关系矩阵从 core/data/cores/factions.json 的 relations 字段加载（MOD 可覆盖）
##   - 数据缺失时回退内置默认矩阵 _DEFAULT_RELATION_MATRIX（与 §7.4 策划案表对齐）
##   - faction 元数据（name/color/description）从 core/data/cores/factions.json 加载
##   - race → faction 默认映射（_RACE_FACTION_MAP）
##
## MOD 注入点：
##   - register_faction(faction_id, data) — 注册新阵营
##   - set_relation(a, b, relation) — 覆盖关系矩阵
##   - set_race_faction(race_id, faction_id) — 覆盖 race 默认阵营

signal faction_registered(faction_id: String)
signal relation_changed(a: String, b: String, relation: int)

# ============================================================
# 关系枚举（§7.4）
# ============================================================
enum Relation {
	NEUTRAL,  # 中立
	FLEE,     # 逃避
	ATTACK,   # 攻击
	HOSTILE   # 敌对（攻击 + 仇恨权重 ×1.5）
}

## 敌对阵营仇恨权重 ×1.5（§7.3）
const HOSTILE_THREAT_MULT: float = 1.5

# ============================================================
# §7.4 默认关系矩阵（JSON 缺失时的回退，行=自身，列=对方）
# ============================================================
const _DEFAULT_RELATION_MATRIX: Dictionary = {
	"faction.player": {
		"faction.wildlife": Relation.NEUTRAL,
		"faction.zombie": Relation.HOSTILE,
		"faction.demon": Relation.HOSTILE,
		"faction.boss": Relation.HOSTILE
	},
	"faction.wildlife": {
		"faction.player": Relation.NEUTRAL,
		"faction.zombie": Relation.FLEE,
		"faction.demon": Relation.FLEE,
		"faction.boss": Relation.FLEE
	},
	"faction.zombie": {
		"faction.player": Relation.HOSTILE,
		"faction.wildlife": Relation.ATTACK,
		"faction.demon": Relation.NEUTRAL,
		"faction.boss": Relation.NEUTRAL
	},
	"faction.demon": {
		"faction.player": Relation.HOSTILE,
		"faction.wildlife": Relation.ATTACK,
		"faction.zombie": Relation.NEUTRAL,
		"faction.boss": Relation.NEUTRAL
	},
	"faction.boss": {
		"faction.player": Relation.HOSTILE,
		"faction.wildlife": Relation.ATTACK,
		"faction.zombie": Relation.NEUTRAL,
		"faction.demon": Relation.NEUTRAL
	}
}

## relations 字段字符串 → 关系枚举
const RELATION_BY_NAME: Dictionary = {
	"NEUTRAL": Relation.NEUTRAL,
	"FLEE": Relation.FLEE,
	"ATTACK": Relation.ATTACK,
	"HOSTILE": Relation.HOSTILE
}

# ============================================================
# race → faction 默认映射
# ============================================================
const _RACE_FACTION_MAP: Dictionary = {
	"race.player": "faction.player",
	"race.herbivore": "faction.wildlife",
	"race.carnivore": "faction.wildlife",
	"race.zombie": "faction.zombie",
	"race.demon": "faction.demon",
	"race.boss": "faction.boss"
}

# ============================================================
# State
# ============================================================
var _factions: Dictionary = {}           # { faction_id: Dictionary (faction data) }
var _relation_matrix: Dictionary = {}    # { faction_id: { other_id: Relation } } 运行时关系矩阵
var _custom_relations: Dictionary = {}   # { "a>b": Relation } MOD 注入覆盖
var _custom_race_factions: Dictionary = {}  # { race_id: faction_id } MOD 注入覆盖
var _data_race_factions: Dictionary = {}  # { race_id: faction_id } races.json 数据驱动映射
var _is_initialized: bool = false

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_load_faction_data()
	EventBus.subscribe("mods_loaded", _on_mods_loaded)
	EventBus.subscribe("world_created", _on_world_created)

func _on_mods_loaded(_data: Variant) -> void:
	## MOD 数据加载完成后重建阵营定义与关系矩阵（MOD 覆盖以最终生效值为准）
	_load_faction_data()

func _on_world_created(_data: Variant) -> void:
	_is_initialized = true
	print("[FactionManager] 初始化完成，已加载 %d 阵营" % _factions.size())

func _load_faction_data() -> void:
	## 从 core/data/cores/factions.json 加载阵营元数据（name/color/description/relations）
	## 关系矩阵由 relations 字段构建，缺失项回退默认矩阵；race→faction 映射由 races.json 驱动
	_factions.clear()
	var all_factions: Array = DataRegistry.get_all("factions")
	for f in all_factions:
		if f is Dictionary:
			var fid: String = String(f.get("id", ""))
			if fid != "":
				_factions[fid] = f
	_build_relation_matrix()
	_load_race_factions()
	print("[FactionManager] 已加载 %d 个阵营定义" % _factions.size())


func _load_race_factions() -> void:
	## races.json 数据驱动的 race → faction 映射（条目 `faction` 字段）；缺失回退硬编码表
	_data_race_factions.clear()
	for r in DataRegistry.get_all("races"):
		if not (r is Dictionary):
			continue
		var rid: String = str(r.get("id", ""))
		var fid: String = str(r.get("faction", ""))
		if rid != "" and fid != "":
			_data_race_factions[rid] = fid

func _build_relation_matrix() -> void:
	## 以 factions JSON 的 relations（四值）为权威，缺省回退内置默认矩阵
	_relation_matrix = _DEFAULT_RELATION_MATRIX.duplicate(true)
	for fid in _factions.keys():
		var faction_data: Dictionary = _factions[fid]
		var relations = faction_data.get("relations", null)
		if not (relations is Dictionary):
			continue
		if not _relation_matrix.has(fid):
			_relation_matrix[fid] = {}
		for target_id in (relations as Dictionary).keys():
			var relation_name: String = str((relations as Dictionary)[target_id]).to_upper()
			if RELATION_BY_NAME.has(relation_name):
				_relation_matrix[fid][target_id] = int(RELATION_BY_NAME[relation_name])
			else:
				push_warning("[FactionManager] 未知关系 %s → %s: %s" % [fid, target_id, relation_name])

# ============================================================
# Public API: 关系查询
# ============================================================
## 查询 a 对 b 的关系
func get_relation(a: String, b: String) -> int:
	# MOD 覆盖优先
	var key: String = "%s>%s" % [a, b]
	if _custom_relations.has(key):
		return int(_custom_relations[key])
	# 同阵营：NEUTRAL
	if a == b:
		return Relation.NEUTRAL
	# 数据驱动矩阵（加载完成前已是默认矩阵副本）
	var row: Dictionary = _relation_matrix.get(a, {})
	if row.is_empty():
		return Relation.NEUTRAL
	return int(row.get(b, Relation.NEUTRAL))

## 是否敌对（HOSTILE 或 ATTACK，即主动攻击）
func is_hostile(a: String, b: String) -> bool:
	var r: int = get_relation(a, b)
	return r == Relation.HOSTILE or r == Relation.ATTACK

## 是否需要逃避对方
func should_flee(a: String, b: String) -> bool:
	return get_relation(a, b) == Relation.FLEE

## 仇恨倍率（HOSTILE 返回 1.5，其他 1.0）— §7.3 敌对阵营仇恨权重 ×1.5
func get_threat_mult(a: String, b: String) -> float:
	return HOSTILE_THREAT_MULT if get_relation(a, b) == Relation.HOSTILE else 1.0

## 关系名称（用于 UI/调试）
func get_relation_name(relation: int) -> String:
	match relation:
		Relation.NEUTRAL: return "中立"
		Relation.FLEE: return "逃避"
		Relation.ATTACK: return "攻击"
		Relation.HOSTILE: return "敌对"
		_: return "未知"

# ============================================================
# Public API: 阵营查询
# ============================================================
## 从 race ID 获取默认 faction（MOD 注入 > races.json 数据 > 硬编码默认 > 前缀回退）
func get_faction_for_race(race_id: String) -> String:
	if _custom_race_factions.has(race_id):
		return String(_custom_race_factions[race_id])
	if _data_race_factions.has(race_id):
		return String(_data_race_factions[race_id])
	if _RACE_FACTION_MAP.has(race_id):
		return String(_RACE_FACTION_MAP[race_id])
	# 兼容前缀匹配：race.zombie_* → faction.zombie
	if race_id.begins_with("race.zombie"):
		return "faction.zombie"
	if race_id.begins_with("race.demon"):
		return "faction.demon"
	if race_id.begins_with("race.boss"):
		return "faction.boss"
	if race_id.begins_with("race.player"):
		return "faction.player"
	if race_id.begins_with("race.herbivore") or race_id.begins_with("race.carnivore"):
		return "faction.wildlife"
	return "faction.wildlife"  # 默认野生动物

## 获取阵营元数据
func get_faction_data(faction_id: String) -> Dictionary:
	return _factions.get(faction_id, {})

## 获取所有阵营
func get_all_factions() -> Dictionary:
	return _factions

# ============================================================
# Public API: MOD 注入点
# ============================================================
## MOD 注册新阵营
func register_faction(faction_id: String, data: Dictionary) -> void:
	_factions[faction_id] = data
	faction_registered.emit(faction_id)
	EventBus.emit("faction_registered", {"faction_id": faction_id})

## MOD 覆盖关系矩阵（单向：a 对 b 的关系）
func set_relation(a: String, b: String, relation: int) -> void:
	_custom_relations["%s>%s" % [a, b]] = relation
	relation_changed.emit(a, b, relation)
	EventBus.emit("faction_relation_changed", {
		"a": a, "b": b, "relation": relation
	})

## MOD 覆盖 race → faction 默认映射
func set_race_faction(race_id: String, faction_id: String) -> void:
	_custom_race_factions[race_id] = faction_id

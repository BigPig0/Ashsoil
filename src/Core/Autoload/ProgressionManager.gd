extends Node
## 玩家进度曲线管理器（Autoload 单例）
## 实现策划案 §5：4 阶段 + 对数增长 + 疲劳期检测 + MOD 注入点
##
## 设计目标（§5.2）：
##   - 玩家强度增长略快于丧尸强度增长（给正反馈）
##   - 但远慢于线性增长（避免数值膨胀）
##   - 所有能力曲线采用对数型增长：有效强度 = 基础值 × log2(D+1)
##
## 集成方式：
##   - NPC._apply_npc_data() 在 DifficultyManager 之后叠加 progression 倍率
##   - Player 通过 get_player_hp_mult() / get_player_dps_mult() 应用补偿
##   - SpawnSystem 检查疲劳期，激活时应用 0.9 倍 spawn 倍率
##
## MOD 注入点（§5.4）：
##   - register_stage_extension(stage_id, data) — 附加阶段解锁内容
##   - register_threat(threat_id, data) — 注册敌人威胁类别
##   - register_unlock(unlock_id, data) — 注册可解锁项（自动刷新疲劳计时）

signal stage_changed(stage: int)
signal fatigue_triggered()
signal unlock_registered(unlock_id: String)

# ============================================================
# 阶段枚举（§5.1）
# ============================================================
enum Stage {
	EARLY = 0,   # 开局（生存建立）D1~D3
	MID = 1,     # 中期（金属时代）D4~D10
	LATE = 2,    # 后期（精炼时代）D11~D20
	END = 3      # 终局（觉醒时代）D21+
}

const _STAGE_RANGES: Dictionary = {
	Stage.EARLY: [1, 3],
	Stage.MID: [4, 10],
	Stage.LATE: [11, 20],
	Stage.END: [21, 999999]
}

const _STAGE_NAMES: Dictionary = {
	Stage.EARLY: "开局（生存建立）",
	Stage.MID: "中期（金属时代）",
	Stage.LATE: "后期（精炼时代）",
	Stage.END: "终局（觉醒时代）"
}

# ============================================================
# 对数公式参数（§5.2）
# ============================================================
# 玩家有效HP = 100 + 10×log2(D+1) → 倍率 = (100 + 10×log2(D+1)) / 100
const _PLAYER_HP_BASE: float = 100.0
const _PLAYER_HP_COEFF: float = 10.0
# 玩家有效DPS = 10 + 5×log2(D+1) → 倍率 = (10 + 5×log2(D+1)) / 10
const _PLAYER_DPS_BASE: float = 10.0
const _PLAYER_DPS_COEFF: float = 5.0
# 丧尸平均HP = 30 + 8×log2(D+1) → 倍率 = (30 + 8×log2(D+1)) / 30
const _ZOMBIE_HP_BASE: float = 30.0
const _ZOMBIE_HP_COEFF: float = 8.0
# 丧尸平均伤害 = 8 + 2×log2(D+1) → 倍率 = (8 + 2×log2(D+1)) / 8
const _ZOMBIE_DMG_BASE: float = 8.0
const _ZOMBIE_DMG_COEFF: float = 2.0

# 疲劳期参数（§5.3）
const FATIGUE_THRESHOLD_DAYS: int = 2  # 连续 2 个游戏日无可感知进步
const FATIGUE_DURATION_DAYS: int = 1   # 持续 1 日
const FATIGUE_DEBUFF_MULT: float = 0.9  # 丧尸强度降 10%

# ============================================================
# State
# ============================================================
var _current_stage: int = Stage.EARLY
var _last_unlock_day: int = 1          # 上次解锁的游戏日
var _fatigue_active: bool = false      # 疲劳期是否激活
var _fatigue_end_day: int = 0           # 疲劳期结束日
var _is_initialized: bool = false

# MOD 注入数据
var _stage_extensions: Dictionary = {}  # { stage_id: Array[Dictionary] }
var _threats: Dictionary = {}           # { threat_id: Dictionary }
var _unlocks: Dictionary = {}           # { unlock_id: Dictionary }

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	EventBus.subscribe("world_created", _on_world_created)
	EventBus.subscribe("day_changed", _on_day_changed)

func _on_world_created(_data: Variant) -> void:
	## 世界创建时初始化进度状态
	_current_stage = Stage.EARLY
	_last_unlock_day = 1
	_fatigue_active = false
	_fatigue_end_day = 0
	_is_initialized = true
	print("[ProgressionManager] 初始化，阶段: %s" % get_stage_name())

func _on_day_changed(data: Variant) -> void:
	## 每日检查：阶段切换 + 疲劳期触发/过期
	var day: int = 1
	if data is Dictionary:
		day = int(data.get("day", 1))
	_check_stage_transition(day)
	_check_fatigue(day)

## 阶段切换检测
func _check_stage_transition(current_day: int) -> void:
	var new_stage: int = _get_stage_for_day(current_day)
	if new_stage != _current_stage:
		_current_stage = new_stage
		stage_changed.emit(new_stage)
		EventBus.emit("progression_stage_changed", {
			"stage": new_stage,
			"stage_name": get_stage_name(),
			"day": current_day
		})
		print("[ProgressionManager] 阶段切换 → %s (D%d)" % [get_stage_name(), current_day])

## 疲劳期检测
func _check_fatigue(current_day: int) -> void:
	# 检查疲劳期是否过期
	if _fatigue_active and current_day > _fatigue_end_day:
		_fatigue_active = false
		print("[ProgressionManager] 疲劳期结束 (D%d)" % current_day)
		return
	# 检查是否需要触发疲劳期（未激活且连续无解锁日数 >= 阈值）
	if not _fatigue_active:
		var days_since_unlock: int = current_day - _last_unlock_day
		if days_since_unlock >= FATIGUE_THRESHOLD_DAYS:
			_fatigue_active = true
			_fatigue_end_day = current_day + FATIGUE_DURATION_DAYS
			fatigue_triggered.emit()
			EventBus.emit("fatigue_triggered", {
				"day": current_day,
				"end_day": _fatigue_end_day,
				"debuff_mult": FATIGUE_DEBUFF_MULT
			})
			print("[ProgressionManager] 疲劳期触发 (D%d ~ D%d)" % [current_day, _fatigue_end_day])

# ============================================================
# Public API: 阶段查询
# ============================================================
func get_current_stage() -> int:
	return _current_stage

## §6.5 装备强度曲线：装备提供的护甲随阶段乘以该倍率
## EARLY(石制)1.0 → MID(铁制)1.3 → LATE(精金)1.6 → END 1.8
func get_equipment_strength_mult() -> float:
	match _current_stage:
		Stage.MID: return 1.3
		Stage.LATE: return 1.6
		Stage.END: return 1.8
		_:
			return 1.0

func get_stage_name() -> String:
	return String(_STAGE_NAMES.get(_current_stage, "未知"))

func get_stage_name_for_stage(stage: int) -> String:
	return String(_STAGE_NAMES.get(stage, "未知"))

## 根据游戏日返回所属阶段
func _get_stage_for_day(day: int) -> int:
	for stage in [Stage.END, Stage.LATE, Stage.MID, Stage.EARLY]:
		var range: Array = _STAGE_RANGES[stage]
		if day >= int(range[0]) and day <= int(range[1]):
			return stage
	return Stage.EARLY

## 获取阶段日期范围（用于 UI 显示）
func get_stage_day_range(stage: int) -> Array:
	return _STAGE_RANGES.get(stage, [1, 3])

# ============================================================
# Public API: 对数倍率（§5.2）
# ============================================================
## 玩家有效 HP 倍率（D1=1.0, D5≈1.26, D10≈1.34, D20≈1.39）
func get_player_hp_mult() -> float:
	var d: int = GameManager.get_game_day()
	var effective: float = _PLAYER_HP_BASE + _PLAYER_HP_COEFF * log(float(d) + 1.0) / log(2.0)
	return effective / _PLAYER_HP_BASE

## 玩家有效 DPS 倍率（D1=1.0, D5≈2.29, D10≈2.73, D20≈2.96）
func get_player_dps_mult() -> float:
	var d: int = GameManager.get_game_day()
	var effective: float = _PLAYER_DPS_BASE + _PLAYER_DPS_COEFF * log(float(d) + 1.0) / log(2.0)
	return effective / _PLAYER_DPS_BASE

## 丧尸 HP 倍率（D1=1.0, D5≈1.79, D10≈1.92, D20≈1.98）
func get_zombie_hp_mult() -> float:
	var d: int = GameManager.get_game_day()
	var effective: float = _ZOMBIE_HP_BASE + _ZOMBIE_HP_COEFF * log(float(d) + 1.0) / log(2.0)
	return effective / _ZOMBIE_HP_BASE

## 丧尸伤害倍率（D1=1.0, D5≈1.72, D10≈1.87, D20≈1.93）
func get_zombie_damage_mult() -> float:
	var d: int = GameManager.get_game_day()
	var effective: float = _ZOMBIE_DMG_BASE + _ZOMBIE_DMG_COEFF * log(float(d) + 1.0) / log(2.0)
	return effective / _ZOMBIE_DMG_BASE

## 疲劳期生效时返回 0.9，否则返回 1.0
## SpawnSystem 在 spawn NPC 时叠加此倍率（仅影响 HP/伤害，不影响移速/数量）
func get_fatigue_debuff_mult() -> float:
	return 0.9 if _fatigue_active else 1.0

## 疲劳期是否激活
func is_fatigue_active() -> bool:
	return _fatigue_active

# ============================================================
# Public API: 疲劳期记录
# ============================================================
## 玩家解锁新配方/建筑/异能时调用
## 刷新 last_unlock_day，若疲劳期激活则提前结束
func on_unlock(unlock_id: String = "") -> void:
	var current_day: int = GameManager.get_game_day()
	_last_unlock_day = current_day
	if _fatigue_active:
		_fatigue_active = false
		print("[ProgressionManager] 解锁 '%s' 提前结束疲劳期 (D%d)" % [unlock_id, current_day])
	EventBus.emit("unlock_triggered", {
		"unlock_id": unlock_id,
		"day": current_day
	})

# ============================================================
# Public API: 存档集成
# ============================================================
## 获取进度状态快照（供 GameManager.save_game 调用）
func get_progression_snapshot() -> Dictionary:
	return {
		"current_stage": _current_stage,
		"last_unlock_day": _last_unlock_day,
		"fatigue_active": _fatigue_active,
		"fatigue_end_day": _fatigue_end_day
	}

## 从存档恢复进度状态
func load_progression_snapshot(data: Dictionary) -> void:
	_current_stage = int(data.get("current_stage", Stage.EARLY))
	_last_unlock_day = int(data.get("last_unlock_day", 1))
	_fatigue_active = bool(data.get("fatigue_active", false))
	_fatigue_end_day = int(data.get("fatigue_end_day", 0))
	_is_initialized = true
	print("[ProgressionManager] 从存档恢复，阶段: %s, 疲劳期: %s" % [get_stage_name(), _fatigue_active])

# ============================================================
# Public API: MOD 注入点（§5.4）
# ============================================================
## MOD 注册阶段扩展：附加到对应阶段的解锁内容
## stage: Stage.EARLY/MID/LATE/END
## extension_data: { "id": String, "type": "recipe/building/ability/explore", "content": ... }
func register_stage_extension(stage: int, extension_data: Dictionary) -> void:
	var stage_key: String = str(stage)
	if not _stage_extensions.has(stage_key):
		_stage_extensions[stage_key] = []
	(_stage_extensions[stage_key] as Array).append(extension_data)
	EventBus.emit("stage_extension_registered", {
		"stage": stage,
		"extension_id": str(extension_data.get("id", ""))
	})

## MOD 注册敌人威胁类别（按 SpawnSystem 节奏投放）
## threat_data: { "id": String, "enemy_id": String, "stage": int, "weight": float }
func register_threat(threat_id: String, threat_data: Dictionary) -> void:
	_threats[threat_id] = threat_data
	EventBus.emit("threat_registered", { "threat_id": threat_id })

## MOD 注册可解锁项（自动刷新疲劳计时）
## unlock_data: { "id": String, "stage": int, "type": String, "content": ... }
func register_unlock(unlock_id: String, unlock_data: Dictionary) -> void:
	_unlocks[unlock_id] = unlock_data
	unlock_registered.emit(unlock_id)
	# MOD 注册的可解锁项视为玩家可感知进步，刷新疲劳计时
	on_unlock(unlock_id)

## 查询指定阶段的所有扩展内容（供解锁系统遍历）
func get_stage_extensions(stage: int) -> Array:
	return _stage_extensions.get(str(stage), [])

## 查询所有已注册的威胁
func get_all_threats() -> Dictionary:
	return _threats

## 查询所有已注册的可解锁项
func get_all_unlocks() -> Dictionary:
	return _unlocks

## 查询指定阶段的可解锁项
func get_unlocks_for_stage(stage: int) -> Array:
	var result: Array = []
	for unlock_id in _unlocks.keys():
		var unlock_data: Dictionary = _unlocks[unlock_id]
		if int(unlock_data.get("stage", -1)) == stage:
			result.append(unlock_data)
	return result

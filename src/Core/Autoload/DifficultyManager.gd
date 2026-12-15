extends Node
## 难度系统管理器（Autoload 单例）
## 实现策划案 §12.2：4 档难度 + 9 项倍率参数
## 数据来源：core/data/difficulties/difficulties.json（MOD 可覆盖数值），缺失时回退内置常量
## 当前难度：world_data.difficulty（0=简单 1=普通 2=困难 3=噩梦）
##
## 使用方式：
##   DifficultyManager.set_difficulty(world_data.difficulty)
##   var mult := DifficultyManager.get_enemy_hp_mult()
##   npc.max_health = int(base_hp * mult)
##
## 9 项倍率（策划案 §12.2）：
##   enemy_hp_mult        丧尸 HP 倍率
##   enemy_damage_mult    丧尸伤害倍率
##   enemy_speed_mult     丧尸移速倍率
##   night_spawn_mult     夜间生成数倍率
##   hunger_drain_mult    饥饿消耗倍率（Player3D._update_status）
##   temperature_mult     温度伤害倍率（Player3D._apply_temperature_damage）
##   resource_drop_mult   资源产出倍率（NPC3D 死亡掉落数量）
##   death_rule           死亡掉落规则（all/hotbar/none，独立于难度，但噩梦强制 all）
##   blood_moon_freq      血月频率（每晚触发概率，SpawnSystem3D）

signal difficulty_changed(difficulty: int)

# ============================================================
# 难度等级枚举
# ============================================================
enum Difficulty {
	EASY = 0,      # 简单
	NORMAL = 1,    # 普通（推荐）
	HARD = 2,      # 困难
	NIGHTMARE = 3  # 噩梦
}

# ============================================================
# 内置回退倍率表（core/data/difficulties/ 缺失或损坏时使用）
# 正式数值以 JSON 为准（策划案 §12.2 + 实际游戏体验调整）
# ============================================================
const _DIFFICULTY_PARAMS: Dictionary = {
	0: {  # 简单
		"name": "简单",
		"enemy_hp_mult": 0.7,
		"enemy_damage_mult": 0.6,
		"enemy_speed_mult": 0.9,
		"night_spawn_mult": 0.6,
		"max_enemies": 8,
		"hunger_drain_mult": 0.7,
		"temperature_mult": 0.7,
		"resource_drop_mult": 1.3,
		"death_rule": "hotbar",
		"blood_moon_freq": 0.0
	},
	1: {  # 普通（推荐）
		"name": "普通",
		"enemy_hp_mult": 1.0,
		"enemy_damage_mult": 1.0,
		"enemy_speed_mult": 1.0,
		"night_spawn_mult": 1.0,
		"max_enemies": 15,
		"hunger_drain_mult": 1.0,
		"temperature_mult": 1.0,
		"resource_drop_mult": 1.0,
		"death_rule": "hotbar",
		"blood_moon_freq": 0.05
	},
	2: {  # 困难
		"name": "困难",
		"enemy_hp_mult": 1.5,
		"enemy_damage_mult": 1.4,
		"enemy_speed_mult": 1.1,
		"night_spawn_mult": 1.5,
		"max_enemies": 25,
		"hunger_drain_mult": 1.3,
		"temperature_mult": 1.3,
		"resource_drop_mult": 0.9,
		"death_rule": "all",
		"blood_moon_freq": 0.1
	},
	3: {  # 噩梦
		"name": "噩梦",
		"enemy_hp_mult": 2.2,
		"enemy_damage_mult": 1.8,
		"enemy_speed_mult": 1.2,
		"night_spawn_mult": 2.0,
		"max_enemies": 35,
		"hunger_drain_mult": 1.6,
		"temperature_mult": 1.6,
		"resource_drop_mult": 0.8,
		"death_rule": "all",
		"blood_moon_freq": 0.2
	}
}

# ============================================================
# DDA 动态难度（策划案 §12.3，仅简单/普通生效）
# ============================================================
const _DDA_DEFAULT: Dictionary = {
	"enabled_difficulties": [0, 1],
	"death_threshold": 3,
	"death_penalty": 0.15,
	"death_penalty_days": 1,
	"no_death_days": 5,
	"no_death_bonus": 0.1,
	"no_death_bonus_days": 1,
	"low_hp_ratio": 0.2,
	"low_hp_seconds": 10.0,
	"low_hp_slow": 0.2,
	"low_hp_radius": 12.0,
	"inventory_full_ratio": 0.9,
	"inventory_warn_cooldown": 60.0,
}

var _dda_cfg: Dictionary = _DDA_DEFAULT
var _dda_current_day: int = 1
var _dda_death_streak: int = 0
var _dda_days_without_death: int = 0
var _dda_penalty_until_day: int = -1
var _dda_bonus_until_day: int = -1
var _dda_hp_ratio: float = 1.0
var _dda_low_hp_timer: float = 0.0
var _dda_low_hp_active: bool = false

# ============================================================
# State
# ============================================================
var _current_difficulty: int = Difficulty.NORMAL
var _params: Dictionary = _DIFFICULTY_PARAMS[Difficulty.NORMAL]
var _params_table: Dictionary = {}	## level → 难度参数（来自 DataRegistry）
var _is_initialized: bool = false

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	EventBus.subscribe("world_created", _on_world_created)
	EventBus.subscribe("mods_loaded", _on_mods_loaded)
	EventBus.subscribe("player_died", _on_player_died)
	EventBus.subscribe("day_changed", _on_day_changed)
	_load_params_from_registry()
	_load_dda_cfg()


func _process(delta: float) -> void:
	## 低血量持续计时（§12.3：HP<20% 持续 10 秒 → 附近敌人减速 20%）
	if not is_dda_active():
		_dda_low_hp_timer = 0.0
		_dda_low_hp_active = false
		return
	if _dda_hp_ratio < float(_dda_cfg.get("low_hp_ratio", 0.2)):
		_dda_low_hp_timer += delta
		if _dda_low_hp_timer >= float(_dda_cfg.get("low_hp_seconds", 10.0)):
			_dda_low_hp_active = true
	else:
		_dda_low_hp_timer = 0.0
		_dda_low_hp_active = false


func _on_player_died(_data: Variant) -> void:
	notify_player_death()


func notify_player_death() -> void:
	## 连续死亡 ≥3 次：下一波敌人强度 -15%（持续 1 游戏日）
	if not is_dda_active():
		return
	_dda_death_streak += 1
	_dda_days_without_death = 0
	if _dda_death_streak >= int(_dda_cfg.get("death_threshold", 3)):
		_dda_death_streak = 0
		_dda_penalty_until_day = _dda_current_day + int(_dda_cfg.get("death_penalty_days", 1))
		EventBus.emit("dda_changed", get_dda_status())
		print("[DifficultyManager] DDA：连续死亡触发，敌人强度 -%d%%（至第 %d 天）" % [
			int(round(float(_dda_cfg.get("death_penalty", 0.15)) * 100.0)), _dda_penalty_until_day])


func _on_day_changed(data: Variant) -> void:
	## 连续 ≥5 游戏日未死亡：敌人强度 +10%（持续 1 游戏日）
	var day: int = _dda_current_day + 1
	if data is Dictionary:
		day = int((data as Dictionary).get("day", day))
	notify_day_changed(day)


func notify_day_changed(day: int) -> void:
	_dda_current_day = day
	if not is_dda_active():
		return
	_dda_days_without_death += 1
	if _dda_days_without_death >= int(_dda_cfg.get("no_death_days", 5)):
		_dda_days_without_death = 0
		_dda_bonus_until_day = _dda_current_day + int(_dda_cfg.get("no_death_bonus_days", 1))
		EventBus.emit("dda_changed", get_dda_status())
		print("[DifficultyManager] DDA：连续 %d 天未死亡，敌人强度 +%d%%（至第 %d 天）" % [
			int(_dda_cfg.get("no_death_days", 5)),
			int(round(float(_dda_cfg.get("no_death_bonus", 0.1)) * 100.0)), _dda_bonus_until_day])


func notify_player_hp_ratio(ratio: float) -> void:
	## Main3D 在 hp_changed 时转发（用于低血量辅助判定）
	_dda_hp_ratio = clampf(ratio, 0.0, 1.0)

func _on_mods_loaded(_data: Variant) -> void:
	## MOD 数据加载完成后重建难度表（覆盖数值以 MOD 最终生效值为准）
	_load_params_from_registry()
	_load_dda_cfg()
	_params = _get_params_for(_current_difficulty)

func _on_world_created(data: Variant) -> void:
	## 世界创建时从 world_data 读取难度
	if data is Dictionary:
		reset_dda()
		set_difficulty(int(data.get("difficulty", Difficulty.NORMAL)))

func _load_params_from_registry() -> void:
	## 从 DataRegistry 构建 level → 参数表；缺失档位回退内置常量
	var table: Dictionary = {}
	for data in DataRegistry.get_all("difficulties"):
		if data is Dictionary and (data as Dictionary).has("level"):
			table[int((data as Dictionary)["level"])] = data
	if table.is_empty():
		return
	for level in _DIFFICULTY_PARAMS.keys():
		if not table.has(level):
			table[level] = _DIFFICULTY_PARAMS[level]
	_params_table = table


func _load_dda_cfg() -> void:
	## DDA 配置（difficulties/difficulty.dda），MOD 可覆盖
	var data = DataRegistry.get_data("difficulties", "difficulty.dda")
	_dda_cfg = data.duplicate(true) if data is Dictionary and not (data as Dictionary).is_empty() \
		else _DDA_DEFAULT.duplicate(true)
	for key in _DDA_DEFAULT.keys():
		if not _dda_cfg.has(key):
			_dda_cfg[key] = _DDA_DEFAULT[key]

func _get_params_for(level: int) -> Dictionary:
	if _params_table.has(level):
		return _params_table[level]
	return _DIFFICULTY_PARAMS.get(level, _DIFFICULTY_PARAMS[Difficulty.NORMAL])

# ============================================================
# Public API
# ============================================================
func set_difficulty(difficulty: int) -> void:
	## 设置当前难度等级
	## difficulty: 0~3，超出范围会 clamp
	var clamped: int = clampi(difficulty, Difficulty.EASY, Difficulty.NIGHTMARE)
	if clamped == _current_difficulty and _is_initialized:
		return
	_current_difficulty = clamped
	_params = _get_params_for(clamped)
	_is_initialized = true
	difficulty_changed.emit(clamped)
	EventBus.emit("difficulty_changed", {"difficulty": clamped, "name": get_difficulty_name()})
	print("[DifficultyManager] 难度设置为: %s" % get_difficulty_name())

func get_difficulty() -> int:
	return _current_difficulty

func get_difficulty_name() -> String:
	## 难度显示名按档位取翻译键（数据文件中的 name 仅作兜底）
	var keys: Array[String] = [
		"game.difficulty.easy", "game.difficulty.normal",
		"game.difficulty.hard", "game.difficulty.nightmare",
	]
	if _current_difficulty >= 0 and _current_difficulty < keys.size():
		return I18nManager.t(keys[_current_difficulty])
	return String(_params.get("name", I18nManager.t("game.difficulty.normal")))

func get_params() -> Dictionary:
	## 获取当前难度的全部参数
	return _params

# ============================================================
# 倍率查询接口（各系统按需读取）
# ============================================================
func get_enemy_hp_mult() -> float:
	return float(_params.get("enemy_hp_mult", 1.0))

func get_enemy_damage_mult() -> float:
	return float(_params.get("enemy_damage_mult", 1.0))

func get_enemy_speed_mult() -> float:
	return float(_params.get("enemy_speed_mult", 1.0))

func get_night_spawn_mult() -> float:
	return float(_params.get("night_spawn_mult", 1.0))

func get_max_enemies() -> int:
	return int(_params.get("max_enemies", 15))

func get_hunger_drain_mult() -> float:
	## 饥饿消耗倍率（Player3D 状态条消耗）
	return float(_params.get("hunger_drain_mult", 1.0))

func get_temperature_mult() -> float:
	## 温度伤害倍率（Player3D 严寒/酷热掉血）
	return float(_params.get("temperature_mult", 1.0))

func get_resource_drop_mult() -> float:
	## 资源产出倍率（NPC3D 死亡掉落数量）
	return float(_params.get("resource_drop_mult", 1.0))

func get_death_rule() -> String:
	## 死亡掉落规则
	## 玩家在世界创建时单独选择的 death_rule 优先；噩梦难度强制 all
	if _current_difficulty >= Difficulty.HARD:
		return "all"
	return String(_params.get("death_rule", "hotbar"))

func get_blood_moon_freq() -> float:
	## 预留：本体无血月系统
	return float(_params.get("blood_moon_freq", 0.0))

## 修饰敌人 HP（基础值 × 难度倍率）
func scale_enemy_hp(base_hp: int) -> int:
	return maxi(1, int(round(float(base_hp) * get_enemy_hp_mult())))

## 修饰敌人伤害（基础值 × 难度倍率）
func scale_enemy_damage(base_damage: int) -> int:
	return maxi(1, int(round(float(base_damage) * get_enemy_damage_mult())))

## 修饰敌人移速（基础值 × 难度倍率）
func scale_enemy_speed(base_speed: float) -> float:
	return base_speed * get_enemy_speed_mult()

## 修饰资源掉落数量（基础值 × 难度倍率，至少 1）
func scale_resource_drop(base_amount: int) -> int:
	return maxi(1, int(round(float(base_amount) * get_resource_drop_mult())))

# ============================================================
# DDA API（§12.3，仅在简单/普通生效）
# ============================================================
func is_dda_active() -> bool:
	var enabled = _dda_cfg.get("enabled_difficulties", [0, 1])
	if not (enabled is Array):
		return false
	for level in (enabled as Array):
		if int(level) == _current_difficulty:
			return true
	return false


func get_dda_strength_mult() -> float:
	## 敌人强度倍率：连续死亡惩罚 -15% / 连续未死亡奖励 +10%
	if not is_dda_active():
		return 1.0
	if _dda_current_day < _dda_penalty_until_day:
		return 1.0 - float(_dda_cfg.get("death_penalty", 0.15))
	if _dda_current_day < _dda_bonus_until_day:
		return 1.0 + float(_dda_cfg.get("no_death_bonus", 0.1))
	return 1.0


func get_dda_slow_mult() -> float:
	## 低血量辅助：附近敌人移速倍率（1.0=不减速）
	if not is_dda_active() or not _dda_low_hp_active:
		return 1.0
	return 1.0 - float(_dda_cfg.get("low_hp_slow", 0.2))


func get_dda_slow_radius() -> float:
	return float(_dda_cfg.get("low_hp_radius", 12.0))


func get_dda_config() -> Dictionary:
	return _dda_cfg


func get_dda_status() -> Dictionary:
	return {
		"active": is_dda_active(),
		"strength_mult": get_dda_strength_mult(),
		"low_hp_slow": get_dda_slow_mult(),
		"death_streak": _dda_death_streak,
		"days_without_death": _dda_days_without_death,
		"day": _dda_current_day,
	}


func reset_dda() -> void:
	_dda_death_streak = 0
	_dda_days_without_death = 0
	_dda_penalty_until_day = -1
	_dda_bonus_until_day = -1
	_dda_hp_ratio = 1.0
	_dda_low_hp_timer = 0.0
	_dda_low_hp_active = false

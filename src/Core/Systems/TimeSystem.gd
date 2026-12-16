extends Node
class_name TimeSystem
## 时间系统
## 管理昼夜循环、季节、天气、温度

# ============================================================
# Signals
# ============================================================
signal day_changed(day: int)
signal time_period_changed(period: String)
signal season_changed(season: String)
signal weather_changed(weather: String)
signal temperature_tick(temperature_mode: String, current_temp: float, season: String)

# ============================================================
# Enums
# ============================================================
enum Season { SPRING, SUMMER, AUTUMN, WINTER }
enum Weather { CLEAR, CLOUDY, RAIN, STORM, SNOW, FOG }
enum TemperatureMode { NORMAL, HOT, INFERNO, COLD, ICE_AGE }

## §2.3.3 季节模式枚举（6 种基础模式）
enum SeasonMode {
	FOUR_SEASON,   # 四季分明 35%
	DUAL_SEASON,   # 双季更替 20%
	ETERNAL,       # 永恒一季 20%
	LONG_WINTER,   # 长冬纪元 12%
	LONG_SUMMER,   # 长夏纪元 8%
	CHAOS          # 混沌纪元 5%
}

## §2.3.3 季节模式权重表
const SEASON_MODE_WEIGHTS: Dictionary = {
	SeasonMode.FOUR_SEASON: 35,
	SeasonMode.DUAL_SEASON: 20,
	SeasonMode.ETERNAL: 20,
	SeasonMode.LONG_WINTER: 12,
	SeasonMode.LONG_SUMMER: 8,
	SeasonMode.CHAOS: 5,
}

## §2.3.4 季节基础天数表（base + offset）
const SEASON_BASE_DAYS: Dictionary = {
	Season.SPRING: {"base": 7, "offset": 3},
	Season.SUMMER: {"base": 10, "offset": 4},
	Season.AUTUMN: {"base": 7, "offset": 3},
	Season.WINTER: {"base": 10, "offset": 4},
}

## §2.3.4 季节天数硬约束
const SEASON_MIN_DAYS: int = 3
const SEASON_MAX_DAYS: int = 30
const SEASON_MAX_ADJACENT_DIFF: int = 15  # 相邻季节时长差上限
const CYCLE_MIN_DAYS: int = 20
const CYCLE_MAX_DAYS: int = 90

# ============================================================
# Season Archive (策划案 2.3)
# ============================================================
var _season_archive: Array[Dictionary] = []  # [{ "season": int, "days": int }]
var _season_index: int = 0
var _season_day: int = 1  # 当前季节的第几天
var _season_day_length_mult: float = 1.0  # 白天时长系数
var _season_night_length_mult: float = 1.0  # 夜晚时长系数
var _season_mode: int = SeasonMode.FOUR_SEASON  # §2.3.3 当前季节模式（存档持久化）

# ============================================================
# Weather (策划案 2.4)
# ============================================================
var _current_weather: int = Weather.CLEAR
var _weather_duration: int = 0  # 当前天气剩余天数
var _weather_transition: float = 0.0  # 天气过渡进度
var _last_extreme_day: int = -1  # 上次极端天气的日期
var _yesterday_weather: int = -1
var _weather_effects: Dictionary = {}  # §2.4 天气持续效果（读 weathers/weather.effects）

# ============================================================
# Temperature (策划案 2.5)
# ============================================================
var _temperature_mode: int = TemperatureMode.NORMAL
var _current_temperature: float = 20.0  # 当前温度值
var _temperature_cfg: Dictionary = {}   # §2.5 温度曲线配置（worldgen.temperature.default）
var _temperature_ready: bool = false    # 首帧是否已完成温度初始化

## §2.5 温度曲线回退默认值（数据缺失时使用；数据见 core/data/cores/worldgen.json（temperature 条目））
const DEFAULT_TEMPERATURE_CFG: Dictionary = {
	"season_base": {"spring": 15.0, "summer": 30.0, "autumn": 15.0, "winter": 0.0},
	# 季节内随日期渐变的基础温度（start → 季节首日；mid → 季节中段可选；end → 季节末日）
	"season_temp_curve": {
		"spring": {"start": 8.0, "end": 26.0},
		"summer": {"start": 26.0, "mid": 32.0, "end": 24.0},
		"autumn": {"start": 24.0, "end": 8.0},
		"winter": {"start": 8.0, "mid": -4.0, "end": 8.0},
	},
	"season_swing": {"spring": 6.0, "summer": 10.0, "autumn": 6.0, "winter": 5.0},
	"mode_offset": {"normal": 0.0, "hot": 10.0, "inferno": 20.0, "cold": -10.0, "ice_age": -20.0},
	"mode_swing_mult": {"normal": 1.0, "hot": 1.2, "inferno": 1.4, "cold": 0.8, "ice_age": 0.6},
	"weather_offset": {"clear": 3.0, "cloudy": 0.0, "rain": -3.0, "storm": -5.0, "snow": -4.0, "fog": -1.0},
	"peak_hour": 14.0,          # 一天最高温出现的游戏时刻
	"weather_night_scale": 0.35, # 天气温度偏移在夜间的保留比例（晴天夜里不该更暖）
	"smooth_seconds": 8.0,       # 目标温度平滑跟随时间常数（秒）
}

# ============================================================
# Base Settings
# ============================================================
var day_duration: float = 600.0     # [已废弃] 旧字段，仅供旧存档兼容
var night_duration: float = 300.0   # [已废弃] 旧字段，仅供旧存档兼容
var cycle_duration_seconds: float = 900.0  # 游戏内一天对应的现实秒数
var sunrise_hour: float = 6.0      # 游戏内日出时间（小时浮点）
var sunset_hour: float = 18.0       # 游戏内日落时间（小时浮点）
var transition_duration: float = 3600.0  # 过渡时长（游戏内秒）
## §2.1.4 黄昏/黎明过渡：各占白天/夜晚时长的 15%，且不超过 3 分钟现实时间
const TRANSITION_RATIO: float = 0.15
const TRANSITION_MAX_REAL_SECONDS: float = 180.0
var _last_day: int = 0
var _last_period: String = ""
var _last_weather_transition: float = -1.0

# ============================================================
# Season Weather Probability Table (策划案 2.4.2)
# ============================================================
const WEATHER_PROB: Dictionary = {
	Season.SPRING: {Weather.CLEAR: 0.35, Weather.CLOUDY: 0.25, Weather.RAIN: 0.25, Weather.STORM: 0.05, Weather.SNOW: 0.0, Weather.FOG: 0.10},
	Season.SUMMER: {Weather.CLEAR: 0.55, Weather.CLOUDY: 0.20, Weather.RAIN: 0.15, Weather.STORM: 0.10, Weather.SNOW: 0.0, Weather.FOG: 0.0},
	Season.AUTUMN: {Weather.CLEAR: 0.30, Weather.CLOUDY: 0.30, Weather.RAIN: 0.25, Weather.STORM: 0.05, Weather.SNOW: 0.0, Weather.FOG: 0.10},
	Season.WINTER: {Weather.CLEAR: 0.20, Weather.CLOUDY: 0.25, Weather.RAIN: 0.0, Weather.STORM: 0.0, Weather.SNOW: 0.40, Weather.FOG: 0.15},
}

# ============================================================
# Weather Sustained Effects (策划案 2.4.1 / 2.4.4)
# 数据见 core/data/cores/weathers.json；此处为数据缺失时的回退默认值
# ============================================================
const DEFAULT_WEATHER_EFFECTS: Dictionary = {
	"clear":  {"movement": 0.0, "visibility": -1, "plant_growth": 1.10, "light_range_mult": 1.00, "camera_shake": 0.0},
	"cloudy": {"movement": 0.0, "visibility": -1, "plant_growth": 1.00, "light_range_mult": 1.00, "camera_shake": 0.0},
	"rain":   {"movement": -0.10, "visibility": -1, "plant_growth": 1.25, "light_range_mult": 0.85, "camera_shake": 0.0},
	"storm":  {"movement": -0.20, "visibility": 8, "plant_growth": 1.00, "light_range_mult": 0.70, "camera_shake": 0.35},
	"snow":   {"movement": -0.15, "visibility": -1, "plant_growth": 0.0, "light_range_mult": 0.90, "camera_shake": 0.0},
	"fog":    {"movement": 0.0, "visibility": 5, "plant_growth": 1.00, "light_range_mult": 1.00, "camera_shake": 0.0},
}

# ============================================================
# Temperature Mode Coefficients (策划案 2.5.3)
# ============================================================
const TEMP_COEFF: Dictionary = {
	TemperatureMode.NORMAL:   {"day": 1.0, "night": 1.0, "temp_offset": 0},
	TemperatureMode.HOT:      {"day": 1.2, "night": 0.8, "temp_offset": 10},
	TemperatureMode.INFERNO:  {"day": 1.4, "night": 0.6, "temp_offset": 20},
	TemperatureMode.COLD:     {"day": 0.8, "night": 1.2, "temp_offset": -10},
	TemperatureMode.ICE_AGE:  {"day": 0.6, "night": 1.4, "temp_offset": -20},
}

# ============================================================
# Season Base Temperatures
# ============================================================
const SEASON_BASE_TEMP: Dictionary = {
	Season.SPRING: 15.0,
	Season.SUMMER: 30.0,
	Season.AUTUMN: 15.0,
	Season.WINTER: 0.0,
}

# ============================================================
# Public API - Init
# ============================================================
func _ready() -> void:
	add_to_group("time_system")
	_load_weather_effects()
	_load_temperature_cfg()


func _load_temperature_cfg() -> void:
	## 加载温度曲线配置（worldgen.temperature.default）；缺失字段回退 DEFAULT_TEMPERATURE_CFG
	_temperature_cfg = DEFAULT_TEMPERATURE_CFG.duplicate(true)
	var data = DataRegistry.get_data("worldgen", "worldgen.temperature.default")
	if not (data is Dictionary):
		return
	var src: Dictionary = data
	for key in DEFAULT_TEMPERATURE_CFG.keys():
		var val: Variant = src.get(key, null)
		if val == null:
			continue
		if val is Dictionary and _temperature_cfg.get(key) is Dictionary:
			_merge_numeric_dict(_temperature_cfg[key], val)
		elif not (val is Dictionary):
			_temperature_cfg[key] = float(val)


func _merge_numeric_dict(target: Dictionary, src: Dictionary) -> void:
	## 数值字典深合并（支持“季节 → {start/mid/end}”两层结构）
	for key in src.keys():
		var val: Variant = src[key]
		if val is Dictionary:
			var sub_target: Variant = target.get(key, null)
			if sub_target is Dictionary:
				_merge_numeric_dict(sub_target, val)
			else:
				target[key] = (val as Dictionary).duplicate(true)
		else:
			target[key] = float(val)

func _load_weather_effects() -> void:
	## 加载天气持续效果配置；缺失字段/天气回退 DEFAULT_WEATHER_EFFECTS
	var data = DataRegistry.get_data("weathers", "weather.effects")
	var effects = data.get("effects", {}) if data is Dictionary else {}
	_weather_effects = effects.duplicate(true) if effects is Dictionary else {}
	for weather_key in DEFAULT_WEATHER_EFFECTS.keys():
		if not _weather_effects.has(weather_key) or not (_weather_effects[weather_key] is Dictionary):
			_weather_effects[weather_key] = DEFAULT_WEATHER_EFFECTS[weather_key].duplicate(true)
		else:
			for field in DEFAULT_WEATHER_EFFECTS[weather_key].keys():
				if not (_weather_effects[weather_key] as Dictionary).has(field):
					(_weather_effects[weather_key] as Dictionary)[field] = DEFAULT_WEATHER_EFFECTS[weather_key][field]

func _weather_effect(field: String, fallback: float) -> float:
	var entry = _weather_effects.get(get_weather_name(), {})
	if entry is Dictionary:
		return float((entry as Dictionary).get(field, fallback))
	return fallback

func init_from_world_config(config: Dictionary) -> void:
	if _temperature_cfg.is_empty():
		_load_temperature_cfg()
	_temperature_ready = false
	# 旧字段（兼容）：旧存档可能只有 day_duration/night_duration
	day_duration = float(config.get("day_duration", 600.0))
	night_duration = float(config.get("night_duration", 300.0))
	# 新字段（优先）：游戏内一天对应的现实秒数 + 日出/日落时间 + 过渡时长
	cycle_duration_seconds = float(config.get("cycle_duration_seconds", day_duration + night_duration))
	sunrise_hour = GameManager.parse_time_string(String(config.get("sunrise_time", "06:00")))
	sunset_hour = GameManager.parse_time_string(String(config.get("sunset_time", "18:00")))
	transition_duration = float(config.get("transition_duration", 3600.0))

	# 读取温度模式
	var temp_mode_str: String = config.get("temperature_mode", "normal")
	match temp_mode_str:
		"hot": _temperature_mode = TemperatureMode.HOT
		"inferno": _temperature_mode = TemperatureMode.INFERNO
		"cold": _temperature_mode = TemperatureMode.COLD
		"ice_age": _temperature_mode = TemperatureMode.ICE_AGE
		_: _temperature_mode = TemperatureMode.NORMAL

	# 生成季节档案
	var world_seed: int = config.get("seed", 12345)
	_generate_season_archive(world_seed)

	# 应用初始季节
	_apply_season_effects()

func _generate_season_archive(seed: int) -> void:
	## §2.3.2 生成季节档案
	## 流程：
	##   1. 按权重随机选择基础模式（SeasonMode）
	##   2. 根据模式生成季节序列
	##   3. 验证约束（3~30 天 / 相邻差 ≤15 / 总循环 20~90）
	##   4. 写入 _season_archive
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed + 5555

	# 步骤 1：按权重选择模式
	_season_mode = _pick_season_mode(rng)
	# 如果已有存档的季节模式（_restore_season_mode 良性值），优先用存档值
	# 注：调用方应在调用此函数前设置 _season_mode 为非 FOUR_SEASON 来强制模式（暂未启用）

	# 步骤 2：根据模式生成序列
	var seasons: Array[Dictionary] = []
	match _season_mode:
		SeasonMode.FOUR_SEASON:
			seasons = _gen_four_season(rng)
		SeasonMode.DUAL_SEASON:
			seasons = _gen_dual_season(rng)
		SeasonMode.ETERNAL:
			seasons = _gen_eternal(rng)
		SeasonMode.LONG_WINTER:
			seasons = _gen_long_winter(rng)
		SeasonMode.LONG_SUMMER:
			seasons = _gen_long_summer(rng)
		SeasonMode.CHAOS:
			seasons = _gen_chaos(rng)
		_:
			seasons = _gen_four_season(rng)

	# 步骤 3：约束验证（防止单季越界 + 相邻差越界 + 总循环越界）
	seasons = _clamp_season_archive(seasons)

	_season_archive = seasons
	_season_index = 0
	_season_day = 1

## §2.3.3 按权重随机选择季节模式
func _pick_season_mode(rng: RandomNumberGenerator) -> int:
	var total: int = 0
	for w in SEASON_MODE_WEIGHTS.values():
		total += int(w)
	var roll: int = rng.randi_range(1, total)
	var cumulative: int = 0
	for mode in SEASON_MODE_WEIGHTS.keys():
		cumulative += int(SEASON_MODE_WEIGHTS[mode])
		if roll <= cumulative:
			return mode
	return SeasonMode.FOUR_SEASON

## 模式 1：四季分明 - 春→夏→秋→冬
func _gen_four_season(rng: RandomNumberGenerator) -> Array[Dictionary]:
	return [
		{"season": Season.SPRING, "days": _rand_season_days(rng, Season.SPRING)},
		{"season": Season.SUMMER, "days": _rand_season_days(rng, Season.SUMMER)},
		{"season": Season.AUTUMN, "days": _rand_season_days(rng, Season.AUTUMN)},
		{"season": Season.WINTER, "days": _rand_season_days(rng, Season.WINTER)},
	]

## 模式 2：双季更替 - 雨季(春)→旱季(夏) 或 春夏→秋冬（随机二选一）
func _gen_dual_season(rng: RandomNumberGenerator) -> Array[Dictionary]:
	var variant: int = rng.randi_range(0, 1)
	if variant == 0:
		# 雨季(春) → 旱季(夏)
		return [
			{"season": Season.SPRING, "days": _rand_season_days(rng, Season.SPRING)},
			{"season": Season.SUMMER, "days": _rand_season_days(rng, Season.SUMMER)},
		]
	else:
		# 春夏 → 秋冬（合并为温季/寒季）
		return [
			{"season": Season.SUMMER, "days": _rand_season_days(rng, Season.SUMMER)},
			{"season": Season.WINTER, "days": _rand_season_days(rng, Season.WINTER)},
		]

## 模式 3：永恒一季 - 单一季节（4 选 1）
func _gen_eternal(rng: RandomNumberGenerator) -> Array[Dictionary]:
	var pick: int = rng.randi_range(0, 3)
	var season: int = [Season.SPRING, Season.SUMMER, Season.AUTUMN, Season.WINTER][pick]
	# 永恒一季总循环 20~90 天，单季分配较长
	var days: int = clampi(rng.randi_range(20, 90), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	return [{"season": season, "days": days}]

## 模式 4：长冬纪元 - 冬季为主（70%）+ 短暂夏季（30%）
func _gen_long_winter(rng: RandomNumberGenerator) -> Array[Dictionary]:
	# 总循环 ~40 天，冬季 28 天 + 夏季 12 天（接近 70/30 比例）
	var winter_days: int = clampi(rng.randi_range(25, 32), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	var summer_days: int = clampi(rng.randi_range(10, 15), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	return [
		{"season": Season.WINTER, "days": winter_days},
		{"season": Season.SUMMER, "days": summer_days},
	]

## 模式 5：长夏纪元 - 夏季为主（70%）+ 短暂冬季（30%）
func _gen_long_summer(rng: RandomNumberGenerator) -> Array[Dictionary]:
	var summer_days: int = clampi(rng.randi_range(25, 32), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	var winter_days: int = clampi(rng.randi_range(10, 15), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	return [
		{"season": Season.SUMMER, "days": summer_days},
		{"season": Season.WINTER, "days": winter_days},
	]

## 模式 6：混沌纪元 - 3~5 个季节随机排列，相邻不重复
func _gen_chaos(rng: RandomNumberGenerator) -> Array[Dictionary]:
	var count: int = rng.randi_range(3, 5)
	var archive: Array[Dictionary] = []
	var last_season: int = -1
	var all_seasons: Array[int] = [Season.SPRING, Season.SUMMER, Season.AUTUMN, Season.WINTER]
	for i in count:
		# 选一个不同于上次的季节
		var candidates: Array[int] = []
		for s in all_seasons:
			if s != last_season:
				candidates.append(s)
		var pick: int = candidates[rng.randi_range(0, candidates.size() - 1)]
		archive.append({"season": pick, "days": _rand_season_days(rng, pick)})
		last_season = pick
	return archive

## §2.3.4 季节天数生成（基于 SEASON_BASE_DAYS 表）
func _rand_season_days(rng: RandomNumberGenerator, season: int) -> int:
	var cfg: Dictionary = SEASON_BASE_DAYS.get(season, {"base": 7, "offset": 3})
	var base: int = int(cfg.get("base", 7))
	var offset: int = int(cfg.get("offset", 3))
	var val: int = base + rng.randi_range(-offset, offset)
	return clampi(val, SEASON_MIN_DAYS, SEASON_MAX_DAYS)

## §2.3.4 约束验证：修正单季越界 + 相邻差越界 + 总循环越界
func _clamp_season_archive(archive: Array[Dictionary]) -> Array[Dictionary]:
	if archive.is_empty():
		return archive
	# 1. 单季 3~30
	for entry in archive:
		entry["days"] = clampi(int(entry.get("days", 7)), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	# 2. 相邻差 ≤15（向后调整）
	for i in range(1, archive.size()):
		var prev_d: int = int(archive[i - 1].get("days", 7))
		var cur_d: int = int(archive[i].get("days", 7))
		var diff: int = absi(cur_d - prev_d)
		if diff > SEASON_MAX_ADJACENT_DIFF:
			# 把当前天数拉到 prev_d ± MAX_ADJACENT_DIFF 范围内（仍然在 3~30 内）
			var target: int = prev_d + (cur_d - prev_d) * SEASON_MAX_ADJACENT_DIFF / diff
			archive[i]["days"] = clampi(target, SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	# 3. 总循环 20~90（如果超出，按比例缩放）
	var total: int = 0
	for entry in archive:
		total += int(entry.get("days", 7))
	if total < CYCLE_MIN_DAYS:
		# 不足：按比例放大
		var scale: float = float(CYCLE_MIN_DAYS) / float(total)
		for entry in archive:
			entry["days"] = clampi(int(round(float(int(entry.get("days", 7))) * scale)), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	elif total > CYCLE_MAX_DAYS:
		# 超出：按比例缩小
		var scale: float = float(CYCLE_MAX_DAYS) / float(total)
		for entry in archive:
			entry["days"] = clampi(int(round(float(int(entry.get("days", 7))) * scale)), SEASON_MIN_DAYS, SEASON_MAX_DAYS)
	return archive

# ============================================================
# Public API - Query
# ============================================================
func get_cycle_duration() -> float:
	## 现实一天的总秒数（旧字段兼容）
	return cycle_duration_seconds

## §2.3.7 季节档案存档快照（写入世界存档）
func get_season_archive_snapshot() -> Dictionary:
	return {
		"season_mode": _season_mode,
		"season_archive": _season_archive.duplicate(true),
		"season_index": _season_index,
		"season_day": _season_day,
	}

## §2.3.7 从存档恢复季节档案
func restore_season_archive(snapshot: Dictionary) -> void:
	## 从世界存档恢复季节档案状态
	## 如果 snapshot 缺失或无效，保留 _generate_season_archive 已生成的状态
	if snapshot.is_empty():
		return
	var mode_val: int = int(snapshot.get("season_mode", SeasonMode.FOUR_SEASON))
	if mode_val < 0 or mode_val > 5:
		return  # 越界，保留默认
	_season_mode = mode_val
	var archive = snapshot.get("season_archive", [])
	if archive is Array and archive.size() > 0:
		var restored: Array[Dictionary] = []
		for entry in archive:
			if entry is Dictionary:
				restored.append({
					"season": int(entry.get("season", Season.SPRING)),
					"days": clampi(int(entry.get("days", 7)), SEASON_MIN_DAYS, SEASON_MAX_DAYS),
				})
		_season_archive = restored
	_season_index = clampi(int(snapshot.get("season_index", 0)), 0, maxi(0, _season_archive.size() - 1))
	_season_day = clampi(int(snapshot.get("season_day", 1)), 1, 30)
	_apply_season_effects()

func get_time_of_day() -> float:
	## 当前一天内的现实秒数偏移
	return fmod(GameManager.game_time, cycle_duration_seconds)

## 当前游戏内小时（0.0 ~ 24.0）
func get_game_hour() -> float:
	return GameManager.get_game_hour()

## 当前游戏内时间字符串 "HH:MM"
func get_game_time_string() -> String:
	var h: float = get_game_hour()
	var hour: int = int(h) % 24
	var minute: int = int((h - int(h)) * 60.0)
	return "%02d:%02d" % [hour, minute]

func get_day() -> int:
	return GameManager.get_game_day()

func is_daytime() -> bool:
	return GameManager.is_daytime()

func get_transition_lengths() -> Dictionary:
	## §2.1.4 黄昏/黎明的游戏内小时数：
	##   黄昏 = 白天时长 × 15%，黎明 = 夜晚时长 × 15%，各不超过 3 分钟现实时间
	## 注：以配置的日出/日落为准（与 get_game_hour / is_daytime 的实际昼夜窗口一致）
	var day_hours: float = maxf(sunset_hour - sunrise_hour, 0.0)
	var night_hours: float = maxf(24.0 - day_hours, 0.0)
	var cap_hours: float = (TRANSITION_MAX_REAL_SECONDS / maxf(cycle_duration_seconds, 1.0)) * 24.0
	return {
		"dusk": minf(day_hours * TRANSITION_RATIO, cap_hours),
		"dawn": minf(night_hours * TRANSITION_RATIO, cap_hours),
	}

func get_time_period() -> String:
	## 时段（§2.1.4）：dawn（黎明）/ morning / noon / dusk（黄昏）/ night
	## 黄昏占白天末尾 15%、黎明占夜晚末尾 15%（各不超过 3 分钟现实时间）
	var hour: float = get_game_hour()
	var sunrise: float = sunrise_hour
	var sunset: float = sunset_hour
	if sunset <= sunrise:
		# 异常配置（极昼等）：退化为简单昼夜二分
		return "morning" if hour >= sunrise and hour < sunset else "night"
	var day_hours: float = sunset - sunrise
	var night_hours: float = 24.0 - day_hours
	var lens: Dictionary = get_transition_lengths()
	var dusk_len: float = minf(float(lens["dusk"]), day_hours * 0.5)
	var dawn_len: float = minf(float(lens["dawn"]), night_hours * 0.5)
	if hour >= sunrise and hour < sunset:
		if dusk_len > 0.0 and hour >= sunset - dusk_len:
			return "dusk"
		if hour < sunrise + (day_hours - dusk_len) * 0.5:
			return "morning"
		return "noon"
	# 夜晚区间 [sunset, sunrise)（跨午夜）：末尾 dawn_len 为黎明
	var until_sunrise: float = (24.0 - hour) + sunrise if hour >= sunset else sunrise - hour
	if dawn_len > 0.0 and until_sunrise <= dawn_len:
		return "dawn"
	return "night"

func get_daylight_ratio() -> float:
	## 光照强度比例（0 = 夜晚，1 = 白天）：仅在黎明/黄昏过渡窗口内平滑渐变
	## 供 DayNightLighting 驱动太阳能量/环境光/天空明暗（策划 §2.1.4 / ⚡.5）
	var hour: float = get_game_hour()
	var sunrise: float = sunrise_hour
	var sunset: float = sunset_hour
	if sunset <= sunrise:
		return 1.0 if hour >= sunrise and hour < sunset else 0.0
	var day_hours: float = sunset - sunrise
	var night_hours: float = 24.0 - day_hours
	var lens: Dictionary = get_transition_lengths()
	var dusk_len: float = minf(float(lens["dusk"]), day_hours * 0.5)
	var dawn_len: float = minf(float(lens["dawn"]), night_hours * 0.5)
	if hour >= sunrise and hour < sunset:
		if dusk_len > 0.0 and hour >= sunset - dusk_len:
			return smoothstep(0.0, 1.0, (sunset - hour) / dusk_len)
		return 1.0
	if dawn_len > 0.0:
		var until_sunrise: float = (24.0 - hour) + sunrise if hour >= sunset else sunrise - hour
		if until_sunrise <= dawn_len:
			return smoothstep(0.0, 1.0, 1.0 - until_sunrise / dawn_len)
	return 0.0

func get_season_name() -> String:
	var season: int = _season_archive[_season_index].get("season", Season.SPRING)
	match season:
		Season.SPRING: return "spring"
		Season.SUMMER: return "summer"
		Season.AUTUMN: return "autumn"
		Season.WINTER: return "winter"
	return "unknown"

func get_season_display_name() -> String:
	match get_season_name():
		"spring": return I18nManager.t("game.season.spring")
		"summer": return I18nManager.t("game.season.summer")
		"autumn": return I18nManager.t("game.season.autumn")
		"winter": return I18nManager.t("game.season.winter")
	return "?"

## §2.3.3 当前季节模式名称（HUD 显示用）
func get_season_mode_name() -> String:
	match _season_mode:
		SeasonMode.FOUR_SEASON: return I18nManager.t("game.season_mode.four_season")
		SeasonMode.DUAL_SEASON: return I18nManager.t("game.season_mode.dual_season")
		SeasonMode.ETERNAL: return I18nManager.t("game.season_mode.eternal")
		SeasonMode.LONG_WINTER: return I18nManager.t("game.season_mode.long_winter")
		SeasonMode.LONG_SUMMER: return I18nManager.t("game.season_mode.long_summer")
		SeasonMode.CHAOS: return I18nManager.t("game.season_mode.chaos")
	return I18nManager.t("game.season_mode.unknown")

## §2.3.4 当前季节剩余天数
func get_season_remaining_days() -> int:
	if _season_archive.is_empty():
		return 0
	var total_days: int = int(_season_archive[_season_index].get("days", 7))
	return maxi(0, total_days - _season_day + 1)

func get_current_season_int() -> int:
	return _season_archive[_season_index].get("season", Season.SPRING)

func set_weather(weather_name: String) -> void:
	## 调试/测试用：强制天气（"clear/cloudy/rain/storm/snow/fog"），并广播变化
	var target := -1
	match weather_name:
		"clear": target = Weather.CLEAR
		"cloudy": target = Weather.CLOUDY
		"rain": target = Weather.RAIN
		"storm": target = Weather.STORM
		"snow": target = Weather.SNOW
		"fog": target = Weather.FOG
	if target >= 0:
		_current_weather = target
		weather_changed.emit(get_weather_name())


func get_weather_name() -> String:
	match _current_weather:
		Weather.CLEAR: return "clear"
		Weather.CLOUDY: return "cloudy"
		Weather.RAIN: return "rain"
		Weather.STORM: return "storm"
		Weather.SNOW: return "snow"
		Weather.FOG: return "fog"
	return "unknown"

func get_weather_display_name() -> String:
	match get_weather_name():
		"clear": return I18nManager.t("game.weather.clear")
		"cloudy": return I18nManager.t("game.weather.cloudy")
		"rain": return I18nManager.t("game.weather.rain")
		"storm": return I18nManager.t("game.weather.storm")
		"snow": return I18nManager.t("game.weather.snow")
		"fog": return I18nManager.t("game.weather.fog")
	return "?"

func get_weather_movement_modifier() -> float:
	## 天气对移动速度的修正（§2.4.1，负值为减速；读 weather.effects）
	return _weather_effect("movement", 0.0)

func get_weather_visibility_range() -> int:
	## 天气视野范围（格），-1 表示无限制（§2.4.1 FOG ≤5 / STORM 大幅降低）
	return int(_weather_effect("visibility", -1))

func get_weather_plant_growth_mult() -> float:
	## 天气对植物生长速度的倍率（§2.4.1：晴天光合加速 / 雨天加速 / 下雪停止）
	return _weather_effect("plant_growth", 1.0)

func get_weather_light_range_mult() -> float:
	## 天气对火把/营火照明范围的倍率（§2.4.1：雨天/暴风雨/下雪缩小）
	return _weather_effect("light_range_mult", 1.0)

func get_weather_camera_shake() -> float:
	## 暴风雨镜头震动强度（0 表示无震动；玩家侧受无障碍"屏幕震动"开关约束）
	return _weather_effect("camera_shake", 0.0)

func get_temperature_mode_name() -> String:
	match _temperature_mode:
		TemperatureMode.NORMAL: return "normal"
		TemperatureMode.HOT: return "hot"
		TemperatureMode.INFERNO: return "inferno"
		TemperatureMode.COLD: return "cold"
		TemperatureMode.ICE_AGE: return "ice_age"
	return "normal"

func get_current_temperature() -> float:
	return _current_temperature

func get_season_day_length_multiplier() -> float:
	return _season_day_length_mult

func get_season_night_length_multiplier() -> float:
	return _season_night_length_mult

## 实际白天在游戏内的小时数（含季节修正）
## sunrise_hour 到 sunset_hour 的时长，乘以季节系数
func get_effective_day_duration() -> float:
	var base_hours: float = sunset_hour - sunrise_hour
	return base_hours * _season_day_length_mult

## 实际夜晚在游戏内的小时数（24 - 白天）
func get_effective_night_duration() -> float:
	return 24.0 - get_effective_day_duration()

## 获取过渡时长（游戏内小时）
func get_transition_hours() -> float:
	# transition_duration 是游戏内秒数，转为小时
	return transition_duration / 3600.0

# ============================================================
# §2.5.2 温度对游戏环境的影响（5 项查询接口）
# ============================================================
# 水面状态枚举
enum WaterState {
	NORMAL,     # 按季节结冰（冬季结冰，其他不结冰）
	NEVER_FROZEN,  # 不结冰（高温模式）
	BOILING,    # 持续沸腾冒泡（烈火地狱）
	OF10_FROZEN,  # 经常结冰（寒冷：春秋冬都结冰）
	PERMAFROST  # 永久冻结（冰河时代）
}

## 水面状态：按温度模式返回当前水 tile 的状态
## season 用于 NORMAL 模式判定是否结冰（仅冬季结冰）
func get_water_state() -> int:
	var season: int = get_current_season_int()
	match _temperature_mode:
		TemperatureMode.NORMAL:
			return WaterState.PERMAFROST if season == Season.WINTER else WaterState.NORMAL
		TemperatureMode.HOT:
			return WaterState.NEVER_FROZEN
		TemperatureMode.INFERNO:
			return WaterState.BOILING
		TemperatureMode.COLD:
			# 寒冷：冬季、春季、秋季都结冰（"经常结冰"）
			if season == Season.SUMMER:
				return WaterState.NORMAL
			return WaterState.PERMAFROST
		TemperatureMode.ICE_AGE:
			return WaterState.PERMAFROST
	return WaterState.NORMAL

## 水是否冻结（结冰可通行）
func is_water_frozen() -> bool:
	var state: int = get_water_state()
	return state == WaterState.PERMAFROST

## 植物生长速度倍率（§2.5.2）
##   正常 1.0 / 高温 1.2 / 烈火地狱 0.0（仅耐热植物存活，简化为停止生长）
##                / 寒冷 0.7 / 冰河时代 0.0（无自然植物）
func get_plant_growth_mult() -> float:
	match _temperature_mode:
		TemperatureMode.NORMAL: return 1.0
		TemperatureMode.HOT: return 1.2
		TemperatureMode.INFERNO: return 0.0
		TemperatureMode.COLD: return 0.7
		TemperatureMode.ICE_AGE: return 0.0
	return 1.0

## 天气雪概率修正（§2.5.2）
## 返回最终雪天概率（0.0 ~ 1.0）
##   正常：仅冬季 40%
##   高温/烈火地狱：永不降雪 0%
##   寒冷：冬季 60%，春秋 20%
##   冰河时代：全年 50%+
func get_snow_probability() -> float:
	var season: int = get_current_season_int()
	match _temperature_mode:
		TemperatureMode.NORMAL:
			return 0.4 if season == Season.WINTER else 0.0
		TemperatureMode.HOT:
			return 0.0
		TemperatureMode.INFERNO:
			return 0.0
		TemperatureMode.COLD:
			if season == Season.WINTER:
				return 0.6
			if season == Season.SPRING or season == Season.AUTUMN:
				return 0.2
			return 0.0  # 夏季不降雪
		TemperatureMode.ICE_AGE:
			return 0.5  # 全年 50%+
	return 0.0

## 火势蔓延速度倍率（§2.5.2）
##   正常 1.0 / 高温 1.5 / 烈火地狱 2.0 / 寒冷 0.5 / 冰河时代 0.0（火无法燃烧）
func get_fire_spread_mult() -> float:
	match _temperature_mode:
		TemperatureMode.NORMAL: return 1.0
		TemperatureMode.HOT: return 1.5
		TemperatureMode.INFERNO: return 2.0
		TemperatureMode.COLD: return 0.5
		TemperatureMode.ICE_AGE: return 0.0
	return 1.0

## 屏幕色调偏移（§2.5.2）
## 返回 (Color, intensity) 二元组：
##   - Color：目标色调（自然=白色不偏色，高温=暖色，烈火地狱=红橙色，寒冷=冷色，冰河时代=蓝白色）
##   - intensity：偏色强度（0.0 ~ 1.0）
func get_screen_tint() -> Dictionary:
	match _temperature_mode:
		TemperatureMode.NORMAL:
			return {"color": Color(1.0, 1.0, 1.0, 1.0), "intensity": 0.0}
		TemperatureMode.HOT:
			return {"color": Color(1.0, 0.9, 0.7, 1.0), "intensity": 0.2}
		TemperatureMode.INFERNO:
			return {"color": Color(1.0, 0.5, 0.2, 1.0), "intensity": 0.4}
		TemperatureMode.COLD:
			return {"color": Color(0.7, 0.85, 1.0, 1.0), "intensity": 0.2}
		TemperatureMode.ICE_AGE:
			return {"color": Color(0.6, 0.75, 1.0, 1.0), "intensity": 0.4}
	return {"color": Color(1.0, 1.0, 1.0, 1.0), "intensity": 0.0}

# ============================================================
# Weather Generation
# ============================================================
func _generate_daily_weather() -> void:
	## 每天黎明时生成新天气
	## §2.5.2 温度模式影响雪概率：用 get_snow_probability() 覆盖 WEATHER_PROB 中的 SNOW 概率
	var season: int = get_current_season_int()
	var prob: Dictionary = WEATHER_PROB.get(season, WEATHER_PROB[Season.SPRING]).duplicate(true)
	# §2.5.2 覆盖雪概率：温度模式决定最终 SNOW 概率
	prob[Weather.SNOW] = get_snow_probability()
	# 高温/烈火地狱模式：把 SNOW 概率转移到 CLEAR（让降雪几率变为晴朗）
	if _temperature_mode == TemperatureMode.HOT or _temperature_mode == TemperatureMode.INFERNO:
		prob[Weather.CLEAR] = float(prob[Weather.CLEAR]) + float(WEATHER_PROB.get(season, {}).get(Weather.SNOW, 0.0))

	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(GameManager.game_time)

	# 排除昨天的天气
	var roll: float = rng.randf()
	var cumulative: float = 0.0
	var selected: int = Weather.CLEAR

	for weather in prob:
		if weather == _yesterday_weather:
			continue  # 排除昨天天气
		cumulative += prob[weather]
		if roll <= cumulative and selected == Weather.CLEAR:
			selected = weather

	# 极端天气间隔检查
	var day: int = get_day()
	if selected == Weather.STORM or selected == Weather.FOG:
		if _last_extreme_day >= 0 and day - _last_extreme_day <= 1:
			selected = Weather.CLOUDY  # 回退

	# 设置天气
	var old_weather: int = _current_weather
	_current_weather = selected
	_yesterday_weather = old_weather

	if selected == Weather.STORM or selected == Weather.FOG:
		_last_extreme_day = day

	# 设置天气持续天数
	match selected:
		Weather.CLEAR, Weather.CLOUDY: _weather_duration = 1
		Weather.RAIN, Weather.SNOW: _weather_duration = rng.randi_range(1, 3)
		Weather.STORM, Weather.FOG: _weather_duration = 1

	# 开始过渡
	_weather_transition = 0.0
	weather_changed.emit(get_weather_name())

# ============================================================
# Season Effects
# ============================================================
func _apply_season_effects() -> void:
	## 应用季节和温度模式效果
	var season: int = get_current_season_int()
	var temp_coeff: Dictionary = TEMP_COEFF.get(_temperature_mode, TEMP_COEFF[TemperatureMode.NORMAL])

	# 季节白天/夜晚系数
	var season_day_mult: float
	var season_night_mult: float
	match season:
		Season.SPRING: season_day_mult = 1.0; season_night_mult = 1.0
		Season.SUMMER: season_day_mult = 1.4; season_night_mult = 0.6
		Season.AUTUMN: season_day_mult = 1.0; season_night_mult = 1.0
		Season.WINTER: season_day_mult = 0.5; season_night_mult = 1.5
		_: season_day_mult = 1.0; season_night_mult = 1.0

	# 叠加温度模式修正
	_season_day_length_mult = season_day_mult * temp_coeff.get("day", 1.0)
	_season_night_length_mult = season_night_mult * temp_coeff.get("night", 1.0)

	# 当前温度：首次初始化直接取曲线值；之后由 _process 平滑跟随（季节切换不硬跳）
	if not _temperature_ready:
		_current_temperature = _target_temperature()

	# 确保白天不低于1分钟
	var min_day: float = 60.0 / day_duration
	_season_day_length_mult = maxf(_season_day_length_mult, min_day)


func _target_temperature() -> float:
	## §2.5 温度曲线目标值 = 季节基础（随日期渐变）+ 温度模式偏移 + 昼夜摆动 + 天气偏移
	## 昼夜摆动：余弦曲线，peak_hour 最高、峰后 12h 最低（默认 14:00 最热 / 02:00 最冷）
	var season_key: String = get_effective_season_key()
	var mode_key: String = get_temperature_mode_name()
	var season_swing: Dictionary = _temperature_cfg.get("season_swing", {})
	var mode_offset: Dictionary = _temperature_cfg.get("mode_offset", {})
	var mode_mult: Dictionary = _temperature_cfg.get("mode_swing_mult", {})
	var weather_offset: Dictionary = _temperature_cfg.get("weather_offset", {})
	var base: float = _season_base_temperature(season_key)
	var offset: float = float(mode_offset.get(mode_key, 0.0))
	var swing: float = float(season_swing.get(season_key, 5.0)) * float(mode_mult.get(mode_key, 1.0))
	var peak: float = float(_temperature_cfg.get("peak_hour", 14.0))
	var hour: float = get_game_hour()
	var daily: float = cos(TAU * (hour - peak) / 24.0)		# 峰值 +1，谷值 -1
	# 天气偏移按日照强度缩放：雨天夜里降温幅度小，晴天夜里也不额外加温
	var sky: float = lerpf(float(_temperature_cfg.get("weather_night_scale", 0.35)), 1.0, clampf(get_daylight_ratio(), 0.0, 1.0))
	var weather_delta: float = float(weather_offset.get(get_weather_name(), 0.0)) * sky
	return base + offset + swing * daily + weather_delta


func get_season_day_progress() -> float:
	## 当前季节内的日期进度（0 = 季节首日，1 = 季节末日）
	if _season_archive.is_empty():
		return 0.0
	var idx: int = clampi(_season_index, 0, _season_archive.size() - 1)
	var days: int = maxi(int((_season_archive[idx] as Dictionary).get("days", 1)), 1)
	return clampf(float(_season_day - 1) / float(maxi(days - 1, 1)), 0.0, 1.0)


func get_effective_season_key() -> String:
	## §2.5.1 温度模式季节覆盖：烈火地狱视为盛夏、冰河时代视为严冬（只影响温度，不改变季节推进/显示）
	match _temperature_mode:
		TemperatureMode.INFERNO:
			return "summer"
		TemperatureMode.ICE_AGE:
			return "winter"
	return get_season_name()


func _season_base_temperature(season_key: String) -> float:
	## 季节基础温度按日期渐变：start（首日）→ mid（中段，可选）→ end（末日）
	## 烈火地狱/冰河时代固定取“盛夏中段/严冬中段”（季节覆盖）
	var curve: Dictionary = _temperature_cfg.get("season_temp_curve", {})
	var entry: Dictionary = curve.get(season_key, {})
	if entry.is_empty():
		var fallback: float = float(SEASON_BASE_TEMP.get(get_current_season_int(), 15.0))
		return float((_temperature_cfg.get("season_base", {}) as Dictionary).get(season_key, fallback))
	var fallback_base: float = float(SEASON_BASE_TEMP.get(get_current_season_int(), 15.0))
	var start_v: float = float(entry.get("start", fallback_base))
	var end_v: float = float(entry.get("end", start_v))
	var t: float = get_season_day_progress()
	if _temperature_mode == TemperatureMode.INFERNO or _temperature_mode == TemperatureMode.ICE_AGE:
		t = 0.5
	if entry.has("mid"):
		var mid_v: float = float(entry.get("mid", (start_v + end_v) * 0.5))
		if t < 0.5:
			return lerpf(start_v, mid_v, t * 2.0)
		return lerpf(mid_v, end_v, (t - 0.5) * 2.0)
	return lerpf(start_v, end_v, t)


func _update_temperature(delta: float) -> void:
	## 平滑跟随目标温度（天气/昼夜切换不跳变）
	var target: float = _target_temperature()
	if delta <= 0.0 or not _temperature_ready:
		_current_temperature = target
		_temperature_ready = true
		return
	var smooth: float = maxf(float(_temperature_cfg.get("smooth_seconds", 8.0)), 0.1)
	_current_temperature = lerpf(_current_temperature, target, 1.0 - exp(-delta / smooth))

func _advance_season() -> void:
	## 推进到下一个季节
	_season_index = (_season_index + 1) % _season_archive.size()
	_season_day = 1
	_apply_season_effects()
	season_changed.emit(get_season_name())
	EventBus.emit("season_changed", {
		"season": get_season_name(),
		"day": get_day()
	})

# ============================================================
# Process
# ============================================================
func _process(delta: float) -> void:
	# 初始化前不执行
	if _season_archive.is_empty():
		return
	# 检测日期变化
	var day := get_day()
	if day != _last_day:
		_last_day = day
		day_changed.emit(day)
		EventBus.emit("day_changed", {"day": day})

		# 季节天数推进
		_season_day += 1
		var season_days: int = _season_archive[_season_index].get("days", 10)
		if _season_day > season_days:
			_advance_season()

		# 每天黎明时生成天气
		_generate_daily_weather()

	# 检测时间段变化
	var period := get_time_period()
	if period != _last_period:
		_last_period = period
		time_period_changed.emit(period)
		EventBus.emit("day_night_transition", {"period": period})

	# 天气过渡
	if _weather_transition < 30.0:
		_weather_transition += delta
		if _weather_transition >= 30.0:
			_weather_transition = 30.0

	# 温度更新（季节基础 + 昼夜太阳曲线 + 天气偏移，平滑跟随）
	_update_temperature(delta)
	EventBus.emit("temperature_tick", {
		"temperature_mode": get_temperature_mode_name(),
		"current_temperature": _current_temperature,
		"season": get_season_name()
	})

func get_weather_transition_ratio() -> float:
	## 返回天气过渡进度 (0.0 ~ 1.0)
	return clampf(_weather_transition / 30.0, 0.0, 1.0)
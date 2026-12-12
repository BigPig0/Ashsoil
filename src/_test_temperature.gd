extends Node
## §2.5 温度曲线回归：季节基础 + 昼夜太阳曲线 + 天气偏移 + 温度模式系数 + 平滑跟随

var _fails: int = 0
var _ts: TimeSystem = null
var _tick_data: Dictionary = {}


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _on_temperature_tick(data: Variant) -> void:
	if data is Dictionary:
		_tick_data = data


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame
	_setup("normal")
	var cfg = DataRegistry.get_data("worldgen", "worldgen.temperature.default")
	_check("temperature config loaded", cfg is Dictionary, "")
	_check("swing from data", is_equal_approx(float((_ts._temperature_cfg.get("season_swing", {}) as Dictionary).get("summer", 0.0)), 10.0),
		str(_ts._temperature_cfg.get("season_swing", {})))

	# ① 夏季晴天：正午热到中暑阈值以上，凌晨明显凉爽（取季节中段日期）
	_set_season(TimeSystem.Season.SUMMER, 5)
	_ts._current_weather = TimeSystem.Weather.CLEAR
	_set_hour(14.0)
	var noon: float = _temp_now()
	_set_hour(2.0)
	var night: float = _temp_now()
	_check("summer clear noon is hot", noon > 40.0, "%.1f°C" % noon)
	_check("summer clear night is cool", night < 25.0, "%.1f°C" % night)
	_check("day-night swing present", noon - night > 15.0, "Δ%.1f°C" % (noon - night))
	_check("night below heat threshold", night <= 40.0, "%.1f°C" % night)

	# ①b 季节内随日期渐变：初夏温和 → 盛夏最热 → 夏末回落
	_ts._current_weather = TimeSystem.Weather.CLEAR
	_set_hour(14.0)
	_set_season(TimeSystem.Season.SUMMER, 1)
	var early_summer: float = _temp_now()
	_set_season(TimeSystem.Season.SUMMER, 10)
	var late_summer: float = _temp_now()
	_check("early summer noon below heat threshold", early_summer < 40.0, "%.1f°C" % early_summer)
	_check("summer warms toward mid-season", noon > early_summer, "%.1f vs %.1f" % [noon, early_summer])
	_check("summer cools after peak", late_summer < noon, "%.1f vs %.1f" % [late_summer, noon])
	_check("season progress readable", is_equal_approx(_ts.get_season_day_progress(), 1.0),
		"%.2f" % _ts.get_season_day_progress())

	# ①c 季节交界温度连续（春末日 = 夏首日）
	_set_season(TimeSystem.Season.SPRING, 10)
	var spring_end: float = _ts._season_base_temperature("spring")
	_set_season(TimeSystem.Season.SUMMER, 1)
	var summer_start: float = _ts._season_base_temperature("summer")
	_check("season boundary continuous", is_equal_approx(spring_end, summer_start),
		"spring_end=%.1f summer_start=%.1f" % [spring_end, summer_start])

	# ② 天气差异：晴天 > 多云 > 雨天 > 暴风雨（同一时刻，季节中段）
	_set_season(TimeSystem.Season.SUMMER, 5)
	_set_hour(14.0)
	var by_weather: Dictionary = {}
	for entry in [[TimeSystem.Weather.CLEAR, "clear"], [TimeSystem.Weather.CLOUDY, "cloudy"],
			[TimeSystem.Weather.RAIN, "rain"], [TimeSystem.Weather.STORM, "storm"]]:
		_ts._current_weather = int(entry[0])
		by_weather[String(entry[1])] = _temp_now()
	_check("clear warmer than cloudy", float(by_weather["clear"]) > float(by_weather["cloudy"]),
		"%.1f vs %.1f" % [float(by_weather["clear"]), float(by_weather["cloudy"])])
	_check("cloudy warmer than rain", float(by_weather["cloudy"]) > float(by_weather["rain"]),
		"%.1f vs %.1f" % [float(by_weather["cloudy"]), float(by_weather["rain"])])
	_check("rain warmer than storm", float(by_weather["rain"]) > float(by_weather["storm"]),
		"%.1f vs %.1f" % [float(by_weather["rain"]), float(by_weather["storm"])])
	_check("rain drops below heat threshold", float(by_weather["rain"]) < 40.0, "%.1f°C" % float(by_weather["rain"]))

	# ③ 冬季凌晨低于寒冷阈值；雨天夜间比晴天夜间更冷（季节中段）
	_set_season(TimeSystem.Season.WINTER, 5)
	_ts._current_weather = TimeSystem.Weather.CLEAR
	_set_hour(2.0)
	var winter_night: float = _temp_now()
	_ts._current_weather = TimeSystem.Weather.RAIN
	var winter_rain_night: float = _temp_now()
	_check("winter night below cold threshold", winter_night < 0.0, "%.1f°C" % winter_night)
	_check("rain night colder than clear night", winter_rain_night < winter_night,
		"%.1f vs %.1f" % [winter_rain_night, winter_night])
	# 冬初尚不严寒，深冬才跌破冰点
	_ts._current_weather = TimeSystem.Weather.CLEAR
	_set_season(TimeSystem.Season.WINTER, 1)
	var winter_start_night: float = _temp_now()
	_check("winter start evening not freezing", winter_start_night > 0.0, "%.1f°C" % winter_start_night)
	_check("winter deepens with date", winter_night < winter_start_night,
		"%.1f vs %.1f" % [winter_night, winter_start_night])

	# ④ 温度模式：高温模式夏季正午更热、夜间回落
	_setup("hot")
	_set_season(TimeSystem.Season.SUMMER, 5)
	_ts._current_weather = TimeSystem.Weather.CLEAR
	_set_hour(14.0)
	var hot_noon: float = _temp_now()
	_set_hour(2.0)
	var hot_night: float = _temp_now()
	_check("hot mode noon hotter", hot_noon > 50.0, "%.1f°C" % hot_noon)
	_check("hot mode night cooler than noon", hot_noon - hot_night > 20.0, "Δ%.1f°C" % (hot_noon - hot_night))

	# ⑤ 平滑跟随：dt>0 时朝目标靠近但不满值
	_set_season(TimeSystem.Season.SUMMER, 5)
	_ts._current_weather = TimeSystem.Weather.CLEAR
	_set_hour(14.0)
	var target: float = _ts._target_temperature()
	_ts._current_temperature = 10.0
	_ts._temperature_ready = true
	_ts._update_temperature(1.0)
	var smoothed: float = _ts.get_current_temperature()
	_check("temperature smooths toward target", smoothed > 10.0 and smoothed < target,
		"10→%.1f (target %.1f)" % [smoothed, target])
	_ts._update_temperature(0.0)
	_check("dt=0 snaps to target", is_equal_approx(_ts.get_current_temperature(), target),
		"%.1f" % _ts.get_current_temperature())

	# ⑥ _process 驱动 + temperature_tick 事件
	_tick_data = {}
	EventBus.subscribe("temperature_tick", _on_temperature_tick)
	_ts._last_day = GameManager.get_game_day()
	_ts._last_period = _ts.get_time_period()
	_ts._current_temperature = 10.0
	_ts._process(0.5)
	await get_tree().process_frame
	EventBus.unsubscribe("temperature_tick", _on_temperature_tick)
	_check("process advances temperature", _ts.get_current_temperature() > 10.0,
		"%.1f°C" % _ts.get_current_temperature())
	_check("temperature_tick carries value", _tick_data.has("current_temperature")
		and float(_tick_data.get("current_temperature", 0.0)) > 10.0, str(_tick_data))

	_ts.free()
	_ts = null
	print("RESULT temperature fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _setup(mode: String) -> void:
	if _ts != null and is_instance_valid(_ts):
		_ts.free()
	GameManager.world_data = {
		"cycle_duration_seconds": 900.0,
		"sunrise_time": "06:00",
		"sunset_time": "18:00",
	}
	GameManager.game_time = 0.0
	_ts = TimeSystem.new()
	_ts.init_from_world_config({
		"cycle_duration_seconds": 900.0,
		"sunrise_time": "06:00",
		"sunset_time": "18:00",
		"temperature_mode": mode,
		"seed": 12345,
	})


func _set_season(season: int, day: int = 1) -> void:
	_ts._season_archive = [{"season": season, "days": 10}]
	_ts._season_index = 0
	_ts._season_day = clampi(day, 1, 10)
	_ts._temperature_ready = false
	_ts._apply_season_effects()


func _set_hour(hour: float) -> void:
	var cycle: float = float(GameManager.world_data.get("cycle_duration_seconds", 900.0))
	GameManager.game_time = fmod((hour - 6.0) * cycle / 24.0 + cycle, cycle)


func _temp_now() -> float:
	_ts._update_temperature(0.0)
	return _ts.get_current_temperature()

extends Node
## §2.1.4 昼夜时段回归：黄昏/黎明过渡窗口（15% 时长，上限 3 分钟现实时间）+ 光照强度比例

var _fails: int = 0
var _ts: TimeSystem = null


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame

	_setup(900.0)
	# ① 过渡长度：白天 12h×15%=1.8h，夜晚 12h×15%=1.8h（3 分钟上限=4.8h 不生效）
	var lens: Dictionary = _ts.get_transition_lengths()
	_check("transition lengths 15%",
		is_equal_approx(float(lens.get("dusk", 0.0)), 1.8) and is_equal_approx(float(lens.get("dawn", 0.0)), 1.8),
		str(lens))

	# ② 五时段判定：黎明 / 上午 / 正午 / 黄昏 / 夜晚
	_set_hour(12.0)
	_check("noon", _ts.get_time_period() == "noon", _ts.get_time_period())
	_set_hour(8.0)
	_check("morning", _ts.get_time_period() == "morning", _ts.get_time_period())
	_set_hour(16.5)
	_check("dusk window", _ts.get_time_period() == "dusk", _ts.get_time_period())
	_set_hour(18.0)
	_check("night after sunset", _ts.get_time_period() == "night", _ts.get_time_period())
	_set_hour(5.0)
	_check("dawn window", _ts.get_time_period() == "dawn", _ts.get_time_period())
	_set_hour(3.0)
	_check("deep night", _ts.get_time_period() == "night", _ts.get_time_period())

	# ③ 光照比例：白天恒 1、夜晚 0、过渡窗口内平滑渐变
	_set_hour(12.0)
	_check("daylight noon", is_equal_approx(_ts.get_daylight_ratio(), 1.0), str(_ts.get_daylight_ratio()))
	_set_hour(18.0)
	_check("daylight night", is_equal_approx(_ts.get_daylight_ratio(), 0.0), str(_ts.get_daylight_ratio()))
	_set_hour(17.1)
	var dusk_ratio: float = _ts.get_daylight_ratio()
	_check("daylight dusk gradient", dusk_ratio > 0.0 and dusk_ratio < 1.0, str(dusk_ratio))
	_set_hour(5.0)
	var dawn_ratio: float = _ts.get_daylight_ratio()
	_check("daylight dawn gradient", dawn_ratio > 0.0 and dawn_ratio < 1.0, str(dawn_ratio))

	# ④ 上限：3600 秒周期 → 3 分钟现实时间 = 1.2 游戏小时
	_setup(3600.0)
	lens = _ts.get_transition_lengths()
	_check("transition cap 3min",
		is_equal_approx(float(lens.get("dusk", 0.0)), 1.2) and is_equal_approx(float(lens.get("dawn", 0.0)), 1.2),
		str(lens))

	_ts.free()
	_ts = null
	print("RESULT daynight fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _setup(cycle_seconds: float) -> void:
	## 统一昼夜配置：06:00 日出 / 18:00 日落；只改一天对应的现实秒数
	if _ts != null and is_instance_valid(_ts):
		_ts.free()
	GameManager.world_data = {
		"cycle_duration_seconds": cycle_seconds,
		"sunrise_time": "06:00",
		"sunset_time": "18:00",
	}
	GameManager.game_time = 0.0
	_ts = TimeSystem.new()
	_ts.init_from_world_config({
		"cycle_duration_seconds": cycle_seconds,
		"sunrise_time": "06:00",
		"sunset_time": "18:00",
		"temperature_mode": "normal",
		"seed": 12345,
	})


func _set_hour(hour: float) -> void:
	## 反推 game_time，使 GameManager.get_game_hour() 等于目标小时
	var cycle: float = float(GameManager.world_data.get("cycle_duration_seconds", 900.0))
	GameManager.game_time = fmod((hour - 6.0) * cycle / 24.0 + cycle, cycle)

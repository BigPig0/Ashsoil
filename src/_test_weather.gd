extends Node
## P3 天气粒子回归：配置数据、雨/雪/雷暴/雾切换、闪电、跟随玩家

var _main: Main3D = null
var _fails: int = 0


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
	await _run_checks()
	print("RESULT weather fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	var cfg = DataRegistry.get_data("weathers", "weather.fx")
	_check("weather fx config exists", cfg is Dictionary)
	if cfg is Dictionary:
		_check("weather fx has rain/snow/storm", (cfg as Dictionary).has("rain")
			and (cfg as Dictionary).has("snow") and (cfg as Dictionary).has("storm"))
	var eff = DataRegistry.get_data("weathers", "weather.effects")
	_check("weather effects config exists", eff is Dictionary and (eff as Dictionary).has("effects"))
	_main = Main3D.new()
	add_child(_main)
	for i in 6:
		await get_tree().process_frame
	# §2.4 天气持续效果：移速/植物生长/火光范围/视野/镜头震动
	var ts: TimeSystem = _main.time_system
	ts._current_weather = TimeSystem.Weather.RAIN
	_check("rain slows movement", is_equal_approx(ts.get_weather_movement_modifier(), -0.10))
	_check("rain accelerates plants", is_equal_approx(ts.get_weather_plant_growth_mult(), 1.25))
	_check("rain shrinks light range", is_equal_approx(ts.get_weather_light_range_mult(), 0.85))
	ts._current_weather = TimeSystem.Weather.FOG
	_check("fog limits visibility", ts.get_weather_visibility_range() == 5)
	ts._current_weather = TimeSystem.Weather.SNOW
	_check("snow stops plant growth", is_equal_approx(ts.get_weather_plant_growth_mult(), 0.0))
	ts._current_weather = TimeSystem.Weather.STORM
	_check("storm requests camera shake", ts.get_weather_camera_shake() > 0.0)
	# 玩家移速倍率接入天气
	_main.player.weather_speed_mult = 1.0 + ts.get_weather_movement_modifier()
	var move_mult: float = _main.player.get_move_speed_multiplier()
	_check("player speed applies weather", is_equal_approx(move_mult, 0.8), "%.2f" % move_mult)
	_main.player.weather_speed_mult = 1.0
	# 作物生长接入天气（雪天停止 / 雨天加速）
	var crop: WorldProp = WorldProp.new()
	crop.setup_plant({"growth_time": 100.0})
	crop.is_planted = true
	crop.germinated = true
	add_child(crop)
	ts._current_weather = TimeSystem.Weather.SNOW
	crop._physics_process(1.0)
	_check("snow halts crop growth", is_equal_approx(crop.growth_progress, 0.0), "%.2f" % crop.growth_progress)
	ts._current_weather = TimeSystem.Weather.RAIN
	crop._physics_process(1.0)
	_check("rain accelerates crop growth", crop.growth_progress > 0.0, "%.2f" % crop.growth_progress)
	crop.queue_free()
	var fx: WeatherFX3D = _main.weather_fx
	_check("weather fx node created", fx != null)
	if fx == null:
		return
	_check("rain particles built", fx._rain != null)
	_check("snow particles built", fx._snow != null)
	# 天气切换
	fx._apply_weather("rain")
	_check("rain emitting", fx.is_raining() and not fx.is_snowing())
	fx._apply_weather("snow")
	_check("snow emitting", fx.is_snowing() and not fx.is_raining())
	fx._apply_weather("storm")
	_check("storm emits rain + lightning timer", fx.is_raining() and fx._lightning_timer > 0.0)
	# 闪电
	fx._trigger_lightning()
	_check("lightning flash triggers", fx._flash_energy > 0.0 and fx._flash.light_energy > 0.0,
		"%.1f" % fx._flash.light_energy)
	fx._process(0.5)
	_check("lightning flash decays", fx._flash_energy < 3.0, "%.2f" % fx._flash_energy)
	# 雾浓度
	fx._apply_weather("fog")
	var fog_env: Environment = _main.world_environment.environment
	_check("fog weather increases density", is_equal_approx(fog_env.fog_density, 0.02), "%.3f" % fog_env.fog_density)
	fx._apply_weather("clear")
	_check("clear weather restores density", is_equal_approx(fog_env.fog_density, 0.004), "%.3f" % fog_env.fog_density)
	# 跟随玩家
	_main.player.global_position = Vector3(30, _main.terrain_world.get_height(30, 30) + 0.2, 30)
	fx._process(0.016)
	var expected: Vector3 = _main.player.global_position + Vector3(0, 14, 0)
	_check("particles follow player", fx.global_position.distance_to(expected) < 0.01)

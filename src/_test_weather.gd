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
	var rain_mat: StandardMaterial3D = (fx._rain.mesh as QuadMesh).material as StandardMaterial3D
	var snow_mat: StandardMaterial3D = (fx._snow.mesh as QuadMesh).material as StandardMaterial3D
	_check("weather particles lit and soft (no glowing white squares/streaks in sky)",
		rain_mat != null and snow_mat != null
		and rain_mat.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL
		and snow_mat.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL
		and rain_mat.billboard_mode == BaseMaterial3D.BILLBOARD_FIXED_Y
		and rain_mat.proximity_fade_enabled and snow_mat.proximity_fade_enabled
		and rain_mat.albedo_texture != null and snow_mat.albedo_texture != null, "")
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
	# 天空与昼夜光照：蓝天/太阳/月亮/云层 + 天气相关夜间星光（不再全黑）
	GameManager.world_data = {"cycle_duration_seconds": 900.0, "sunrise_time": "06:00", "sunset_time": "18:00"}
	var dn: DayNightLighting = _main.day_night
	var env: Environment = _main.world_environment.environment
	_check("daynight owns shader sky (blue sky/sun/moon/clouds/stars)", dn != null and dn.sky_material != null
		and env.sky != null and env.background_mode == Environment.BG_SKY
		and env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR
		and is_equal_approx(env.fog_sky_affect, 0.0)
		and env.sky.radiance_size == Sky.RADIANCE_SIZE_32, "")
	_main.time_system._current_weather = TimeSystem.Weather.CLEAR
	_set_hour(12.0)
	dn._process(0.0)
	var noon_cloud: float = float(dn.sky_material.get_shader_parameter("cloud_cover"))
	_check("noon has blue sky, sun disc and clouds", dn.last_day_strength > 0.99
		and dn.last_sun_dir.y > 0.5 and _main.sun_light.light_energy > 0.5
		and noon_cloud > 0.0 and dn.last_star_strength <= 0.001
		and float(dn.sky_material.get_shader_parameter("sun_disc_deg")) > 0.0,
		"sun_y=%.2f energy=%.2f cloud=%.2f" % [dn.last_sun_dir.y, _main.sun_light.light_energy, noon_cloud])
	var noon_end: float = dn.last_fog_end
	_check("distance fog depth mode affects world only (near clear, far fogged)", env.fog_mode == Environment.FOG_MODE_DEPTH
		and is_equal_approx(env.fog_sky_affect, 0.0) and dn.last_fog_begin >= 20.0
		and dn.last_fog_end > dn.last_fog_begin and is_equal_approx(env.fog_depth_end, dn.last_fog_end),
		"begin=%.1f end=%.1f sky_affect=%.2f" % [dn.last_fog_begin, dn.last_fog_end, env.fog_sky_affect])
	_set_hour(0.0)
	dn._process(0.0)
	var clear_ambient: float = env.ambient_light_energy
	var clear_stars: float = dn.last_star_strength
	var clear_cloud: float = float(dn.sky_material.get_shader_parameter("cloud_cover"))
	_check("midnight clear keeps starlight and moon (not pitch black)", dn.last_day_strength <= 0.001
		and clear_ambient > 0.2 and clear_stars > 0.5
		and _main.sun_light.light_energy > 0.2
		and float(dn.sky_material.get_shader_parameter("moon_strength")) > 0.2
		and clear_cloud > 0.0,
		"ambient=%.2f stars=%.2f moon_energy=%.2f cloud=%.2f" % [clear_ambient, clear_stars, _main.sun_light.light_energy, clear_cloud])
	var night_end: float = dn.last_fog_end
	_check("night shortens distance fog", night_end < noon_end and dn.last_fog_begin < 45.0,
		"noon_end=%.1f night=%.1f-%.1f" % [noon_end, dn.last_fog_begin, night_end])
	_main.time_system._current_weather = TimeSystem.Weather.RAIN
	dn._process(0.0)
	_check("rainy night hides starlight (no stray blue pixels) and dims ambient", dn.last_star_strength <= 0.001
		and env.ambient_light_energy < clear_ambient
		and float(dn.sky_material.get_shader_parameter("cloud_cover")) > clear_cloud,
		"stars=%.2f ambient=%.2f" % [dn.last_star_strength, env.ambient_light_energy])
	_check("bad weather shortens distance fog", dn.last_fog_end < night_end * 0.7
		and dn.last_fog_begin < 30.0, "%.1f-%.1f" % [dn.last_fog_begin, dn.last_fog_end])
	_main.time_system._current_weather = TimeSystem.Weather.CLEAR


func _set_hour(hour: float) -> void:
	var cycle: float = 900.0
	GameManager.game_time = fmod((hour - 6.0) * cycle / 24.0 + cycle, cycle)

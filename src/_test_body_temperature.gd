extends Node
## §2.5 体温模型回归：体感温度（服装/火源/遮蔽/食物）→ 体温 → 中暑/失温；季节覆盖；HUD 体温条

var _main: Main3D = null
var _player: Player3D = null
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
	print("RESULT body_temperature fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 数据：体温配置 + 火源/遮蔽字段 + 新物品与配方
	var cfg = DataRegistry.get_data("worldgen", "worldgen.environment.default")
	_check("body temp config loaded", cfg is Dictionary
		and (cfg as Dictionary).has("body_temp_heat_threshold_c"), str(cfg))
	var campfire = DataRegistry.get_data("buildings", "building.campfire")
	_check("campfire has heat", campfire is Dictionary and float((campfire as Dictionary).get("heat_bonus", 0.0)) > 0.0,
		str((campfire as Dictionary).get("heat_bonus", 0.0) if campfire is Dictionary else -1))
	var floor_data = DataRegistry.get_data("buildings", "building.floor")
	_check("floor has shelter", floor_data is Dictionary and float((floor_data as Dictionary).get("shelter_ratio", 0.0)) > 0.0, "")
	var torch = DataRegistry.get_item("item.torch")
	_check("torch has heat", torch is Dictionary and float((torch as Dictionary).get("heat_bonus", 0.0)) > 0.0, "")
	var chili = DataRegistry.get_item("item.chili")
	var ice = DataRegistry.get_item("item.ice")
	var vest = DataRegistry.get_item("item.cooling_vest")
	_check("chili/ice/vest exist",
		chili is Dictionary and ice is Dictionary and vest is Dictionary, "")
	_check("chili warms body", chili is Dictionary and float((chili as Dictionary).get("temperature_mod", 0.0)) > 0.0, "")
	_check("ice cools body", ice is Dictionary and float((ice as Dictionary).get("temperature_mod", 0.0)) < 0.0, "")
	_check("vest is cooling equipment", vest is Dictionary
		and float((vest as Dictionary).get("temperature_mod", 0.0)) < 0.0
		and float((vest as Dictionary).get("active_above_c", 99.0)) < 99.0, "")
	_check("ice recipe exists", DataRegistry.get_recipe("recipe.ice") is Dictionary, "")
	_check("vest recipe exists", DataRegistry.get_recipe("recipe.cooling_vest") is Dictionary, "")
	var chili_plant = DataRegistry.get_data("plants", "plant.crop.chili")
	_check("chili crop exists", chili_plant is Dictionary
		and str((chili_plant as Dictionary).get("seed_item", "")) == "item.chili_seed", "")

	# ② 实例化主场景
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("Main3D player exists", false)
		return
	_check("body starts near normal", _player.body_temperature >= 36.0 and _player.body_temperature <= 39.0,
		"%.1f" % _player.body_temperature)
	_check("HUD body bar exists", _main._status_bars.has("status.body_temperature") and _main._body_temp_fill != null, "")

	# ③ 中性环境：体温维持 37
	_set_environment(22.0, 0.0, 0.0)
	_player.body_temperature = 37.0
	_sim_body(30.0)
	_check("neutral keeps 37", absf(_player.body_temperature - 37.0) < 0.2, "%.2f" % _player.body_temperature)

	# ④ 高温环境：体温升到中暑阈值以上并触发中暑掉血
	_set_environment(45.0, 0.0, 0.0)
	_player.body_temperature = 37.0
	_sim_body(90.0)
	_check("heat raises body temp", _player.body_temperature > 38.5, "%.2f" % _player.body_temperature)
	_player.hp = 100.0
	_player._apply_temperature_damage(1.0)
	_check("heatstroke from body temp", _player.has_debuff("buff.heatstroke") and _player.hp < 100.0,
		"hp=%.1f" % _player.hp)
	_player.clear_debuffs()

	# ⑤ 降温背心（单字段 temperature_mod = -8）：高温生效、凉爽时不生效，且同样高温下不再中暑
	_player.equipment["body_top"] = {"id": "item.cooling_vest", "temperature_mod": -8.0, "active_above_c": 26.0, "durability": 100}
	_set_environment(35.0, 0.0, 0.0)
	_check("cooling active when hot", is_equal_approx(_player.get_temperature_mod(), -8.0),
		"%.1f" % _player.get_temperature_mod())
	_set_environment(20.0, 0.0, 0.0)
	_check("cooling inactive when cool", is_equal_approx(_player.get_temperature_mod(), 0.0),
		"%.1f" % _player.get_temperature_mod())
	_set_environment(45.0, 0.0, 0.0)
	_player.body_temperature = 37.0
	_sim_body(90.0)
	_check("cooling vest prevents heatstroke", _player.body_temperature < 38.6, "%.2f" % _player.body_temperature)
	_player.equipment.erase("body_top")
	_player._recalc_equipment()

	# ⑥ 遮蔽（室内地板）：高温被缓解
	_set_environment(45.0, 0.0, 0.65)
	_player.body_temperature = 37.0
	_sim_body(90.0)
	_check("shelter reduces heat", _player.body_temperature < 38.6, "%.2f" % _player.body_temperature)

	# ⑦ 篝火辐射热：严寒中不再失温（1.5m 处篝火约 +20°C）
	_set_environment(-10.0, 20.0, 0.0)
	_player.body_temperature = 37.0
	_sim_body(90.0)
	_check("campfire keeps body warm", _player.body_temperature > 35.0, "%.2f" % _player.body_temperature)
	_set_environment(-10.0, 0.0, 0.0)
	_player.body_temperature = 37.0
	_sim_body(90.0)
	_check("no fire in cold → hypothermia", _player.body_temperature < 35.0, "%.2f" % _player.body_temperature)
	_player.hp = 100.0
	_player._apply_temperature_damage(1.0)
	_check("hypothermia from body temp", _player.has_debuff("buff.cold") and _player.hp < 100.0, "hp=%.1f" % _player.hp)
	_player.clear_debuffs()
	# 火源方向性：只补到舒适温度，热天不升温（不会因为靠近篝火反而中暑）
	_set_environment(10.0, 30.0, 0.0)
	_check("fire capped at comfort", is_equal_approx(_player.get_felt_temperature(), 22.0),
		"felt=%.1f" % _player.get_felt_temperature())
	_set_environment(35.0, 30.0, 0.0)
	_check("fire does not heat when hot", is_equal_approx(_player.get_felt_temperature(), 35.0),
		"felt=%.1f" % _player.get_felt_temperature())

	# ⑧ 食物体温调节：辣椒升温 / 冰块降温
	_set_environment(22.0, 0.0, 0.0)
	_player.consume_food(DataRegistry.get_item("item.chili"))
	_check("chili raises felt temp", is_equal_approx(_player.get_felt_temperature(), 24.5),
		"felt=%.1f" % _player.get_felt_temperature())
	_player.consume_food(DataRegistry.get_item("item.ice"))
	_check("ice lowers felt temp", is_equal_approx(_player.get_felt_temperature(), 19.5),
		"felt=%.1f" % _player.get_felt_temperature())
	_player._body_temp_buff_timer = 0.0
	_player._body_temp_buff_offset = 0.0
	_player.body_temperature = 37.0

	# ⑨ 火源/遮蔽实体检测：篝火加热 + 地板遮蔽（Main3D 0.5s 节流扫描）
	var campfire_data: Dictionary = DataRegistry.get_data("buildings", "building.campfire")
	var fire: CampfireProp = CampfireProp.new()
	fire.building_data = campfire_data
	add_child(fire)
	fire.global_position = _player.global_position + Vector3(1.5, 0.0, 0.0)
	_main._env_modifier_timer = 0.0
	_main._update_environment_modifiers(1.0)
	_check("campfire proximity adds warmth", _player.fire_warmth > 8.0, "%.1f°C" % _player.fire_warmth)
	# 高温时篝火不再供暖（避免热天靠近篝火反而中暑）
	_player.environment_temperature = 40.0
	_main._env_modifier_timer = 0.0
	_main._update_environment_modifiers(1.0)
	_check("campfire inactive when hot", is_zero_approx(_player.fire_warmth), "%.1f°C" % _player.fire_warmth)
	_player.environment_temperature = 22.0
	fire.queue_free()
	var floor_prop: BuildingProp = BuildingProp.new()
	floor_prop.building_data = DataRegistry.get_data("buildings", "building.floor")
	add_child(floor_prop)
	floor_prop.global_position = _player.global_position + Vector3(0.2, 0.0, 0.2)
	_main._env_modifier_timer = 0.0
	_main._update_environment_modifiers(1.0)
	_check("floor provides shelter", _player.shelter_ratio > 0.4, "%.2f" % _player.shelter_ratio)
	floor_prop.queue_free()

	# ⑩ HUD 体温条：数值/颜色随体温变化
	_player.body_temperature = 39.2
	_main._refresh_body_temp_bar()
	var body_label: Label = _main._status_labels.get("status.body_temperature", null)
	_check("body label shows value", body_label != null and body_label.text.find("39.2") >= 0,
		body_label.text if body_label != null else "")
	_check("body bar filled", (_main._status_bars["status.body_temperature"] as ProgressBar).value > 50.0,
		"%.0f" % (_main._status_bars["status.body_temperature"] as ProgressBar).value)
	_player.body_temperature = 37.0
	_main._refresh_body_temp_bar()

	# ⑪ 温度模式季节覆盖：烈火地狱=盛夏中段、冰河时代=严冬中段
	GameManager.world_data = {
		"cycle_duration_seconds": 900.0,
		"sunrise_time": "06:00",
		"sunset_time": "18:00",
	}
	GameManager.game_time = 0.0
	var inferno: TimeSystem = TimeSystem.new()
	inferno.init_from_world_config({
		"cycle_duration_seconds": 900.0, "sunrise_time": "06:00", "sunset_time": "18:00",
		"temperature_mode": "inferno", "seed": 12345,
	})
	inferno._season_archive = [{"season": TimeSystem.Season.SPRING, "days": 10}]
	inferno._season_index = 0
	inferno._season_day = 1
	inferno._temperature_ready = false
	inferno._apply_season_effects()
	_check("inferno overrides season", inferno.get_effective_season_key() == "summer",
		inferno.get_effective_season_key())
	_check("inferno uses midsummer base", is_equal_approx(inferno._season_base_temperature("summer"), 32.0),
		"%.1f" % inferno._season_base_temperature("summer"))
	inferno.free()
	var ice_age: TimeSystem = TimeSystem.new()
	ice_age.init_from_world_config({
		"cycle_duration_seconds": 900.0, "sunrise_time": "06:00", "sunset_time": "18:00",
		"temperature_mode": "ice_age", "seed": 12345,
	})
	ice_age._season_archive = [{"season": TimeSystem.Season.SUMMER, "days": 10}]
	ice_age._season_index = 0
	ice_age._season_day = 1
	ice_age._temperature_ready = false
	ice_age._apply_season_effects()
	_check("ice age overrides season", ice_age.get_effective_season_key() == "winter",
		ice_age.get_effective_season_key())
	_check("ice age uses midwinter base", is_equal_approx(ice_age._season_base_temperature("winter"), -4.0),
		"%.1f" % ice_age._season_base_temperature("winter"))
	ice_age.free()


func _set_environment(ambient: float, fire: float, shelter: float) -> void:
	_player.environment_temperature = ambient
	_player.fire_warmth = fire
	_player.shelter_ratio = shelter


func _sim_body(seconds: float) -> void:
	var step: float = 0.25
	var t: float = 0.0
	while t < seconds:
		_player._update_body_temperature(step)
		t += step

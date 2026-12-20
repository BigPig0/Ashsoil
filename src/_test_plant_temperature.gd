extends Node
## §2.5.6 植物温度应激回归：温度生长倍率 / 冻伤热伤渐进掉血 / 死亡（耕地复原）/ 回暖恢复

var _main: Main3D = null
var _ts: TimeSystem = null
var _fails: int = 0
var _death_event: Dictionary = {}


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
	print("RESULT plant_temperature fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _on_crop_death(data: Variant) -> void:
	if data is Dictionary:
		_death_event = data


func _make_crop(plant_id: String, in_plot: bool = true) -> WorldProp:
	var plant = DataRegistry.get_data("plants", plant_id)
	var crop: WorldProp = WorldProp.new()
	crop.setup_plant(plant if plant is Dictionary else {})
	crop.planted_in_plot = in_plot
	crop.is_planted = true
	crop.germinated = true
	add_child(crop)
	crop.set_physics_process(false)		# 测试内手动驱动，避免帧间自动结算干扰
	return crop


func _run_checks() -> void:
	# ① 数据：作物/树木都带温度耐受与最适生长区间
	var bad: Array = []
	for pid in ["plant.crop.wheat", "plant.crop.corn", "plant.tree.oak"]:
		var p = DataRegistry.get_data("plants", pid)
		if not (p is Dictionary):
			bad.append("missing:" + pid)
			continue
		var t = (p as Dictionary).get("temperature", {})
		if not (t is Dictionary) or not (t as Dictionary).has("growth_min") or not (t as Dictionary).has("growth_max"):
			bad.append("no-growth-band:" + pid)
	_check("plants have temperature growth bands", bad.is_empty(), str(bad))
	var env_cfg = DataRegistry.get_data("worldgen", "worldgen.environment.default")
	_check("plant stress config loaded", env_cfg is Dictionary
		and (env_cfg as Dictionary).has("plant_cold_damage_per_sec")
		and (env_cfg as Dictionary).has("plant_temp_regen_per_sec"), "")

	# ② 实例化主场景（取室外温度）
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_ts = _main.time_system
	if _ts == null:
		_check("time system exists", false)
		return

	var wheat: WorldProp = _make_crop("plant.crop.wheat")
	var bounds: Dictionary = wheat.get_temp_bounds()
	_check("wheat bounds from data", is_equal_approx(float(bounds["min"]), 5.0)
		and is_equal_approx(float(bounds["max"]), 35.0)
		and is_equal_approx(float(bounds["growth_min"]), 10.0)
		and is_equal_approx(float(bounds["growth_max"]), 28.0), str(bounds))

	# ③ 温度生长倍率：最适 1.0，向边界线性降到 0.2，越界 0
	_check("growth mult optimal", is_equal_approx(wheat.get_temperature_growth_mult(20.0), 1.0), "")
	_check("growth mult frozen edge", is_zero_approx(wheat.get_temperature_growth_mult(0.0)), "")
	_check("growth mult too hot", is_zero_approx(wheat.get_temperature_growth_mult(40.0)), "")
	var cold_edge: float = wheat.get_temperature_growth_mult(8.0)
	var hot_edge: float = wheat.get_temperature_growth_mult(32.0)
	_check("growth mult tapers near edges", cold_edge > 0.2 and cold_edge < 1.0
		and hot_edge > 0.2 and hot_edge < 1.0, "cold=%.2f hot=%.2f" % [cold_edge, hot_edge])

	# ④ 冻伤渐进掉血（不是秒杀）：-30°C 下 1 秒只掉一部分血
	_ts._current_temperature = -30.0
	wheat.hp = wheat.max_hp
	wheat._update_temperature_stress(1.0)
	_check("cold damage is gradual", wheat.hp > 0.0 and wheat.hp < wheat.max_hp,
		"hp=%.1f/%.0f" % [wheat.hp, wheat.max_hp])
	_check("cold stress status", wheat._temp_status == "cold", wheat._temp_status)

	# ⑤ 回暖恢复：回到最适温度后缓慢回血
	_ts._current_temperature = 20.0
	var hp_before_regen: float = wheat.hp
	for i in 40:
		wheat._update_temperature_stress(0.25)
	_check("warmth regenerates hp", wheat.hp > hp_before_regen, "%.1f→%.1f" % [hp_before_regen, wheat.hp])
	_check("status cleared in comfort", wheat._temp_status == "", wheat._temp_status)

	# ⑥ 生长速度随温度变化：最适有增长，越界不增长且受伤
	wheat.growth_progress = 0.0
	wheat.hp = wheat.max_hp
	_ts._current_temperature = 20.0
	wheat._physics_process(1.0)
	var growth_ok: float = wheat.growth_progress
	wheat.growth_progress = 0.0
	wheat.hp = wheat.max_hp
	_ts._current_temperature = -30.0
	wheat._physics_process(1.0)
	_check("temperature drives growth", growth_ok > 0.0 and is_zero_approx(wheat.growth_progress),
		"ok=%.2f frozen=%.2f" % [growth_ok, wheat.growth_progress])
	_check("frozen crop also loses hp", wheat.hp < wheat.max_hp, "%.1f" % wheat.hp)
	wheat.queue_free()

	# ⑦ 热死：持续高温后作物死亡（耕地复原为空耕地），并发出死亡事件
	EventBus.subscribe("crop_temp_death", _on_crop_death)
	var corn: WorldProp = _make_crop("plant.crop.corn", true)
	_ts._current_temperature = 80.0
	corn.hp = corn.max_hp
	var ticks: int = 0
	while corn.is_planted and ticks < 200:
		corn._update_temperature_stress(0.5)
		ticks += 1
	_check("heat kills plant over time", ticks > 1 and ticks < 200, "ticks=%d" % ticks)
	_check("dead plot restored", corn.kind == WorldProp.Kind.PLOT and not corn.is_planted
		and corn.plant_data.is_empty(), "kind=%d" % corn.kind)
	_check("death event emitted", str(_death_event.get("cause", "")) == "heat", str(_death_event))
	corn.queue_free()

	# ⑧ 冻死：地面种植的树木死亡后直接移除（不残留植株）
	var oak: WorldProp = _make_crop("plant.tree.oak", false)
	_ts._current_temperature = -60.0
	oak.hp = oak.max_hp
	for i in 400:
		if not is_instance_valid(oak) or oak.is_queued_for_deletion():
			break
		oak._update_temperature_stress(0.5)
	_check("ground plant removed after freezing", not is_instance_valid(oak) or oak.is_queued_for_deletion(), "")
	EventBus.unsubscribe("crop_temp_death", _on_crop_death)

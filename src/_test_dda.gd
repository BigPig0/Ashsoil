extends Node
## DDA 动态难度回归（§12.3）：难度开关、连续死亡惩罚、5 天未死亡奖励、低血量减速、背包提示配置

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
	_run_checks()
	print("RESULT dda fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	var cfg: Dictionary = DifficultyManager.get_dda_config()
	_check("dda config loaded", is_equal_approx(float(cfg.get("death_threshold", 0)), 3.0), str(cfg.get("death_threshold")))
	# 难度开关：仅简单/普通
	DifficultyManager.set_difficulty(0)
	_check("dda active on easy", DifficultyManager.is_dda_active(),
		"diff=%d enabled=%s" % [DifficultyManager.get_difficulty(), str(cfg.get("enabled_difficulties", []))])
	DifficultyManager.set_difficulty(2)
	_check("dda disabled on hard", not DifficultyManager.is_dda_active())
	_check("hard keeps strength 1.0", is_equal_approx(DifficultyManager.get_dda_strength_mult(), 1.0))
	# 连续死亡 3 次 → 强度 -15%
	DifficultyManager.set_difficulty(1)
	DifficultyManager.reset_dda()
	DifficultyManager.notify_player_hp_ratio(1.0)
	for i in 3:
		DifficultyManager.notify_player_death()
	_check("death streak lowers strength 15%", is_equal_approx(DifficultyManager.get_dda_strength_mult(), 0.85),
		"%.2f" % DifficultyManager.get_dda_strength_mult())
	# 惩罚持续 1 游戏日
	DifficultyManager.notify_day_changed(2)
	_check("penalty expires next day", is_equal_approx(DifficultyManager.get_dda_strength_mult(), 1.0),
		"%.2f" % DifficultyManager.get_dda_strength_mult())
	# 连续 5 天未死亡 → +10%
	DifficultyManager.reset_dda()
	for day in range(1, 6):
		DifficultyManager.notify_day_changed(day)
	_check("5 days no death boosts 10%", is_equal_approx(DifficultyManager.get_dda_strength_mult(), 1.1),
		"%.2f" % DifficultyManager.get_dda_strength_mult())
	DifficultyManager.notify_day_changed(6)
	_check("bonus expires next day", is_equal_approx(DifficultyManager.get_dda_strength_mult(), 1.0))
	# 低血量 10 秒 → 附近敌人减速 20%
	DifficultyManager.reset_dda()
	DifficultyManager.notify_player_hp_ratio(0.1)
	DifficultyManager._process(10.1)
	_check("low hp slow activates", is_equal_approx(DifficultyManager.get_dda_slow_mult(), 0.8),
		"%.2f" % DifficultyManager.get_dda_slow_mult())
	_check("low hp slow radius", is_equal_approx(DifficultyManager.get_dda_slow_radius(), 12.0),
		"%.0f" % DifficultyManager.get_dda_slow_radius())
	DifficultyManager.notify_player_hp_ratio(0.5)
	DifficultyManager._process(0.1)
	_check("low hp slow clears on recovery", is_equal_approx(DifficultyManager.get_dda_slow_mult(), 1.0))
	# 背包提示配置
	_check("inventory warn at 90%", is_equal_approx(float(cfg.get("inventory_full_ratio", 0)), 0.9),
		"%.2f" % float(cfg.get("inventory_full_ratio", 0)))
	_check("inventory warn cooldown 60s", is_equal_approx(float(cfg.get("inventory_warn_cooldown", 0)), 60.0))
	DifficultyManager.reset_dda()
	DifficultyManager.set_difficulty(1)

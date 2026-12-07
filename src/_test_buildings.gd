extends Node
## 建筑拆除与回收回归（§2.10）：数据 HP、镐类工具门控、拆除回收、复活点重置、存档 HP、难度运行时倍率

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
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_run_checks()


func _run_checks() -> void:
	var player: Player3D = _main.player
	var wb_data: Dictionary = DataRegistry.get_data("buildings", "building.workbench")
	_check("workbench data hp", int(wb_data.get("hp", 0)) == 100)
	var prop: BuildingProp = BuildingProp.new()
	prop.setup(wb_data)
	_check("building hp from data", is_equal_approx(prop.hp, 100.0) and is_equal_approx(prop.max_hp, 100.0))
	prop.destroyed.connect(_main._on_building_destroyed)
	_main.add_child(prop)
	prop.global_position = player.global_position + Vector3(2, 0, 0)
	# 工具门控：非镐类工具不可拆
	var err: String = prop.hit_by_tool([{"attack_type": "chop"}], 50.0, player)
	_check("non-pickaxe rejected", err != "" and is_equal_approx(prop.hp, 100.0), err)
	# 镐类扣血
	err = prop.hit_by_tool([{"attack_type": "mine"}], 40.0, player)
	_check("pickaxe damages building", err == "" and is_equal_approx(prop.hp, 60.0), "hp=%.0f" % prop.hp)
	# 存档快照保留建筑 HP
	var snap: Dictionary = _main._collect_entities_snapshot()
	var found_hp: bool = false
	for entry in snap.get("buildings", []):
		if entry is Dictionary and str(entry.get("id", "")) == "building.workbench" \
				and is_equal_approx(float(entry.get("hp", -1.0)), 60.0):
			found_hp = true
			break
	_check("snapshot keeps building hp", found_hp)
	# 拆除 → 按 salvage 回收
	var wood_before: int = player.get_item_count("item.wood")
	prop.hit_by_tool([{"attack_type": "mine"}], 999.0, player)
	await get_tree().process_frame
	var gained: int = player.get_item_count("item.wood") - wood_before
	_check("demolition grants salvage", gained >= 5, "wood+%d" % gained)
	_check("destroyed building removed", not is_instance_valid(prop))
	# 篝火同样支持拆除
	var fire: CampfireProp = CampfireProp.new()
	fire.destroyed.connect(_main._on_building_destroyed)
	_main.add_child(fire)
	_check("campfire hp from data", is_equal_approx(fire.hp, 50.0))
	var fire_err: String = fire.hit_by_tool([{"attack_type": "attack"}], 10.0, player)
	_check("campfire rejects non-pickaxe", fire_err != "" and is_equal_approx(fire.hp, 50.0))
	fire.hit_by_tool([{"attack_type": "mine"}], 999.0, player)
	await get_tree().process_frame
	_check("campfire demolished", not is_instance_valid(fire))
	# 复活点被拆 → 复活位置重置
	var sp_data: Dictionary = DataRegistry.get_data("buildings", "building.spawn_point")
	var sp: BuildingProp = BuildingProp.new()
	sp.setup(sp_data)
	sp.destroyed.connect(_main._on_building_destroyed)
	_main.add_child(sp)
	sp.global_position = player.global_position + Vector3(1, 0, 0)
	player.respawn_point = sp.global_position
	sp.hit_by_tool([{"attack_type": "mine"}], 9999.0, player)
	await get_tree().process_frame
	_check("destroyed spawn point resets respawn", player.respawn_point == Vector3.ZERO, str(player.respawn_point))
	# 难度运行时倍率（字段已接通消费方）
	DifficultyManager.set_difficulty(0)
	_check("easy runtime multipliers",
		is_equal_approx(DifficultyManager.get_hunger_drain_mult(), 0.7)
		and is_equal_approx(DifficultyManager.get_temperature_mult(), 0.7)
		and is_equal_approx(DifficultyManager.get_resource_drop_mult(), 1.3),
		"hunger=%.1f temp=%.1f drop=%.1f" % [DifficultyManager.get_hunger_drain_mult(),
			DifficultyManager.get_temperature_mult(), DifficultyManager.get_resource_drop_mult()])
	_check("easy blood moon disabled", is_equal_approx(DifficultyManager.get_blood_moon_freq(), 0.0))
	DifficultyManager.set_difficulty(1)

	print("RESULT buildings fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)

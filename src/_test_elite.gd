extends Node
## P2 精英变体回归：规则数据、数值倍率、体型、名字、防重复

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
	print("RESULT elite fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	var rule = DataRegistry.get_data("creatures", "creature_rule.elite")
	_check("elite rule exists", rule is Dictionary)
	if not (rule is Dictionary):
		return
	_main = Main3D.new()
	add_child(_main)
	for i in 6:
		await get_tree().process_frame
	var wolf_data: Dictionary = DataRegistry.get_data("creatures", "creature.wolf_mutant")
	var npc: NPC3D = NPC3D.new()
	npc.setup(wolf_data, _main.terrain_world, _main.player)
	_main.add_child(npc)
	npc.global_position = _main.player.global_position + Vector3(5, 0, 0)
	var base_hp: float = npc.max_hp
	var base_damage: float = npc.damage
	var base_speed: float = npc.move_speed
	npc.make_elite(rule)
	_check("elite hp multiplied", is_equal_approx(npc.max_hp, base_hp * float((rule as Dictionary).get("hp_mult", 2.5))),
		"%.0f" % npc.max_hp)
	_check("elite damage multiplied", is_equal_approx(npc.damage, base_damage * float((rule as Dictionary).get("damage_mult", 1.5))),
		"%.0f" % npc.damage)
	_check("elite speed multiplied", is_equal_approx(npc.move_speed, base_speed * float((rule as Dictionary).get("speed_mult", 1.1))),
		"%.2f" % npc.move_speed)
	_check("elite loot doubled", is_equal_approx(npc.loot_mult, 2.0), "%.1f" % npc.loot_mult)
	_check("elite chance 5%", is_equal_approx(float((rule as Dictionary).get("chance", 0.0)), 0.05),
		"%.2f" % float((rule as Dictionary).get("chance", 0.0)))
	_check("elite guaranteed drop configured", not npc._elite_guaranteed_drop.is_empty(),
		str(npc._elite_guaranteed_drop))
	_check("elite name prefixed", npc.npc_name.begins_with(str((rule as Dictionary).get("name_prefix", "精英"))), npc.npc_name)
	_check("elite visual scaled", npc._visual != null and is_equal_approx(npc._visual.scale.x, float((rule as Dictionary).get("scale", 1.15))),
		"%.2f" % (npc._visual.scale.x if npc._visual != null else 0.0))
	# 防重复叠加
	var hp_after_first: float = npc.max_hp
	npc.make_elite(rule)
	_check("elite not stacked twice", is_equal_approx(npc.max_hp, hp_after_first), "%.0f" % npc.max_hp)
